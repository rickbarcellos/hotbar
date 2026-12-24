import Foundation
import HotbarCore

/// The reader takes names from the setup window's icon view, which this check leaves out. No name is printed.
enum AppIcon {
    nonisolated static func name(_ path: String) -> String { FileManager.default.displayName(atPath: path) }
}

/// Sorts this Mac's apps the way setup does and prints counts only, never an app's name, ID or path.
let started = Date()
let usage = await AppUsageReader.read()
let milliseconds = Int(Date().timeIntervalSince(started) * 1000)

func count(_ matches: (InstalledApp) -> Bool) -> Int { usage.installed.count(where: matches) }

let version = ProcessInfo.processInfo.operatingSystemVersion
print("macOS \(version.majorVersion).\(version.minorVersion).\(version.patchVersion), read in \(milliseconds) ms")
print("\(usage.installed.count) apps, \(usage.dock.count) in the Dock, \(usage.running.count) running")
print("Opened in the last 30 days: \(count { $0.daysOpened > 0 }), on 2 or more days: \(count { $0.daysOpened >= 2 }), ever: \(count { $0.lastOpened != nil })")

let unplaced = usage.installed.filter { Organize.theme(of: $0) == nil }
print("Placed by the list or a category: \(usage.installed.count - unplaced.count)")
print("Fell through to Utilities: \(unplaced.count), of which \(unplaced.count { $0.category == nil }) declare no category")

var failed = false
for (name, version) in [("Most used", Organize.Version.mostUsed), ("All apps", .allApps)] {
    let result = Organize.pages(version, from: usage)
    let paths = result.pages.flatMap(\.items).map(\.path)
    print("\n\(name), from \(result.basis.rawValue): \(paths.count) apps on \(result.pages.count) pages")
    for page in result.pages {
        let missed = page.items.count { app in unplaced.contains { $0.app == app } }
        print("  \(page.title): \(page.items.count)" + (missed > 0 ? ", \(missed) fell through" : ""))
    }
    if result.pages.contains(where: { $0.items.count > Page.capacity }) { failed = true; print("  FAILED: a page is over \(Page.capacity)") }
    if Set(paths).count != paths.count { failed = true; print("  FAILED: an app is on two pages") }
}
exit(failed ? 1 : 0)
