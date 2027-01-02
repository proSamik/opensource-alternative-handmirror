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
    @AppStorage("lockAspect") var lockAspect = false
    @AppStorage("manual") var manual = false
    @AppStorage("inFront") var inFront = true
    @AppStorage("closeUnfocused") var closeUnfocused = false
    @AppStorage("frame") var frame = ""                 // last window frame
    @AppStorage("mask") var mask = Mask.normal
    @AppStorage("zoom") var zoom = 1.0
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
    /// Cameras turned on or off by hand, and the quality chosen for each, by unique ID.
    var multi: [String: Bool] { get { stored("multi") } set { UserDefaults.standard.set(newValue, forKey: "multi") } }
    var quality: [String: String] { get { stored("quality") } set { UserDefaults.standard.set(newValue, forKey: "quality") } }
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
