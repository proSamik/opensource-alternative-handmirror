import AVFoundation
import SwiftUI

/// Every setting, saved in UserDefaults.
final class Prefs: ObservableObject {
    static let shared = Prefs()
    @AppStorage("camera") var camera = ""               // unique ID of the last choice, empty = the Mac's own
    @AppStorage("mic") var mic = ""                     // unique ID, empty = system default
    @AppStorage("mirror") var mirror = true
    @AppStorage("mirrorSaved") var mirrorSaved = false

    @AppStorage("window") var window = false            // false = drops down from the menu bar
    @AppStorage("position") var position = 2            // 3x3 grid, left to right, top to bottom
    @AppStorage("display") var display = ""
    @AppStorage("manual") var manual = false
    @AppStorage("inFront") var inFront = true
    @AppStorage("closeUnfocused") var closeUnfocused = false
    @AppStorage("frame") var frame = ""                 // last window frame
    @AppStorage("mask") var mask = Mask.normal
    @AppStorage("zoom") var zoom = 1.0
    @AppStorage("panX") private var panX = 0.0
    @AppStorage("panY") private var panY = 0.0
    @AppStorage("autoCenter") private var autoCenter = true
    var framing: Framing {
        get { Framing(zoom: zoom, x: panX, y: panY, auto: autoCenter) }
        set {       // only what changed, because every write wakes the whole app
            if zoom != newValue.zoom { zoom = newValue.zoom }
            if panX != newValue.x { panX = newValue.x }
            if panY != newValue.y { panY = newValue.y }
            if autoCenter != newValue.auto { autoCenter = newValue.auto }
        }
    }
    @AppStorage("rotation") var rotation = 0            // clockwise turn of the unflipped picture: 0, 90, 180, 270

    @AppStorage("notch") var notch = false
    @AppStorage("hideIcon") var hideIcon = false
    @AppStorage("micCheck") var micCheck = false
    @AppStorage("micHover") var micHover = false
    @AppStorage("reactions") var reactions = false

    @AppStorage("snaps") var snaps = true
    @AppStorage("snapFrame") var snapFrame = false
    @AppStorage("snapDate") var snapDate = false
    @AppStorage("snapAuto") var snapAuto = true
    // Snaps and recordings are saved in the same place. The keys are from when only snaps used them.
    @AppStorage("snapPhotos") var toPhotos = false
    @AppStorage("snapFolder") var folder = NSHomeDirectory() + "/Pictures/Eagle Mirror"

    @AppStorage("barIcon") var barIcon = "web.camera"
    @AppStorage("dock") var dock = false
    @AppStorage("appIcon") var appIcon = 0

    // Several cameras at once
    @AppStorage("multiGrid") var multiGrid = false
    @AppStorage("multiZoom") var multiZoom = false      // camera files as zoomed, instead of the full original
    /// Cameras turned on or off by hand, the quality chosen for each, and its zoom there, by camera name.
    var multi: [String: Bool] { get { stored("multi") } set { UserDefaults.standard.set(newValue, forKey: "multi") } }
    var quality: [String: String] { get { stored("quality") } set { UserDefaults.standard.set(newValue, forKey: "quality") } }
    private var framings: [String: [Double]] { get { stored("framing") } set { UserDefaults.standard.set(newValue, forKey: "framing") } }
    func framing(_ key: String) -> Framing {
        guard let v = framings[key], v.count == 4 else { return Framing() }
        return Framing(zoom: v[0], x: v[1], y: v[2], auto: v[3] == 1)
    }
    func setFraming(_ key: String, _ f: Framing) { framings[key] = [f.zoom, f.x, f.y, f.auto ? 1 : 0] }

    /// Settings are kept by name, because a USB camera gets another ID in another port. Two of the same model use their IDs.
    static func key(_ name: String, _ id: String, among names: [String]) -> String { names.filter { $0 == name }.count > 1 ? id : name }
    static func key(_ d: AVCaptureDevice, among all: [AVCaptureDevice]) -> String { key(d.localizedName, d.uniqueID, among: all.map(\.localizedName)) }
    private func stored<T>(_ key: String) -> [String: T] { UserDefaults.standard.dictionary(forKey: key) as? [String: T] ?? [:] }

    // MARK: Folder
    // The App Store version is sandboxed: access to a chosen folder ends when the app quits unless a bookmark is kept.

    func choose(_ url: URL) {
        folder = url.path
        UserDefaults.standard.set(try? url.bookmarkData(options: .withSecurityScope), forKey: "snapFolderBookmark")
    }
    /// Call once at launch. Access is kept until the app quits.
    func reopenFolder() {
        var stale = false
        guard let data = UserDefaults.standard.data(forKey: "snapFolderBookmark"),
              let url = try? URL(resolvingBookmarkData: data, options: .withSecurityScope, bookmarkDataIsStale: &stale),
              url.startAccessingSecurityScopedResource() else { return }
        if stale || url.path != folder { choose(url) }      // moved or renamed
    }
}

enum Mask: String, CaseIterable { case normal = "Default", square = "Square", circle = "Circle" }
