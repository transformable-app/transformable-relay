import ReplayKit
import ImageIO

final class SampleHandler: RPBroadcastSampleHandler {
    private let queue = DispatchQueue(label: "relay.broadcast", qos: .userInitiated)
    private let serverQueue = DispatchQueue(label: "relay.http", qos: .userInitiated, autoreleaseFrequency: .workItem)
    private var server: HLSServer?
    private var encoder: ScreenEncoder?
    private var timer: DispatchSourceTimer?
    private var mediaTimer: DispatchSourceTimer?
    private var status: RelayStatus?
    private var session: RelaySession?
    private var stopped = false
    private var serverReady = false
    private var paused = false

    override func broadcastStarted(withSetupInfo setupInfo: [String: NSObject]?) {
        queue.async { [self] in
            do {
                let session = try RelayFiles.read(RelaySession.self, name: "session.json")
                guard Date().timeIntervalSince1970 - session.createdAt < 300,
                      !RelayFiles.stopRequested(for: session.id) else {
                    throw NSError(domain: "Relay", code: 1, userInfo: [NSLocalizedDescriptionKey: "Return to Relay and prepare a new broadcast."])
                }
                self.session = session
                status = RelayStatus(sessionID: session.id)
                let server = try HLSServer(port: session.port, token: session.token, queue: serverQueue)
                let encoder = ScreenEncoder(lowMemoryMode: session.lowMemoryMode ?? false)
                self.server = server; self.encoder = encoder
                encoder.onSegment = { [weak self, weak server] data, initialization, duration in
                    self?.serverQueue.async { [weak self, weak server] in
                        guard let self, let server else { return }
                        server.append(data, initialization: initialization, duration: duration)
                        let playable = server.isPlayable
                        let targetDuration = server.targetDuration
                        self.queue.async { [weak self] in
                            guard let self, !self.stopped else { return }
                            if !initialization {
                                self.status?.segments += 1
                                self.status?.latestSegmentDuration = duration
                                self.status?.playlistTargetDuration = targetDuration
                                self.status?.lastSegmentAt = Date().timeIntervalSince1970
                            }
                            if self.serverReady && playable && self.status?.phase == "starting" {
                                self.status?.phase = "ready"
                                // Publish readiness immediately rather than waiting
                                // for the next one-second statistics heartbeat.
                                self.persist()
                            }
                        }
                    }
                }
                server.onRequest = { [weak self] playlist in
                    self?.queue.async { [weak self] in
                        guard let self, !self.stopped else { return }
                        if playlist { self.status?.playlistRequests += 1 }
                        else { self.status?.segmentRequests += 1 }
                        self.status?.lastServedAt = Date().timeIntervalSince1970
                    }
                }
                server.onFailure = { [weak self] error in
                    self?.queue.async { [weak self] in self?.fail(error) }
                }
                server.onReady = { [weak self] in
                    self?.queue.async { [weak self] in self?.serverReady = true }
                }
                serverQueue.async { server.start() }
                let timer = DispatchSource.makeTimerSource(queue: queue)
                timer.schedule(deadline: .now(), repeating: 1)
                timer.setEventHandler { [weak self] in self?.tick() }
                self.timer = timer; timer.resume()
                let mediaTimer = DispatchSource.makeTimerSource(queue: queue)
                mediaTimer.schedule(deadline: .now(), repeating: .milliseconds(100), leeway: .milliseconds(10))
                mediaTimer.setEventHandler { [weak self] in
                    guard let self, !self.stopped, !self.paused else { return }
                    autoreleasepool {
                        do { try self.encoder?.tick() } catch { self.fail(error) }
                    }
                }
                self.mediaTimer = mediaTimer; mediaTimer.resume()
            } catch { fail(error) }
        }
    }
    override func processSampleBuffer(_ sampleBuffer: CMSampleBuffer, with type: RPSampleBufferType) {
        // ReplayKit waits for this callback. Synchronous processing bounds retained capture buffers.
        queue.sync {
            autoreleasepool {
                guard !stopped, !paused, let encoder else { return }
                do {
                    switch type {
                    case .video:
                        let raw = (CMGetAttachment(sampleBuffer, key: RPVideoSampleOrientationKey as CFString,
                                                  attachmentModeOut: nil) as? NSNumber)?.uint32Value ?? 1
                        try encoder.appendVideo(sampleBuffer, orientation: CGImagePropertyOrientation(rawValue: raw) ?? .up)
                    case .audioApp: try encoder.appendAudio(sampleBuffer)
                    case .audioMic: break // Microphone audio is excluded.
                    @unknown default: break
                    }
                } catch { fail(error) }
            }
        }
    }
    override func broadcastPaused() {
        queue.async { [weak self] in self?.paused = true; self?.status?.phase = "paused"; self?.persist() }
    }
    override func broadcastResumed() {
        queue.async { [weak self] in
            self?.fail(NSError(domain: "Relay", code: 2, userInfo: [NSLocalizedDescriptionKey:
                "The broadcast was interrupted. Return to Relay and start a new broadcast."]))
        }
    }
    override func broadcastFinished() { queue.sync { shutdown(phase: "stopped") } }

    private func tick() {
        guard let session, !stopped else { return }
        if RelayFiles.stopRequested(for: session.id) {
            fail(NSError(domain: "Relay", code: 0, userInfo: [NSLocalizedDescriptionKey: "The broadcast stopped in Relay."]), phase: "stopped")
            return
        }
        if !paused && Date().timeIntervalSince1970 - (status?.startedAt ?? 0) > 25 && status?.phase != "ready" {
            fail(NSError(domain: "Relay", code: 3, userInfo: [NSLocalizedDescriptionKey: "The encoder did not produce a playable stream. Start a new broadcast."]))
            return
        }
        status?.videoFrames = encoder?.videoFrames ?? 0
        status?.audioFrames = encoder?.audioFrames ?? 0
        status?.droppedFrames = encoder?.droppedFrames ?? 0
        status?.audioRecoveries = encoder?.audioRecoveries ?? 0
        status?.repeatedFrames = encoder?.repeatedFrames ?? 0
        persist()
    }
    private func persist() {
        status?.updatedAt = Date().timeIntervalSince1970
        do { if let status { try RelayFiles.write(status, name: "status.json") } }
        catch { if !stopped { fail(error) } }
    }
    private func shutdown(phase: String) {
        guard !stopped else { return }
        stopped = true
        timer?.cancel(); timer = nil
        mediaTimer?.cancel(); mediaTimer = nil
        encoder?.stop(); encoder = nil
        if let server { serverQueue.async { server.stop() } }
        server = nil
        status?.phase = phase
        persist()
    }
    private func fail(_ error: Error, phase: String = "failed") {
        guard !stopped else { return }
        if status == nil { status = RelayStatus(sessionID: session?.id ?? "") }
        status?.message = error.localizedDescription
        shutdown(phase: phase)
        finishBroadcastWithError(error)
    }
}
