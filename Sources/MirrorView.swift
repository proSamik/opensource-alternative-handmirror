import AVFoundation
import Combine
import SwiftUI

struct Preview: NSViewRepresentable {
    let session: AVCaptureSession
    let mirror: Bool, zoom: Double, rotation: Int
    let setup: Int      // changes when the session is rebuilt, because a new connection forgets its flip setting

    final class V: NSView {
        let video = AVCaptureVideoPreviewLayer()
        var zoom = 1.0, rotation = 0
        init(_ s: AVCaptureSession) {
            super.init(frame: .zero)
            wantsLayer = true
            video.session = s
            video.videoGravity = .resizeAspectFill
            layer?.addSublayer(video)
        }
        required init?(coder: NSCoder) { fatalError() }
        override var mouseDownCanMoveWindow: Bool { true }
        // The GPU does the zoom and rotation, so they cost nothing per frame.
        override func layout() {
            super.layout()
            CATransaction.begin(); CATransaction.setDisableActions(true)
            let turned = rotation % 180 != 0
            video.setAffineTransform(.identity)
            video.bounds = CGRect(x: 0, y: 0, width: turned ? bounds.height : bounds.width, height: turned ? bounds.width : bounds.height)
            video.position = CGPoint(x: bounds.midX, y: bounds.midY)
            video.setAffineTransform(CGAffineTransform(rotationAngle: -CGFloat(rotation) * .pi / 180).scaledBy(x: zoom, y: zoom))
            CATransaction.commit()
        }
    }
    func makeNSView(context: Context) -> V { V(session) }
    func updateNSView(_ v: V, context: Context) {
        // A flipped picture has to turn the other way to end up upright, so saved files match the preview.
        (v.zoom, v.rotation) = (zoom, mirror ? -rotation : rotation)
        if let c = v.video.connection, c.isVideoMirroringSupported { c.automaticallyAdjustsVideoMirroring = false; c.isVideoMirrored = mirror }
        v.needsLayout = true
    }
}

struct MirrorView: View {
    @ObservedObject var cam: Camera
    @ObservedObject var p = Prefs.shared
    let close: () -> Void, expand: () -> Void, showMenu: () -> Void
    @State private var hover = false

    var body: some View { GeometryReader { content(edge: p.mask == .circle ? $0.size.width * 0.15 : 12) }.ignoresSafeArea() }

    /// `edge` keeps the buttons inside the shape. The corner of a circle starts 15% in.
    private func content(edge: CGFloat) -> some View {
        ZStack {
            Color.black
            Preview(session: cam.session, mirror: p.mirror, zoom: p.zoom, rotation: p.rotation, setup: cam.setup)
            if cam.flash { Color.white }
            if let e = cam.error {
                Text(e).font(.callout).foregroundStyle(.white).multilineTextAlignment(.center)
                    .padding(10).background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 8)).padding(24)
                    .onTapGesture { cam.error = nil }
            }
            controls.padding(edge).opacity(hover || cam.recordingSince != nil ? 1 : 0)
            if p.micCheck, !p.micHover || hover, cam.recordingSince == nil {
                MicBars(level: { cam.micLevel }, count: 5).frame(width: 34, height: 28).background(.black.opacity(0.55), in: Capsule()).padding(edge).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            }
        }
        .clipShape(shape)
        .contentShape(shape)
        .onHover { hover = $0 }
    }

    private var shape: AnyShape {
        switch p.mask {
        case .normal: AnyShape(RoundedRectangle(cornerRadius: 12))
        case .square: AnyShape(RoundedRectangle(cornerRadius: 36))
        case .circle: AnyShape(Circle())
        }
    }

    private var controls: some View {
        VStack(spacing: 6) {
            HStack {
                round("xmark", "Close", close)
                round("arrow.up.left.and.arrow.down.right", "Fill the screen, or go back", expand)
                Spacer()
                round("gearshape.fill", "Cameras and settings", showMenu)
            }
            Spacer()
            if p.reactions, let d = cam.device, d.canPerformReactionEffects {
                HStack(spacing: 4) {
                    ForEach(d.availableReactionTypes.sorted { $0.rawValue < $1.rawValue }, id: \.self) { r in
                        Button { d.performEffect(for: r) } label: { Image(systemName: r.systemImageName).font(.system(size: 12)).foregroundStyle(.white).frame(width: 24, height: 24) }
                            .buttonStyle(.plain)
                    }
                }.padding(.horizontal, 6).background(.black.opacity(0.55), in: Capsule())
            }
            HStack(spacing: 10) {
                if let start = cam.recordingSince {
                    TimelineView(.periodic(from: start, by: 1)) { t in
                        HStack(spacing: 7) {
                            Text(clockText(t.date.timeIntervalSince(start))).monospacedDigit()
                            if cam.hasMic { MicBars(level: { cam.micLevel }, count: 9) } else { Image(systemName: "mic.slash.fill").font(.system(size: 11)).help("Recording without sound") }
                        }.foregroundStyle(.white).padding(.horizontal, 10).frame(height: 28).background(.black.opacity(0.55), in: Capsule())
                    }
                }
                if p.snaps { round("camera.fill", "Take a snap", cam.snap) }
                Button(action: cam.toggleRecording) {
                    RoundedRectangle(cornerRadius: cam.recordingSince == nil ? 8 : 3).fill(.red).frame(width: 15, height: 15)
                        .frame(width: 28, height: 28).background(.black.opacity(0.55), in: Circle()).overlay(Circle().stroke(.white, lineWidth: 1.5))
                }.buttonStyle(.plain).help(cam.recordingSince == nil ? "Record" : "Stop recording").accessibilityLabel(cam.recordingSince == nil ? "Record" : "Stop recording")
                if let url = cam.saved, cam.recordingSince == nil { round("folder.fill", "Show \(url.lastPathComponent)") { NSWorkspace.shared.activateFileViewerSelecting([url]) } }
            }
        }
    }

    private func round(_ icon: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 28, height: 28).background(.black.opacity(0.55), in: Circle())
        }.buttonStyle(.plain).help(label).accessibilityLabel(label)
    }
}

/// The last few microphone levels, newest on the right.
struct MicBars: View {
    let level: () -> Double
    @State private var levels: [Double]
    @State private var clock = Timer.publish(every: 1 / 15, on: .main, in: .common).autoconnect()
    init(level: @escaping () -> Double, count: Int) { self.level = level; _levels = State(initialValue: Array(repeating: 0, count: count)) }
    var body: some View {
        HStack(spacing: 2) {
            ForEach(levels.indices, id: \.self) { i in
                Capsule().fill(levels[i] > 0.05 ? .white : .white.opacity(0.4)).frame(width: 3, height: 3 + 15 * levels[i])
            }
        }.frame(height: 18)
        .onReceive(clock) { _ in levels.removeFirst(); levels.append(level()) }
        .accessibilityElement().accessibilityLabel("Microphone level")
    }
}

/// Shared by the gear button, the right-click menu and the menu bar icon.
struct MirrorMenu: View {
    @ObservedObject var cam: Camera
    @ObservedObject var p = Prefs.shared
    let openMulti: () -> Void, openSettings: () -> Void
    var body: some View {
        CameraPicker(cam: cam).pickerStyle(.inline)
        MicPicker(cam: cam).pickerStyle(.menu)
        Divider()
        Toggle("Show as Window", isOn: p.$window)
        Picker("Shape", selection: p.$mask) { ForEach(Mask.allCases, id: \.self) { Text($0.rawValue) } }.pickerStyle(.menu)
        Divider()
        Button("Record Several Cameras…", action: openMulti).disabled(cam.recordingSince != nil)
        Button("Settings…", action: openSettings)
        Button("Quit Eagle Mirror") { NSApp.terminate(nil) }
    }
}

/// Sits inside the menu, which only takes AppKit views.
struct ZoomSlider: View {
    @ObservedObject var p = Prefs.shared
    var body: some View {
        HStack {
            Text("Zoom")
            Slider(value: p.$zoom, in: 1...3).controlSize(.small).accessibilityLabel("Zoom")
            Text(String(format: "%.1f×", p.zoom)).monospacedDigit().frame(width: 34, alignment: .trailing)
        }.font(.system(size: 13)).padding(.leading, 30).padding(.trailing, 14)
    }
}

struct CameraPicker: View {
    @ObservedObject var cam: Camera
    @ObservedObject var p = Prefs.shared
    var body: some View {
        // Before a camera has been chosen, the one in use is shown as selected.
        Picker("Camera", selection: Binding { p.camera == "" ? cam.pick()?.uniqueID ?? "" : p.camera } set: { p.camera = $0 }) {
            if cam.cameras.isEmpty, p.camera == "" { Text("No camera found").tag("") }
            ForEach(cam.cameras, id: \.uniqueID) { Text($0.localizedName).tag($0.uniqueID) }
            if p.camera != "", !cam.cameras.contains(where: { $0.uniqueID == p.camera }) { Text("Last Camera (not connected)").tag(p.camera) }
        }.disabled(cam.recordingSince != nil)
    }
}

struct MicPicker: View {
    @ObservedObject var cam: Camera
    @ObservedObject var p = Prefs.shared
    var body: some View {
        Picker("Microphone", selection: p.$mic) {
            Text("System Default").tag("")
            Text("No Sound").tag("none")
            ForEach(cam.mics, id: \.uniqueID) { Text($0.localizedName).tag($0.uniqueID) }
        }.disabled(cam.recordingSince != nil)
    }
}
