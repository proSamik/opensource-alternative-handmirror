import AppKit
import AVFoundation
import Photos
import UniformTypeIdentifiers

/// Owns the capture session. It runs only while the mirror is open or a recording is in progress.
final class Camera: NSObject, ObservableObject, AVCapturePhotoCaptureDelegate, AVCaptureFileOutputRecordingDelegate, AVCaptureVideoDataOutputSampleBufferDelegate {
    let session = AVCaptureSession()
    @Published var cameras: [AVCaptureDevice] = []
    @Published var mics: [AVCaptureDevice] = []
    @Published var device: AVCaptureDevice?
    @Published var error: String?
    @Published var recordingSince: Date?
    @Published var flash = false
    @Published var saved: URL?
    @Published var aspect: CGFloat = 16 / 9
    @Published var setup = 0
    var onRecordingEnd: () -> Void = {}

    private let queue = DispatchQueue(label: "camera")
    private let photo = AVCapturePhotoOutput(), movie = AVCaptureMovieFileOutput(), frames = AVCaptureVideoDataOutput()
    private var locked: AVCaptureDevice?, using: Quality?, looked = Date.distantPast         // only on `queue`
    private var videoIn: AVCaptureDeviceInput?, audioIn: AVCaptureDeviceInput?
    private var wanted = false, wantsMic = false, starting = false, recovering = false, tries = 0, file: String?
    private let p = Prefs.shared
    private lazy var videoSearch = AVCaptureDevice.DiscoverySession(
        deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera, .deskViewCamera], mediaType: .video, position: .unspecified)
    private lazy var micSearch = AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone, .external], mediaType: .audio, position: .unspecified)

    func watchDevices() {
        refresh()
        for name in [AVCaptureDevice.wasConnectedNotification, AVCaptureDevice.wasDisconnectedNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                guard let self else { return }
                refresh()
                if wanted { start() }
            }
        }
        NotificationCenter.default.addObserver(forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: .main) { [weak self] n in
            self?.recover((n.userInfo?[AVCaptureSessionErrorKey] as? Error)?.localizedDescription)
        }
    }
    /// Most camera errors pass, for example when another app takes the camera for a moment. Starts it again up to three times before saying anything.
    private func recover(_ text: String?) {
        guard wanted, !recovering else { return }
        recovering = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [self] in
            recovering = false
            guard wanted else { return }
            tries += 1
            queue.async { [self] in
                if !session.isRunning { session.startRunning() }
                let ok = session.isRunning
                DispatchQueue.main.async { [self] in
                    if ok { tries = 0 } else if tries < 3 { recover(text) } else { error = "\(device?.localizedName ?? "The camera") stopped. Choose it again or try another camera." }
                }
            }
        }
    }
    private func refresh() { cameras = videoSearch.devices; mics = micSearch.devices }

    // MARK: Session

    func start() {
        wanted = true
        AVCaptureDevice.requestAccess(for: .video) { ok in
            DispatchQueue.main.async {
                guard ok else { self.error = "Allow camera access in System Settings, Privacy & Security, Camera."; return }
                self.configure()
            }
        }
    }

    func stop() {
        wanted = false
        guard recordingSince == nil, !starting else { return }
        queue.async { self.session.stopRunning(); self.unlock() }
    }

    /// Turns the microphone on for the level meter or a recording. Asks for permission the first time.
    func useMic(_ on: Bool, then: @escaping () -> Void = {}) {
        guard on else { wantsMic = false; return wanted ? configure(then: then) : then() }
        AVCaptureDevice.requestAccess(for: .audio) { ok in
            DispatchQueue.main.async { self.wantsMic = ok; self.configure(then: then) }
        }
    }

    /// The camera chosen last, or the Mac's own while that one is not connected. Virtual cameras are the last resort.
    func pick() -> AVCaptureDevice? {
        cameras.first { $0.uniqueID == p.camera }
            ?? cameras.first { $0.deviceType == .builtInWideAngleCamera && !$0.isSuspended }        // suspended = the lid is closed
            ?? AVCaptureDevice.default(for: .video) ?? cameras.first
    }

    /// The quality chosen for a camera, or the best widescreen one up to 1080p, which is plenty for a mirror.
    func quality(_ d: AVCaptureDevice) -> Quality? {
        let all = d.qualities, id = p.quality[Prefs.key(d, among: cameras)]
        return all.first { $0.id == id } ?? Quality.automatic(all, most: 1080)
    }
    func setQuality(_ d: AVCaptureDevice, _ id: String) { p.quality[Prefs.key(d, among: cameras)] = id; objectWillChange.send(); if wanted { configure() } }
    private func unlock() { locked?.unlockForConfiguration(); locked = nil; using = nil }

    private func configure(then: @escaping () -> Void = {}) {
        guard recordingSince == nil, AVCaptureDevice.authorizationStatus(for: .video) == .authorized else { return then() }
        let cam = pick()
        let mic = wantsMic ? (mics.first { $0.uniqueID == p.mic } ?? AVCaptureDevice.default(for: .audio)) : nil
        device = cam
        if cam == nil { error = "No camera found" } else if error == "No camera found" { error = nil }
        let run = wanted, quality = cam.flatMap(quality), look = p.framing.auto && p.zoom > 1.01
        queue.async { [self] in
            var camError: Error?, micError: Error?
            let newCamera = videoIn?.device.uniqueID != cam?.uniqueID
            // Even an empty reconfigure interrupts captures, so do it only when a device changed.
            if videoIn?.device.uniqueID != cam?.uniqueID || audioIn?.device.uniqueID != mic?.uniqueID || run && using != quality {
                session.beginConfiguration()
                if newCamera || using != quality { unlock() }
                camError = swap(&videoIn, to: cam); micError = swap(&audioIn, to: mic)
                for out in [photo, movie, frames] as [AVCaptureOutput] where !session.outputs.contains(out) && session.canAddOutput(out) { session.addOutput(out) }
                // The camera stays locked while it is on, or the session goes back to the first format in the camera's list.
                if run, locked == nil, camError == nil, let cam, let quality {
                    if (try? cam.lockForConfiguration()) != nil { locked = cam; cam.use(quality) }       // fails while another app holds the camera's settings
                    using = quality
                }
                session.commitConfiguration()
            }
            watch(look)
            if run, !session.isRunning { session.startRunning() }
            let size = cam.map { CMVideoFormatDescriptionGetDimensions($0.activeFormat.formatDescription) }
            DispatchQueue.main.async {
                self.setup += 1
                if newCamera, cam != nil { self.error = nil; self.tries = 0 }       // an error belongs to the camera that had it
                if let e = camError ?? micError { self.error = e.localizedDescription }
                if let size, size.height > 0 { self.aspect = CGFloat(size.width) / CGFloat(size.height) }
                then()
            }
        }
    }

    /// Pictures only pass through the app while it has a face to follow.
    func watchFace() { let on = p.framing.auto && p.zoom > 1.01; queue.async { self.watch(on) } }
    private func watch(_ on: Bool) {
        guard let c = frames.connection(with: .video), c.isEnabled != on || frames.sampleBufferDelegate == nil else { return }
        frames.alwaysDiscardsLateVideoFrames = true
        frames.setSampleBufferDelegate(self, queue: queue)
        if c.isVideoMirroringSupported { c.automaticallyAdjustsVideoMirroring = false; c.isVideoMirrored = false }
        c.isEnabled = on
    }
    func captureOutput(_ o: AVCaptureOutput, didOutput s: CMSampleBuffer, from c: AVCaptureConnection) {
        guard let image = s.imageBuffer, Date().timeIntervalSince(looked) > 0.6 else { return }
        looked = Date()
        guard let face = Framing.face(in: image) else { return }
        let size = CGSize(width: CVPixelBufferGetWidth(image), height: CVPixelBufferGetHeight(image))
        DispatchQueue.main.async { [p] in
            var f = p.framing
            if f.auto, f.center(on: Snap.shown(face, size, rotation: p.rotation, mirrored: p.mirror, cut: p.mask != .normal)) { p.framing = f }
        }
    }

    private func swap(_ input: inout AVCaptureDeviceInput?, to device: AVCaptureDevice?) -> Error? {
        guard input?.device.uniqueID != device?.uniqueID else { return nil }
        if let old = input { session.removeInput(old); input = nil }
        guard let device else { return nil }
        do {
            let new = try AVCaptureDeviceInput(device: device)
            guard session.canAddInput(new) else { return CocoaError(.featureUnsupported) }
            session.addInput(new); input = new
            return nil
        } catch { return error }
    }

    /// 0...1, read from the recording connection, so no audio samples pass through the app.
    var hasMic: Bool { movie.connection(with: .audio) != nil }
    var micLevel: Double {
        guard let ch = movie.connection(with: .audio)?.audioChannels.first else { return 0 }
        return max(0, min(1, (Double(ch.averagePowerLevel) + 50) / 50))
    }

    /// Applies "flip saved files" to an output. Rotation is stored for movies and drawn in for snaps.
    /// Runs on `queue`, like every other session change.
    private func prepare(_ out: AVCaptureOutput, rotate: Bool) -> Bool {
        guard session.isRunning, let c = out.connection(with: .video), c.isActive else {
            DispatchQueue.main.async { self.error = "The camera is not ready yet"; self.starting = false; if !self.wanted { self.stop() } }
            return false
        }
        session.beginConfiguration(); defer { session.commitConfiguration() }
        if c.isVideoMirroringSupported, c.isVideoMirrored != p.mirrorSaved { c.automaticallyAdjustsVideoMirroring = false; c.isVideoMirrored = p.mirrorSaved }
        // The connection flips first and turns second, so a flipped picture turns the other way.
        let angle = rotate ? CGFloat(p.mirrorSaved ? (360 - p.rotation) % 360 : p.rotation) : 0
        if c.videoRotationAngle != angle, c.isVideoRotationAngleSupported(angle) { c.videoRotationAngle = angle }
        return true
    }

    // MARK: Snaps

    func snap() {
        queue.async { [self] in
            guard prepare(photo, rotate: false) else { return }
            photo.capturePhoto(with: AVCapturePhotoSettings(), delegate: self)
        }
        flash = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { self.flash = false }
    }

    func photoOutput(_ o: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let data = photo.fileDataRepresentation()
        DispatchQueue.main.async { [self] in
            guard let data, let image = NSImage(data: data)?.cgImage(forProposedRect: nil, context: nil, hints: nil),
                  let out = Snap.render(image, p), let png = NSBitmapImageRep(cgImage: out).representation(using: .png, properties: [:])
            else { self.error = error?.localizedDescription ?? "Could not take the snap"; return }
            save(png)
        }
    }

    private func save(_ png: Data) {
        if !p.snapAuto {
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.png]
            if let url = newFile("Snap", "png") { panel.directoryURL = url.deletingLastPathComponent() }
            panel.nameFieldStringValue = Self.fileName("Snap") + ".png"
            NSApp.activate(ignoringOtherApps: true)
            if panel.runModal() == .OK, let url = panel.url { write(png, url) }
        } else if p.toPhotos {
            PHPhotoLibrary.shared().performChanges({
                PHAssetCreationRequest.forAsset().addResource(with: .photo, data: png, options: nil)
            }) { ok, e in if !ok { DispatchQueue.main.async { self.error = e?.localizedDescription ?? "Photos refused the snap" } } }
        } else if let url = newFile("Snap", "png") { write(png, url) }
    }

    /// A new file name in the folder for snaps and recordings, which is made when it is missing.
    private func newFile(_ kind: String, _ type: String) -> URL? {
        let folder = URL(fileURLWithPath: p.folder)
        do { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        catch { self.error = error.localizedDescription; return nil }
        return folder.appendingPathComponent(Self.fileName(kind) + "." + type)
    }

    /// The recording is on disk already, so it stays in the folder when Photos refuses it.
    private func moveToPhotos(_ url: URL) {
        PHPhotoLibrary.shared().performChanges({
            let o = PHAssetResourceCreationOptions(); o.shouldMoveFile = true
            PHAssetCreationRequest.forAsset().addResource(with: .video, fileURL: url, options: o)
        }) { ok, e in if !ok { DispatchQueue.main.async { self.saved = url; self.error = e?.localizedDescription ?? "Photos refused the recording" } } }
    }

    private func write(_ data: Data, _ url: URL) {
        do { try data.write(to: url); saved = url } catch { self.error = error.localizedDescription }
    }

    static func fileName(_ kind: String) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss.SSS"
        return "\(kind) \(f.string(from: Date()))"
    }

    // MARK: Recording

    func toggleRecording() {
        if recordingSince != nil { return movie.stopRecording() }
        guard !starting else { return }
        starting = true
        useMic(p.mic != "none") { [self] in
            guard wanted else { starting = false; return stop() }
            record(again: true)
        }
    }
    /// A very busy Mac can miss the start of a recording and never say so. The camera is then restarted for a second try.
    private func record(again: Bool) {
        guard let url = newFile("Recording", "mov") else { starting = false; return }
        let name = url.lastPathComponent
        file = name
        queue.async { [self] in
            guard prepare(movie, rotate: true) else { return }
            movie.startRecording(to: url, recordingDelegate: self)
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [self] in
                guard starting, file == name else { return }
                file = nil
                queue.async { [self] in
                    movie.stopRecording(); session.stopRunning()
                    DispatchQueue.main.async { [self] in
                        guard again, wanted else { starting = false; error = "The recording did not start. Try again."; return wanted ? start() : stop() }
                        queue.async { self.session.startRunning() }
                        record(again: false)
                    }
                }
            }
        }
    }

    func fileOutput(_ o: AVCaptureFileOutput, didStartRecordingTo url: URL, from c: [AVCaptureConnection]) {
        DispatchQueue.main.async { [self] in
            guard url.lastPathComponent == file else { return }
            starting = false
            recordingSince = Date()
            if !wanted { movie.stopRecording() }        // the mirror was closed while the recording was starting
        }
    }

    func fileOutput(_ o: AVCaptureFileOutput, didFinishRecordingTo url: URL, from c: [AVCaptureConnection], error: Error?) {
        // A full disk or unplugged camera reports an error but still leaves a playable file.
        let ok = error == nil || (error as NSError?)?.userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool == true
        DispatchQueue.main.async { [self] in
            guard url.lastPathComponent == file else { return }      // the try that never started. By name, because the path can come back spelled differently
            recordingSince = nil; starting = false
            if ok, p.toPhotos { moveToPhotos(url) } else if ok { saved = url } else { self.error = error?.localizedDescription }
            wanted ? useMic(p.micCheck && p.mic != "none") : stop()
            onRecordingEnd()
        }
    }
}

/// Turns a raw photo into what the mirror shows: rotated, zoomed, masked, and optionally framed and dated.
enum Snap {
    /// Where a point of the camera picture ends up in the mirror. Both in 0...1 from the top left.
    static func shown(_ at: CGPoint, _ size: CGSize, rotation: Int, mirrored: Bool, cut: Bool) -> CGPoint {
        let x = (at.x - 0.5) * size.width, y = (at.y - 0.5) * size.height
        let (tx, ty) = rotation == 90 ? (-y, x) : rotation == 180 ? (-x, -y) : rotation == 270 ? (y, -x) : (x, y)
        var box = rotation % 180 == 0 ? size : CGSize(width: size.height, height: size.width)
        if cut { box = CGSize(width: min(box.width, box.height), height: min(box.width, box.height)) }
        return CGPoint(x: (mirrored ? -tx : tx) / box.width + 0.5, y: ty / box.height + 0.5)
    }
    static func render(_ image: CGImage, _ p: Prefs) -> CGImage? {
        let turned = p.rotation % 180 != 0
        let w = CGFloat(turned ? image.height : image.width), h = CGFloat(turned ? image.width : image.height)
        let side = min(w, h), size = p.mask == .normal ? CGSize(width: w, height: h) : CGSize(width: side, height: side)
        let border = p.snapFrame ? side * 0.05 : 0, footer = p.snapFrame ? side * 0.2 : 0
        let canvas = CGSize(width: size.width + border * 2, height: size.height + border + max(border, footer))
        guard let ctx = CGContext(data: nil, width: Int(canvas.width), height: Int(canvas.height), bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        if p.snapFrame { ctx.setFillColor(CGColor(gray: 0.98, alpha: 1)); ctx.fill(CGRect(origin: .zero, size: canvas)) }
        let rect = CGRect(x: border, y: max(border, footer), width: size.width, height: size.height)
        ctx.saveGState()
        switch p.mask {
        case .normal: ctx.clip(to: rect)
        case .square: ctx.addPath(CGPath(roundedRect: rect, cornerWidth: side * 0.12, cornerHeight: side * 0.12, transform: nil)); ctx.clip()
        case .circle: ctx.addEllipse(in: rect); ctx.clip()
        }
        // Left and right are as seen in the mirror, so they swap when only one of the two is flipped.
        let f = p.framing, side2 = p.mirror == p.mirrorSaved ? f.x : -f.x
        ctx.translateBy(x: rect.midX - side2 * rect.width * (f.zoom - 1) / 2, y: rect.midY + f.y * rect.height * (f.zoom - 1) / 2)
        ctx.rotate(by: -CGFloat(p.mirrorSaved ? -p.rotation : p.rotation) * .pi / 180)
        ctx.scaleBy(x: p.zoom, y: p.zoom)
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: -CGFloat(image.width) / 2, y: -CGFloat(image.height) / 2, width: CGFloat(image.width), height: CGFloat(image.height)))
        ctx.restoreGState()
        if p.snapDate {
            let text = Date().formatted(.dateTime.day().month().year()) as NSString
            let font = NSFont(name: "Bradley Hand", size: side * 0.08) ?? .systemFont(ofSize: side * 0.08)
            let shadow = NSShadow(); shadow.shadowBlurRadius = p.snapFrame ? 0 : side * 0.01; shadow.shadowColor = p.snapFrame ? .clear : .black
            let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: p.snapFrame ? NSColor.black : .white, .shadow: shadow]
            let s = text.size(withAttributes: attrs)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
            text.draw(at: CGPoint(x: (canvas.width - s.width) / 2, y: p.snapFrame ? (footer - s.height) / 2 : side * 0.04), withAttributes: attrs)
            NSGraphicsContext.restoreGraphicsState()
        }
        return ctx.makeImage()
    }
}
