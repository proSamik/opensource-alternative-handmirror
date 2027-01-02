import AppKit
import AVFoundation
import Metal

// Records every camera at once, each into its own file, plus one microphone.
//
// Every camera has its own session and queue, so a slow or unplugged one cannot hold up the others.
// Pictures stay on the GPU: the camera's buffer goes straight to the hardware video encoder without being
// copied or redrawn, and one Metal pass draws all cameras for the preview and the optional grid video.
// All files start and end at the same moment, so they line up in an editor without syncing.

private let hostClock = CMClockGetHostTimeClock()

// MARK: Quality

struct Quality: Hashable {
    var width: Int, height: Int, fps: Double
    var id: String { "\(width)x\(height)@\(fps)" }
    var label: String {
        func usual(_ long: Int, _ short: Int) -> String? { long * 9 == short * 16 ? (short == 2160 ? "4K" : "\(short)p") : nil }
        let name = usual(width, height) ?? usual(height, width).map { $0 + " vertical" } ?? "\(width) × \(height)"
        return "\(name), \(Int(fps.rounded())) fps"
    }

    /// What a camera offers, best first. `modes` are its sizes with the slowest and fastest rate of each.
    static func list(_ modes: [(width: Int, height: Int, min: Double, max: Double)]) -> [Quality] {
        let all = Set(modes.flatMap { m -> [Quality] in
            let usual = [24.0, 25, 30, 50, 60, 120].filter { $0 > m.min - 0.01 && $0 < m.max + 0.01 }
            return (usual.isEmpty ? [m.max] : usual).map { Quality(width: m.width, height: m.height, fps: $0) }
        })
        let useful = all.filter { min($0.width, $0.height) >= 360 }
        return (useful.isEmpty ? all : useful).sorted { ($0.width * $0.height, $0.width, $0.fps) > ($1.width * $1.height, $1.width, $1.fps) }
    }
    /// The largest widescreen size up to `most` lines that runs smoothly, at 30 frames a second when there is a choice.
    static func automatic(_ list: [Quality], most: Int = 2160) -> Quality? {
        func score(_ q: Quality) -> (Int, Int, Int, Double) {
            (q.fps >= 23 ? 1 : 0, q.width * 9 == q.height * 16 ? 1 : 0, q.width * q.height, -abs(q.fps - 30))
        }
        return list.filter { $0.width * $0.height <= most * most * 16 / 9 }.max { score($0) < score($1) } ?? list.last
    }
}

extension AVCaptureDevice {
    var qualities: [Quality] {
        Quality.list(formats.flatMap { f in
            let d = CMVideoFormatDescriptionGetDimensions(f.formatDescription)
            return f.videoSupportedFrameRateRanges.map { (Int(d.width), Int(d.height), $0.minFrameRate, $0.maxFrameRate) }
        })
    }
    /// Call with the device locked. Keep it locked while the session runs, or the session goes back to its own choice.
    func use(_ q: Quality) {
        func range(_ f: Format) -> AVFrameRateRange? { f.videoSupportedFrameRateRanges.first { q.fps > $0.minFrameRate - 0.01 && q.fps < $0.maxFrameRate + 0.01 } }
        let fit = formats.filter {
            let d = CMVideoFormatDescriptionGetDimensions($0.formatDescription)
            return Int(d.width) == q.width && Int(d.height) == q.height && range($0) != nil
        }
        guard let f = fit.first(where: { $0.formatDescription.mediaSubType.rawValue == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange }) ?? fit.first, let r = range(f) else { return }
        activeFormat = f
        // macOS stops the app if this is even slightly outside what the camera lists.
        let d = CMTimeMaximum(r.minFrameDuration, CMTimeMinimum(CMTime(seconds: 1 / q.fps, preferredTimescale: 1_000_000_000), r.maxFrameDuration))
        activeVideoMinFrameDuration = d; activeVideoMaxFrameDuration = d
    }
}

/// "mm:ss", or "hh:mm:ss" from one hour.
func clockText(_ seconds: TimeInterval) -> String {
    let s = max(0, Int(seconds))
    return s < 3600 ? String(format: "%02d:%02d", s / 60, s % 60) : String(format: "%02d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
}

// MARK: Files

/// A movie that starts at `start`. Safe to call from any queue.
final class Clip {
    private let writer: AVAssetWriter, video: AVAssetWriterInput, frames: AVAssetWriterInputPixelBufferAdaptor, audio: AVAssetWriterInput?
    private let start: CMTime, lock = NSLock()
    private let frame: CMTime
    private var last = CMTime.invalid, held: CVPixelBuffer?, waiting: [CMSampleBuffer] = [], ended = false
    private(set) var dropped = 0

    init(_ url: URL, start: CMTime, width: Int, height: Int, fps: Double, channels: Int = 0) throws {
        self.start = start; frame = CMTime(seconds: 1 / fps, preferredTimescale: 90_000)
        writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        writer.movieFragmentInterval = CMTime(value: 10, timescale: 1)      // after a crash or power cut the file still plays
        video = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.hevc, AVVideoWidthKey: width, AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: Int(Double(width * height) * min(fps, 60) * 0.2),     // 12 Mbit/s for 1080p30
                                              AVVideoExpectedSourceFrameRateKey: Int(fps.rounded()), AVVideoMaxKeyFrameIntervalDurationKey: 1,
                                              AVVideoAllowFrameReorderingKey: false]])
        video.expectsMediaDataInRealTime = true
        frames = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: nil)
        writer.add(video)
        audio = channels == 0 ? nil : AVAssetWriterInput(mediaType: .audio, outputSettings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: channels])
        if let audio { audio.expectsMediaDataInRealTime = true; writer.add(audio) }
        guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        writer.startSession(atSourceTime: start)
    }

    /// The newest picture from before the start becomes the first one, so no file begins with a gap.
    func add(_ image: CVPixelBuffer, at time: CMTime) {
        lock.lock(); defer { lock.unlock() }
        guard !ended, writer.status == .writing else { return }
        if time < start { held = image; return }
        if !last.isValid { append(held ?? image, at: start) }
        if time > last { append(image, at: time) }
        flush()
    }
    private func append(_ image: CVPixelBuffer, at t: CMTime) {
        if video.isReadyForMoreMediaData, frames.append(image, withPresentationTime: t) { last = t; held = image } else { dropped += 1 }
    }
    func add(_ sound: CMSampleBuffer) {
        lock.lock(); defer { lock.unlock() }
        guard audio != nil, !ended, writer.status == .writing, sound.presentationTimeStamp >= start else { return }
        waiting.append(sound); flush()
    }
    /// The file takes sound only in step with the picture, so some of it has to wait.
    private func flush() {
        guard let audio else { return }
        while !waiting.isEmpty, audio.isReadyForMoreMediaData { audio.append(waiting.removeFirst()) }
    }
    func finish(at end: CMTime, then: @escaping (Error?) -> Void) {
        lock.lock(); defer { lock.unlock() }
        ended = true
        guard writer.status == .writing else { return then(writer.error ?? CocoaError(.fileWriteUnknown)) }
        // A camera that stopped sending pictures keeps its last one until the end, so its file is as long as the others.
        if let held, !last.isValid { append(held, at: start) }
        if let held, end - frame > last, video.isReadyForMoreMediaData { frames.append(held, withPresentationTime: end - frame) }
        held = nil
        video.markAsFinished()
        for _ in 0..<50 where !waiting.isEmpty { flush(); if !waiting.isEmpty { usleep(10_000) } }      // the rest of the sound, half a second at most
        waiting = []
        audio?.markAsFinished()
        writer.endSession(atSourceTime: end)
        writer.finishWriting { [writer] in then(writer.status == .completed ? nil : writer.error) }
    }
}

/// Uncompressed sound that starts at `start`. Gaps, such as a microphone that drops out, become silence so it stays in time.
final class Wav {
    private let file: AVAudioFile, start: CMTime
    private var written = 0
    private var rate: Double { file.processingFormat.sampleRate }

    init(_ url: URL, start: CMTime, format: AVAudioFormat) throws {
        self.start = start
        file = try AVAudioFile(forWriting: url, settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: format.sampleRate, AVNumberOfChannelsKey: format.channelCount,
                                                          AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false],
                               commonFormat: .pcmFormatInt16, interleaved: true)
    }
    func add(_ sound: AVAudioPCMBuffer, at time: CMTime) throws {
        let place = Int(((time - start).seconds * rate).rounded())
        var skip = 0
        if written == 0 || abs(place - written) > Int(rate * 0.04) { try fill(to: place); skip = max(0, written - place) }
        let n = Int(sound.frameLength) - skip, width = Int(sound.format.channelCount)
        guard n > 0, let part = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(n)) else { return }
        part.frameLength = AVAudioFrameCount(n)
        memcpy(part.int16ChannelData![0], sound.int16ChannelData![0] + skip * width, n * width * 2)
        try file.write(from: part); written += n
    }
    func finish(at end: CMTime) throws { try fill(to: Int(((end - start).seconds * rate).rounded())) }
    private func fill(to place: Int) throws {
        while written < place {
            let n = min(place - written, Int(rate))
            guard let quiet = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(n)) else { return }
            quiet.frameLength = AVAudioFrameCount(n)
            memset(quiet.int16ChannelData![0], 0, n * Int(file.processingFormat.channelCount) * 2)
            try file.write(from: quiet); written += n
        }
    }
}

// MARK: Sources

/// One camera.
final class Feed: NSObject, Identifiable, AVCaptureVideoDataOutputSampleBufferDelegate {
    let device: AVCaptureDevice, id: String
    private let session = AVCaptureSession(), out = AVCaptureVideoDataOutput(), queue: DispatchQueue, lock = NSLock()
    private var locked = false, fps = 30.0, job: (url: URL, start: CMTime)?, clip: Clip?, zoomer: Mosaic?, zoomed = false      // only on `queue`
    private var image: CVPixelBuffer?, count = 0, lost = 0, seen = Date.distantPast, aim = Framing(), crop = CGRect(x: 0, y: 0, width: 1, height: 1), problem: String?                  // behind `lock`
    private var watcher: NSObjectProtocol?

    init(_ device: AVCaptureDevice) {
        self.device = device; id = device.uniqueID
        queue = DispatchQueue(label: "camera." + device.uniqueID, qos: .userInitiated)
        super.init()
        out.alwaysDiscardsLateVideoFrames = false
        out.setSampleBufferDelegate(self, queue: queue)
        watcher = NotificationCenter.default.addObserver(forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: nil) { [weak self] n in
            self?.report((n.userInfo?[AVCaptureSessionErrorKey] as? Error)?.localizedDescription)
        }
    }
    deinit { if let watcher { NotificationCenter.default.removeObserver(watcher) } }

    private func report(_ text: String?) { lock.lock(); problem = text; lock.unlock() }

    /// Starts the camera, or restarts it with another quality.
    func run(_ quality: Quality?) {
        queue.async { [self] in
            halt(); report(nil)
            do {
                session.beginConfiguration()
                session.inputs.forEach(session.removeInput)
                do {
                    let input = try AVCaptureDeviceInput(device: device)
                    guard session.canAddInput(input) else { throw CocoaError(.featureUnsupported) }
                    session.addInput(input)
                    if !session.outputs.contains(out) {
                        guard session.canAddOutput(out) else { throw CocoaError(.featureUnsupported) }
                        session.addOutput(out)
                    }
                    // Another app can hold the camera's settings. It is still recorded then, in the quality that app chose.
                    locked = (try? device.lockForConfiguration()) != nil
                    if locked, let quality { device.use(quality) }
                    fps = 1 / max(1.0 / 240, device.activeVideoMinFrameDuration.seconds)
                    // Virtual cameras often send BGRA. Keep it, and ask for the encoder's own format from all others.
                    let bgra = device.activeFormat.formatDescription.mediaSubType.rawValue == kCVPixelFormatType_32BGRA
                    out.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: bgra ? kCVPixelFormatType_32BGRA : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                                         kCVPixelBufferMetalCompatibilityKey as String: true]
                } catch { session.commitConfiguration(); throw error }
                session.commitConfiguration()
                session.startRunning()
            } catch { halt(); report(error.localizedDescription) }
        }
    }
    func stop() { queue.async { self.halt() } }
    private func halt() {
        if session.isRunning { session.stopRunning() }
        if locked { device.unlockForConfiguration(); locked = false }
        lock.lock(); image = nil; lock.unlock()
    }

    /// `zoomed` saves what the zoom shows. Otherwise the file is the camera's own picture, untouched.
    func record(to url: URL, from start: CMTime, zoomed: Bool) {
        queue.async { [self] in
            job = (url, start); self.zoomed = zoomed
            lock.lock(); let now = image; lost = 0; lock.unlock()
            if let now { write(now, at: .zero) }
        }
    }
    func finish(at end: CMTime, then: @escaping (Error?) -> Void) {
        queue.async { [self] in
            defer { clip = nil; job = nil; zoomer = nil }
            guard let clip else { return then(NSError(domain: "EagleMirror", code: 1, userInfo: [NSLocalizedDescriptionKey: "no picture was received"])) }
            clip.finish(at: end, then: then)
        }
    }
    private func write(_ original: CVPixelBuffer, at time: CMTime) {
        guard let job else { return }
        var image = original
        if zoomed {
            let (w, h) = (CVPixelBufferGetWidth(image), CVPixelBufferGetHeight(image))
            if zoomer?.width != w || zoomer?.height != h { zoomer = Mosaic(w, h) }
            image = zoomer?.draw([(original, view)]) ?? original
        }
        do {
            if clip == nil { clip = try Clip(job.url, start: job.start, width: CVPixelBufferGetWidth(image), height: CVPixelBufferGetHeight(image), fps: fps) }
            clip?.add(image, at: time)
        } catch { self.job = nil; report(error.localizedDescription) }
    }

    func captureOutput(_ o: AVCaptureOutput, didOutput s: CMSampleBuffer, from c: AVCaptureConnection) {
        guard let new = s.imageBuffer else { return }
        lock.lock(); image = new; count += 1; seen = Date(); lock.unlock()
        write(new, at: CMSyncConvertTime(s.presentationTimeStamp, from: session.synchronizationClock ?? hostClock, to: hostClock))
    }
    func captureOutput(_ o: AVCaptureOutput, didDrop s: CMSampleBuffer, from c: AVCaptureConnection) {
        guard let job, CMSyncConvertTime(s.presentationTimeStamp, from: session.synchronizationClock ?? hostClock, to: hostClock) > job.start else { return }
        lock.lock(); lost += 1; lock.unlock()
    }

    var framing: Framing {
        get { lock.lock(); defer { lock.unlock() }; return aim }
        set { lock.lock(); aim = newValue; lock.unlock() }
    }
    /// The part of the picture that is shown now.
    var view: CGRect { lock.lock(); defer { lock.unlock() }; return crop }
    /// Glides towards the chosen part. Called for every picture of the grid.
    func glide() {
        lock.lock(); defer { lock.unlock() }
        let to = aim.crop, k = 0.2
        func step(_ a: CGFloat, _ b: CGFloat) -> CGFloat { abs(b - a) < 0.0005 ? b : a + (b - a) * k }
        crop = CGRect(x: step(crop.minX, to.minX), y: step(crop.minY, to.minY), width: step(crop.width, to.width), height: step(crop.height, to.height))
    }
    var latest: CVPixelBuffer? { lock.lock(); defer { lock.unlock() }; return image }
    /// What the camera really sends. Call it once a second, because it also counts the pictures since the last call.
    func status() -> String {
        let dropped = queue.sync { clip?.dropped ?? 0 }
        lock.lock(); defer { lock.unlock() }
        let n = count; count = 0
        if !device.isConnected { return "Disconnected" }
        if let problem { return problem }
        guard let image else { return device.isSuspended ? "Off while the lid is closed" : "Starting…" }
        let silent = Int(Date().timeIntervalSince(seen))
        if silent >= 3 { return "No picture for \(clockText(Double(silent)))" + (device.deviceType == .continuityCamera ? ". Lock the iPhone and keep it still" : "") }
        let missed = dropped + lost
        return "\(CVPixelBufferGetWidth(image)) × \(CVPixelBufferGetHeight(image)), \(n) fps" + (missed > 0 ? ", \(missed) lost" : "")
    }
}

/// The one microphone.
final class Mic: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate {
    private let session = AVCaptureSession(), out = AVCaptureAudioDataOutput(), queue = DispatchQueue(label: "mic", qos: .userInitiated)
    private var wav: Wav?, grid: Clip?, end: CMTime?, problem: Error?         // only on `queue`
    private(set) var channels = 0

    func run(_ device: AVCaptureDevice?) {
        channels = device.map { Int(min(2, max(1, $0.activeFormat.formatDescription.audioStreamBasicDescription?.mChannelsPerFrame ?? 1))) } ?? 0
        let channels = channels
        queue.async { [self] in
            if session.isRunning { session.stopRunning() }
            session.beginConfiguration()
            session.inputs.forEach(session.removeInput)
            if let device, let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) {
                session.addInput(input)
                out.setSampleBufferDelegate(self, queue: queue)
                if !session.outputs.contains(out), session.canAddOutput(out) { session.addOutput(out) }
                out.audioSettings = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: channels, AVLinearPCMBitDepthKey: 16,
                                     AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false]
            }
            session.commitConfiguration()
            if !session.inputs.isEmpty { session.startRunning() }
        }
    }
    var level: Double {
        guard let ch = out.connection(with: .audio)?.audioChannels.first else { return 0 }
        return max(0, min(1, (Double(ch.averagePowerLevel) + 50) / 50))
    }
    func record(to url: URL, from start: CMTime, grid: Clip?) {
        queue.async { [self] in
            self.grid = grid; end = nil; problem = nil
            do { wav = try Wav(url, start: start, format: AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 48_000, channels: AVAudioChannelCount(channels), interleaved: true)!) }
            catch { problem = error }
        }
    }
    func end(at time: CMTime) { queue.async { self.end = time } }
    func finish(at end: CMTime, then: @escaping (Error?) -> Void) {
        queue.async { [self] in
            do { try wav?.finish(at: end) } catch { problem = problem ?? error }
            wav = nil; grid = nil
            then(problem)
        }
    }
    func captureOutput(_ o: AVCaptureOutput, didOutput s: CMSampleBuffer, from c: AVCaptureConnection) {
        guard let wav, problem == nil, let d = s.formatDescription else { return }
        let format = AVAudioFormat(cmAudioFormatDescription: d), n = AVAudioFrameCount(s.numSamples)
        guard format.commonFormat == .pcmFormatInt16, format.isInterleaved || format.channelCount == 1, let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: n) else { return }
        pcm.frameLength = n
        guard CMSampleBufferCopyPCMDataIntoAudioBufferList(s, at: 0, frameCount: Int32(n), into: pcm.mutableAudioBufferList) == noErr else { return }
        // The microphone runs on its own clock. Everything is written in the Mac's time.
        let time = CMSyncConvertTime(s.presentationTimeStamp, from: session.synchronizationClock ?? hostClock, to: hostClock)
        if let end, time >= end { return }
        do { try wav.add(pcm, at: time) } catch { problem = error }
        if let grid {
            var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: CMTimeScale(format.sampleRate)), presentationTimeStamp: time, decodeTimeStamp: .invalid), copy: CMSampleBuffer?
            CMSampleBufferCreateCopyWithNewTiming(allocator: nil, sampleBuffer: s, sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleBufferOut: &copy)
            if let copy { grid.add(copy) }
        }
    }
}

// MARK: Grid

/// Draws all cameras into one picture with Metal. Camera buffers are used as textures, without copying them.
final class Mosaic {
    static let width = 1920, height = 1080, fps = 30
    let width: Int, height: Int
    private let gpu: MTLDevice, commands: MTLCommandQueue, pipeline: MTLRenderPipelineState
    private var textures: CVMetalTextureCache?, pool: CVPixelBufferPool?

    private static let shader = """
    #include <metal_stdlib>
    using namespace metal;
    struct Tile { float4 rect, crop; int kind; };      // x, y, width, height in 0...1 from the top left
    struct Point { float4 position [[position]]; float2 uv; };
    vertex Point tileVertex(uint i [[vertex_id]], constant Tile &t [[buffer(0)]]) {
        float2 c = float2(i & 1, i >> 1), p = t.rect.xy + c * t.rect.zw;
        return { float4(p.x * 2 - 1, 1 - p.y * 2, 0, 1), t.crop.xy + c * t.crop.zw };
    }
    fragment float4 tileFragment(Point in [[stage_in]], constant Tile &t [[buffer(0)]], texture2d<float> a [[texture(0)]], texture2d<float> b [[texture(1)]]) {
        constexpr sampler s(filter::linear, address::clamp_to_edge);
        if (t.kind == 0) return float4(a.sample(s, in.uv).rgb, 1);
        float y = (a.sample(s, in.uv).r - 16.0 / 255) * 255 / 219;
        float2 c = (b.sample(s, in.uv).rg - 128.0 / 255) * 255 / 224;
        float4 k = t.kind == 1 ? float4(1.5748, 0.1873, 0.4681, 1.8556) : float4(1.402, 0.3441, 0.7141, 1.772);      // BT.709 or BT.601
        return float4(saturate(float3(y + k.x * c.y, y - k.y * c.x - k.z * c.y, y + k.w * c.x)), 1);
    }
    """
    private struct Tile { var rect: SIMD4<Float>, crop: SIMD4<Float>, kind: Int32 }

    init?(_ width: Int = Mosaic.width, _ height: Int = Mosaic.height) {
        (self.width, self.height) = (width, height)
        guard let gpu = MTLCreateSystemDefaultDevice(), let commands = gpu.makeCommandQueue(), let library = try? gpu.makeLibrary(source: Self.shader, options: nil) else { return nil }
        let d = MTLRenderPipelineDescriptor()
        d.vertexFunction = library.makeFunction(name: "tileVertex"); d.fragmentFunction = library.makeFunction(name: "tileFragment")
        d.colorAttachments[0].pixelFormat = .bgra8Unorm
        guard let pipeline = try? gpu.makeRenderPipelineState(descriptor: d) else { return nil }
        (self.gpu, self.commands, self.pipeline) = (gpu, commands, pipeline)
        CVMetalTextureCacheCreate(nil, nil, gpu, nil, &textures)
        CVPixelBufferPoolCreate(nil, nil, [kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey: width, kCVPixelBufferHeightKey: height,
                                           kCVPixelBufferMetalCompatibilityKey: true, kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &pool)
    }

    /// Equal tiles in 0...1 from the top left. A last row that is not full is centered.
    static func tiles(_ n: Int) -> [CGRect] {
        guard n > 0 else { return [] }
        let cols = Int(Double(n).squareRoot().rounded(.up)), rows = (n + cols - 1) / cols, w = 1 / CGFloat(cols), h = 1 / CGFloat(rows)
        return (0..<n).map { i in
            let row = i / cols, inRow = row == rows - 1 ? n - row * cols : cols
            return CGRect(x: (1 - CGFloat(inRow) * w) / 2 + CGFloat(i % cols) * w, y: CGFloat(row) * h, width: w, height: h)
        }
    }

    /// Each picture with the part of it to show.
    func draw(_ images: [(image: CVPixelBuffer?, crop: CGRect)]) -> CVPixelBuffer? {
        var made: CVPixelBuffer?
        guard let pool, CVPixelBufferPoolCreatePixelBuffer(nil, pool, &made) == kCVReturnSuccess, let target = made,
              let canvas = texture(target, .bgra8Unorm, 0), let buffer = commands.makeCommandBuffer() else { return nil }
        for (k, v) in [(kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2), (kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2),
                       (kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2)] { CVBufferSetAttachment(target, k, v, .shouldPropagate) }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = CVMetalTextureGetTexture(canvas)
        pass.colorAttachments[0].loadAction = .clear; pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        guard let e = buffer.makeRenderCommandEncoder(descriptor: pass) else { return nil }
        e.setRenderPipelineState(pipeline)
        var keep = [canvas]         // textures have to live until the GPU is done
        for (source, tile) in zip(images, Self.tiles(images.count)) {
            guard let image = source.image else { continue }
            let bgra = CVPixelBufferGetPixelFormatType(image) == kCVPixelFormatType_32BGRA
            guard let a = texture(image, bgra ? .bgra8Unorm : .r8Unorm, 0) else { continue }
            let b = bgra ? nil : texture(image, .rg8Unorm, 1)
            keep.append(a); if let b { keep.append(b) }
            // The whole picture is shown, with black bars where its shape differs from the tile.
            let shape = CGFloat(CVPixelBufferGetWidth(image)) / CGFloat(CVPixelBufferGetHeight(image)) * CGFloat(height) / CGFloat(width)
            let fit = tile.insetBy(dx: shape < tile.width / tile.height ? (tile.width - tile.height * shape) / 2 : 0, dy: shape > tile.width / tile.height ? (tile.height - tile.width / shape) / 2 : 0)
            let old = CVBufferCopyAttachment(image, kCVImageBufferYCbCrMatrixKey, nil) as? String == kCVImageBufferYCbCrMatrix_ITU_R_601_4 as String
            var t = Tile(rect: SIMD4(Float(fit.minX), Float(fit.minY), Float(fit.width), Float(fit.height)),
                         crop: SIMD4(Float(source.crop.minX), Float(source.crop.minY), Float(source.crop.width), Float(source.crop.height)), kind: bgra ? 0 : old ? 2 : 1)
            e.setVertexBytes(&t, length: MemoryLayout<Tile>.stride, index: 0); e.setFragmentBytes(&t, length: MemoryLayout<Tile>.stride, index: 0)
            e.setFragmentTexture(CVMetalTextureGetTexture(a), index: 0)
            e.setFragmentTexture(CVMetalTextureGetTexture(b ?? a), index: 1)
            e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        }
        e.endEncoding(); buffer.commit(); buffer.waitUntilCompleted()
        return withExtendedLifetime(keep) { buffer.status == .completed ? target : nil }
    }
    private func texture(_ image: CVPixelBuffer, _ format: MTLPixelFormat, _ plane: Int) -> CVMetalTexture? {
        guard let textures else { return nil }
        var t: CVMetalTexture?
        let planar = CVPixelBufferIsPlanar(image)
        CVMetalTextureCacheCreateTextureFromImage(nil, textures, image, nil, format, planar ? CVPixelBufferGetWidthOfPlane(image, plane) : CVPixelBufferGetWidth(image),
                                                  planar ? CVPixelBufferGetHeightOfPlane(image, plane) : CVPixelBufferGetHeight(image), plane, &t)
        return t
    }
}

// MARK: Recorder

/// Runs only while its window is open.
final class MultiCam: ObservableObject {
    @Published private(set) var feeds: [Feed] = []
    @Published private(set) var status: [String: String] = [:]
    @Published private(set) var since: Date?
    @Published private(set) var saving = false
    @Published var saved: URL?
    @Published var error: String?
    /// The camera shown large, by ID. Nil shows all of them.
    @Published var solo: String? { didSet { let id = solo; draw.async { self.large = id } } }
    let mic = Mic(), preview = CALayer()
    var busy: Bool { since != nil || saving }

    private let p = Prefs.shared, draw = DispatchQueue(label: "grid", qos: .userInitiated)
    private var cameras: [AVCaptureDevice] = [], mics: [AVCaptureDevice] = [], using: [String: Quality] = [:], usingMic: String?
    private var began = CMTime.zero, open = false, onSaved: [() -> Void] = [], folder: URL?, names: [String: String] = [:], clock: Timer?, awake: NSObjectProtocol?
    private var timer: DispatchSourceTimer?, sources: [Feed] = [], grid: Mosaic?, big: Mosaic?, large: String?, gridClip: Clip?, ticks = 0, looking = false       // only on `draw`
    /// Off while the window is covered or minimized, so an unseen preview costs nothing.
    var visible = true { didSet { let v = visible; draw.async { self.shown = v } } }
    private var shown = true

    // MARK: Cameras

    func start() {
        open = true
        AVCaptureDevice.requestAccess(for: .video) { ok in
            AVCaptureDevice.requestAccess(for: .audio) { _ in
                DispatchQueue.main.async {
                    if !ok { self.error = "Allow camera access in System Settings, Privacy & Security, Camera." }
                    self.update()
                }
            }
        }
        clock = clock ?? Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            guard let self else { return }
            status = Dictionary(feeds.map { ($0.id, $0.status()) }) { a, _ in a }
        }
        draw.async { [self] in
            guard timer == nil else { return }
            grid = grid ?? Mosaic()
            let t = DispatchSource.makeTimerSource(queue: draw)
            t.schedule(deadline: .now(), repeating: 1 / Double(Mosaic.fps), leeway: .milliseconds(3))
            t.setEventHandler { [weak self] in self?.tick() }
            t.resume(); timer = t
        }
    }
    /// Ends and saves a recording first.
    func stop() {
        open = false
        guard !busy else { return finish() }
        clock?.invalidate(); clock = nil
        feeds.forEach { $0.stop() }
        feeds = []; using = [:]; status = [:]; solo = nil
        mic.run(nil); usingMic = nil
        draw.async { self.timer?.cancel(); self.timer = nil; self.sources = []; self.big = nil }
        preview.contents = nil
    }

    func devices(_ cameras: [AVCaptureDevice], _ mics: [AVCaptureDevice]) { (self.cameras, self.mics) = (cameras, mics); update() }

    private func key(_ d: AVCaptureDevice) -> String { Prefs.key(d, among: cameras) }

    func isOn(_ d: AVCaptureDevice) -> Bool { p.multi[key(d)] ?? p.multi[d.uniqueID] ?? (d.deviceType != .deskViewCamera) }      // Desk View is a second picture from the same camera
    func turn(_ d: AVCaptureDevice, on: Bool) { p.multi[key(d)] = on; update() }
    func quality(_ d: AVCaptureDevice) -> String { p.quality[key(d)] ?? p.quality[d.uniqueID] ?? "" }
    func setQuality(_ d: AVCaptureDevice, _ id: String) { p.quality[key(d)] = id; update() }

    func framing(_ d: AVCaptureDevice) -> Framing { p.framing(key(d)) }
    func setFraming(_ d: AVCaptureDevice, _ f: Framing) {
        objectWillChange.send()
        p.setFraming(key(d), f)
        feeds.first { $0.id == d.uniqueID }?.framing = f
    }

    /// Brings the running cameras in line with the settings. During a recording nothing changes, so a file is never cut short.
    func update() {
        objectWillChange.send()
        guard open, !busy, AVCaptureDevice.authorizationStatus(for: .video) == .authorized else { return }
        let wanted = cameras.filter(isOn)
        feeds.filter { f in !wanted.contains { $0.uniqueID == f.id } || !f.device.isConnected }.forEach { $0.stop(); using[$0.id] = nil }
        feeds = wanted.map { d in feeds.first { $0.id == d.uniqueID && $0.device.isConnected } ?? Feed(d) }
        if let solo, !feeds.contains(where: { $0.id == solo }) { self.solo = nil }
        for f in feeds {
            f.framing = framing(f.device)
            let list = f.device.qualities, q = list.first { $0.id == quality(f.device) } ?? Quality.automatic(list)
            if using[f.id] == nil || using[f.id] != q { using[f.id] = q; f.run(q) }
        }
        let m = p.mic == "none" || AVCaptureDevice.authorizationStatus(for: .audio) != .authorized ? nil : mics.first { $0.uniqueID == p.mic } ?? AVCaptureDevice.default(for: .audio)
        if usingMic != (m?.uniqueID ?? "") { usingMic = m?.uniqueID ?? ""; mic.run(m) }
        let all = feeds
        draw.async { self.sources = all }
    }

    private func tick() {
        ticks += 1
        // A Mac that is getting hot needs the GPU for the recording more than for a smooth preview.
        let slow = ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue
        let show = shown && (!slow || ticks % 3 == 0)
        sources.forEach { $0.glide() }
        if ticks % 20 == 0 { look() }
        let one = large.flatMap { id in sources.first { $0.id == id } }
        var image: CVPixelBuffer?
        if gridClip != nil || show && one == nil, !sources.isEmpty {
            image = grid?.draw(sources.map { ($0.latest, $0.view) })
            if let image { gridClip?.add(image, at: CMClockGetTime(hostClock)) }
        }
        guard show else { return }
        if let one, let latest = one.latest {       // in the camera's full size, to judge the quality
            let (w, h) = (CVPixelBufferGetWidth(latest), CVPixelBufferGetHeight(latest))
            if big?.width != w || big?.height != h { big = Mosaic(w, h) }
            image = big?.draw([(latest, one.view)])
        }
        guard let image else { return }
        DispatchQueue.main.async { [preview] in
            CATransaction.begin(); CATransaction.setDisableActions(true)
            preview.contents = image
            CATransaction.commit()
        }
    }

    /// Finds the face for every camera that is zoomed in and centers by itself.
    private func look() {
        let all = sources.filter { $0.framing.auto && $0.framing.zoom > 1.01 }.compactMap { f in f.latest.map { (f, $0) } }
        guard !looking, !all.isEmpty else { return }
        looking = true
        DispatchQueue.global(qos: .utility).async { [self] in
            let faces = all.compactMap { f, image in Framing.face(in: image).map { (f, $0) } }
            DispatchQueue.main.async { [self] in
                for (f, at) in faces {
                    var new = f.framing
                    if new.auto, new.center(on: at) { setFraming(f.device, new) }
                }
                draw.async { self.looking = false }
            }
        }
    }

    // MARK: Recording

    func toggle() { since == nil ? record() : finish() }

    private func record() {
        guard !busy, !feeds.isEmpty else { return }
        let dir = URL(fileURLWithPath: p.folder).appendingPathComponent(Camera.fileName("Multicam"))
        do { try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) } catch { self.error = error.localizedDescription; return }
        error = nil; saved = nil; folder = dir
        names = Self.names(feeds.map { ($0.id, $0.device.localizedName) })
        awake = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: "Recording cameras")
        let start = CMClockGetTime(hostClock) + CMTime(value: 1, timescale: 2)      // half a second to get every file ready
        began = start
        var clip: Clip?
        if p.multiGrid {
            do { clip = try Clip(dir.appendingPathComponent("Grid.mov"), start: start, width: Mosaic.width, height: Mosaic.height, fps: Double(Mosaic.fps), channels: mic.channels) }
            catch { self.error = "Grid: \(error.localizedDescription)" }
        }
        for f in feeds { f.record(to: dir.appendingPathComponent(names[f.id]! + ".mov"), from: start, zoomed: p.multiZoom) }
        if mic.channels > 0 { mic.record(to: dir.appendingPathComponent("Microphone.wav"), from: start, grid: clip) }
        draw.async { self.gridClip = clip }
        since = Date() + 0.5
    }

    /// File names from camera names: no slashes, and a number when two cameras are the same model.
    static func names(_ cameras: [(id: String, name: String)]) -> [String: String] {
        var used: Set<String> = ["microphone", "grid"], out: [String: String] = [:]
        for c in cameras {
            let base = c.name.components(separatedBy: CharacterSet(charactersIn: "/:\\").union(.controlCharacters)).joined(separator: "-")
            var name = base, n = 2
            while !used.insert(name.lowercased()).inserted { name = "\(base) \(n)"; n += 1 }
            out[c.id] = name
        }
        return out
    }

    /// Calls `then` when every file is complete.
    func finish(then: (() -> Void)? = nil) {
        if let then { onSaved.append(then) }
        guard since != nil else { return }
        since = nil; saving = true
        let end = CMTimeMaximum(CMClockGetTime(hostClock), began + CMTime(value: 1, timescale: 5))
        mic.end(at: end)
        // Sound arrives up to half a second late, above all over Bluetooth. Without this wait the last word is lost.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { self.close(at: end) }
    }
    private func close(at end: CMTime) {
        let all = DispatchGroup()
        var problems: [String] = []
        func done(_ name: String) -> (Error?) -> Void {
            all.enter()
            return { e in DispatchQueue.main.async { if let e { problems.append("\(name): \(e.localizedDescription)") }; all.leave() } }
        }
        for f in feeds { f.finish(at: end, then: done(f.device.localizedName)) }
        if mic.channels > 0 { mic.finish(at: end, then: done("Microphone")) }
        let gridDone = p.multiGrid ? done("Grid") : nil
        draw.async { [self] in
            if let gridClip { gridClip.finish(at: end) { gridDone?($0) } } else { gridDone?(nil) }
            gridClip = nil
        }
        all.notify(queue: .main) { [self] in
            saving = false; saved = folder
            if let awake { ProcessInfo.processInfo.endActivity(awake) }
            awake = nil
            if !problems.isEmpty { error = problems.joined(separator: "\n") }
            onSaved.forEach { $0() }; onSaved = []
            open ? update() : stop()
        }
    }
}
