import AppKit
import CoreServices
import HotbarCore

/// Reads this Mac's apps and how often each was opened, for Organize, only after someone asks for it. It looks in the
/// Applications folders and at the Dock's own apps, never where macOS would ask for permission, and nothing it reads
/// leaves the Mac.
nonisolated enum AppUsageReader {
    /// Empty when the task was cancelled partway.
    @concurrent
    static func read() async -> AppUsage {
        let dock = await LibraryFile.dockApps()
        var spelled: [String: String] = [:]
        var installed: [InstalledApp] = []
        var docked: [AppRef] = []
        for app in dock where !isHotbar(app.bundleID) {
            let url = URL(fileURLWithPath: app.path)
            let place = place(of: url)
            guard place.asks || FileManager.default.fileExists(atPath: app.path), spelled[place.path] == nil else { continue }
            spelled[place.path] = app.path
            docked.append(app)
            if place.asks {
                installed.append(InstalledApp(app: app, name: url.deletingPathExtension().lastPathComponent))
            } else {
                installed.append(facts(app, at: url, place: place.path))
            }
        }
        for url in applications() {
            if Task.isCancelled { return AppUsage(installed: []) }
            let place = place(of: url)
            guard !place.asks, spelled[place.path] == nil,
                  let bundleID = Bundle(url: url)?.bundleIdentifier, !bundleID.isEmpty, !isHotbar(bundleID) else { continue }
            spelled[place.path] = url.path
            installed.append(facts(AppRef(bundleID: bundleID, path: url.path), at: url, place: place.path))
        }
        let running = NSWorkspace.shared.runningApplications.compactMap(\.bundleURL).compactMap { spelled[place(of: $0).path] }
        return AppUsage(installed: installed, dock: docked, running: Set(running))
    }

    /// Hotbar never offers itself.
    static func isHotbar(_ bundleID: String) -> Bool {
        bundleID == Bundle.main.bundleIdentifier || bundleID.hasPrefix("app.hotbar.")
    }

    private static let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL
    private static let folders = [
        URL(fileURLWithPath: "/Applications"), URL(fileURLWithPath: "/System/Applications"), home.appending(path: "Applications"),
    ]

    /// The apps in each Applications folder and in the folders directly inside it. A linked folder isn't followed, since it
    /// could lead anywhere.
    private static func applications() -> [URL] {
        folders.flatMap { folder in
            contents(of: folder).flatMap { url in
                if url.pathExtension.lowercased() == "app" { return [url] }
                guard (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { return [] }
                return contents(of: url).filter { $0.pathExtension.lowercased() == "app" }
            }
        }
    }

    /// Goes by the dot, not the hidden flag, which macOS may set on its link to Safari.
    private static func contents(of folder: URL) -> [URL] {
        let urls = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey])
        return (urls ?? []).map(\.standardizedFileURL).filter { !$0.lastPathComponent.hasPrefix(".") }
    }

    /// Where a path really leads, so an app reachable by two of them (Safari) counts once, and whether opening it could
    /// make macOS ask for permission: another volume, or a home folder other than Applications.
    private static func place(of url: URL) -> (path: String, asks: Bool) {
        let resolved = url.resolvingSymlinksInPath()
        let path = resolved.path
        let asks = path.hasPrefix("/Volumes/")
            || path.hasPrefix(home.path + "/") && !path.hasPrefix(home.path + "/Applications/")
        guard !asks else { return (path, true) }
        return ((try? resolved.resourceValues(forKeys: [.canonicalPathKey]).canonicalPath) ?? path, false)
    }

    private static func facts(_ app: AppRef, at url: URL, place: String) -> InstalledApp {
        let opened = openings(app.path) ?? openings(place)
        return InstalledApp(app: app, name: AppIcon.name(app.path),
                            category: Bundle(url: url)?.object(forInfoDictionaryKey: "LSApplicationCategoryType") as? String,
                            daysOpened: Organize.daysOpened(opened?.days, last: opened?.last, now: .now, calendar: .current),
                            lastOpened: opened?.last)
    }

    /// What Spotlight lists for the app, nil when it has nothing. A value of another type counts as missing.
    private static func openings(_ path: String) -> (days: [Date]?, last: Date?)? {
        guard let item = MDItemCreate(kCFAllocatorDefault, path as CFString) else { return nil }
        let days = MDItemCopyAttribute(item, "kMDItemUsedDates" as CFString) as? [Date]
        let last = MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date
        return days == nil && last == nil ? nil : (days, last)
    }
}
