// Checks how snaps are drawn, then takes a snap and a 2 second recording. Start it with ./test.sh [camera name]
import AppKit
import AVFoundation

setvbuf(stdout, nil, _IOLBF, 0)
var failures = 0
func check(_ ok: Bool, _ what: String) { print(ok ? "ok    " : "FAIL  ", what); if !ok { failures += 1 } }
let p = Prefs.shared
p.rotation = 0; p.zoom = 1; p.mask = .normal; p.mirrorSaved = false; p.snapFrame = false; p.snapDate = false; p.snapAuto = true; p.toPhotos = false

// 400x200 test picture: top-left quarter red, the rest blue.
let ctx = CGContext(data: nil, width: 400, height: 200, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
ctx.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: 400, height: 200))
ctx.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)); ctx.fill(CGRect(x: 0, y: 100, width: 200, height: 100))
let source = ctx.makeImage()!
func at(_ i: CGImage, _ x: Double, _ y: Double) -> NSColor {     // fractions, from the top left
    NSBitmapImageRep(cgImage: i).colorAt(x: Int(Double(i.width) * x), y: Int(Double(i.height) * y))!
}
func red(_ c: NSColor) -> Bool { c.redComponent > 0.7 && c.blueComponent < 0.3 }

var i = Snap.render(source, p)!
check(i.width == 400 && i.height == 200 && red(at(i, 0.1, 0.1)), "plain snap")
p.rotation = 90; i = Snap.render(source, p)!
check(i.width == 200 && i.height == 400 && red(at(i, 0.9, 0.1)) && !red(at(i, 0.1, 0.1)), "90 degrees turns clockwise")
p.rotation = 0; p.mask = .circle; i = Snap.render(source, p)!
check(i.width == 200 && i.height == 200 && at(i, 0.02, 0.02).alphaComponent < 0.1 && at(i, 0.5, 0.9).alphaComponent > 0.9, "circle has clear corners")
p.mask = .normal; p.zoom = 3; i = Snap.render(source, p)!
check(red(at(i, 0.45, 0.4)) && !red(at(i, 0.55, 0.4)), "zoom keeps the center")
// The picture is flipped in the mirror but not in the file, so "right" in the mirror is the left of the file.
p.framing = Framing(zoom: 2, x: 1, y: -1, auto: false); i = Snap.render(source, p)!
check(red(at(i, 0.05, 0.05)) && red(at(i, 0.95, 0.95)), "zoom shows the part chosen in the mirror")
p.framing = Framing()
var f = Framing(zoom: 2)
check(!f.center(on: CGPoint(x: 0.52, y: 0.5)) && f.center(on: CGPoint(x: 0.6, y: 0.4)) && abs(f.crop.midX - 0.6) < 0.001 && abs(f.crop.midY - 0.4) < 0.001, "centers on a face, but not for a small movement")
check(f.center(on: CGPoint(x: 0.99, y: 0.5)) && f.crop.maxX <= 1.0001 && !f.center(on: CGPoint(x: 0.99, y: 0.5)), "stops at the edge of the picture")
let corner = Snap.shown(CGPoint(x: 0.1, y: 0.2), CGSize(width: 1920, height: 1080), rotation: 90, mirrored: false, cut: false)
check(abs(corner.x - 0.8) < 0.001 && abs(corner.y - 0.1) < 0.001 && Snap.shown(CGPoint(x: 0.1, y: 0.2), CGSize(width: 1920, height: 1080), rotation: 0, mirrored: true, cut: false).x == 0.9, "a face is found in a turned or flipped mirror")
p.zoom = 1; p.snapFrame = true; p.snapDate = true; i = Snap.render(source, p)!
check(i.width > 400 && i.height > 200 && at(i, 0.01, 0.01).whiteComponentSafe > 0.9, "frame and date")
p.snapFrame = false; p.snapDate = false

// Several cameras: quality list, tiles, colors, and files that line up.
let modes = Quality.list([(1920, 1080, 15, 30), (1280, 720, 60, 60), (3840, 2160, 15, 15), (1920, 1080, 5, 5), (320, 240, 30, 30), (1280, 960, 29.97, 29.97)])
check(modes.first?.label == "4K, 15 fps" && !modes.contains { $0.width == 320 } && modes.contains { $0.fps == 29.97 }, "quality list")
check(Quality.automatic(Quality.list([(1080, 1920, 30, 30), (1920, 1080, 30, 30), (3840, 2160, 30, 30)]), most: 1080)?.label == "1080p, 30 fps" && Quality(width: 1080, height: 1920, fps: 30).label == "1080p vertical, 30 fps", "a camera that lists vertical first still opens wide")
check(Quality.automatic(modes)?.label == "1080p, 30 fps", "automatic quality prefers smooth over large")
check(Quality.automatic(Quality.list([(1920, 1080, 60, 60)]))?.fps == 60, "a camera with one fixed rate keeps it")
check(MultiCam.names([("a", "Cam"), ("b", "Cam"), ("c", "Grid"), ("d", "A/B")]) == ["a": "Cam", "b": "Cam 2", "c": "Grid 2", "d": "A-B"], "file names are safe and never repeat")
check(Prefs.key("LG", "port 1", among: ["LG", "Mac"]) == Prefs.key("LG", "port 2", among: ["LG"]) && Prefs.key("LG", "1", among: ["LG", "LG"]) != Prefs.key("LG", "2", among: ["LG", "LG"]), "a camera keeps its settings in another port")
check((1...9).allSatisfy { n in let t = Mosaic.tiles(n); return t.count == n && t.allSatisfy { $0.minX > -0.001 && $0.maxX < 1.001 && $0.maxY < 1.001 } } && Mosaic.tiles(3)[2].midX == 0.5, "tiles")
func buffer(_ format: OSType, _ fill: (CVPixelBuffer) -> Void) -> CVPixelBuffer {
    var b: CVPixelBuffer?
    CVPixelBufferCreate(nil, 1280, 720, format, [kCVPixelBufferIOSurfacePropertiesKey: [:], kCVPixelBufferMetalCompatibilityKey: true] as CFDictionary, &b)
    CVPixelBufferLockBaseAddress(b!, []); fill(b!); CVPixelBufferUnlockBaseAddress(b!, [])
    return b!
}
let redYUV = buffer(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange) { b in        // pure red in BT.709
    memset(CVPixelBufferGetBaseAddressOfPlane(b, 0)!, 63, CVPixelBufferGetBytesPerRowOfPlane(b, 0) * 720)
    let c = CVPixelBufferGetBaseAddressOfPlane(b, 1)!.assumingMemoryBound(to: UInt8.self)
    for i in 0..<CVPixelBufferGetBytesPerRowOfPlane(b, 1) * 360 { c[i] = i % 2 == 0 ? 102 : 240 }
}
let blueBGRA = buffer(kCVPixelFormatType_32BGRA) { b in
    let c = CVPixelBufferGetBaseAddress(b)!.assumingMemoryBound(to: UInt8.self)
    for i in 0..<CVPixelBufferGetBytesPerRow(b) * 720 { c[i] = [255, 0, 0, 255][i % 4] }
}
let whole = CGRect(x: 0, y: 0, width: 1, height: 1)
if let mosaic = Mosaic(), let out = mosaic.draw([(redYUV, whole), (blueBGRA, whole)]) {
    CVPixelBufferLockBaseAddress(out, .readOnly)
    func bgr(_ x: Int, _ y: Int) -> [Int] { let c = CVPixelBufferGetBaseAddress(out)!.assumingMemoryBound(to: UInt8.self) + y * CVPixelBufferGetBytesPerRow(out) + x * 4; return (0..<3).map { Int(c[$0]) } }
    let l = bgr(480, 540), r = bgr(1440, 540), top = bgr(480, 100)
    CVPixelBufferUnlockBaseAddress(out, .readOnly)
    check(l[2] > 245 && l[0] < 10 && l[1] < 10 && r == [255, 0, 0] && top == [0, 0, 0], "Metal draws both picture formats, \(l) \(r)")
} else { print("skip   Metal: no GPU here") }

let dir0 = URL(fileURLWithPath: CommandLine.arguments[1]), t0 = CMTime(value: 1000, timescale: 1)
func t(_ s: Double) -> CMTime { t0 + CMTime(seconds: s, preferredTimescale: 90_000) }
func length(_ url: URL) -> Double { CMTimeGetSeconds(AVURLAsset(url: url).duration) }
func waitFor(_ body: (@escaping () -> Void) -> Void) { let s = DispatchSemaphore(value: 0); body { s.signal() }; _ = s.wait(timeout: .now() + 15) }
let clipURL = dir0.appendingPathComponent("clip.mov"), clip = try! Clip(clipURL, start: t0, width: 1280, height: 720, fps: 30)
for i in 0..<30 { clip.add(redYUV, at: t(0.4 + Double(i) / 30)); Thread.sleep(forTimeInterval: 0.01) }        // starts late, and the camera is unplugged after 1.4 s
waitFor { done in clip.finish(at: t(33)) { e in check(e == nil, "movie closes \(e?.localizedDescription ?? "")"); done() } }
check(abs(AVURLAsset(url: clipURL).tracks(withMediaType: .video)[0].timeRange.duration.seconds - 33) < 0.05, "a late or unplugged camera still gives a file of full length (\(length(clipURL)) s)")
let pcm = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 48_000, channels: 1, interleaved: true)!, wavURL = dir0.appendingPathComponent("mic.wav")
do {
    let wav = try! Wav(wavURL, start: t0, format: pcm), b = AVAudioPCMBuffer(pcmFormat: pcm, frameCapacity: 4800)!
    b.frameLength = 4800; for i in 0..<4800 { b.int16ChannelData![0][i] = 1000 }
    for s in [-0.05, 0.05, 0.15, 1.0] { try! wav.add(b, at: t(s)) }         // begins before the start, then drops out
    try! wav.finish(at: t(2))
}
let heard = try! AVAudioFile(forReading: wavURL, commonFormat: .pcmFormatInt16, interleaved: true), all = AVAudioPCMBuffer(pcmFormat: heard.processingFormat, frameCapacity: 96_000)!
try! heard.read(into: all)
func sound(_ s: Double) -> Int16 { all.int16ChannelData![0][Int(s * 48_000)] }
check(heard.length == 96_000 && sound(0) == 1000 && sound(0.24) == 1000 && sound(0.5) == 0 && sound(1.05) == 1000 && sound(1.5) == 0, "sound stays in time across a gap")

if CommandLine.arguments.dropFirst(2).first == "--all" {
    guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized else { print("skip   camera tests: this terminal has no camera access"); exit(failures == 0 ? 0 : 1) }
    let seconds = Double(CommandLine.arguments.dropFirst(3).first ?? "") ?? 10
    func wait(_ seconds: Double, _ until: () -> Bool = { false }) { let end = Date() + seconds; while Date() < end, !until() { RunLoop.main.run(until: Date() + 0.05) } }
    func cpu() -> Double { var u = rusage(); getrusage(RUSAGE_SELF, &u); return Double(u.ru_utime.tv_sec + u.ru_stime.tv_sec) + Double(u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1e6 }
    p.folder = dir0.path; p.multiGrid = true
    let cam = Camera(), multi = MultiCam()
    cam.watchDevices(); multi.devices(cam.cameras, cam.mics); multi.start()
    wait(10) { !multi.feeds.isEmpty && multi.feeds.allSatisfy { $0.latest != nil } }; wait(2)
    multi.toggle(); let c0 = cpu(); wait(seconds)
    for f in multi.feeds { print("       ", f.device.localizedName, "|", multi.status[f.id] ?? "") }
    print(String(format: "        CPU while recording: %.0f%% of one core", (cpu() - c0) / seconds * 100))
    multi.toggle(); wait(20) { !multi.busy }
    if let e = multi.error { print("        ", e) }
    let files = multi.saved.flatMap { try? FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: [.fileSizeKey]) } ?? []
    for f in files.sorted(by: { $0.path < $1.path }) {
        let a = AVURLAsset(url: f), v = a.tracks(withMediaType: .video).first
        print(String(format: "        %@: %.2f s, %.0fx%.0f, %.1f fps, %d audio, %.1f MB", f.lastPathComponent, length(f), v?.naturalSize.width ?? 0, v?.naturalSize.height ?? 0, v?.nominalFrameRate ?? 0,
                     a.tracks(withMediaType: .audio).count, Double((try? f.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) / 1e6))
    }
    let lengths = files.map(length)
    check(files.count >= multi.feeds.count && lengths.allSatisfy { abs($0 - seconds) < 0.5 }, "every camera has a file")
    check((lengths.max() ?? 1) - (lengths.min() ?? 0) < 0.1, "all files have the same length")
    multi.stop(); wait(2)
    exit(failures == 0 ? 0 : 1)
}

guard let name = CommandLine.arguments.dropFirst(2).first else { exit(failures == 0 ? 0 : 1) }
guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized else { print("skip   camera tests: this terminal has no camera access"); exit(failures == 0 ? 0 : 1) }
let dir = CommandLine.arguments[1]
let cam = Camera()
cam.watchDevices()
guard let d = cam.cameras.first(where: { $0.localizedName == name }) else { print("No camera called \(name). Found: \(cam.cameras.map(\.localizedName))"); exit(1) }
func wait(_ seconds: Double, _ until: () -> Bool = { false }) { let end = Date() + seconds; while Date() < end, !until() { RunLoop.main.run(until: Date() + 0.05) } }
p.camera = d.uniqueID
check(cam.pick()?.uniqueID == d.uniqueID, "uses the camera chosen last")
if let own = cam.cameras.first(where: { $0.deviceType == .builtInWideAngleCamera && !$0.isSuspended }) {
    p.camera = "not connected"
    check(cam.pick()?.uniqueID == own.uniqueID && p.camera == "not connected", "falls back to the Mac's own camera and still remembers the choice")
    p.camera = d.uniqueID
}
p.mic = "none"; p.folder = dir + "/made when missing"
let start = Date()
cam.start(); wait(15) { cam.session.isRunning }
check(cam.session.isRunning, String(format: "camera starts (%.2fs)", Date().timeIntervalSince(start)))
wait(1.5)
func fail() { NotificationCenter.default.post(name: AVCaptureSession.runtimeErrorNotification, object: cam.session, userInfo: [AVCaptureSessionErrorKey: NSError(domain: AVFoundationErrorDomain, code: -11800)]) }
fail(); wait(2)
check(cam.error == nil && cam.session.isRunning, "a passing camera error is not shown")
cam.session.stopRunning(); fail(); wait(6) { cam.session.isRunning }
check(cam.error == nil && cam.session.isRunning, "a stopped camera starts again")
if let other = cam.cameras.first(where: { $0.uniqueID != d.uniqueID && $0.transportType == d.transportType }) {
    cam.error = "old error"; p.camera = other.uniqueID; cam.start(); wait(8) { cam.error == nil }
    check(cam.error == nil, "changing the camera clears its error")
    p.camera = d.uniqueID; cam.start(); wait(3)
}
cam.snap(); wait(15) { cam.saved != nil }
check(cam.saved != nil, "snap saved \(cam.saved?.lastPathComponent ?? cam.error ?? "")")
for (rotation, flip) in [(0, false), (90, false), (90, true), (180, true)] {
    p.rotation = rotation; p.mirrorSaved = flip; cam.saved = nil
    cam.snap(); wait(15) { cam.saved != nil }
    let still = cam.saved.flatMap { NSImage(contentsOf: $0)?.cgImage(forProposedRect: nil, context: nil, hints: nil) }
    cam.saved = nil
    cam.toggleRecording(); wait(15) { cam.recordingSince != nil }; wait(1.5); cam.toggleRecording(); wait(15) { cam.saved != nil }
    guard let url = cam.saved, let still else { check(false, "recording at \(rotation), flipped \(flip): \(cam.error ?? "no file")"); continue }
    let gen = AVAssetImageGenerator(asset: AVURLAsset(url: url)); gen.appliesPreferredTrackTransform = true
    let frame = try! gen.copyCGImage(at: CMTime(seconds: 0.5, preferredTimescale: 600), actualTime: nil)
    check((frame.width > frame.height) == (still.width > still.height), "recording at \(rotation), flipped \(flip): \(frame.width)x\(frame.height)")
    // Same orientation if the movie frame looks more like the snap than like the snap turned upside down.
    func gray(_ i: CGImage) -> [Double] {
        let c = CGContext(data: nil, width: 32, height: 32, bitsPerComponent: 8, bytesPerRow: 32, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)!
        c.draw(i, in: CGRect(x: 0, y: 0, width: 32, height: 32))
        return (0..<1024).map { Double(c.data!.load(fromByteOffset: $0, as: UInt8.self)) }
    }
    let a = gray(still), b = gray(frame)
    func diff(_ x: [Double]) -> Double { zip(a, x).reduce(0) { $0 + abs($1.0 - $1.1) } / 1024 }
    let same = diff(b), upside = diff(b.reversed())
    let flipped = diff((0..<1024).map { b[$0 / 32 * 32 + 31 - $0 % 32] })
    check(same <= upside && same <= flipped, String(format: "movie matches snap (difference %.1f, upside down %.1f, flipped %.1f)", same, upside, flipped))
}
cam.stop(); wait(3) { !cam.session.isRunning }
check(!cam.session.isRunning, "camera turns off")
exit(failures == 0 ? 0 : 1)

extension NSColor { var whiteComponentSafe: CGFloat { (redComponent + greenComponent + blueComponent) / 3 } }
