import Foundation
import HotbarCore
import os

/// `library.json` in `~/Library/Application Support/Hotbar/`, or the file `HOTBAR_LIBRARY` names (E2E fixtures, the bench).
enum LibraryFile {
    private static let log = Logger(subsystem: "app.hotbar.Hotbar", category: "library")

    static var url: URL {
        if let path = ProcessInfo.processInfo.environment["HOTBAR_LIBRARY"], !path.isEmpty {
            return URL(fileURLWithPath: path)
        }
        return URL.applicationSupportDirectory.appending(path: "Hotbar/library.json")
    }

    /// The saved library, or the Dock's apps when there is no file yet. A file this version can't read is logged and left
    /// untouched for recovery, and the Dock's apps stand in. Nothing here writes.
    static func load() -> Library {
        let url = url
        guard FileManager.default.fileExists(atPath: url.path) else { return .firstLaunch(dockApps: dockApps()) }
        do {
            return try LibraryCodec.decode(Data(contentsOf: url)).library
        } catch {
            log.error("Can't read \(url.path): \(String(describing: error)). Showing the Dock's apps.")
            return .firstLaunch(dockApps: dockApps())
        }
    }

    private static func dockApps() -> [AppRef] {
        DockApps.parse(UserDefaults(suiteName: "com.apple.dock")?.array(forKey: "persistent-apps") ?? [])
    }
}
