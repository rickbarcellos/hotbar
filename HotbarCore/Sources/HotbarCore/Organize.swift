import Foundation

/// What Hotbar knows about one app on this Mac.
public struct InstalledApp: Hashable, Sendable {
    public let app: AppRef
    public let name: String
    /// The app's own `LSApplicationCategoryType`, as written.
    public let category: String?
    /// Of the last 30 days, how many it was opened on (`Organize.daysOpened`).
    public let daysOpened: Int
    public let lastOpened: Date?

    public init(app: AppRef, name: String, category: String? = nil, daysOpened: Int = 0, lastOpened: Date? = nil) {
        self.app = app
        self.name = name
        self.category = category
        self.daysOpened = daysOpened
        self.lastOpened = lastOpened
    }
}

/// Everything Organize reads, read once after a pick.
public struct AppUsage: Sendable {
    public let installed: [InstalledApp]
    public let dock: [AppRef]
    /// The running apps' paths, spelled as in `installed`.
    public let running: Set<String>

    public init(installed: [InstalledApp], dock: [AppRef] = [], running: Set<String> = []) {
        self.installed = installed
        self.dock = dock
        self.running = running
    }
}

/// The pages Organize makes, in the order they're shown.
public enum PageTheme: String, CaseIterable, Sendable {
    case everyday, work, create, code, media, utilities

    public var title: String {
        switch self {
        case .everyday: hotbarText("Everyday")
        case .work: hotbarText("Work")
        case .create: hotbarText("Create")
        case .code: hotbarText("Code")
        case .media: hotbarText("Media")
        case .utilities: hotbarText("Utilities")
        }
    }

    /// Where a group too small for a page of its own goes: the first of these that has apps.
    fileprivate var joins: [PageTheme] {
        switch self {
        case .everyday: [.work, .utilities]
        case .work, .media: [.everyday]
        case .create, .code: [.work, .everyday]
        case .utilities: [.everyday, .work]
        }
    }
}

/// How someone wants their first pages: made from the apps they use, from every app, or by hand.
public enum PagesPick: String, Codable, CaseIterable, Sendable {
    case mostUsed, allApps, own

    /// The version Organize makes; nil when they make their own.
    public var version: Organize.Version? {
        switch self {
        case .mostUsed: .mostUsed
        case .allApps: .allApps
        case .own: nil
        }
    }
}

/// Sorts this Mac's apps into pages by what they're for, the most opened first.
public enum Organize {
    public enum Version: String, Codable, Sendable {
        case mostUsed, allApps
    }

    /// What the pages were made from.
    public enum Basis: String, Codable, Sendable {
        case usage, dock, everything
    }

    public struct Result: Hashable, Sendable {
        public let basis: Basis
        /// Never empty, and always pages a `Library` takes.
        public let pages: [Page]
    }

    private static let window = 30
    private static let mostUsed = 24
    private static let smallestGroup = 4
    private static let regular = 2
    private static let enoughHistory = 8

    /// Distinct days in the last 30, today included. When macOS lists no days, the last opening stands in: 2 when it was
    /// in those 30 days, else 0.
    public static func daysOpened(_ listed: [Date]?, last: Date?, now: Date, calendar: Calendar) -> Int {
        let today = calendar.startOfDay(for: now)
        guard let first = calendar.date(byAdding: .day, value: 1 - window, to: today) else { return 0 }
        let days = first...today
        if let listed, !listed.isEmpty { return Set(listed.map(calendar.startOfDay)).count(where: days.contains) }
        return last.map { days.contains(calendar.startOfDay(for: $0)) } == true ? regular : 0
    }

    /// The known list, then the app's category; nil when neither says, and the app then goes to Utilities.
    public static func theme(of app: InstalledApp) -> PageTheme? {
        if let known = KnownApps.theme(app.app.bundleID) { return known }
        let prefix = "public.app-category."
        guard let category = app.category, category.hasPrefix(prefix) else { return nil }
        let name = String(category.dropFirst(prefix.count))
        return name.hasSuffix("-games") ? .media : categories[name]
    }

    private static let categories: [String: PageTheme] = [
        "social-networking": .everyday, "weather": .everyday, "travel": .everyday,
        "productivity": .work, "business": .work, "finance": .work, "education": .work, "reference": .work,
        "graphics-design": .create, "photography": .create, "video": .create,
        "developer-tools": .code,
        "music": .media, "games": .media, "entertainment": .media, "books": .media, "news": .media,
        "utilities": .utilities,
    ]

    /// New pages for the apps that aren't on `own` yet, with titles `own` doesn't use. Too little history to rank by makes
    /// Most used one page of the Dock's apps, and nothing to place makes one empty page.
    public static func pages(_ version: Version, from usage: AppUsage, besides own: [Page] = []) -> Result {
        let basis: Basis = switch version {
        case .allApps: .everything
        case .mostUsed: usage.installed.count { $0.daysOpened >= regular } >= enoughHistory ? .usage : .dock
        }
        var paths: Set<String> = []
        let isNew = { (app: AppRef) in !isPlaced(app, on: own) && paths.insert(app.path).inserted }
        let groups: [(theme: PageTheme, apps: [AppRef])]
        if basis == .dock {
            groups = [(.everyday, Array(usage.dock.filter(isNew).prefix(Page.capacity)))]
        } else {
            var apps = ranked(usage.installed.filter { isNew($0.app) }, in: usage)
            if basis == .usage { apps = Array(apps.filter { $0.score >= regular }.prefix(mostUsed)) }
            groups = grouped(apps.map(\.app))
        }
        var titles = Set(own.map(\.title))
        let pages = groups.flatMap { group in
            stride(from: 0, to: max(group.apps.count, 1), by: Page.capacity).map { start in
                Page(title: unused(group.theme.title, in: &titles), items: Array(group.apps[start...].prefix(Page.capacity)))
            }
        }
        return Result(basis: basis, pages: pages.isEmpty ? [Page(title: unused(PageTheme.everyday.title, in: &titles))] : pages)
    }

    /// Whether the app is on one of the pages, by path or bundle ID, since one app can have two paths.
    public static func isPlaced(_ app: AppRef, on pages: [Page]) -> Bool {
        pages.contains { $0.items.contains { $0.path == app.path || $0.bundleID == app.bundleID } }
    }

    /// What takes back pages that were just added, and only those. Nil once one of them has changed, since undoing would
    /// lose that, or when no other page would be left.
    public static func undo(adding pages: [Page], in library: Library) -> [Edit]? {
        guard !pages.isEmpty, library.pages.count > pages.count, pages.allSatisfy({ library.page($0.id) == $0 }) else { return nil }
        return pages.map { .removePage($0.id) }
    }

    /// Best first: the days it was opened, 5 more in the Dock and 3 more when it's running. Ties go to the latest opening,
    /// then the name.
    private static func ranked(_ apps: [InstalledApp], in usage: AppUsage) -> [(app: InstalledApp, score: Int)] {
        let dock = Set(usage.dock.map(\.path))
        let scored = apps.map { app in
            let path = app.app.path
            return (app: app, score: app.daysOpened + (dock.contains(path) ? 5 : 0) + (usage.running.contains(path) ? 3 : 0))
        }
        return scored.sorted { a, b in
            if a.score != b.score { return a.score > b.score }
            let aOpened = a.app.lastOpened ?? .distantPast
            let bOpened = b.app.lastOpened ?? .distantPast
            if aOpened != bOpened { return aOpened > bOpened }
            let names = a.app.name.localizedStandardCompare(b.app.name)
            return names == .orderedSame ? a.app.app.path < b.app.app.path : names == .orderedAscending
        }
    }

    /// The apps by theme, each group in the order given. From the last theme to the first, a group under 4 joins another.
    private static func grouped(_ apps: [InstalledApp]) -> [(theme: PageTheme, apps: [AppRef])] {
        var groups = Dictionary(grouping: apps.indices) { theme(of: apps[$0]) ?? .utilities }
        for theme in PageTheme.allCases.reversed() {
            guard let small = groups[theme], small.count < smallestGroup, let into = theme.joins.first(where: { groups[$0] != nil })
            else { continue }
            groups[into, default: []] += small
            groups[theme] = nil
        }
        return PageTheme.allCases.compactMap { theme in
            groups[theme].map { (theme, $0.sorted().map { apps[$0].app }) }
        }
    }

    /// The title, or the first of "Work 2", "Work 3" that no page has.
    private static func unused(_ title: String, in titles: inout Set<String>) -> String {
        var free = title
        var n = 2
        while !titles.insert(free).inserted {
            free = "\(title) \(n)"
            n += 1
        }
        return free
    }
}
