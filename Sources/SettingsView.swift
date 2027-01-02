import ServiceManagement
import SwiftUI

struct SettingsView: View {
    @ObservedObject var cam: Camera
    @ObservedObject var p = Prefs.shared
    let openMulti: () -> Void, moveIcon: (_ right: Bool) -> Void
    @State var tab: String? = "General"
    @State private var login = SMAppService.mainApp.status == .enabled
    static let tabs = [("General", "gearshape"), ("Snaps", "camera"), ("Recording", "record.circle"), ("Window", "macwindow"), ("Zoom & Mask", "plus.magnifyingglass"),
                       ("Notch Trigger", "menubar.rectangle"), ("Mic Check", "waveform"), ("Reactions", "hands.sparkles"), ("Icons", "app.badge")]
    static let barIcons = ["web.camera", "person.crop.square", "camera", "camera.aperture", "circle.circle", "video", "eye", "face.smiling", "mirror.side.left", "sparkles"]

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
            }.disabled(!p.snaps)
        case "Recording":
            MicPicker(cam: cam)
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
                toggle("Manual position", "Drag the window by its top edge and it stays there", p.$manual)
            }.disabled(!p.window)
            Section {
                Toggle("Keep window in front", isOn: p.$inFront).disabled(!p.window)
                toggle("Close when you click elsewhere", "Off keeps the mirror open until you click its icon again", p.$closeUnfocused)
            }
            Section("Advanced") {
                LabeledContent {
                    Button("Open…", action: openMulti).disabled(cam.recordingSince != nil)
                } label: { Text("Record several cameras"); Text("Every camera in its own file, with one microphone") }
            }
        case "Zoom & Mask":
            Section {
                FramingControls(framing: Binding { p.framing } set: { p.framing = $0 })
            } footer: { Text("You can also pinch on the mirror to zoom and drag the picture to move it.") }
            Picker("Mask style", selection: p.$mask) { ForEach(Mask.allCases, id: \.self) { Text($0.rawValue) } }.pickerStyle(.segmented)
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
            LabeledContent {
                Button("Left End") { moveIcon(false) }
                Button("Right End") { moveIcon(true) }
            } label: { Text("Move the menu bar icon"); Text("The notch hides icons from the left first. You can also hold ⌘ and drag it.") }
            Toggle("Show icon in the Dock", isOn: p.$dock)
            LabeledContent("App icon") {
                HStack { ForEach(0..<AppIcon.count, id: \.self) { i in
                    choice(p.appIcon == i) { p.appIcon = i } label: { Image(nsImage: AppIcon.image(i)).resizable().frame(width: 40, height: 40) }
                } }
            }.disabled(!p.dock)
        default:
            CameraPicker(cam: cam)
            if let d = cam.pick() { QualityPicker(device: d, most: 1080, chosen: Binding { p.quality[Prefs.key(d, among: cam.cameras)] ?? "" } set: { cam.setQuality(d, $0) }).disabled(cam.recordingSince != nil) }
            Section {
                toggle("Flip the preview", "Shows you the way a mirror does", p.$mirror)
                toggle("Flip saved snaps and recordings", "Off means text in the picture stays readable", p.$mirrorSaved)
            }
            Section("Snaps and recordings") {
                Picker("Save to", selection: p.$toPhotos) { Text("Folder").tag(false); Text("Photo Library").tag(true) }
                if !p.toPhotos { folder }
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
    private var folder: some View {
        LabeledContent("Folder") {
            Text((p.folder as NSString).abbreviatingWithTildeInPath).lineLimit(1).truncationMode(.middle)
            Button("Choose…") {
                let o = NSOpenPanel(); o.canChooseDirectories = true; o.canChooseFiles = false; o.canCreateDirectories = true
                if o.runModal() == .OK, let u = o.url { p.choose(u) }
            }
        }
    }
    private func choice<L: View>(_ on: Bool, _ action: @escaping () -> Void, @ViewBuilder label: () -> L) -> some View {
        Button(action: action, label: { label().frame(width: 44, height: 44)
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(on ? Color.accentColor : .clear, lineWidth: 2)).contentShape(Rectangle()) }).buttonStyle(.plain)
    }
}

/// The artwork in Resources, cut to the macOS icon shape.
enum AppIcon {
    private static let art = ["eagle", "eagle-peek"].map { Bundle.main.url(forResource: $0, withExtension: "jpg").flatMap(NSImage.init(contentsOf:)) }
    static let count = art.count

    static func image(_ i: Int) -> NSImage {
        NSImage(size: NSSize(width: 1024, height: 1024), flipped: false) { _ in draw(i); return true }
    }
    static func draw(_ i: Int) {
        // Apple's icon grid: an 824 point rounded tile with a soft shadow, inside 1024.
        let tile = NSRect(x: 100, y: 100, width: 824, height: 824)
        let shape = NSBezierPath(cgPath: RoundedRectangle(cornerRadius: 185, style: .continuous).path(in: tile).cgPath)
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = .black.withAlphaComponent(0.3); shadow.shadowBlurRadius = 24; shadow.shadowOffset = NSSize(width: 0, height: -10)
        shadow.set(); NSColor.black.setFill(); shape.fill()
        NSGraphicsContext.restoreGraphicsState()
        NSGraphicsContext.saveGraphicsState()
        shape.addClip()
        art[min(max(i, 0), count - 1)]?.draw(in: tile)
        NSGraphicsContext.restoreGraphicsState()
    }
}
