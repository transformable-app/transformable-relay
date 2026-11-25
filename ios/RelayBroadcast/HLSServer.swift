import Foundation
import Network

// All mutable state belongs to queue. The extension owns the listener, never the React Native host.
final class HLSServer {
    let queue: DispatchQueue
    private let token: String
    private let listener: NWListener
    private var playlist: HLSPlaylist
    private var initialization: Data?
    private var media: [String: Data] = [:]
    private var order: [String] = []
    private var connections: [UUID: NWConnection] = [:]
    private var stopped = false
    var targetDuration: Int { playlist.targetDuration }
    var onRequest: ((Bool) -> Void)?
    var onFailure: ((Error) -> Void)?
    var onReady: (() -> Void)?

    init(port: UInt16, token: String, queue: DispatchQueue, requiredInterface: NWInterface.InterfaceType? = .wifi) throws {
        self.queue = queue
        self.token = token
        // Sixteen quarter-second segments leave headroom above HLS's three-second
        // minimum playlist length, including fractional fragment durations.
        playlist = HLSPlaylist(windowSize: 16, startOffset: -0.75)
        let parameters = NWParameters.tcp
        if let requiredInterface { parameters.requiredInterfaceType = requiredInterface }
        listener = try NWListener(using: parameters, on: NWEndpoint.Port(rawValue: port)!)
    }
    var port: UInt16? { listener.port?.rawValue }
    func start() {
        listener.stateUpdateHandler = { [weak self] state in
            if case .failed(let error) = state { self?.onFailure?(error) }
            if case .ready = state { self?.onReady?() }
        }
        listener.newConnectionHandler = { [weak self] connection in self?.accept(connection) }
        listener.start(queue: queue)
    }
    func append(_ data: Data, initialization: Bool, duration: Double) {
        guard !stopped else { return }
        if initialization { self.initialization = data; return }
        let segment = playlist.append(duration: duration)
        media[segment.name] = data
        order.append(segment.name)
        // Keep three older fragments for in-flight requests. Evict unadvertised
        // fragments first if a bitrate spike consumes the storage budget.
        while order.count > playlist.windowSize + 3 { media.removeValue(forKey: order.removeFirst()) }
        while retainedBytes > 6 * 1024 * 1024, order.count > playlist.segments.count {
            media.removeValue(forKey: order.removeFirst())
        }
        if retainedBytes > 6 * 1024 * 1024 {
            onFailure?(NSError(domain: "Relay", code: 3, userInfo: [NSLocalizedDescriptionKey: "The stream exceeded its memory limit."]))
        }
    }
    private var retainedBytes: Int { (initialization?.count ?? 0) + media.values.reduce(0) { $0 + $1.count } }
    var isPlayable: Bool {
        initialization != nil && playlist.segments.count >= 3 &&
        playlist.segments.reduce(0, { $0 + $1.duration }) >= Double(3 * playlist.targetDuration)
    }
    func stop() {
        stopped = true
        listener.cancel()
        for connection in connections.values { connection.cancel() }
        connections.removeAll()
        media.removeAll()
        order.removeAll()
        initialization = nil
    }
    private func accept(_ connection: NWConnection) {
        guard connections.count < 12 else { connection.cancel(); return }
        let id = UUID()
        connections[id] = connection
        connection.start(queue: queue)
        let timeout = DispatchWorkItem { [weak self, weak connection] in
            connection?.cancel()
            self?.connections.removeValue(forKey: id)
        }
        queue.asyncAfter(deadline: .now() + 10, execute: timeout)
        receive(connection, id: id, data: Data(), timeout: timeout)
    }
    private func receive(_ connection: NWConnection, id: UUID, data: Data, timeout: DispatchWorkItem) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] chunk, _, complete, error in
            guard let self else { return }
            let buffer = data + (chunk ?? Data())
            if buffer.count > 8192 || error != nil || (complete && buffer.isEmpty) {
                timeout.cancel(); connection.cancel(); self.connections.removeValue(forKey: id); return
            }
            if buffer.range(of: Data("\r\n\r\n".utf8)) == nil && !complete {
                self.receive(connection, id: id, data: buffer, timeout: timeout); return
            }
            let request = HTTPRequest(buffer)
            let response = request.map(self.respond) ?? HTTPResponse(status: 400)
            connection.send(content: response.encoded(headOnly: request?.method == "HEAD"), completion: .contentProcessed { _ in
                self.queue.async {
                    timeout.cancel(); connection.cancel(); self.connections.removeValue(forKey: id)
                }
            })
        }
    }
    private func respond(_ request: HTTPRequest) -> HTTPResponse {
        guard request.path.hasPrefix("/\(token)/") else { return HTTPResponse(status: 404) }
        guard ["GET", "HEAD", "OPTIONS"].contains(request.method) else {
            return HTTPResponse(status: 405, headers: ["Allow": "GET, HEAD, OPTIONS"])
        }
        if request.method == "OPTIONS" { return HTTPResponse(status: 204) }
        let name = String(request.path.dropFirst(token.count + 2))
        if name == "index.m3u8" {
            guard isPlayable else { return HTTPResponse(status: 503, headers: ["Retry-After": "1"]) }
            if request.method == "GET" { onRequest?(true) }
            return HTTPResponse(status: 200, type: "application/vnd.apple.mpegurl", body: Data(playlist.text.utf8))
        }
        if name == "init.mp4", let initialization {
            return .media(initialization, type: "video/mp4", range: request.range)
        }
        if let data = media[name] {
            if request.method == "GET" { onRequest?(false) }
            return .media(data, type: "video/mp4", range: request.range)
        }
        return HTTPResponse(status: 404)
    }
}
