// Checks how snaps are drawn, then takes a snap and a 2 second recording. Start it with ./test.sh [camera name]
import AppKit
import AVFoundation

setvbuf(stdout, nil, _IOLBF, 0)
var failures = 0
func check(_ ok: Bool, _ what: String) { print(ok ? "ok    " : "FAIL  ", what); if !ok { failures += 1 } }
let p = Prefs.shared
p.rotation = 0; p.zoom = 1; p.mask = .normal; p.mirrorSaved = false; p.snapFrame = false; p.snapDate = false; p.snapAuto = true; p.snapPhotos = false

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
p.zoom = 1; p.snapFrame = true; p.snapDate = true; i = Snap.render(source, p)!
check(i.width > 400 && i.height > 200 && at(i, 0.01, 0.01).whiteComponentSafe > 0.9, "frame and date")
p.snapFrame = false; p.snapDate = false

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
p.mic = "none"; p.snapFolder = dir; p.movieFolder = dir
let start = Date()
cam.start(); wait(15) { cam.session.isRunning }
check(cam.session.isRunning, String(format: "camera starts (%.2fs)", Date().timeIntervalSince(start)))
wait(1.5)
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
