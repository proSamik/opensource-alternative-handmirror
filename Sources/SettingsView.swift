import ServiceManagement
import SwiftUI

struct SettingsView: View {
    @ObservedObject var cam: Camera
    @ObservedObject var p = Prefs.shared
    @State var tab: String? = "General"
    @State private var login = SMAppService.mainApp.status == .enabled
    static let tabs = [("General", "gearshape"), ("Snaps", "camera"), ("Recording", "record.circle"), ("Window", "macwindow"), ("Mask", "circle.square"),
                       ("Notch Trigger", "menubar.rectangle"), ("Mic Check", "waveform"), ("Reactions", "hands.sparkles"), ("Icons", "app.badge")]
    static let barIcons = ["person.crop.square", "web.camera", "camera", "camera.aperture", "circle.circle", "video", "eye", "face.smiling", "mirror.side.left", "sparkles"]

    var body: some View {
        NavigationSplitView {
            List(Self.tabs, id: \.0, selection: $tab) { Label($0.0, systemImage: $0.1) }.navigationSplitViewColumnWidth(180)
        } detail: {
            Form { page }.formStyle(.grouped).navigationTitle(tab ?? "")
        }.frame(minWidth: 640, minHeight: 440)
    }

    @ViewBuilder private var page: some View {
        switch tab {
        case "Snaps":
            Toggle("Enable snaps", isOn: p.$snaps)
            Section {
                toggle("Include frame in picture", "Adds a white instant-photo border", p.$snapFrame)
                toggle("Include date", "Writes the date in a handwriting font", p.$snapDate)
                toggle("Save automatically", "Turn off to choose a name and place each time", p.$snapAuto)
                Picker("Save location", selection: p.$snapPhotos) { Text("Folder").tag(false); Text("Photo Library").tag(true) }.disabled(!p.snapAuto)
                if !p.snapPhotos { folder("Folder", p.$snapFolder).disabled(!p.snapAuto) }
            }.disabled(!p.snaps)
        case "Recording":
            MicPicker(cam: cam)
            folder("Save recordings to", p.$movieFolder)
            Text("Recordings keep the full camera picture. Rotation applies, zoom and shape do not.").font(.caption).foregroundStyle(.secondary)
        case "Window":
            Picker("Window type", selection: p.$window) { Text("Menu bar popover").tag(false); Text("Window").tag(true) }.pickerStyle(.segmented)
            Section {
                LabeledContent("Position") {
                    Grid(horizontalSpacing: 4, verticalSpacing: 4) {
                        ForEach(0..<3) { row in GridRow { ForEach(0..<3) { col in
                            let i = row * 3 + col
                            Button { p.position = i } label: { RoundedRectangle(cornerRadius: 4).fill(p.position == i ? Color.accentColor : .gray.opacity(0.3)).frame(width: 44, height: 26) }
                                .buttonStyle(.plain)
                                .accessibilityLabel(["Top", "Middle", "Bottom"][row] + " " + ["left", "center", "right"][col])
                        } } }
                    }
                }.disabled(p.manual)
                Picker("Display", selection: p.$display) {
                    Text("Where the pointer is").tag("")
                    ForEach(NSScreen.screens.map(\.localizedName), id: \.self) { Text($0).tag($0) }
                }.disabled(p.manual)
                toggle("Manual position", "Drag the window anywhere and it stays there", p.$manual)
                Toggle("Lock aspect ratio", isOn: p.$lockAspect)
            }.disabled(!p.window)
            Section {
                Toggle("Keep window in front", isOn: p.$inFront)
                Toggle("Close window when unfocused", isOn: p.$closeUnfocused)
            }.disabled(!p.window)
        case "Mask":
            Picker("Mask style", selection: p.$mask) { ForEach(Mask.allCases, id: \.self) { Text($0.rawValue) } }.pickerStyle(.segmented)
            LabeledContent("Zoom") { HStack { Slider(value: p.$zoom, in: 1...3); Text(String(format: "%.1f×", p.zoom)).monospacedDigit().frame(width: 40) } }
            Picker("Rotation", selection: p.$rotation) { ForEach([0, 90, 180, 270], id: \.self) { Text("\($0)°") } }.pickerStyle(.segmented)
        case "Notch Trigger":
            toggle("Enable notch trigger", "Click the notch to open or close the mirror", p.$notch)
            toggle("Hide menu bar icon", "The icon comes back when no display with a notch is connected", p.$hideIcon).disabled(!p.notch)
            Text("Open Eagle Mirror again from Finder or Spotlight to get back to these settings.").font(.caption).foregroundStyle(.secondary)
        case "Mic Check":
            toggle("Enable mic check", "Shows whether sound is coming from your microphone", p.$micCheck)
            toggle("Show only on hover", "Useful when you are recording your screen", p.$micHover).disabled(!p.micCheck)
            MicPicker(cam: cam)
        case "Reactions":
            toggle("Show reaction buttons", "Plays the macOS reactions, such as hearts and balloons", p.$reactions)
            if let d = cam.device, !d.canPerformReactionEffects {
                Text("\(d.localizedName) cannot play reactions right now. Turn on Reactions in the camera's menu bar item while the mirror is open.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        case "Icons":
            LabeledContent("Menu bar icon") {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(44)), count: 5)) {
                    ForEach(Self.barIcons, id: \.self) { n in choice(p.barIcon == n) { p.barIcon = n } label: { Image(systemName: n).font(.title3) } }
                }
            }
            Toggle("Show icon in the Dock", isOn: p.$dock)
            LabeledContent("App icon") {
                HStack { ForEach(0..<AppIcon.count, id: \.self) { i in
                    choice(p.appIcon == i) { p.appIcon = i } label: { Image(nsImage: AppIcon.image(i)).resizable().frame(width: 40, height: 40) }
                } }
            }.disabled(!p.dock)
        default:
            Picker("Camera", selection: p.$camera) {
                Text("System Default").tag("")
                ForEach(cam.cameras, id: \.uniqueID) { Text($0.localizedName).tag($0.uniqueID) }
            }.disabled(cam.recordingSince != nil)
            Section {
                toggle("Flip the preview", "Shows you the way a mirror does", p.$mirror)
                toggle("Flip saved snaps and recordings", "Off means text in the picture stays readable", p.$mirrorSaved)
            }
            Toggle("Open at login", isOn: $login).onChange(of: login) { _, on in
                do { on ? try SMAppService.mainApp.register() : try SMAppService.mainApp.unregister() }
                catch { cam.error = error.localizedDescription; login = SMAppService.mainApp.status == .enabled }
            }
        }
    }

    private func toggle(_ title: String, _ note: String, _ on: Binding<Bool>) -> some View {
        Toggle(isOn: on) { Text(title); Text(note) }
    }
    private func folder(_ title: String, _ path: Binding<String>) -> some View {
        LabeledContent(title) {
            Text((path.wrappedValue as NSString).abbreviatingWithTildeInPath).lineLimit(1).truncationMode(.middle)
            Button("Choose…") {
                let o = NSOpenPanel(); o.canChooseDirectories = true; o.canChooseFiles = false; o.canCreateDirectories = true
                if o.runModal() == .OK, let u = o.url { path.wrappedValue = u.path }
            }
        }
    }
    private func choice<L: View>(_ on: Bool, _ action: @escaping () -> Void, @ViewBuilder label: () -> L) -> some View {
        Button(action: action, label: { label().frame(width: 44, height: 44)
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(on ? Color.accentColor : .clear, lineWidth: 2)).contentShape(Rectangle()) }).buttonStyle(.plain)
    }
}

/// App icons drawn in code, so the repository holds no image files.
enum AppIcon {
    static let count = 4
    static func image(_ i: Int) -> NSImage {
        NSImage(size: NSSize(width: 1024, height: 1024), flipped: false) { _ in draw(i); return true }
    }
    /// A bald eagle whose eye is a camera lens, on four backgrounds.
    static func draw(_ i: Int) {
        func oval(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ c: NSColor, turn: CGFloat = 0) {
            let p = NSBezierPath(ovalIn: NSRect(x: -w / 2, y: -h / 2, width: w, height: h)), t = NSAffineTransform()
            t.translateX(by: x, yBy: y); t.rotate(byDegrees: turn); p.transform(using: t as AffineTransform)
            c.setFill(); p.fill()
        }
        func color(_ hex: Int) -> NSColor {
            NSColor(red: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
        }
        func shape(_ c: NSColor, _ points: [(CGFloat, CGFloat)], curves: [(CGFloat, CGFloat, CGFloat, CGFloat, CGFloat, CGFloat)]) {
            let p = NSBezierPath()
            p.move(to: NSPoint(x: points[0].0, y: points[0].1))
            for q in points.dropFirst() { p.line(to: NSPoint(x: q.0, y: q.1)) }
            for q in curves { p.curve(to: NSPoint(x: q.4, y: q.5), controlPoint1: NSPoint(x: q.0, y: q.1), controlPoint2: NSPoint(x: q.2, y: q.3)) }
            p.close(); c.setFill(); p.fill()
        }
        let back = color([0x3E8EDE, 0x1B1D22, 0xF2A33A, 0xE9EDF2][i]), white = color(0xFFFFFF), brown = color(0x4A3328), beak = color(0xFFC22E), dark = color(0x1E2026)
        NSGraphicsContext.saveGraphicsState()
        let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185)
        back.setFill(); tile.fill(); tile.addClip()
        // Body, then the white head with ragged neck feathers.
        shape(brown, [(150, 100)], curves: [(170, 330, 250, 420, 420, 440), (620, 440, 700, 300, 720, 100)])
        shape(i == 3 ? color(0xD5DCE5) : white, [(250, 330), (330, 370), (390, 290), (460, 360), (540, 280), (600, 360), (680, 330)],
              curves: [(700, 420, 735, 500, 730, 590), (720, 760, 600, 830, 470, 820), (290, 805, 205, 640, 250, 330)])
        // Hooked beak.
        shape(beak, [(655, 660)], curves: [(780, 680, 880, 600, 860, 430), (820, 480, 760, 495, 670, 480), (640, 530, 640, 600, 655, 660)])
        shape(color(0xE09A12), [(668, 505)], curves: [(740, 520, 800, 510, 845, 475), (800, 480, 740, 490, 670, 480)])
        // Lens eye with a stern brow.
        oval(540, 610, 190, 190, dark); oval(540, 610, 140, 140, beak); oval(540, 610, 92, 92, dark); oval(562, 634, 30, 30, white)
        shape(i == 3 ? color(0xD5DCE5) : white, [(420, 740), (660, 672), (650, 720), (440, 800)], curves: [])
        shape(dark, [(430, 722), (662, 656), (664, 680), (432, 748)], curves: [])
        NSGraphicsContext.restoreGraphicsState()
    }
}
