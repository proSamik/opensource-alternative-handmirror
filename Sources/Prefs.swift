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
    @AppStorage("snapPhotos") var snapPhotos = false
    @AppStorage("snapFolder") var snapFolder = NSHomeDirectory() + "/Pictures"
    @AppStorage("movieFolder") var movieFolder = NSHomeDirectory() + "/Movies"

    @AppStorage("barIcon") var barIcon = "web.camera"
    @AppStorage("dock") var dock = false
    @AppStorage("appIcon") var appIcon = 0

    // MARK: Folders
    // The App Store version is sandboxed: access to a chosen folder ends when the app quits unless a bookmark is kept.

    func choose(_ url: URL, for key: String) {
        UserDefaults.standard.set(url.path, forKey: key)
        UserDefaults.standard.set(try? url.bookmarkData(options: .withSecurityScope), forKey: key + "Bookmark")
    }
    /// Call once at launch. Access is kept until the app quits.
    func reopenFolders() {
        for key in ["snapFolder", "movieFolder"] {
            var stale = false
            guard let data = UserDefaults.standard.data(forKey: key + "Bookmark"),
                  let url = try? URL(resolvingBookmarkData: data, options: .withSecurityScope, bookmarkDataIsStale: &stale),
                  url.startAccessingSecurityScopedResource() else { continue }
            if stale || url.path != UserDefaults.standard.string(forKey: key) { choose(url, for: key) }    // moved or renamed
        }
    }
}

enum Mask: String, CaseIterable { case normal = "Default", square = "Square", circle = "Circle" }
