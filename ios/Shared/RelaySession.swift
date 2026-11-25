import Foundation

struct RelaySession: Codable {
    let id: String
    let token: String
    let host: String
    let port: UInt16
    let createdAt: Double
    // Optional so sessions saved before this setting still decode as standard quality.
    var lowMemoryMode: Bool? = nil
    var streamURL: String { "http://\(host):\(port)/\(token)/index.m3u8" }
}

struct RelayStatus: Codable {
    var sessionID: String
    var phase = "starting"
    var startedAt = Date().timeIntervalSince1970
    var updatedAt = Date().timeIntervalSince1970
    var segments = 0
    var videoFrames = 0
    var audioFrames = 0
    var droppedFrames = 0
    var audioRecoveries: Int? = 0
    var repeatedFrames: Int? = 0
    var latestSegmentDuration: Double?
    var playlistTargetDuration: Int?
    var lastSegmentAt: Double?
    var playlistRequests = 0
    var segmentRequests = 0
    var lastServedAt: Double = 0
    var message = ""
}

enum RelayFiles {
    static var root: URL {
        get throws {
            guard let group = Bundle.main.object(forInfoDictionaryKey: "RelayAppGroup") as? String,
                  let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) else {
                throw NSError(domain: "Relay", code: 1, userInfo: [NSLocalizedDescriptionKey:
                    "The app group is unavailable. Use the same signed app group for both targets."])
            }
            return url
        }
    }
    static func write<T: Encodable>(_ value: T, name: String) throws {
        let url = try root.appendingPathComponent(name)
        try JSONEncoder().encode(value).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
    static func read<T: Decodable>(_ type: T.Type, name: String) throws -> T {
        try JSONDecoder().decode(type, from: Data(contentsOf: root.appendingPathComponent(name)))
    }
    static func stopRequested(for id: String) -> Bool {
        (try? String(contentsOf: root.appendingPathComponent("stop"), encoding: .utf8)) == id
    }
}
