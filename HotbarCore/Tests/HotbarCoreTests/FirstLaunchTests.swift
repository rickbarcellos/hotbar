import Foundation
import Testing
import HotbarCore

struct FirstLaunchTests {
    private func tile(_ bundleID: String, _ location: String) -> [String: Any] {
        ["tile-type": "file-tile", "tile-data": ["bundle-identifier": bundleID, "file-label": "x",
                                                 "file-data": ["_CFURLString": location, "_CFURLStringType": 15]]]
    }

    @Test func readsTheDocksAppsInOrder() {
        let dock: [Any] = [
            tile("com.apple.Safari", "file:///Applications/Safari.app/"),
            ["tile-type": "spacer-tile", "tile-data": [:] as [String: Any]],
            tile("com.apple.mail", "/System/Applications/Mail.app"),
            tile("com.example.Folder", "file:///Users/me/Downloads/"),
            tile("", "file:///Applications/NoID.app/"),
            "garbage",
            tile("com.apple.Notes", "file:///System/Applications/Notes.app/"),
        ]
        #expect(DockApps.parse(dock) == [
            AppRef(bundleID: "com.apple.Safari", path: "/Applications/Safari.app"),
            AppRef(bundleID: "com.apple.mail", path: "/System/Applications/Mail.app"),
            AppRef(bundleID: "com.apple.Notes", path: "/System/Applications/Notes.app"),
        ])
    }

    @Test func fillsOnePageFromTheDock() {
        let apps = (0..<30).map { AppRef(bundleID: "app.\($0)", path: "/Applications/App\($0).app") }
        let repeated = [apps[0], apps[1], apps[0]] + apps[2...]
        let library = Library.firstLaunch(dockApps: Array(repeated))
        #expect(library.pages.count == 1)
        #expect(library.pages[0].title == "Everyday")
        #expect(library.pages[0].items == Array(apps.prefix(Page.capacity)))
        #expect(library.toggleShortcut == .legacyToggle)
    }

    @Test func anEmptyDockGivesOneEmptyPage() {
        let library = Library.firstLaunch(dockApps: [])
        #expect(library.pages.count == 1)
        #expect(library.pages[0].items.isEmpty)
        #expect(library.pageShortcuts == [nil])
    }
}
