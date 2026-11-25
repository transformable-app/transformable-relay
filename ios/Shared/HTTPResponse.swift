import Foundation

struct HTTPResponse {
    var status: Int
    var type = "text/plain"
    var body = Data()
    var headers: [String: String] = [:]

    func encoded(headOnly: Bool = false) -> Data {
        let reason = [200: "OK", 204: "No Content", 206: "Partial Content", 400: "Bad Request",
                      404: "Not Found", 405: "Method Not Allowed", 416: "Range Not Satisfiable",
                      503: "Service Unavailable"][status] ?? "Error"
        var fields = ["Content-Type": type, "Content-Length": String(body.count),
                      "Access-Control-Allow-Origin": "*", "Access-Control-Allow-Methods": "GET, HEAD, OPTIONS",
                      "Access-Control-Allow-Headers": "Range", "Access-Control-Expose-Headers": "Content-Range, Accept-Ranges",
                      "Access-Control-Allow-Private-Network": "true", "Cache-Control": "no-store", "Connection": "close"]
        fields.merge(headers) { _, new in new }
        let header = "HTTP/1.1 \(status) \(reason)\r\n" + fields.sorted { $0.key < $1.key }
            .map { "\($0.key): \($0.value)\r\n" }.joined() + "\r\n"
        return Data(header.utf8) + (headOnly ? Data() : body)
    }

    static func media(_ data: Data, type: String, range: String?) -> HTTPResponse {
        guard let range else { return HTTPResponse(status: 200, type: type, body: data, headers: ["Accept-Ranges": "bytes"]) }
        guard range.hasPrefix("bytes="), !range.contains(",") else { return unsatisfied(data.count) }
        let parts = range.dropFirst(6).split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 2, !data.isEmpty else { return unsatisfied(data.count) }
        let start: Int
        let end: Int
        if parts[0].isEmpty {
            guard let suffix = Int(parts[1]), suffix > 0 else { return unsatisfied(data.count) }
            start = max(0, data.count - suffix)
            end = data.count - 1
        } else {
            guard let value = Int(parts[0]), value >= 0, value < data.count else { return unsatisfied(data.count) }
            start = value
            if parts[1].isEmpty { end = data.count - 1 }
            else {
                guard let value = Int(parts[1]), value >= start else { return unsatisfied(data.count) }
                end = min(value, data.count - 1)
            }
        }
        return HTTPResponse(status: 206, type: type, body: data.subdata(in: start..<(end + 1)),
                            headers: ["Accept-Ranges": "bytes", "Content-Range": "bytes \(start)-\(end)/\(data.count)"])
    }
    private static func unsatisfied(_ size: Int) -> HTTPResponse {
        HTTPResponse(status: 416, headers: ["Content-Range": "bytes */\(size)"])
    }
}

struct HTTPRequest {
    let method: String
    let path: String
    let range: String?

    init?(_ data: Data) {
        guard let text = String(data: data, encoding: .utf8), text.contains("\r\n\r\n") else { return nil }
        let lines = text.components(separatedBy: "\r\n")
        let parts = lines[0].split(separator: " ")
        guard parts.count == 3, parts[2].hasPrefix("HTTP/1."), parts[1].hasPrefix("/") else { return nil }
        method = String(parts[0])
        path = String(parts[1].split(separator: "?", maxSplits: 1)[0])
        range = lines.dropFirst().first { $0.lowercased().hasPrefix("range:") }?
            .dropFirst(6).trimmingCharacters(in: .whitespaces)
    }
}
