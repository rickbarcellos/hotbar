import Foundation

/// The items whose name holds every word of the query, in their order. Case and accents don't matter, and an empty query
/// keeps everything. Search, the filter's results and number keys all go through here (architecture.md, Features).
public func matches<Item>(_ query: String, _ items: [Item], name: (Item) -> String) -> [Item] {
    let words = fold(query).split(whereSeparator: \.isWhitespace)
    guard !words.isEmpty else { return items }
    return items.filter { item in
        let folded = fold(name(item))
        return words.allSatisfy { folded.contains($0) }
    }
}

private func fold(_ text: String) -> String {
    text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
}

/// What the shelf knows about one app when a search or filter runs, read off the open path.
public struct AppFacts: Hashable, Sendable {
    public var name: String
    public var running: Bool
    /// Spotlight's last-used date; nil when the app was never opened or Spotlight has no record.
    public var lastUsed: Date?
    /// The category's name from the app's Info.plist (`AppCategory.name(forType:)`); nil files it under Other.
    public var category: String?
    public var missing: Bool

    public init(name: String, running: Bool = false, lastUsed: Date? = nil, category: String? = nil, missing: Bool = false) {
        self.name = name
        self.running = running
        self.lastUsed = lastUsed
        self.category = category
        self.missing = missing
    }

    /// For an app the shelf has no facts on yet: its bundle's file name and nothing else.
    public init(path: String) {
        self.init(name: URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent)
    }
}

/// One choice in the filter menu besides All Apps (Paper 14b).
public enum ShelfFilter: Hashable, Sendable {
    case running
    case recentlyUsed
    case notUsed
    case category(String)

    public static let recentDays = 7
    public static let unusedDays = 30

    /// Recently Used and Not Used read Spotlight's dates, so they grey out when Spotlight is off.
    public var needsSpotlight: Bool {
        self == .recentlyUsed || self == .notUsed
    }

    /// The menu item and the title's first half.
    public var name: String {
        switch self {
        case .running: hotbarText("Running")
        case .recentlyUsed: hotbarText("Recently Used")
        case .notUsed: hotbarText("Not Used in 30 Days")
        case let .category(name): name
        }
    }

    /// The shelf's title while it applies: "Running · 6".
    public func title(count: Int) -> String {
        let short = self == .notUsed ? hotbarText("Not Used") : name
        return "\(short) · \(count)"
    }

    /// The one line a filter with no results shows (Paper 15).
    public func emptyLine(_ scope: FilterScope) -> String {
        switch (self, scope) {
        case (.running, .thisPage): hotbarText("Nothing running on this page")
        case (.running, .allPages): hotbarText("Nothing running")
        case (.recentlyUsed, .thisPage): hotbarText("Nothing used in 7 days on this page")
        case (.recentlyUsed, .allPages): hotbarText("Nothing used in 7 days")
        case (.notUsed, .thisPage): hotbarText("Everything used in 30 days on this page")
        case (.notUsed, .allPages): hotbarText("Everything used in 30 days")
        case let (.category(name), .thisPage): hotbarText("No %@ apps on this page", name)
        case let (.category(name), .allPages): hotbarText("No %@ apps", name)
        }
    }

    func keeps(_ facts: AppFacts, now: Date) -> Bool {
        switch self {
        case .running: return facts.running
        case .recentlyUsed:
            guard let used = facts.lastUsed else { return false }
            return used >= now.addingTimeInterval(-Double(Self.recentDays) * 86400)
        case .notUsed:
            guard let used = facts.lastUsed else { return true }
            return used < now.addingTimeInterval(-Double(Self.unusedDays) * 86400)
        case let .category(name): return (facts.category ?? AppCategory.other) == name
        }
    }
}

/// Where a filter looks. Remembered between opens (Paper note 14–16, Exit).
public enum FilterScope: String, Hashable, Codable, Sendable {
    case thisPage, allPages

    func pages(_ pages: [Page], current: PageID) -> [Page] {
        self == .allPages ? pages : pages.filter { $0.id == current }
    }
}

/// The search text and the filter, which apply together (DESIGN.md, Filter).
public struct ShelfQuery: Hashable, Sendable {
    public var text: String
    public var filter: ShelfFilter?
    public var scope: FilterScope

    public init(text: String = "", filter: ShelfFilter? = nil, scope: FilterScope = .thisPage) {
        self.text = text
        self.filter = filter
        self.scope = scope
    }

    public var hasText: Bool { !text.allSatisfy(\.isWhitespace) }

    /// Search alone looks at every page; a filter, with or without search, looks where its scope says.
    func pages(_ pages: [Page], current: PageID) -> [Page] {
        filter == nil ? pages : scope.pages(pages, current: current)
    }
}

public struct ResultSection: Hashable, Sendable {
    public let page: PageID
    public let apps: [AppRef]
}

/// What the shelf shows for a query.
public enum ShelfResults: Hashable, Sendable {
    /// No search and no filter: the shelf's own pages.
    case page
    /// Search: matches grouped under their page's title, in page order (Paper 4).
    case search([ResultSection])
    /// A filter without search: one flat grid (Paper 14c).
    case filtered([AppRef])

    /// Every result in the order it shows; 1 to 9 open the first nine.
    public var numbered: [AppRef] {
        switch self {
        case .page: []
        case let .search(sections): sections.flatMap(\.apps)
        case let .filtered(apps): apps
        }
    }

    /// Runs a query over the library. Each app shows once, under the first page that holds it, and apps that aren't on
    /// disk never show. A filter keeps page order, except Recently Used (newest first) and Not Used (oldest first, never
    /// opened before any date). `facts` is keyed by app path; an app without facts is matched by its file name.
    public static func of(_ query: ShelfQuery, pages: [Page], current: PageID, facts: [String: AppFacts], now: Date) -> ShelfResults {
        guard query.hasText || query.filter != nil else { return .page }
        let fact = { (app: AppRef) in facts[app.path] ?? AppFacts(path: app.path) }
        var seen: Set<String> = []
        var candidates: [(page: PageID, app: AppRef)] = []
        for page in query.pages(pages, current: current) {
            for app in page.items where seen.insert(app.path).inserted {
                let f = fact(app)
                guard !f.missing, query.filter?.keeps(f, now: now) ?? true else { continue }
                candidates.append((page.id, app))
            }
        }
        let found = matches(query.text, candidates) { fact($0.app).name }
        if query.hasText {
            var sections: [ResultSection] = []
            for (page, app) in found {
                if sections.last?.page == page {
                    sections[sections.count - 1] = ResultSection(page: page, apps: sections[sections.count - 1].apps + [app])
                } else {
                    sections.append(ResultSection(page: page, apps: [app]))
                }
            }
            return .search(sections)
        }
        var apps = found.map(\.app)
        switch query.filter {
        case .recentlyUsed:
            apps = stable(apps) { (fact($0).lastUsed ?? .distantPast) > (fact($1).lastUsed ?? .distantPast) }
        case .notUsed:
            apps = stable(apps) { (fact($0).lastUsed ?? .distantPast) < (fact($1).lastUsed ?? .distantPast) }
        default:
            break
        }
        return .filtered(apps)
    }

    /// The categories the Category submenu lists: those of the apps in scope that are on disk, by name, Other last.
    public static func categories(pages: [Page], current: PageID, scope: FilterScope, facts: [String: AppFacts]) -> [String] {
        let names = Set(scope.pages(pages, current: current).flatMap(\.items).compactMap { app -> String? in
            let f = facts[app.path] ?? AppFacts(path: app.path)
            return f.missing ? nil : f.category ?? AppCategory.other
        })
        return names.sorted { a, b in
            if (a == AppCategory.other) != (b == AppCategory.other) { return b == AppCategory.other }
            return a.localizedStandardCompare(b) == .orderedAscending
        }
    }

    private static func stable(_ apps: [AppRef], by before: (AppRef, AppRef) -> Bool) -> [AppRef] {
        apps.enumerated().sorted { a, b in
            if before(a.element, b.element) { return true }
            if before(b.element, a.element) { return false }
            return a.offset < b.offset
        }.map(\.element)
    }
}

/// Apple's app categories (`LSApplicationCategoryType`) by the names the App Store shows.
public enum AppCategory {
    public static let other = hotbarText("Other")

    static let names: [String: String] = [
        "business": "Business", "developer-tools": "Developer Tools", "education": "Education",
        "entertainment": "Entertainment", "finance": "Finance", "games": "Games", "graphics-design": "Graphics & Design",
        "healthcare-fitness": "Health & Fitness", "lifestyle": "Lifestyle", "medical": "Medical", "music": "Music",
        "news": "News", "photography": "Photography", "productivity": "Productivity", "reference": "Reference",
        "social-networking": "Social Networking", "sports": "Sports", "travel": "Travel", "utilities": "Utilities",
        "video": "Video", "weather": "Weather",
    ].mapValues { hotbarText($0) }

    /// "public.app-category.developer-tools" is "Developer Tools"; game subcategories are Games; anything else is nil.
    public static func name(forType type: String?) -> String? {
        guard let type, type.hasPrefix("public.app-category.") else { return nil }
        let key = String(type.dropFirst("public.app-category.".count))
        if key.hasSuffix("-games") { return names["games"] }
        return names[key]
    }
}

/// Keyboard focus on a grid of `count` cells, `columns` wide (Paper 14e). The first arrow, or one from a cell off the
/// grid, lands on the first cell; moves stop at the edges, and down from a row above a short last row lands on the last
/// cell.
public enum GridFocus {
    public enum Arrow: Hashable, Sendable {
        case left, right, up, down
    }

    public static func move(_ from: Int?, _ arrow: Arrow, count: Int, columns: Int = ShelfLayout.columns) -> Int? {
        guard count > 0 else { return nil }
        guard let from, (0..<count).contains(from) else { return 0 }
        switch arrow {
        case .left: return max(from - 1, 0)
        case .right: return min(from + 1, count - 1)
        case .up: return from - columns >= 0 ? from - columns : from
        case .down:
            if from + columns < count { return from + columns }
            return from / columns < (count - 1) / columns ? count - 1 : from
        }
    }
}
