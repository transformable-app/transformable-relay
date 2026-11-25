import Foundation
import GoogleCast
import Darwin

final class RelayController: NSObject, GCKSessionManagerListener, GCKRequestDelegate {
    static let shared = RelayController()
    private var session: RelaySession?
    private var loadedID: String?
    private var request: GCKRequest?
    private var loadError = ""
    private var loadAcknowledged = false
    private var streamMonitor: Timer?
    private var shouldLoadStream = false
    private var lowMemoryMode: Bool { UserDefaults.standard.bool(forKey: "relay.lowMemoryMode") }
    private var sessions: GCKSessionManager { GCKCastContext.sharedInstance().sessionManager }

    override private init() {
        super.init()
        sessions.add(self)
        // Loading must continue while the iOS broadcast sheet makes React Native
        // inactive. Do not wait for the screen's foreground-only status refresh.
        let monitor = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in self?.loadWhenReady() }
        RunLoop.main.add(monitor, forMode: .common)
        streamMonitor = monitor
        // Recover the extension session if iOS relaunches the host during an active broadcast.
        if let saved = try? RelayFiles.read(RelaySession.self, name: "session.json"),
           let status = try? RelayFiles.read(RelayStatus.self, name: "status.json"),
           saved.id == status.sessionID, Date().timeIntervalSince1970 - status.updatedAt < 6,
           ["starting", "ready", "paused"].contains(status.phase) { session = saved; shouldLoadStream = true }
    }
    func prepare() throws {
        guard sessions.currentCastSession != nil else { throw failure("Connect to your TV first.") }
        if let status = try? RelayFiles.read(RelayStatus.self, name: "status.json"),
           Date().timeIntervalSince1970 - status.updatedAt < 6,
           ["starting", "ready", "paused"].contains(status.phase) {
            throw failure("A broadcast is active. Stop it before you start another.")
        }
        guard let host = wifiAddress() else { throw failure("Connect this iPhone to Wi-Fi, then try again.") }
        let session = RelaySession(id: UUID().uuidString, token: UUID().uuidString.replacingOccurrences(of: "-", with: ""),
                                   host: host, port: 8787, createdAt: Date().timeIntervalSince1970,
                                   lowMemoryMode: lowMemoryMode)
        try RelayFiles.write(session, name: "session.json")
        try RelayFiles.write(RelayStatus(sessionID: session.id, phase: "prepared"), name: "status.json")
        self.session = session; shouldLoadStream = true
        loadedID = nil; loadError = ""; loadAcknowledged = false
    }
    func setLowMemoryMode(_ enabled: Bool) throws {
        if let status = try? RelayFiles.read(RelayStatus.self, name: "status.json"),
           Date().timeIntervalSince1970 - status.updatedAt < 6,
           ["starting", "ready", "paused"].contains(status.phase) {
            throw failure("Stop screen sharing before you change Low memory mode.")
        }
        UserDefaults.standard.set(enabled, forKey: "relay.lowMemoryMode")
    }
    private func loadWhenReady() {
        guard shouldLoadStream, let session, loadedID != session.id, sessions.currentCastSession != nil,
              let status = try? RelayFiles.read(RelayStatus.self, name: "status.json"),
              status.sessionID == session.id, status.phase == "ready",
              Date().timeIntervalSince1970 - status.updatedAt < 6 else { return }
        load()
    }
    func snapshot() -> [String: Any] {
        loadWhenReady()
        let cast = sessions.currentCastSession
        var result: [String: Any] = ["connected": cast != nil, "deviceName": cast?.device.friendlyName ?? "No TV connected",
                                     "loadError": loadError, "loadAcknowledged": loadAcknowledged,
                                     "lowMemoryMode": lowMemoryMode]
        if let session {
            result["prepared"] = true
            result["sessionID"] = session.id
            if let status = try? RelayFiles.read(RelayStatus.self, name: "status.json"), status.sessionID == session.id {
                if let data = try? JSONEncoder().encode(status), let value = try? JSONSerialization.jsonObject(with: data) {
                    result["broadcast"] = value
                }
                let fresh = Date().timeIntervalSince1970 - status.updatedAt < 6
                result["stale"] = !fresh && status.phase != "prepared" && status.phase != "stopped" && status.phase != "failed"
            }
            result["streamHost"] = session.host
            result["loadError"] = loadError
        }
        if let client = cast?.remoteMediaClient, let media = client.mediaStatus {
            switch media.playerState {
            case .playing: result["receiverState"] = "playing"
            case .buffering: result["receiverState"] = "buffering"
            case .paused: result["receiverState"] = "paused"
            case .idle: result["receiverState"] = "idle"
            default: result["receiverState"] = "unknown"
            }
            // Report stream progress, never claim this is measured end-to-end latency.
            result["receiverPosition"] = media.streamPosition
            result["receiverHasAudio"] = media.mediaInformation?.mediaTracks?.contains { $0.type == .audio } ?? false
            let expected = session.map { $0.streamURL }
            result["receiverOwnsStream"] = expected != nil && (media.mediaInformation?.contentURL?.absoluteString ?? media.mediaInformation?.contentID) == expected
            if media.liveSeekableRange != nil {
                let end = client.approximateLiveSeekableRangeEnd()
                let position = client.approximateStreamPosition()
                if end.isFinite, position.isFinite, end > 0 {
                    // This estimates distance from the receiver's available
                    // media edge. It excludes capture/encoding and display delay.
                    result["receiverBehindLiveSeconds"] = max(0, end - position)
                }
            }
        }
        return result
    }
    func reload() throws {
        guard let session, let status = try? RelayFiles.read(RelayStatus.self, name: "status.json"),
              status.sessionID == session.id, status.phase == "ready",
              Date().timeIntervalSince1970 - status.updatedAt < 6 else { throw failure("Start a broadcast and wait for the stream first.") }
        guard sessions.currentCastSession != nil else { throw failure("Reconnect to your TV first.") }
        loadedID = nil; load()
    }
    func catchUp() throws {
        guard let client = sessions.currentCastSession?.remoteMediaClient,
              let media = client.mediaStatus, media.mediaInformation?.streamType == .live,
              let session,
              (media.mediaInformation?.contentURL?.absoluteString ?? media.mediaInformation?.contentID) == session.streamURL else {
            throw failure("Start TV playback before you catch up to live.")
        }
        let options = GCKMediaSeekOptions()
        options.seekToInfinite = true
        options.resumeState = .play
        request?.delegate = nil
        loadError = ""
        request = client.seek(with: options)
        request?.delegate = self
    }
    private func load() {
        guard let session, let url = URL(string: session.streamURL), let client = sessions.currentCastSession?.remoteMediaClient else { return }
        loadedID = session.id; loadError = ""; loadAcknowledged = false
        let metadata = GCKMediaMetadata()
        metadata.setString("Relay · iPhone screen", forKey: kGCKMetadataKeyTitle)
        let builder = GCKMediaInformationBuilder(contentURL: url)
        builder.contentType = "application/vnd.apple.mpegurl"
        builder.hlsSegmentFormat = .FMP4
        builder.hlsVideoSegmentFormat = .FMP4
        builder.streamType = .live
        builder.metadata = metadata
        let load = GCKMediaLoadRequestDataBuilder()
        load.mediaInformation = builder.build()
        load.autoplay = true
        // Let the receiver choose the live edge, including when playback is retried.
        load.startTime = kGCKInvalidTimeInterval
        request?.delegate = nil
        request = client.loadMedia(with: load.build())
        request?.delegate = self
    }
    func stop() throws {
        // Suppress automatic loading before the extension consumes the stop command.
        shouldLoadStream = false
        if let session {
            try session.id.write(to: RelayFiles.root.appendingPathComponent("stop"), atomically: true, encoding: .utf8)
            if var status = try? RelayFiles.read(RelayStatus.self, name: "status.json"),
               status.sessionID == session.id, status.phase == "prepared" {
                status.phase = "stopped"; status.updatedAt = Date().timeIntervalSince1970
                try RelayFiles.write(status, name: "status.json")
            }
        }
        request?.delegate = nil; request = nil
        sessions.currentCastSession?.remoteMediaClient?.stop()
        loadedID = nil; loadAcknowledged = false; loadError = ""
    }
    func requestDidComplete(_ request: GCKRequest) { if request === self.request { loadAcknowledged = true } }
    func request(_ request: GCKRequest, didFailWithError error: GCKError) {
        if request === self.request { loadError = "The TV playback request failed: \(error.localizedDescription)" }
    }
    func sessionManager(_ sessionManager: GCKSessionManager, didEnd session: GCKSession, withError error: Error?) {
        try? stop()
        loadedID = nil
        if let error { loadError = error.localizedDescription }
    }
    func sessionManager(_ sessionManager: GCKSessionManager, didFailToStart session: GCKSession, withError error: Error) {
        loadError = "The TV connection failed: \(error.localizedDescription)"
    }
    private func wifiAddress() -> String? {
        var interfaces: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&interfaces) == 0 else { return nil }
        defer { freeifaddrs(interfaces) }
        var current = interfaces
        while let item = current {
            defer { current = item.pointee.ifa_next }
            guard String(cString: item.pointee.ifa_name) == "en0", let address = item.pointee.ifa_addr,
                  address.pointee.sa_family == UInt8(AF_INET),
                  item.pointee.ifa_flags & UInt32(IFF_UP) != 0 else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                let value = String(cString: host)
                if !value.hasPrefix("169.254.") { return value }
            }
        }
        return nil
    }
    private func failure(_ message: String) -> NSError {
        NSError(domain: "Relay", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
}
