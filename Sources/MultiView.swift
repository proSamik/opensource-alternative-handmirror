import AVFoundation
import SwiftUI

/// The window for recording several cameras at once.
struct MultiView: View {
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
            Divider()
            list.frame(width: 300)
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
                let tiles = Mosaic.tiles(multi.feeds.count)
                ForEach(Array(multi.feeds.enumerated()), id: \.element.id) { i, f in name(f, tiles[i], g.size) }
            }
        }
        .aspectRatio(16 / 9, contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private func name(_ f: Feed, _ t: CGRect, _ size: CGSize) -> some View {
        Text(f.device.localizedName).font(.caption).lineLimit(1).foregroundStyle(.white)
            .padding(.horizontal, 7).padding(.vertical, 3).background(.black.opacity(0.55), in: Capsule()).padding(8)
            .frame(width: t.width * size.width, height: t.height * size.height, alignment: .bottomLeading)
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
            Spacer()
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
                        if multi.isOn(d) { QualityPicker(device: d, multi: multi) }
                    }
                }
                if cam.cameras.isEmpty { Text("No camera found").foregroundStyle(.secondary) }
            }.disabled(multi.busy)
            Section("Sound") { MicPicker(cam: cam) }.disabled(multi.busy)
            Section {
                Toggle(isOn: p.$multiGrid) { Text("Also save a grid video"); Text("All cameras in one picture, with sound") }
            }.disabled(multi.busy)
        }.formStyle(.grouped)
    }
}

struct QualityPicker: View {
    let device: AVCaptureDevice
    @ObservedObject var multi: MultiCam
    var body: some View {
        let list = device.qualities
        Picker("Quality", selection: Binding { list.contains { $0.id == multi.quality(device) } ? multi.quality(device) : "" } set: { multi.setQuality(device, $0) }) {
            Text("Automatic" + (Quality.automatic(list).map { " (\($0.label))" } ?? "")).tag("")
            Divider()
            ForEach(list, id: \.id) { Text($0.label).tag($0.id) }
        }.labelsHidden()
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
