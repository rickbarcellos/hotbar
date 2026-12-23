import Foundation

/// Pages being arranged before they're written: the one owner of the pages, the page shown and what Undo takes back.
/// Every edit goes through `Library.apply`, so a full page or a repeat is refused, and each returns whether it changed
/// anything.
public struct PageArrangement: Hashable, Sendable {
    public enum Change: Hashable, Sendable {
        case reordered(AppRef)
        case moved(AppRef, to: String)
        case removed(AppRef)
        case added(AppRef)
        /// The title the page had.
        case renamed(String)
        case addedPage
        case removedPage(String)
    }

    private struct Step: Hashable, Sendable {
        let library: Library
        let selected: PageID
        let change: Change
    }

    private var library: Library
    public private(set) var selected: PageID
    /// What's typed over the shown page's title, nil when it isn't being named. Any edit, or leaving the page, keeps it
    /// first; nil drops it.
    public var typedName: String?
    private var past: [Step] = []

    public init(pages: [Page]) throws(EditError) {
        library = try Library(pages: pages)
        selected = pages[0].id
    }

    /// Never empty.
    public var pages: [Page] { library.pages }

    /// The page shown.
    public var page: Page { library.page(selected) ?? library.pages[0] }

    /// What Undo takes back.
    public var lastChange: Change? { past.last?.change }

    public mutating func select(_ id: PageID) {
        finishNaming()
        if library.page(id) != nil { selected = id }
    }

    // MARK: Pages

    public mutating func startNaming() {
        typedName = page.title
    }

    /// Keeps the typed name. An empty one leaves the title as it was.
    @discardableResult public mutating func finishNaming() -> Bool {
        guard let typedName else { return false }
        self.typedName = nil
        return rename(typedName)
    }

    @discardableResult public mutating func rename(_ title: String) -> Bool {
        typedName = nil
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != page.title else { return false }
        return edit(.renamed(page.title), [.renamePage(selected, title: trimmed)])
    }

    /// A new page at the end, shown and ready to name.
    public mutating func addPage() {
        finishNaming()
        let page = Page.added()
        if edit(.addedPage, [.addPage(page)], showing: page.id) { startNaming() }
    }

    /// Removes the page shown and shows the next one, or the one before the last. The only page stays.
    @discardableResult public mutating func removePage() -> Bool {
        finishNaming()
        guard pages.count > 1, let index = pages.firstIndex(where: { $0.id == selected }) else { return false }
        let neighbor = pages[index + 1 < pages.count ? index + 1 : index - 1]
        return edit(.removedPage(page.title), [.removePage(selected)], showing: neighbor.id)
    }

    // MARK: Apps on the page shown

    /// Drops the app on a cell by the shelf's own rule: that cell, or the end for one past the last app.
    @discardableResult public mutating func drop(_ app: AppRef, at cell: Int) -> Bool {
        finishNaming()
        guard case let .apply(edits) = outcome(of: app, at: .cell(cell)) else { return false }
        return edit(.reordered(app), edits)
    }

    /// Moves the app to the end of another page.
    @discardableResult public mutating func move(_ app: AppRef, to id: PageID) -> Bool {
        finishNaming()
        guard id != selected, let target = library.page(id) else { return false }
        return edit(.moved(app, to: target.title), [.moveApp(app, from: selected, to: id, at: target.items.count)])
    }

    @discardableResult public mutating func add(_ app: AppRef) -> Bool {
        finishNaming()
        return edit(.added(app), [.addApp(app, page: selected)])
    }

    @discardableResult public mutating func remove(_ app: AppRef) -> Bool {
        finishNaming()
        return edit(.removed(app), [.removeApp(app, page: selected)])
    }

    /// The cells while `app` is dragged over `cell`, nil marking the gap it would drop into, or over none, which only
    /// takes it out.
    public func preview(moving app: AppRef, over cell: Int?) -> [AppRef?] {
        let zone: DragZone = cell.map { .cell($0) } ?? .outside
        return library.dropPreview(of: .shelf(app, page: selected), at: zone, on: page, outcome: outcome(of: app, at: zone))
    }

    private func outcome(of app: AppRef, at zone: DragZone) -> DropOutcome {
        library.dropOutcome(of: .shelf(app, page: selected), at: zone, on: selected, writable: true)
    }

    // MARK: Undo

    /// Takes back one change and shows the page it was made on.
    @discardableResult public mutating func undo() -> Bool {
        finishNaming()
        guard let step = past.popLast() else { return false }
        library = step.library
        selected = step.selected
        return true
    }

    private mutating func edit(_ change: Change, _ edits: [Edit], showing next: PageID? = nil) -> Bool {
        var trial = library
        guard (try? edits.forEach { try trial.apply($0) }) != nil else { return false }
        past.append(Step(library: library, selected: selected, change: change))
        library = trial
        selected = next ?? selected
        return true
    }
}

/// Stored as the pages and the one shown: what Undo takes back and a half-typed name don't outlive a quit.
extension PageArrangement: Codable {
    private enum CodingKeys: String, CodingKey {
        case pages, selected
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(pages: values.decode([Page].self, forKey: .pages))
        select(try values.decode(PageID.self, forKey: .selected))
    }

    public func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(pages, forKey: .pages)
        try values.encode(selected, forKey: .selected)
    }
}
