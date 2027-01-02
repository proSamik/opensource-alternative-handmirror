import AppKit
import AVFoundation
import Combine
import SwiftUI

final class MirrorPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { close() }       // Esc
    var showMenu: () -> Void = {}
    override func rightMouseDown(with e: NSEvent) { showMenu() }
}

/// A menu item that runs a closure.
final class Choice: NSMenuItem {
    private let run: () -> Void
    init(_ title: String, on: Bool = false, enabled: Bool = true, key: String = "", run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(go), keyEquivalent: key)
        target = self; state = on ? .on : .off; isEnabled = enabled
    }
    required init(coder: NSCoder) { fatalError() }
    @objc private func go() { run() }
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let cam = Camera(), multi = MultiCam(), p = Prefs.shared
    private var item: NSStatusItem?, panel: MirrorPanel?, notch: NSPanel?, settings: NSWindow?, studio: NSWindow?
    private var hidAt = Date.distantPast, applied = "", placing = false, quitting = false, bag: Set<AnyCancellable> = []

    func applicationDidFinishLaunching(_ n: Notification) {
        p.reopenFolder()
        NSApp.mainMenu = shortcuts()
        cam.watchDevices()
        cam.onRecordingEnd = { [weak self] in if self?.quitting == true { NSApp.reply(toApplicationShouldTerminate: true) } }
        apply()
        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .debounce(for: .milliseconds(30), scheduler: RunLoop.main).sink { [weak self] _ in self?.apply() }.store(in: &bag)
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .sink { [weak self] _ in self?.apply() }.store(in: &bag)
        cam.$aspect.removeDuplicates().dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in self?.place() }.store(in: &bag)
        cam.$cameras.combineLatest(cam.$mics).receive(on: RunLoop.main).sink { [weak self] in self?.multi.devices($0, $1) }.store(in: &bag)
        if !UserDefaults.standard.bool(forKey: "launched") { UserDefaults.standard.set(true, forKey: "launched"); showWhenPlaced() }
    }

    /// A menu bar app shows no main menu, but macOS still looks for ⌘Q, ⌘W and ⌘, in it.
    private func shortcuts() -> NSMenu {
        let main = NSMenu(), top = NSMenuItem(), app = NSMenu()
        app.addItem(Choice("Settings…", key: ",") { [weak self] in self?.openSettings() })
        app.addItem(Choice("Close", key: "w") { (NSApp.currentEvent?.window ?? NSApp.keyWindow)?.close() })
        app.addItem(Choice("Quit Eagle Mirror", key: "q") { NSApp.terminate(nil) })
        top.submenu = app; main.addItem(top)
        return main
    }

    /// The first time, waits up to 3 seconds for macOS to put the icon in the menu bar, so the mirror opens below it.
    private func showWhenPlaced(tries: Int = 30) {
        let placed = item?.button?.window.map { w in NSScreen.screens.contains { abs($0.frame.maxY - w.frame.maxY) < 12 } } ?? false
        if placed || tries == 0 { return show() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { self.showWhenPlaced(tries: tries - 1) }
    }

    /// Opening the app again always brings up Settings, which is the way back when the icon is hidden.
    func applicationShouldHandleReopen(_ s: NSApplication, hasVisibleWindows f: Bool) -> Bool { openSettings(); return false }

    func applicationShouldTerminate(_ s: NSApplication) -> NSApplication.TerminateReply {
        if multi.busy { multi.finish { NSApp.reply(toApplicationShouldTerminate: true) }; return .terminateLater }
        guard cam.recordingSince != nil else { return .terminateNow }
        quitting = true
        cam.toggleRecording()           // finish writing the movie before quitting
        return .terminateLater
    }

    // MARK: Settings to screen

    private var notchScreen: NSScreen? { NSScreen.screens.first { $0.safeAreaInsets.top > 0 && $0.auxiliaryTopLeftArea != nil } }

    private func apply() {
        let hasNotch = p.notch && notchScreen != nil
        if hasNotch && p.hideIcon {
            if let i = item { NSStatusBar.system.removeStatusItem(i); item = nil }
        } else if item == nil {
            item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)       // wide symbols need more than a square
            item?.autosaveName = "icon"         // without a name macOS forgets where the icon was
            item?.button?.target = self
            item?.button?.action = #selector(clicked)
            item?.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        item?.button?.image = barImage(p.barIcon) ?? barImage("camera")
        updateNotch(hasNotch)
        cam.watchFace()

        let policy: NSApplication.ActivationPolicy = p.dock ? .regular : .accessory
        if NSApp.activationPolicy() != policy { NSApp.setActivationPolicy(policy) }
        if p.dock { NSApp.applicationIconImage = AppIcon.image(p.appIcon) }

        // Only touch the camera and window when something they depend on has changed.
        guard key != applied else { return }
        applied = key
        if panel?.isVisible == true { place(); startCamera() }
    }
    /// macOS keeps the distance from the right end of the menu bar under this key, and reads it when the icon is made.
    private func moveIcon(right: Bool) {
        if let i = item { NSStatusBar.system.removeStatusItem(i); item = nil }
        UserDefaults.standard.set(right ? 1 : 10_000, forKey: "NSStatusItem Preferred Position icon")
        apply()
    }
    /// The menu bar trims a plain symbol to its text height, which cuts off the top and bottom. A redrawn one is shown whole.
    private func barImage(_ name: String) -> NSImage? {
        guard let s = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 15, weight: .regular)) else { return nil }
        let k = min(1, 18 / s.size.height)
        let image = NSImage(size: NSSize(width: s.size.width * k, height: s.size.height * k), flipped: false) { s.draw(in: $0); return true }
        image.isTemplate = true
        image.accessibilityDescription = "Eagle Mirror"
        return image
    }
    private var key: String {
        "\(p.camera)|\(p.mic)|\(p.micCheck)|\(p.window)|\(p.position)|\(p.display)|\(p.manual)|\(p.mask)|\(p.rotation)|\(p.inFront)|\(NSScreen.screens.map(\.frame))"
    }

    private func updateNotch(_ on: Bool) {
        guard on, let s = notchScreen, let left = s.auxiliaryTopLeftArea, let right = s.auxiliaryTopRightArea else { notch?.close(); notch = nil; return }
        let frame = NSRect(x: left.maxX, y: s.frame.maxY - s.safeAreaInsets.top, width: right.minX - left.maxX, height: s.safeAreaInsets.top)
        if notch == nil {
            let w = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            w.level = .statusBar
            w.backgroundColor = NSColor(white: 0, alpha: 0.01)      // fully clear windows let clicks through
            w.isOpaque = false; w.hasShadow = false
            w.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
            let b = NSButton(title: "", target: self, action: #selector(notchClicked))
            b.isTransparent = true; b.setAccessibilityLabel("Toggle mirror")
            w.contentView = b
            notch = w
        }
        notch?.setFrame(frame, display: true)
        notch?.orderFrontRegardless()
    }

    // MARK: Mirror window

    @objc private func clicked() {
        guard NSApp.currentEvent?.type == .rightMouseUp || NSApp.currentEvent?.modifierFlags.contains(.control) == true else { return toggle(from: item?.button?.window?.frame) }
        item?.menu = menu(); item?.button?.performClick(nil); item?.menu = nil
    }
    /// For the gear button, a right-click and the menu bar icon. Made with AppKit, because a SwiftUI menu drops the slider as soon as a setting changes.
    private func menu() -> NSMenu {
        let menu = NSMenu(), idle = cam.recordingSince == nil
        menu.autoenablesItems = false
        func sub(_ title: String, _ items: [NSMenuItem]) -> NSMenuItem {
            let i = NSMenuItem(title: title, action: nil, keyEquivalent: ""), m = NSMenu()
            m.autoenablesItems = false; m.items = items; i.submenu = m
            return i
        }
        let now = p.camera == "" ? cam.pick()?.uniqueID : p.camera
        var cameras = cam.cameras.map { d in Choice(d.localizedName, on: d.uniqueID == now, enabled: idle) { [p] in p.camera = d.uniqueID } }
        if cameras.isEmpty { cameras = [Choice("No camera found", enabled: false) {}] }
        else if !cam.cameras.contains(where: { $0.uniqueID == now }) { cameras.append(Choice("Last Camera (not connected)", on: true, enabled: false) {}) }
        let mics = [("System Default", ""), ("No Sound", "none")] + cam.mics.map { ($0.localizedName, $0.uniqueID) }
        let zoom = NSMenuItem()
        zoom.view = FramingMenu()
        var quality: [NSMenuItem] = []
        if let d = cam.pick() {
            let list = d.qualities, chosen = cam.quality(d), saved = p.quality[Prefs.key(d, among: cam.cameras)] ?? "", auto = !list.contains { $0.id == saved }
            quality = [Choice("Automatic" + (Quality.automatic(list, most: 1080).map { " (\($0.label))" } ?? ""), on: auto, enabled: idle) { [cam] in cam.setQuality(d, "") }, .separator()]
                + list.map { q in Choice(q.label, on: !auto && q == chosen, enabled: idle) { [cam] in cam.setQuality(d, q.id) } }
        }
        menu.items = [.sectionHeader(title: "Camera")] + cameras + [
            .separator(),
            sub("Quality", quality),
            sub("Microphone", mics.map { name, id in Choice(name, on: p.mic == id, enabled: idle) { [p] in p.mic = id } }),
            .separator(),
            Choice("Show as Window", on: p.window) { [p] in p.window.toggle() },
            sub("Shape", Mask.allCases.map { m in Choice(m.rawValue, on: p.mask == m) { [p] in p.mask = m } }),
            .separator(),
            zoom,
            Choice("Center on My Face", on: p.framing.auto) { [p] in p.framing.auto.toggle() },
            .separator(),
            Choice("Record Several Cameras…", enabled: idle) { [weak self] in self?.openMulti() },
            Choice("Settings…") { [weak self] in self?.openSettings() },
            Choice("Quit Eagle Mirror") { NSApp.terminate(nil) }]
        return menu
    }
    @objc private func notchClicked() { toggle(from: notch?.frame) }

    private var anchor: NSRect?
    private func toggle(from rect: NSRect?) {
        if studio?.isVisible == true { return openMulti() }         // the mirror would change the quality of a camera in use there
        if panel?.isVisible == true { return hide() }
        // The click that closed the mirror by taking focus away must not open it again.
        guard Date().timeIntervalSince(hidAt) > 0.3 else { return }
        anchor = rect
        show()
    }

    private func show() {
        if panel == nil {
            let w = MirrorPanel(contentRect: NSRect(x: 0, y: 0, width: 400, height: 225),
                                styleMask: [.borderless, .resizable, .nonactivatingPanel], backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            w.backgroundColor = .clear; w.isOpaque = false; w.hasShadow = true
            w.hidesOnDeactivate = false
            w.title = "Eagle Mirror"
            w.showMenu = { [weak self] in self?.popUpMenu() }
            w.minSize = NSSize(width: 160, height: 120)
            w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            w.delegate = self
            let host = NSHostingView(rootView: MirrorView(cam: cam, close: { [weak self] in self?.hide() }, expand: { [weak self] in self?.expand() }, showMenu: { [weak self] in self?.popUpMenu() }))
            host.sizingOptions = []
            w.contentView = host
            panel = w
        }
        place()
        startCamera()
        panel?.makeKeyAndOrderFront(nil)
    }
    private func popUpMenu() { menu().popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil) }
    private func startCamera() {
        cam.start()
        cam.useMic(p.micCheck && p.mic != "none")
    }
    private func hide() { panel?.close() }

    /// Fills the screen, or returns to the saved size. A popover becomes a window first.
    private func expand() {
        guard let w = panel else { return }
        let area = (w.screen ?? screen()).visibleFrame, r = w.frame.width / w.frame.height
        if w.frame.width > area.width * 0.95 || w.frame.height > area.height * 0.95 { return place() }
        if !p.window { p.window = true; place() }
        applied = key
        let width = min(area.width, area.height * r), height = width / r
        placing = true
        w.setFrame(NSRect(x: area.midX - width / 2, y: area.midY - height / 2, width: width, height: height), display: true, animate: true)
        placing = false
    }
    func windowWillClose(_ n: Notification) {
        if n.object as? NSWindow === studio { return multi.stop() }
        guard n.object as? NSWindow === panel else { return }
        hidAt = Date()
        if cam.recordingSince != nil { cam.toggleRecording() }      // closing ends the recording and saves it
        cam.stop()
    }

    private func place() {
        guard let w = panel else { return }
        placing = true; defer { placing = false }
        let ratio = p.mask != .normal ? 1 : p.rotation % 180 != 0 ? 1 / cam.aspect : cam.aspect
        w.level = !p.window || p.inFront ? .floating : .normal
        w.styleMask = p.window ? [.borderless, .resizable, .nonactivatingPanel] : [.borderless, .nonactivatingPanel]
        w.contentAspectRatio = NSSize(width: ratio, height: 1)      // always the camera's shape, so the picture is never cropped

        let old = NSRectFromString(p.frame)
        var size = NSSize(width: ratio >= 1 ? 400 : 400 * ratio, height: ratio >= 1 ? 400 / ratio : 400)
        if p.window {
            size = old.width > 100 ? old.size : NSSize(width: size.width * 1.6, height: size.height * 1.6)
            size.height = size.width / ratio
        }
        let screen = screen(), area = screen.visibleFrame
        if size.width > area.width || size.height > area.height {
            let k = min(area.width / size.width, area.height / size.height); size.width *= k; size.height *= k
        }
        var origin: NSPoint
        if !p.window {
            let a = anchor ?? item?.button?.window?.frame ?? NSRect(x: area.maxX - size.width / 2, y: area.maxY, width: 0, height: 0)
            let s = NSScreen.screens.first { $0.frame.intersects(a) } ?? screen, room = s.visibleFrame.insetBy(dx: 8, dy: 8)
            let k = min(1, room.width / size.width, room.height / size.height); size.width *= k; size.height *= k
            origin = NSPoint(x: min(max(a.midX - size.width / 2, room.minX), room.maxX - size.width), y: max(room.minY, min(a.minY - 8, room.maxY) - size.height))
        } else if p.manual, old.width > 100, NSScreen.screens.contains(where: { $0.visibleFrame.intersects(old) }) {
            origin = old.origin
        } else {
            let gap: CGFloat = 16, col = CGFloat(p.position % 3) / 2, row = CGFloat(p.position / 3) / 2
            origin = NSPoint(x: area.minX + gap + (area.width - size.width - gap * 2) * col, y: area.maxY - gap - size.height - (area.height - size.height - gap * 2) * row)
        }
        w.setFrame(NSRect(origin: origin, size: size), display: true)
        w.invalidateShadow()
    }
    private func screen() -> NSScreen {
        NSScreen.screens.first { $0.localizedName == p.display }
            ?? NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main ?? NSScreen.screens[0]
    }

    func windowDidMove(_ n: Notification) { remember(n) }
    func windowDidResize(_ n: Notification) { remember(n) }
    private func remember(_ n: Notification) {
        guard let w = n.object as? NSWindow, w === panel, w.isVisible, p.window, !placing else { return }
        // Moved by hand, so it stays there. Nothing has to be placed again for that.
        if !p.manual, NSEvent.pressedMouseButtons & 1 == 1 { p.manual = true; applied = key }
        p.frame = NSStringFromRect(w.frame)
    }
    func windowDidResignKey(_ n: Notification) {
        guard n.object as? NSWindow === panel, p.closeUnfocused else { return }
        // Stay open while recording, or when focus went to Settings or a save panel.
        // The first permission prompt also takes focus, so wait until it has been answered.
        guard AVCaptureDevice.authorizationStatus(for: .video) != .notDetermined else { return }
        DispatchQueue.main.async { if NSApp.keyWindow == nil, self.cam.recordingSince == nil { self.hide() } }
    }

    func windowDidChangeOcclusionState(_ n: Notification) {
        if let studio, n.object as? NSWindow === studio { multi.visible = studio.occlusionState.contains(.visible) }
    }

    /// The window for recording several cameras. The mirror closes first, because both would use the same camera.
    func openMulti() {
        guard cam.recordingSince == nil else { return }
        if panel?.isVisible == true { hide() }
        if studio == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: MultiView(cam: cam, multi: multi)))
            w.title = MultiView.title
            w.collectionBehavior = [.fullScreenPrimary]
            w.setContentSize(NSSize(width: 1000, height: 560))
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.center()
            studio = w
        }
        if studio?.isVisible != true { multi.start() }
        NSApp.activate(ignoringOtherApps: true)
        studio?.makeKeyAndOrderFront(nil)
    }

    func openSettings() {
        if settings == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(cam: cam, openMulti: { [weak self] in self?.openMulti() }, moveIcon: { [weak self] in self?.moveIcon(right: $0) })))
            w.title = "Eagle Mirror Settings"
            w.setContentSize(NSSize(width: 700, height: 480))
            w.isReleasedWhenClosed = false
            w.center()
            settings = w
        }
        NSApp.activate(ignoringOtherApps: true)
        settings?.makeKeyAndOrderFront(nil)
    }
}

@main enum Main {
    @MainActor static func main() {
        let args = CommandLine.arguments, app = NSApplication.shared
        if let i = args.firstIndex(of: "--icon"), args.count > i + 1 { return writeIcon(args[i + 1]) }
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
    static func writeIcon(_ path: String) {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1024, pixelsHigh: 1024, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        AppIcon.draw(0)
        NSGraphicsContext.current?.flushGraphics()
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }
}
