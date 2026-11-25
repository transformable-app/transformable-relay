import AVFoundation
import CoreImage
import VideoToolbox

// The caller serializes all methods. Segment callbacks return through onSegment.
final class ScreenEncoder: NSObject, AVAssetWriterDelegate {
    private var writer: AVAssetWriter?
    private var video: AVAssetWriterInput?
    private var audio: AVAssetWriterInput?
    private var adaptor: AVAssetWriterInputPixelBufferAdaptor?
    private let context = CIContext(options: [.cacheIntermediates: false])
    private let audioFormat = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2)!
    private var converter: AVAudioConverter?
    private var epoch: CMTime?
    private var lastVideo: CMTime?
    private var latestPixel: CVPixelBuffer?
    private var captureAnchor: (presentation: CMTime, host: CMTime)?
    private var audioEnd: CMTime?
    private var audioInputEnd: CMTime?
    private let segmentDuration = 0.25
    private let captureSlack = 0.1
    // Match the TV's widescreen canvas so landscape capture uses its full width.
    // A fixed output size also keeps rotation within the same HLS video track.
    private let width: Int
    private let height: Int
    private let videoBitRate: Int
    private let frameRate: Int32 = 30
    var onSegment: ((Data, Bool, Double) -> Void)?
    private(set) var videoFrames = 0
    private(set) var audioFrames = 0
    private(set) var droppedFrames = 0
    private(set) var audioRecoveries = 0
    private(set) var repeatedFrames = 0

    init(lowMemoryMode: Bool = false) {
        width = lowMemoryMode ? 1280 : 1920
        height = lowMemoryMode ? 720 : 1080
        // Reduce both scaled pixel buffers and the rolling encoded stream.
        videoBitRate = lowMemoryMode ? 2_500_000 : 6_000_000
        super.init()
    }

    func appendVideo(_ sample: CMSampleBuffer, orientation: CGImagePropertyOrientation = .up,
                     receivedAt hostTime: CMTime = CMClockGetTime(CMClockGetHostTimeClock())) throws {
        guard let source = CMSampleBufferGetImageBuffer(sample) else { return }
        let time = CMSampleBufferGetPresentationTimeStamp(sample)
        guard time.isNumeric else { return }
        if writer == nil { try start(at: time) }
        try checkWriter()
        guard let video, let adaptor else { return }
        if let lastVideo, time - lastVideo < CMTime(value: 1, timescale: frameRate) {
            droppedFrames += 1; return
        }
        guard video.isReadyForMoreMediaData, let pool = adaptor.pixelBufferPool else { droppedFrames += 1; return }
        var pixel: CVPixelBuffer?
        let result = CVPixelBufferPoolCreatePixelBufferWithAuxAttributes(kCFAllocatorDefault, pool,
            [kCVPixelBufferPoolAllocationThresholdKey: 3] as CFDictionary, &pixel)
        guard result == kCVReturnSuccess, let pixel else { droppedFrames += 1; return }
        // Undo ReplayKit's capture rotation before fitting the upright image.
        // Applying the landscape rotation in the same direction turns it upside down.
        let correction: CGImagePropertyOrientation
        switch orientation {
        case .left: correction = .right
        case .right: correction = .left
        default: correction = orientation
        }
        let image = CIImage(cvPixelBuffer: source).oriented(correction)
        guard image.extent.width > 0, image.extent.height > 0,
              image.extent.width.isFinite, image.extent.height.isFinite else { droppedFrames += 1; return }
        let scale = min(CGFloat(width) / image.extent.width, CGFloat(height) / image.extent.height)
        let fitted = image.transformed(by: CGAffineTransform(translationX: -image.extent.minX, y: -image.extent.minY))
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let centered = fitted.transformed(by: CGAffineTransform(
            translationX: (CGFloat(width) - fitted.extent.width) / 2,
            y: (CGFloat(height) - fitted.extent.height) / 2))
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        let black = CIImage(color: CIColor.black).cropped(to: bounds)
        context.render(centered.composited(over: black), to: pixel, bounds: bounds, colorSpace: CGColorSpaceCreateDeviceRGB())
        if adaptor.append(pixel, withPresentationTime: time) {
            videoFrames += 1; lastVideo = time
            // Retain only our scaled output, never ReplayKit's capture buffer.
            latestPixel = pixel; captureAnchor = (time, hostTime)
        }
        else { try checkWriter(); droppedFrames += 1 }
        // Audio callbacks can arrive after video. Fill only old gaps, so quiet apps still produce HLS.
        try fillSilence(until: time - CMTime(seconds: captureSlack, preferredTimescale: 44_100))
    }

    func tick(at hostTime: CMTime = CMClockGetTime(CMClockGetHostTimeClock())) throws {
        guard let anchor = captureAnchor, let lastVideo, let latestPixel, let adaptor, let video else { return }
        try checkWriter()
        // ReplayKit can stop sending video on a still screen. Keep the media
        // clock moving so a quiet app cannot create an eight-second fragment.
        // Leave room for normal capture delivery jitter before repeating a frame.
        let time = anchor.presentation + (hostTime - anchor.host) - CMTime(seconds: captureSlack, preferredTimescale: 600)
        guard time.isNumeric, time - lastVideo >= CMTime(value: 1, timescale: 12),
              video.isReadyForMoreMediaData else { return }
        if adaptor.append(latestPixel, withPresentationTime: time) {
            self.lastVideo = time; videoFrames += 1; repeatedFrames += 1
        } else { try checkWriter() }
        try fillSilence(until: time - CMTime(seconds: captureSlack, preferredTimescale: 600))
    }

    func appendAudio(_ sample: CMSampleBuffer) throws {
        try checkWriter()
        do { try convertAudio(sample) }
        catch {
            // An app can replace its audio session, rate, or channel layout while
            // casting. Discard that input and retry with the next capture buffer.
            // Writer failures remain fatal; input/converter failures do not stop video.
            try checkWriter()
            converter = nil; audioInputEnd = nil
            audioRecoveries += 1
        }
    }

    private func convertAudio(_ sample: CMSampleBuffer) throws {
        guard writer != nil, let epoch, CMSampleBufferDataIsReady(sample),
              let description = CMSampleBufferGetFormatDescription(sample),
              let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(description)?.pointee else { return }
        guard asbd.mFormatID == kAudioFormatLinearPCM,
              asbd.mSampleRate.isFinite, (8_000...192_000).contains(asbd.mSampleRate),
              (1...8).contains(asbd.mChannelsPerFrame),
              let sourceFormat = AVAudioFormat(cmAudioFormatDescription: description) as AVAudioFormat? else {
            throw failure("The app audio format is unsupported.")
        }
        let time = CMSampleBufferGetPresentationTimeStamp(sample)
        guard time.isNumeric, time >= epoch, let lastVideo else { return }
        // A stale or reset audio clock must not drive the muxer far ahead of video
        // or allocate silence for a timestamp jump during an app transition.
        guard abs(CMTimeGetSeconds(time - lastVideo)) <= 0.5 else {
            converter = nil; audioInputEnd = nil; audioRecoveries += 1; return
        }
        let count = CMSampleBufferGetNumSamples(sample)
        guard count > 0, Double(count) <= sourceFormat.sampleRate * 0.25 else {
            throw failure("The app audio buffer is invalid.")
        }
        guard let input = AVAudioPCMBuffer(pcmFormat: sourceFormat, frameCapacity: AVAudioFrameCount(count)) else { return }
        // Resampling can produce a fraction of an output frame more or less than
        // the source duration. Compare capture timestamps only with the source
        // clock; comparing them with audioEnd used to discard whole buffers.
        let tolerance = 1 / sourceFormat.sampleRate
        let inputGap = audioInputEnd.map { CMTimeGetSeconds(time - $0) }
        if let inputGap, inputGap < -tolerance { return }
        let continuous = converter?.inputFormat == sourceFormat &&
            inputGap.map { abs($0) <= tolerance } == true
        if !continuous {
            if converter?.inputFormat != sourceFormat {
                converter = AVAudioConverter(from: sourceFormat, to: audioFormat)
            } else {
                converter?.reset()
            }
            try fillSilence(until: time)
        }
        input.frameLength = AVAudioFrameCount(count)
        let copied = CMSampleBufferCopyPCMDataIntoAudioBufferList(sample, at: 0, frameCount: Int32(count), into: input.mutableAudioBufferList)
        guard copied == noErr else { throw failure("App audio could not be read (\(copied)).") }
        guard let converter else { throw failure("The app audio format is unsupported.") }
        let capacity = AVAudioFrameCount(ceil(Double(count) * audioFormat.sampleRate / sourceFormat.sampleRate) + 64)
        guard let output = AVAudioPCMBuffer(pcmFormat: audioFormat, frameCapacity: capacity) else { return }
        var supplied = false
        var error: NSError?
        let result = converter.convert(to: output, error: &error) { _, status in
            if supplied { status.pointee = .noDataNow; return nil }
            supplied = true; status.pointee = .haveData; return input
        }
        if result == .error { throw error ?? failure("App audio conversion failed.") }
        audioInputEnd = time + CMTime(value: CMTimeValue(count), timescale: CMTimeScale(sourceFormat.sampleRate))
        guard output.frameLength > 0 else { return }
        // Keep one output sample clock across callbacks, including converter
        // priming and fractional frame counts. Insert silence only for real gaps.
        var outputTime = continuous ? (audioEnd ?? time) : time
        // Trim overlap with silence or the previous app's tail. Never send AAC
        // non-monotonic timestamps, and do not discard the usable buffer tail.
        if let audioEnd, outputTime < audioEnd {
            let overlap = Int(ceil(CMTimeGetSeconds(audioEnd - outputTime) * audioFormat.sampleRate))
            guard overlap < Int(output.frameLength) else { audioInputEnd = nil; return }
            let remaining = Int(output.frameLength) - overlap
            for channel in 0..<Int(audioFormat.channelCount) {
                if let data = output.floatChannelData?[channel] {
                    memmove(data, data.advanced(by: overlap), remaining * MemoryLayout<Float>.size)
                }
            }
            output.frameLength = AVAudioFrameCount(remaining)
            outputTime = audioEnd
        }
        if try appendPCM(output, at: outputTime) { audioFrames += Int(output.frameLength) }
        else { audioInputEnd = nil }
    }

    private func start(at time: CMTime) throws {
        let writer = AVAssetWriter(contentType: .mpeg4Movie)
        writer.outputFileTypeProfile = .mpeg4AppleHLS
        writer.preferredOutputSegmentInterval = CMTime(seconds: segmentDuration, preferredTimescale: 600)
        writer.initialSegmentStartTime = time
        writer.delegate = self
        let video = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: videoBitRate,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264BaselineAutoLevel,
                AVVideoExpectedSourceFrameRateKey: Int(frameRate), AVVideoMaxKeyFrameIntervalKey: Int(ceil(Double(frameRate) * segmentDuration)),
                AVVideoMaxKeyFrameIntervalDurationKey: segmentDuration, AVVideoAllowFrameReorderingKey: false]])
        video.expectsMediaDataInRealTime = true
        let audio = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44_100,
            AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 128_000])
        audio.expectsMediaDataInRealTime = true
        guard writer.canAdd(video), writer.canAdd(audio) else { throw failure("H.264/AAC encoding is unavailable.") }
        writer.add(video); writer.add(audio)
        adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:]])
        guard writer.startWriting() else { throw writer.error ?? failure("The encoder did not start.") }
        writer.startSession(atSourceTime: time)
        self.writer = writer; self.video = video; self.audio = audio
        epoch = time; audioEnd = time
    }

    private func fillSilence(until time: CMTime) throws {
        guard let audio else { return }
        // Bound work and allocation per capture callback, even after a long gap.
        var cursor = audioEnd.map { max($0, time - CMTime(seconds: 0.5, preferredTimescale: 44_100)) }
        while let end = cursor, end < time, audio.isReadyForMoreMediaData {
            let remaining = Int(floor(CMTimeGetSeconds(time - end) * audioFormat.sampleRate))
            guard remaining > 0 else { break }
            let count = AVAudioFrameCount(min(1024, remaining))
            guard let buffer = AVAudioPCMBuffer(pcmFormat: audioFormat, frameCapacity: count) else { return }
            buffer.frameLength = count
            for channel in 0..<Int(audioFormat.channelCount) {
                if let data = buffer.floatChannelData?[channel] { data.initialize(repeating: 0, count: Int(count)) }
            }
            if try !appendPCM(buffer, at: end) { break }
            cursor = audioEnd
            audioInputEnd = nil
        }
    }
    @discardableResult
    private func appendPCM(_ buffer: AVAudioPCMBuffer, at time: CMTime) throws -> Bool {
        guard let audio, audio.isReadyForMoreMediaData else { return false }
        var description: CMAudioFormatDescription?
        var result = CMAudioFormatDescriptionCreate(allocator: kCFAllocatorDefault,
            asbd: audioFormat.streamDescription, layoutSize: 0, layout: nil,
            magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &description)
        guard result == noErr, let description else { throw failure("Audio format creation failed.") }
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 44_100),
                                        presentationTimeStamp: time, decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        result = CMSampleBufferCreate(allocator: kCFAllocatorDefault, dataBuffer: nil, dataReady: false,
            makeDataReadyCallback: nil, refcon: nil, formatDescription: description,
            sampleCount: Int(buffer.frameLength), sampleTimingEntryCount: 1, sampleTimingArray: &timing,
            sampleSizeEntryCount: 0, sampleSizeArray: nil, sampleBufferOut: &sample)
        guard result == noErr, let sample else { throw failure("Audio sample creation failed.") }
        result = CMSampleBufferSetDataBufferFromAudioBufferList(sample, blockBufferAllocator: kCFAllocatorDefault,
            blockBufferMemoryAllocator: kCFAllocatorDefault, flags: 0, bufferList: buffer.audioBufferList)
        guard result == noErr else { throw failure("Audio buffer creation failed.") }
        CMSampleBufferSetDataReady(sample)
        if audio.append(sample) {
            audioEnd = time + CMTime(value: CMTimeValue(buffer.frameLength), timescale: 44_100)
            return true
        } else { try checkWriter(); return false }
    }
    private func checkWriter() throws {
        if writer?.status == .failed { throw writer?.error ?? failure("The encoder stopped.") }
    }
    func stop() {
        writer?.cancelWriting(); writer = nil; video = nil; audio = nil; adaptor = nil; converter = nil
        epoch = nil; lastVideo = nil; audioEnd = nil; audioInputEnd = nil
        latestPixel = nil; captureAnchor = nil
        context.clearCaches()
    }
    func assetWriter(_ writer: AVAssetWriter, didOutputSegmentData data: Data,
                     segmentType: AVAssetSegmentType, segmentReport: AVAssetSegmentReport?) {
        let duration = segmentReport?.trackReports.first { $0.mediaType == .video }?.duration.seconds ?? 1
        onSegment?(data, segmentType == .initialization, duration)
    }
    private func failure(_ message: String) -> NSError {
        NSError(domain: "Relay.Encoder", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
}
