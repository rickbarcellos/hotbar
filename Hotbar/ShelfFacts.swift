import AppKit
import CoreServices
import HotbarCore

/// What the filter and search know about the shelf's apps, read when the filter menu opens or a search starts, never
/// on the open path (Paper note 14–16, Data): Running from NSWorkspace, last used from Spotlight, the category from the
/// app's Info.plist. No permission is needed.
nonisolated enum ShelfFacts {
    /// `names` and `missing` are what the shelf already knows; `running` holds the running apps' bundle IDs.
    @concurrent
    static func read(_ apps: [AppRef], names: [String: String], missing: Set<String>, running: Set<String>) async -> [String: AppFacts] {
        var facts: [String: AppFacts] = [:]
        for app in apps {
            let path = app.path
            var lastUsed: Date?
            if let item = MDItemCreate(kCFAllocatorDefault, path as CFString) {
                lastUsed = MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date
            }
            let info = NSDictionary(contentsOf: URL(fileURLWithPath: path).appendingPathComponent("Contents/Info.plist"))
            let category = AppCategory.name(forType: info?["LSApplicationCategoryType"] as? String)
            facts[path] = AppFacts(name: names[path] ?? AppFacts(path: path).name, running: running.contains(app.bundleID),
                                   lastUsed: lastUsed, category: category, missing: missing.contains(path))
        }
        return facts
    }
}

/// A Spotlight query for application bundles whose display name holds every word of the search, run on its own queue
/// and restarted on every change of the text (Paper 15, On this Mac).
nonisolated final class MacAppSearch: @unchecked Sendable {
    private let queue: OperationQueue
    /// Touched only on `queue`.
    private var query: NSMetadataQuery?
    private var observer: (any NSObjectProtocol)?
    private var generation = 0

    init() {
        queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .userInitiated
    }

    /// Calls `found` on the main actor with up to `limit` apps, those whose name starts with the text first. Paths in
    /// `excluding` are already in Hotbar.
    func search(_ text: String, excluding: Set<String>, limit: Int, scale: CGFloat, found: @escaping @MainActor @Sendable ([MacApp]) -> Void) {
        queue.addOperation { [self] in
            stopQuery()
            generation += 1
            let words = text.split(whereSeparator: \.isWhitespace).map(String.init)
            guard !words.isEmpty else { return }
            let current = generation
            nonisolated(unsafe) let query = NSMetadataQuery()
            query.operationQueue = queue
            query.searchScopes = [NSMetadataQueryLocalComputerScope]
            query.predicate = NSCompoundPredicate(andPredicateWithSubpredicates:
                [NSPredicate(format: "kMDItemContentType == 'com.apple.application-bundle'")] +
                words.map { NSPredicate(format: "kMDItemDisplayName LIKE[cd] %@", "*\($0)*") })
            observer = NotificationCenter.default.addObserver(forName: .NSMetadataQueryDidFinishGathering, object: query, queue: queue) {
                [weak self] _ in
                guard let self, current == generation else { return }
                query.disableUpdates()
                let paths = (0..<query.resultCount).compactMap { (query.result(at: $0) as? NSMetadataItem)?.value(forAttribute: NSMetadataItemPathKey) as? String }
                stopQuery()
                let apps = Self.apps(paths, text: text, excluding: excluding, limit: limit, scale: scale)
                Task { @MainActor in found(apps) }
            }
            query.start()
            self.query = query
        }
    }

    func stop() {
        queue.addOperation { [self] in
            generation += 1
            stopQuery()
        }
    }

    private func stopQuery() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        query?.stop()
        query = nil
    }

    private static func apps(_ paths: [String], text: String, excluding: Set<String>, limit: Int, scale: CGFloat) -> [MacApp] {
        let folded = text.trimmingCharacters(in: .whitespaces).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        var seen: Set<String> = []
        let named = paths.compactMap { path -> (path: String, name: String)? in
            guard !excluding.contains(path), seen.insert(path).inserted else { return nil }
            let name = FileManager.default.displayName(atPath: path)
            return (path, name.hasSuffix(".app") ? String(name.dropLast(4)) : name)
        }
        let sorted = named.sorted { a, b in
            let aStarts = a.name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).hasPrefix(folded)
            let bStarts = b.name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).hasPrefix(folded)
            if aStarts != bStarts { return aStarts }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
        return sorted.prefix(limit).map { entry in
            MacApp(path: entry.path, bundleID: Bundle(path: entry.path)?.bundleIdentifier ?? "", name: entry.name,
                   icon: icon(entry.path, scale: scale))
        }
    }

    /// The app's icon at 32 pt, rasterized here so the shelf never decodes one.
    private static func icon(_ path: String, scale: CGFloat) -> CGImage? {
        let image = NSWorkspace.shared.icon(forFile: path)
        var rect = NSRect(x: 0, y: 0, width: 32 * scale, height: 32 * scale)
        return image.cgImage(forProposedRect: &rect, context: nil, hints: nil)
    }
}
