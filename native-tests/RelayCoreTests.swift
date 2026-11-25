import XCTest
import AVFoundation
import ImageIO
@testable import RelayCore

final class RelayCoreTests: XCTestCase {
    func testSlidingPlaylistUsesRealDurationsAndStableSequence() {
        var playlist = HLSPlaylist(windowSize: 3)
        for duration in [2.0, 2.1, 1.9, 2.0] { _ = playlist.append(duration: duration) }
        XCTAssertEqual(playlist.segments.map(\.sequence), [1, 2, 3])
        XCTAssertTrue(playlist.text.contains("#EXT-X-MEDIA-SEQUENCE:1"))
        XCTAssertTrue(playlist.text.contains("#EXT-X-TARGETDURATION:2"))
        XCTAssertTrue(playlist.text.contains("#EXT-X-MAP:URI=\"init.mp4\""))
        XCTAssertFalse(playlist.text.contains("#EXT-X-ENDLIST"))
        playlist.finish()
        XCTAssertTrue(playlist.text.hasSuffix("#EXT-X-ENDLIST\n"))
    }
    func testPlaylistRejectsInvalidDurations() {
        var playlist = HLSPlaylist()
        for duration in [Double.nan, .infinity, -2, 0] { XCTAssertEqual(playlist.append(duration: duration).duration, 1) }
    }
    func testFractionalFrameDurationsDoNotDoubleTheLiveBufferTarget() {
        var playlist = HLSPlaylist()
        for duration in [1.001, 0.999, 1.042] { _ = playlist.append(duration: duration) }
        XCTAssertTrue(playlist.text.contains("#EXT-X-TARGETDURATION:1\n"))
        XCTAssertEqual(playlist.segments.map(\.duration), [1.001, 0.999, 1.042])
    }
    func testServerWaitsForThreeTargetDurations() throws {
        let queue = DispatchQueue(label: "test.storage")
        let server = try HLSServer(port: 0, token: "secret", queue: queue, requiredInterface: nil)
        queue.sync {
            defer { server.stop() }
            server.append(Data([0]), initialization: true, duration: 0)
            for _ in 0..<3 { server.append(Data([1]), initialization: false, duration: 0.9) }
            XCTAssertFalse(server.isPlayable)
            server.append(Data([1]), initialization: false, duration: 1)
            XCTAssertTrue(server.isPlayable)
        }
    }
    func testQuarterSecondPlaylistKeepsEnoughHistoryAndRequestsCloserLiveStart() {
        var playlist = HLSPlaylist(windowSize: 16, startOffset: -0.75)
        for _ in 0..<20 { _ = playlist.append(duration: 0.24) }
        XCTAssertEqual(playlist.segments.map(\.sequence), Array(4...19))
        XCTAssertGreaterThan(playlist.segments.reduce(0) { $0 + $1.duration }, 3)
        XCTAssertTrue(playlist.text.contains("#EXT-X-TARGETDURATION:1\n"))
        XCTAssertTrue(playlist.text.contains("#EXT-X-START:TIME-OFFSET=-0.750,PRECISE=NO\n"))
    }
    func testLowDelayServerStaysPlayableWithFractionalQuarterSecondSegments() throws {
        let queue = DispatchQueue(label: "test.low-delay")
        let server = try HLSServer(port: 0, token: "secret", queue: queue, requiredInterface: nil)
        queue.sync {
            defer { server.stop() }
            server.append(Data([0]), initialization: true, duration: 0)
            for _ in 0..<12 { server.append(Data([1]), initialization: false, duration: 0.24) }
            XCTAssertFalse(server.isPlayable, "Do not publish less than three target durations")
            for _ in 0..<60 {
                server.append(Data([1]), initialization: false, duration: 0.24)
                XCTAssertTrue(server.isPlayable, "The rolling window must not become too short after eviction")
            }
        }
    }
    func testHTTPRangesAndHead() {
        let data = Data("abcdefghij".utf8)
        for (range, expected) in [("bytes=2-4", "cde"), ("bytes=8-", "ij"), ("bytes=-3", "hij"), ("bytes=9-100", "j")] {
            let response = HTTPResponse.media(data, type: "video/mp4", range: range)
            XCTAssertEqual(response.status, 206)
            XCTAssertEqual(String(data: response.body, encoding: .utf8), expected)
            let head = String(data: response.encoded(headOnly: true), encoding: .utf8)!
            XCTAssertTrue(head.hasSuffix("\r\n\r\n"))
            XCTAssertFalse(head.hasSuffix(expected))
        }
        for range in ["bytes=20-", "bytes=4-1", "bytes=0-1,3-4", "bytes=-0", "junk", "bytes=--"] {
            XCTAssertEqual(HTTPResponse.media(data, type: "video/mp4", range: range).status, 416)
        }
        XCTAssertEqual(HTTPResponse.media(data, type: "video/mp4", range: nil).status, 200)
    }
    func testHTTPParserWaitsForHeadersAndStripsQueries() {
        XCTAssertNil(HTTPRequest(Data("GET /test HTTP/1.1\r\n".utf8)))
        let request = HTTPRequest(Data("HEAD /token/segment-1.m4s?x=1 HTTP/1.1\r\nRange: bytes=0-10\r\n\r\n".utf8))
        XCTAssertEqual(request?.method, "HEAD")
        XCTAssertEqual(request?.path, "/token/segment-1.m4s")
        XCTAssertEqual(request?.range, "bytes=0-10")
    }
    func testLocalServerTokenCorsReadinessAndEviction() async throws {
        try await exerciseServer()
    }
    private func exerciseServer() async throws {
        let queue = DispatchQueue(label: "test.http")
        let server = try HLSServer(port: 0, token: "secret", queue: queue, requiredInterface: nil)
        let ready = expectation(description: "Listener bound")
        server.onReady = { ready.fulfill() }
        queue.sync { server.start() }
        await fulfillment(of: [ready], timeout: 5)
        let port = try XCTUnwrap(server.port)
        defer { queue.sync { server.stop() } }
        func get(_ path: String, method: String = "GET") async throws -> (Data, HTTPURLResponse) {
            var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)\(path)")!)
            request.httpMethod = method
            let (data, response) = try await URLSession.shared.data(for: request)
            return (data, response as! HTTPURLResponse)
        }
        let unauthorized = try await get("/other/index.m3u8")
        XCTAssertEqual(unauthorized.1.statusCode, 404)
        let early = try await get("/secret/index.m3u8")
        XCTAssertEqual(early.1.statusCode, 503)
        let initialCount = 20
        queue.sync {
            server.append(Data("init".utf8), initialization: true, duration: 0)
            for _ in 0..<initialCount { server.append(Data("segment".utf8), initialization: false, duration: 0.25) }
        }
        let playlist = try await get("/secret/index.m3u8")
        XCTAssertEqual(playlist.1.statusCode, 200)
        let text = String(data: playlist.0, encoding: .utf8)!
        XCTAssertTrue(text.contains("#EXT-X-MEDIA-SEQUENCE:4"))
        XCTAssertTrue(text.contains("#EXT-X-START:TIME-OFFSET=-0.750,PRECISE=NO"))
        XCTAssertEqual(playlist.1.value(forHTTPHeaderField: "Access-Control-Allow-Origin"), "*")
        let old = try await get("/secret/segment-0.m4s")
        XCTAssertEqual(old.1.statusCode, 404)
        let current = try await get("/secret/segment-\(initialCount - 1).m4s")
        XCTAssertEqual(String(data: current.0, encoding: .utf8), "segment")
        let traversal = try await get("/secret/%2e%2e/session.json")
        XCTAssertEqual(traversal.1.statusCode, 404)
        let options = try await get("/secret/index.m3u8", method: "OPTIONS")
        XCTAssertEqual(options.1.statusCode, 204)
        let head = try await get("/secret/init.mp4", method: "HEAD")
        XCTAssertTrue(head.0.isEmpty)
        let post = try await get("/secret/index.m3u8", method: "POST")
        XCTAssertEqual(post.1.statusCode, 405)
        var failures = 0
        let fragmentBytes = 350 * 1024
        let spikeCount = 20
        queue.sync {
            server.onFailure = { _ in failures += 1 }
            for _ in 0..<spikeCount { server.append(Data(repeating: 1, count: fragmentBytes), initialization: false, duration: 0.25) }
            XCTAssertEqual(failures, 0, "Evict unadvertised segments before ending a broadcast on a bitrate spike")
        }
        let evicted = try await get("/secret/segment-22.m4s")
        XCTAssertEqual(evicted.1.statusCode, 404)
        for sequence in 24...(initialCount + spikeCount - 1) {
            let advertised = try await get("/secret/segment-\(sequence).m4s")
            XCTAssertEqual(advertised.1.statusCode, 200)
            XCTAssertEqual(advertised.0.count, fragmentBytes)
        }
    }
    func testEncoderProducesPlayableH264AACFragmentsWithoutAppAudio() async throws {
        try await encode(includeAppAudio: false)
    }
    func testEncoderConvertsAppAudioAndPreservesVideoTrack() async throws {
        try await encode(includeAppAudio: true)
    }
    func testLowMemoryModeProducesPlayable720pAudioVideoWithinStreamBudget() async throws {
        try await encode(includeAppAudio: true, lowMemoryMode: true)
    }
    func testEncoderRecoversAcrossMediaAppFormatsSilenceAndBadAudio() async throws {
        try await encode(includeAppAudio: true, switchApps: true)
    }
    func testEncoderProduces1080p30From60FPSCapture() async throws {
        let encoder = ScreenEncoder()
        defer { encoder.stop() }
        let lock = NSLock()
        var initialization = Data()
        var segments: [Data] = []
        encoder.onSegment = { data, isInit, _ in
            lock.withLock {
                if isInit { initialization = data }
                else { segments.append(data) }
            }
        }
        for frame in 0..<120 {
            try autoreleasepool {
                try encoder.appendVideo(videoSample(at: CMTime(value: Int64(frame), timescale: 60)), orientation: .right)
            }
            try await Task.sleep(nanoseconds: 16_666_667)
        }
        XCTAssertEqual(encoder.videoFrames, 60, "Keep every other capture frame at 60 fps")
        XCTAssertEqual(encoder.droppedFrames, 60)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp4")
        try lock.withLock { initialization + segments.reduce(Data(), +) }.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let track = try XCTUnwrap(tracks.first)
        let size = try await track.load(.naturalSize)
        XCTAssertEqual(size, CGSize(width: 1920, height: 1080))
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        reader.add(output)
        XCTAssertTrue(reader.startReading())
        var previousTime: CMTime?
        var count = 0
        while let sample = output.copyNextSampleBuffer() {
            let time = CMSampleBufferGetPresentationTimeStamp(sample)
            if let previousTime {
                XCTAssertEqual((time - previousTime).seconds, 1.0 / 30, accuracy: 0.0001,
                               "The encoded stream must preserve 30 fps timestamps")
            }
            previousTime = time
            count += 1
        }
        XCTAssertEqual(reader.status, .completed)
        XCTAssertGreaterThanOrEqual(count, 45, "Read the output cadence across multiple published fragments")
    }
    func testEncodedPictureStaysUprightAcrossBothLandscapeRotations() async throws {
        let encoder = ScreenEncoder()
        let lock = NSLock()
        var initialization = Data()
        var segments: [Data] = []
        encoder.onSegment = { data, isInit, _ in
            lock.withLock {
                if isInit { initialization = data }
                else { segments.append(data) }
            }
        }
        defer { encoder.stop() }
        // Raw capture quadrants, in top-left, top-right, bottom-left, bottom-right order.
        // Each landscape capture contains sideways content in a portrait pixel buffer.
        // The upright picture must always have quadrants [40, 100, 160, 220].
        let captures: [(CGImagePropertyOrientation, [UInt8])] = [
            (.up, [40, 100, 160, 220]),
            (.right, [160, 40, 220, 100]),
            (.left, [100, 220, 40, 160]),
            (.down, [220, 160, 100, 40]),
            (.up, [40, 100, 160, 220])
        ]
        for frame in 0..<(captures.count * 24) {
            let (orientation, quadrants) = captures[frame / 24]
            try autoreleasepool {
                try encoder.appendVideo(videoSample(at: CMTime(value: Int64(frame), timescale: 24),
                                                    quadrants: quadrants), orientation: orientation)
            }
            try await Task.sleep(nanoseconds: 6_000_000)
        }
        let file = lock.withLock { initialization + segments.reduce(Data(), +) }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp4")
        try file.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let track = try XCTUnwrap(tracks.first)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        reader.add(output)
        XCTAssertTrue(reader.startReading())
        var checked = Set<Int>()
        while let sample = output.copyNextSampleBuffer(), let pixel = CMSampleBufferGetImageBuffer(sample) {
            let time = CMSampleBufferGetPresentationTimeStamp(sample).seconds
            let phase = Int(time)
            guard captures.indices.contains(phase), (0.35...0.65).contains(time - Double(phase)) else { continue }
            let landscape = phase == 1 || phase == 2
            CVPixelBufferLockBaseAddress(pixel, .readOnly)
            let base = try XCTUnwrap(CVPixelBufferGetBaseAddress(pixel))
            let stride = CVPixelBufferGetBytesPerRow(pixel)
            func intensity(_ x: Int, _ y: Int) -> Int {
                Int(base.load(fromByteOffset: y * stride + x * 4, as: UInt8.self))
            }
            XCTAssertEqual(CVPixelBufferGetWidth(pixel), 1920)
            XCTAssertEqual(CVPixelBufferGetHeight(pixel), 1080)
            let points = [(landscape ? 480 : 808, 270), (landscape ? 1440 : 1112, 270),
                          (landscape ? 480 : 808, 810), (landscape ? 1440 : 1112, 810)]
            for ((x, y), expected) in zip(points, [40, 100, 160, 220]) {
                XCTAssertEqual(Double(intensity(x, y)), Double(expected), accuracy: 15,
                               "Wrong picture orientation in phase \(phase) at (\(x), \(y))")
            }
            if landscape {
                XCTAssertEqual(Double(intensity(20, 270)), 40, accuracy: 15, "Landscape must use the TV's full width")
                XCTAssertEqual(Double(intensity(1900, 810)), 220, accuracy: 15)
            } else {
                XCTAssertLessThan(intensity(200, 540), 10, "Keep portrait content proportional with side borders")
                XCTAssertLessThan(intensity(1720, 540), 10)
            }
            CVPixelBufferUnlockBaseAddress(pixel, .readOnly)
            checked.insert(phase)
        }
        XCTAssertEqual(reader.status, .completed)
        XCTAssertEqual(checked, Set(captures.indices), "Decode every orientation, including return to portrait")
    }
    func testQuietScreenDoesNotInflateSegmentsOrStopTheLivePlaylist() async throws {
        try await exerciseQuietScreen()
    }
    private func exerciseQuietScreen() async throws {
        let encoder = ScreenEncoder()
        let lock = NSLock()
        var durations: [Double] = []
        var initializationData = Data()
        var mediaData: [Data] = []
        let ready = expectation(description: "Quiet screens still produce regular media")
        encoder.onSegment = { data, initialization, duration in
            lock.withLock {
                if initialization { initializationData = data; return }
                durations.append(duration)
                mediaData.append(data)
                if durations.count == 3 { ready.fulfill() }
            }
        }
        let epoch = CMTime(seconds: 123_456, preferredTimescale: 600)
        let hostEpoch = CMTime(seconds: 5000, preferredTimescale: 600)
        for frame in 0..<288 {
            let time = epoch + CMTime(value: CMTimeValue(frame), timescale: 24)
            try autoreleasepool {
                // One capture, eight quiet seconds, then navigation resumes.
                let hostTime = hostEpoch + (time - epoch)
                if frame == 0 || frame >= 192 {
                    try encoder.appendVideo(videoSample(at: time, value: frame == 0 ? 80 : 200), receivedAt: hostTime)
                }
                try encoder.tick(at: hostTime)
            }
            try await Task.sleep(nanoseconds: 6_000_000)
        }
        await fulfillment(of: [ready], timeout: 5)
        encoder.stop()
        let actual = lock.withLock { durations }
        XCTAssertGreaterThan(encoder.repeatedFrames, 50)
        XCTAssertGreaterThanOrEqual(actual.count, 32)
        XCTAssertLessThan(try XCTUnwrap(actual.max()), 0.5, "Quiet screens must keep quarter-second fragments")
        let file = lock.withLock { initializationData + mediaData.reduce(Data(), +) }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp4")
        try file.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let track = try XCTUnwrap(tracks.first)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        reader.add(output)
        XCTAssertTrue(reader.startReading())
        var firstPixel: UInt8?
        var resumedPixel: UInt8?
        while let sample = output.copyNextSampleBuffer(), let image = CMSampleBufferGetImageBuffer(sample) {
            CVPixelBufferLockBaseAddress(image, .readOnly)
            let offset = CVPixelBufferGetBytesPerRow(image) * CVPixelBufferGetHeight(image) / 2 + CVPixelBufferGetWidth(image) * 2
            let pixel = CVPixelBufferGetBaseAddress(image)!.load(fromByteOffset: offset, as: UInt8.self)
            CVPixelBufferUnlockBaseAddress(image, .readOnly)
            if firstPixel == nil { firstPixel = pixel }
            if CMSampleBufferGetPresentationTimeStamp(sample).seconds > 8.5 { resumedPixel = pixel }
        }
        XCTAssertEqual(reader.status, .completed)
        XCTAssertGreaterThan(abs(Int(try XCTUnwrap(resumedPixel)) - Int(try XCTUnwrap(firstPixel))), 10,
                             "New screen captures must replace the cached quiet-screen image")
    }
    private func encode(includeAppAudio: Bool, switchApps: Bool = false, lowMemoryMode: Bool = false) async throws {
        let encoder = ScreenEncoder(lowMemoryMode: lowMemoryMode)
        let segmentsReady = expectation(description: "Three HLS media segments")
        segmentsReady.expectedFulfillmentCount = 3
        let lock = NSLock()
        var initialization = Data()
        var segments: [Data] = []
        var fragmentDurations: [Double] = []
        encoder.onSegment = { data, isInit, duration in
            lock.lock(); defer { lock.unlock() }
            if isInit { initialization = data }
            else {
                XCTAssertGreaterThan(duration, 0)
                XCTAssertLessThan(duration, 0.45, "Fragments must remain near a quarter second")
                segments.append(data)
                fragmentDurations.append(duration)
                if segments.count <= 3 { segmentsReady.fulfill() }
            }
        }
        let epoch = CMTime(seconds: includeAppAudio ? 123_456.75 : 0, preferredTimescale: 48_000)
        var audioOffset = 0
        var appPhase = -1
        var audioTime = epoch
        for frame in 0..<240 {
            try autoreleasepool {
                let time = epoch + CMTime(value: CMTimeValue(frame * 2), timescale: 48)
                try encoder.appendVideo(videoSample(at: time), orientation: frame < 120 ? .up : .right)
                if switchApps {
                    // Stereo float -> mono Int16 -> silence -> interleaved stereo
                    // -> original app. The AAC output track must stay fixed.
                    let phase = frame / 48
                    if phase != appPhase { audioTime = time; audioOffset = 0; appPhase = phase }
                    if frame == 154 {
                        try encoder.appendAudio(audioSample(at: time + CMTime(seconds: 3600, preferredTimescale: 48_000)))
                        try encoder.appendAudio(audioSample(at: time, frameCount: 12_001))
                    }
                    let rate: Double = phase == 1 ? 44_100 : phase == 3 ? 32_000 : 48_000
                    while phase != 2 && audioTime <= time {
                        try encoder.appendAudio(audioSample(at: audioTime, frameCount: 1024, frameOffset: audioOffset,
                            rate: rate, channels: phase == 1 ? 1 : 2, int16: phase == 1, interleaved: phase == 1 || phase == 3))
                        audioTime = audioTime + CMTime(value: 1024, timescale: CMTimeScale(rate))
                        audioOffset += 1024
                    }
                } else if includeAppAudio {
                    while epoch + CMTime(value: CMTimeValue(audioOffset), timescale: 48_000) <= time {
                        try encoder.appendAudio(audioSample(at: epoch + CMTime(value: CMTimeValue(audioOffset), timescale: 48_000),
                                                            frameCount: 1024, frameOffset: audioOffset))
                        audioOffset += 1024
                    }
                }
            }
            try await Task.sleep(nanoseconds: 6_000_000)
        }
        await fulfillment(of: [segmentsReady], timeout: 10)
        XCTAssertGreaterThan(encoder.videoFrames, 160)
        if includeAppAudio && !switchApps {
            XCTAssertGreaterThan(Double(encoder.audioFrames), Double(audioOffset) * 44_100 / 48_000 * 0.98,
                                 "Continuous capture buffers must not be discarded after resampling")
        }
        if switchApps {
            XCTAssertGreaterThanOrEqual(encoder.audioRecoveries, 2, "Bad audio must recover without terminating video")
            XCTAssertGreaterThan(encoder.audioFrames, 44_100 * 7, "Audio must continue across app changes")
        }
        let file = lock.withLock { initialization + (switchApps ? segments : Array(segments.prefix(6))).reduce(Data(), +) }
        encoder.stop()
        do {
            let queue = DispatchQueue(label: "test.actual-quarter-second-stream")
            let server = try HLSServer(port: 0, token: "secret", queue: queue, requiredInterface: nil)
            queue.sync {
                defer { server.stop() }
                server.onFailure = { error in XCTFail("Encoded stream exceeded server budget: \(error)") }
                server.append(lock.withLock { initialization }, initialization: true, duration: 0)
                // Verify readiness using the actual encoded media durations.
                for (data, duration) in lock.withLock({ Array(zip(segments, fragmentDurations)) }) {
                    server.append(data, initialization: false, duration: duration)
                }
                XCTAssertTrue(server.isPlayable, "Quarter-second output must leave a playable rolling playlist")
            }
        }
        for fragment in lock.withLock({ Array(segments.prefix(6)) }) {
            let fragmentURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp4")
            defer { try? FileManager.default.removeItem(at: fragmentURL) }
            try (initialization + fragment).write(to: fragmentURL)
            let fragmentAsset = AVURLAsset(url: fragmentURL)
            let tracks = try await fragmentAsset.loadTracks(withMediaType: .video)
            let track = try XCTUnwrap(tracks.first)
            let reader = try AVAssetReader(asset: fragmentAsset)
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
            reader.add(output)
            XCTAssertTrue(reader.startReading())
            XCTAssertNotNil(output.copyNextSampleBuffer(), "Each fragment must decode without an earlier fragment")
            reader.cancelReading()
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp4")
        try file.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration)
        XCTAssertLessThan(duration.seconds, 15, "ReplayKit uptime timestamps must not create a large playback offset")
        let tracks = try await asset.load(.tracks)
        XCTAssertEqual(Set(tracks.map(\.mediaType)), Set([.video, .audio]))
        let video = try XCTUnwrap(tracks.first { $0.mediaType == .video })
        let size = try await video.load(.naturalSize)
        XCTAssertEqual(size.width, lowMemoryMode ? 1280 : 1920)
        XCTAssertEqual(size.height, lowMemoryMode ? 720 : 1080)
        let videoFormats = try await video.load(.formatDescriptions)
        XCTAssertEqual(CMFormatDescriptionGetMediaSubType(try XCTUnwrap(videoFormats.first)), kCMVideoCodecType_H264)
        let audio = try XCTUnwrap(tracks.first { $0.mediaType == .audio })
        let audioFormats = try await audio.load(.formatDescriptions)
        XCTAssertEqual(CMFormatDescriptionGetMediaSubType(try XCTUnwrap(audioFormats.first)), kAudioFormatMPEG4AAC)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: video, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        reader.add(output)
        XCTAssertTrue(reader.startReading())
        XCTAssertNotNil(output.copyNextSampleBuffer(), "The generated H.264 fragment must decode")
        reader.cancelReading()
        let audioReader = try AVAssetReader(asset: asset)
        let audioOutput = AVAssetReaderTrackOutput(track: audio, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMIsFloatKey: true,
            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsNonInterleaved: false])
        audioReader.add(audioOutput)
        XCTAssertTrue(audioReader.startReading())
        var peak: Float = 0
        var decoded: [Float] = []
        while let sample = audioOutput.copyNextSampleBuffer(), let block = CMSampleBufferGetDataBuffer(sample) {
            let size = CMBlockBufferGetDataLength(block)
            var bytes = Data(count: size)
            let copied = bytes.withUnsafeMutableBytes {
                CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: size, destination: $0.baseAddress!)
            }
            XCTAssertEqual(copied, noErr)
            bytes.withUnsafeBytes { raw in
                let values = raw.bindMemory(to: Float.self)
                for value in values { peak = max(peak, abs(value)) }
                for index in stride(from: 0, to: values.count, by: 2) { decoded.append(values[index]) }
            }
        }
        XCTAssertEqual(audioReader.status, .completed)
        if switchApps {
            // Inspect decoded audio after each transition, including the quiet app.
            // The last incomplete HLS fragment is intentionally not published.
            XCTAssertGreaterThan(decoded.count, Int(44_100 * 8.9))
            for (second, audible) in [(1.0, true), (3.0, true), (5.0, false), (7.0, true), (8.5, true)] {
                let start = Int(second * 44_100)
                guard decoded.count > start + 4410 else { XCTFail("Missing audio after app switch"); continue }
                let energy = decoded[start..<start + 4410].reduce(0.0) { $0 + Double($1 * $1) } / 4410
                if audible { XCTAssertGreaterThan(sqrt(energy), 0.03, "Missing app audio at \(second)s") }
                else { XCTAssertLessThan(sqrt(energy), 0.001, "Quiet app must output silence") }
            }
        } else if includeAppAudio {
            XCTAssertGreaterThan(peak, 0.01, "App audio must survive conversion and AAC decoding")
            let window = 441 // Ten milliseconds detects repeated missing capture buffers.
            var quietWindows = 0
            for start in stride(from: 4410, to: decoded.count - 4410 - window, by: window) {
                let energy = decoded[start..<start + window].reduce(0.0) { $0 + Double($1 * $1) } / Double(window)
                if sqrt(energy) < 0.03 { quietWindows += 1 }
            }
            XCTAssertEqual(quietWindows, 0, "A continuous tone must not develop silent holes in the encoded stream")
            var signalEnergy = 0.0
            var sine = 0.0
            var cosine = 0.0
            let steady = 4410..<(decoded.count - 4410)
            for index in steady {
                let value = Double(decoded[index])
                let phase = Double(index) * 2 * .pi * 440 / 44_100
                signalEnergy += value * value
                sine += value * sin(phase)
                cosine += value * cos(phase)
            }
            let toneEnergy = 2 * (sine * sine + cosine * cosine) / Double(steady.count)
            XCTAssertGreaterThan(toneEnergy / max(signalEnergy, .leastNonzeroMagnitude), 0.98,
                                 "Resampled audio must retain the tone without phase jumps or distortion")
        }
        else { XCTAssertLessThan(peak, 0.001, "Quiet screens must encode silence") }
    }
    private func videoSample(at time: CMTime, value: Int32 = 80, quadrants: [UInt8]? = nil) throws -> CMSampleBuffer {
        var pixel: CVPixelBuffer?
        XCTAssertEqual(CVPixelBufferCreate(kCFAllocatorDefault, 180, 320, kCVPixelFormatType_32BGRA,
            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &pixel), kCVReturnSuccess)
        let image = try XCTUnwrap(pixel)
        CVPixelBufferLockBaseAddress(image, [])
        memset(CVPixelBufferGetBaseAddress(image), value, CVPixelBufferGetDataSize(image))
        if let quadrants {
            let base = CVPixelBufferGetBaseAddress(image)!.assumingMemoryBound(to: UInt8.self)
            let stride = CVPixelBufferGetBytesPerRow(image)
            for y in 0..<320 {
                for x in 0..<180 {
                    let offset = y * stride + x * 4
                    let level = quadrants[(y < 160 ? 0 : 2) + (x < 90 ? 0 : 1)]
                    base[offset] = level; base[offset + 1] = level; base[offset + 2] = level
                    base[offset + 3] = 255
                }
            }
        }
        CVPixelBufferUnlockBaseAddress(image, [])
        var description: CMVideoFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: image, formatDescriptionOut: &description)
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 24), presentationTimeStamp: time, decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: image,
            formatDescription: try XCTUnwrap(description), sampleTiming: &timing, sampleBufferOut: &sample)
        return try XCTUnwrap(sample)
    }
    private func audioSample(at time: CMTime, frameCount: Int = 2000, frameOffset: Int = 0,
                             rate: Double = 48_000, channels: UInt32 = 2, int16: Bool = false,
                             interleaved: Bool = false) throws -> CMSampleBuffer {
        let format = AVAudioFormat(commonFormat: int16 ? .pcmFormatInt16 : .pcmFormatFloat32,
                                   sampleRate: rate, channels: channels, interleaved: interleaved)!
        let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frameCount))!
        pcm.frameLength = AVAudioFrameCount(frameCount)
        for channel in 0..<Int(channels) {
            for index in 0..<frameCount {
                let value = Float(sin(Double(frameOffset + index) * 2 * .pi * 440 / rate)) * 0.1
                let bufferIndex = interleaved ? 0 : channel
                let sampleIndex = interleaved ? index * Int(channels) + channel : index
                if int16 { pcm.int16ChannelData![bufferIndex][sampleIndex] = Int16(value * Float(Int16.max)) }
                else { pcm.floatChannelData![bufferIndex][sampleIndex] = value }
            }
        }
        var description: CMAudioFormatDescription?
        CMAudioFormatDescriptionCreate(allocator: kCFAllocatorDefault, asbd: format.streamDescription,
            layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &description)
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: CMTimeScale(rate)), presentationTimeStamp: time, decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        CMSampleBufferCreate(allocator: kCFAllocatorDefault, dataBuffer: nil, dataReady: false, makeDataReadyCallback: nil,
            refcon: nil, formatDescription: description, sampleCount: frameCount, sampleTimingEntryCount: 1,
            sampleTimingArray: &timing, sampleSizeEntryCount: 0, sampleSizeArray: nil, sampleBufferOut: &sample)
        let result = try XCTUnwrap(sample)
        CMSampleBufferSetDataBufferFromAudioBufferList(result, blockBufferAllocator: kCFAllocatorDefault,
            blockBufferMemoryAllocator: kCFAllocatorDefault, flags: 0, bufferList: pcm.audioBufferList)
        CMSampleBufferSetDataReady(result)
        return result
    }
}
