import Foundation

struct HLSSegment: Equatable {
    let sequence: Int
    let duration: Double
    var name: String { "segment-\(sequence).m4s" }
}

struct HLSPlaylist {
    let windowSize: Int
    let startOffset: Double?
    private(set) var segments: [HLSSegment] = []
    private(set) var nextSequence = 0
    private(set) var targetDuration = 1
    private(set) var ended = false

    init(windowSize: Int = 6, startOffset: Double? = nil) {
        self.windowSize = max(3, windowSize)
        self.startOffset = startOffset
    }

    mutating func append(duration: Double) -> HLSSegment {
        let duration = duration.isFinite && duration > 0 ? duration : 1
        let segment = HLSSegment(sequence: nextSequence, duration: duration)
        nextSequence += 1
        // HLS compares EXTINF rounded to the nearest integer with TARGETDURATION.
        // Ceil turns a 1.001-second fragment into a two-second buffering target.
        targetDuration = max(targetDuration, Int(duration.rounded()))
        segments.append(segment)
        if segments.count > windowSize { segments.removeFirst() }
        return segment
    }

    mutating func finish() { ended = true }

    var text: String {
        var lines = ["#EXTM3U", "#EXT-X-VERSION:7", "#EXT-X-TARGETDURATION:\(targetDuration)",
                     "#EXT-X-MEDIA-SEQUENCE:\(segments.first?.sequence ?? 0)",
                     "#EXT-X-INDEPENDENT-SEGMENTS", "#EXT-X-MAP:URI=\"init.mp4\""]
        if let startOffset {
            // Experimental: closer to live than HLS's recommended three-target
            // safety margin. Receivers can ignore this preference.
            lines.append(String(format: "#EXT-X-START:TIME-OFFSET=%.3f,PRECISE=NO",
                                locale: Locale(identifier: "en_US_POSIX"), startOffset))
        }
        for segment in segments {
            lines += [String(format: "#EXTINF:%.6f,", locale: Locale(identifier: "en_US_POSIX"), segment.duration), segment.name]
        }
        if ended { lines.append("#EXT-X-ENDLIST") }
        return lines.joined(separator: "\n") + "\n"
    }
}
