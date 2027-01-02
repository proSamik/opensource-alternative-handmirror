import AVFoundation
import SwiftUI

/// The window for recording several cameras at once.
struct MultiView: View {
    static let title = "Record Several Cameras"
    @ObservedObject var cam: Camera
    @ObservedObject var multi: MultiCam
    @ObservedObject var p = Prefs.shared

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 12) {
                picture
                controls
                if let e = multi.error {
                    Text(e).font(.callout).foregroundStyle(.red).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                }
            }.padding(12).frame(minWidth: 480, maxHeight: .infinity, alignment: .top)
            if multi.solo == nil { Divider(); list.frame(width: 320) }
        }
        .frame(minHeight: 400)
        .onChange(of: p.mic) { multi.update() }
    }

    private var picture: some View {
        ZStack {
            Color.black
            LayerView(layer: multi.preview)
            if multi.feeds.isEmpty { Text("Turn on a camera to start").foregroundStyle(.white.opacity(0.7)) }
            GeometryReader { g in
                let shown = multi.solo == nil ? multi.feeds : multi.feeds.filter { $0.id == multi.solo }, tiles = Mosaic.tiles(shown.count)
                ForEach(Array(shown.enumerated()), id: \.element.id) { i, f in tile(f, tiles[i], g.size) }
            }
        }
        .aspectRatio(16 / 9, contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: 10))
    }

    /// A click shows one camera large, and another click all of them again.
    private func tile(_ f: Feed, _ t: CGRect, _ size: CGSize) -> some View {
        Button { multi.solo = multi.solo == nil ? f.id : nil } label: {
            Label(f.device.localizedName, systemImage: multi.solo == nil ? "arrow.up.left.and.arrow.down.right" : "square.grid.2x2")
                .font(.caption).lineLimit(1).foregroundStyle(.white)
                .padding(.horizontal, 7).padding(.vertical, 3).background(.black.opacity(0.55), in: Capsule()).padding(8)
                .frame(width: t.width * size.width, height: t.height * size.height, alignment: .bottomLeading).contentShape(Rectangle())
        }.buttonStyle(.plain).help(multi.solo == nil ? "Show \(f.device.localizedName) large" : "Show all cameras")
            .offset(x: t.minX * size.width, y: t.minY * size.height)
    }

    private var action: String {
        if multi.saving { return "Saving…" }
        if multi.since != nil { return "Stop" }
        return multi.feeds.count == 1 ? "Record 1 Camera" : "Record \(multi.feeds.count) Cameras"
    }
    private var controls: some View {
        HStack(spacing: 12) {
            Button(action: multi.toggle) {
                Label(action, systemImage: multi.since == nil ? "record.circle" : "stop.fill").padding(.vertical, 3).padding(.horizontal, 6)
            }.buttonStyle(.borderedProminent).tint(.red).disabled(multi.saving || multi.feeds.isEmpty)
            if let start = multi.since {
                TimelineView(.periodic(from: start, by: 1)) { Text(clockText($0.date.timeIntervalSince(start))).monospacedDigit() }
            }
            if p.mic != "none" {
                MicBars(level: { multi.mic.level }, count: 9).padding(.horizontal, 8).frame(height: 24).background(.black.opacity(0.7), in: Capsule())
            }
            if let id = multi.solo, let s = multi.status[id] { Text(s).foregroundStyle(.secondary).monospacedDigit() }
            Spacer()
            if multi.solo != nil { Button("All Cameras") { multi.solo = nil } }
            Button { NSApp.windows.first { $0.title == MultiView.title }?.toggleFullScreen(nil) } label: { Image(systemName: "arrow.up.left.and.arrow.down.right") }.help("Full screen")
            if let url = multi.saved, !multi.busy { Button("Show Files") { NSWorkspace.shared.open(url) } }
        }
    }

    private var list: some View {
        Form {
            Section("Cameras") {
                ForEach(cam.cameras, id: \.uniqueID) { d in
                    VStack(alignment: .leading, spacing: 6) {
                        Toggle(isOn: Binding { multi.isOn(d) } set: { multi.turn(d, on: $0) }) {
                            Text(d.localizedName)
                            if multi.isOn(d) { 
                                let s = multi.status[d.uniqueID] ?? "Starting…"
                                Text(s).monospacedDigit().foregroundStyle(s.hasPrefix("No picture") || s == "Disconnected" ? .orange : .secondary)
                            }
                        }
                        .disabled(multi.busy)
                        if multi.isOn(d) {
                            QualityPicker(device: d, most: 2160, chosen: Binding { multi.quality(d) } set: { multi.setQuality(d, $0) }).disabled(multi.busy)
                            FramingControls(framing: Binding { multi.framing(d) } set: { multi.setFraming(d, $0) })
                        }
                    }
                }
                if cam.cameras.isEmpty { Text("No camera found").foregroundStyle(.secondary) }
            }
            Section("Sound") { MicPicker(cam: cam) }.disabled(multi.busy)
            Section {
                Toggle(isOn: p.$multiGrid) { Text("Also save a grid video"); Text("All cameras in one picture, as zoomed, with sound") }
                Toggle(isOn: p.$multiZoom) { Text("Zoom in the camera files too"); Text("Off saves each camera's full original picture") }
            }.disabled(multi.busy)
        }.formStyle(.grouped)
    }
}

private struct LayerView: NSViewRepresentable {
    let layer: CALayer
    final class V: NSView {
        let shown: CALayer
        init(_ l: CALayer) { shown = l; super.init(frame: .zero); wantsLayer = true; l.contentsGravity = .resizeAspect; layer?.addSublayer(l) }
        required init?(coder: NSCoder) { fatalError() }
        override func layout() {
            super.layout()
            CATransaction.begin(); CATransaction.setDisableActions(true); shown.frame = bounds; CATransaction.commit()
        }
    }
    func makeNSView(context: Context) -> V { V(layer) }
    func updateNSView(_ v: V, context: Context) {}
}
