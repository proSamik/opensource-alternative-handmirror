import AppKit
import SwiftUI
import Vision

/// Digital zoom, and which part of the picture it shows.
struct Framing: Equatable {
    static let zooms = 1.0...5.0, presets = [1, 1.5, 2, 3]
    var zoom = 1.0, x = 0.0, y = 0.0        // x and y: -1 is the left or top edge, 1 the right or bottom edge
    var auto = true                         // keeps the face in the center

    /// The part that is shown, in 0...1 from the top left.
    var crop: CGRect { let s = 1 / zoom; return CGRect(x: (1 - s) * (1 + x) / 2, y: (1 - s) * (1 + y) / 2, width: s, height: s) }

    /// Moves to a face, given in 0...1 from the top left. Small movements are ignored, so the picture does not keep sliding around.
    mutating func center(on face: CGPoint) -> Bool {
        guard zoom > 1.01 else { return false }
        func place(_ at: Double) -> Double { max(-1, min(1, 2 * (at - 0.5) * zoom / (zoom - 1))) }
        func off(_ at: Double, _ now: Double) -> Double { abs((at - 0.5) * zoom - now * (zoom - 1) / 2) }
        let new = (place(face.x), place(face.y))
        guard max(off(face.x, x), off(face.y, y)) > 0.08, abs(new.0 - x) + abs(new.1 - y) > 0.02 else { return false }
        (x, y) = new
        return true
    }

    /// The middle of the largest face, in 0...1 from the top left. Runs on this Mac and keeps nothing.
    static func face(in image: CVPixelBuffer) -> CGPoint? {
        let request = VNDetectFaceRectanglesRequest()
        try? VNImageRequestHandler(cvPixelBuffer: image).perform([request])
        return request.results?.map(\.boundingBox).max { $0.width * $0.height < $1.width * $1.height }.map { CGPoint(x: $0.midX, y: 1 - $0.midY) }
    }
}

/// Zoom with presets and an exact number, and the position once zoomed in.
struct FramingControls: View {
    @Binding var framing: Framing
    var body: some View {
        LabeledContent("Zoom") {
            HStack(spacing: 6) {
                Slider(value: $framing.zoom, in: Framing.zooms).labelsHidden().accessibilityLabel("Zoom")
                TextField("Zoom", value: Binding { framing.zoom } set: { framing.zoom = min(max($0, Framing.zooms.lowerBound), Framing.zooms.upperBound) },
                          format: .number.precision(.fractionLength(0...2))).labelsHidden().multilineTextAlignment(.trailing).frame(width: 44)
                Text("×")
            }
        }
        Picker("Zoom presets", selection: $framing.zoom) { ForEach(Framing.presets, id: \.self) { Text("\($0.formatted())×").tag($0) } }.pickerStyle(.segmented).labelsHidden()
        if framing.zoom > 1.01 {
            Toggle("Center on my face", isOn: $framing.auto)
            LabeledContent("Left, right") { Slider(value: Binding { framing.x } set: { framing.x = $0; framing.auto = false }, in: -1...1).accessibilityLabel("Left, right") }
            LabeledContent("Up, down") { Slider(value: Binding { framing.y } set: { framing.y = $0; framing.auto = false }, in: -1...1).accessibilityLabel("Up, down") }
        }
    }
}

/// The same controls for the menu. AppKit sliders, because those work while a menu is open.
final class FramingMenu: NSView {
    private let p = Prefs.shared, zoom = NSSlider(), x = NSSlider(), y = NSSlider(), number = NSTextField(labelWithString: ""), presets = NSSegmentedControl()
    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 260, height: 112))
        autoresizingMask = .width
        for (row, (title, slider, range)) in [("Zoom", zoom, Framing.zooms), ("Left, right", x, -1...1), ("Up, down", y, -1...1)].enumerated() {
            let label = NSTextField(labelWithString: title), top: CGFloat = row == 0 ? 86 : row == 1 ? 30 : 4
            label.font = .menuFont(ofSize: 0); label.frame = NSRect(x: 30, y: top, width: 80, height: 20)
            slider.minValue = range.lowerBound; slider.maxValue = range.upperBound
            slider.controlSize = .small; slider.isContinuous = true; slider.target = self; slider.action = #selector(moved)
            slider.setAccessibilityLabel(title)
            slider.frame = NSRect(x: 104, y: top, width: row == 0 ? 102 : 142, height: 20); slider.autoresizingMask = .width
            addSubview(label); addSubview(slider)
        }
        number.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular); number.alignment = .right
        number.frame = NSRect(x: 208, y: 86, width: 40, height: 18); number.autoresizingMask = .minXMargin
        addSubview(number)
        presets.segmentCount = Framing.presets.count
        for (i, z) in Framing.presets.enumerated() { presets.setLabel("\(z.formatted())×", forSegment: i) }
        presets.trackingMode = .selectOne; presets.segmentDistribution = .fillEqually; presets.controlSize = .small
        presets.target = self; presets.action = #selector(preset)
        presets.frame = NSRect(x: 28, y: 58, width: 220, height: 22); presets.autoresizingMask = .width
        addSubview(presets)
        show()
    }
    required init?(coder: NSCoder) { fatalError() }

    private func show() {
        let f = p.framing
        (zoom.doubleValue, x.doubleValue, y.doubleValue) = (f.zoom, f.x, f.y)
        (x.isEnabled, y.isEnabled) = (f.zoom > 1.01, f.zoom > 1.01)
        number.stringValue = String(format: "%.1f×", f.zoom)
        presets.selectedSegment = Framing.presets.firstIndex { abs($0 - f.zoom) < 0.01 } ?? -1
    }
    @objc private func moved(_ s: NSSlider) {
        var f = p.framing
        if s === zoom { f.zoom = s.doubleValue } else { (f.x, f.y, f.auto) = (x.doubleValue, y.doubleValue, false) }
        p.framing = f; show()
    }
    @objc private func preset() { p.framing.zoom = Framing.presets[presets.selectedSegment]; show() }
}
