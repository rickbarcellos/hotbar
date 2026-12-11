import AppKit
import HotbarCore

/// A search or filter on the open shelf. It ends when the shelf closes; only the filter's scope is remembered
/// (Paper note 14–16, Exit).
struct SearchSession {
    var query = ShelfQuery()
    var searching = false
    var running: Set<String>?
    var facts: [String: ShelfFacts]?
    var factsTask: Task<Void, Never>?
    var macApps: [MacApp] = []
    var macRequest: (text: String, id: UUID)?
    var filterMenuOpen = false

    var isActive: Bool { searching || query.filter != nil }

    var filterReady: Bool {
        switch query.filter {
        case nil: true
        case .running: running != nil
        default: facts != nil
        }
    }
}

/// Search and filter (DESIGN.md, Filter, No results; architecture.md, Features): the session, its facts and the
/// Spotlight query for apps on this Mac, with the state log's search, filter and focus lines. Nothing here runs on the
/// open or flip path.
extension ShelfController {
    /// Esc closes the popover, then the search, then the filter, then the shelf.
    func escape() {
        if popoverShown {
            dismissPopover()
        } else if session.searching {
            closeSearch("esc")
        } else if session.query.filter != nil {
            clearFilter("esc")
        } else {
            dismiss(.esc)
        }
    }

    /// The field opened or its text changed. Deleting the last letter closes the search.
    func searchChanged(_ text: String) {
        guard session.searching else {
            session.searching = true
            session.query.text = text
            refreshResults()
            if session.query.hasText { logSearch() }
            return
        }
        let old = session.query
        guard text != old.text else { return }
        session.query.text = text
        if !session.query.hasText, old.hasText { return closeSearch("clear") }
        refreshResults()
        logSearch()
    }

    func closeSearch(_ reason: String) {
        session.searching = false
        session.query.text = ""
        stopMacSearch()
        stateLog?.record(.searchClosed, reason: reason)
        refreshResults()
    }

    func clearFilter(_ reason: String) {
        guard session.query.filter != nil else { return }
        session.query.filter = nil
        stateLog?.record(.filterCleared, reason: reason)
        refreshResults()
    }

    func pickFilter(_ filter: ShelfFilter?) {
        guard filter != session.query.filter else { return }
        guard filter != nil else { return clearFilter("menu") }
        session.query.filter = filter
        refreshResults()
        logFilter()
    }

    func pickScope(_ scope: FilterScope) {
        guard scope != session.query.scope else { return }
        session.query.scope = scope
        guard session.query.filter != nil else { return }
        refreshResults()
        logFilter()
    }

    /// Closing the shelf clears both, with the reason close.
    func endSession() {
        guard session.isActive || session.factsTask != nil || session.facts != nil else { return }
        if session.searching { stateLog?.record(.searchClosed, reason: "close") }
        if session.query.filter != nil { stateLog?.record(.filterCleared, reason: "close") }
        session.factsTask?.cancel()
        stopMacSearch()
        session = SearchSession(query: ShelfQuery(scope: session.query.scope))
        setAskHidden(false)
        view.show(nil)
    }

    /// ⌘F or the filter button. Facts start loading as the menu opens and fill it in when they land.
    func openFilterMenu() {
        loadFacts()
        session.filterMenuOpen = true
        view.popUpFilterMenu(filter: session.query.filter, scope: session.query.scope, categories: categories, datesKnown: datesKnown)
        session.filterMenuOpen = false
    }

    /// Add to <page>: the app joins the committed page and shows up in the search it was found by.
    func addFromMac(_ app: MacApp) {
        apply([.addApp(app.app, page: pages[lastPageIndex].id)], reason: nil)
        if session.searching { logSearch() }
    }

    /// Redraws the shelf for the session: the plain page with none.
    func refreshResults() {
        setAskHidden(session.searching)
        guard session.isActive else { return view.show(nil) }
        let results = currentResults
        if case let .search(sections) = results, sections.isEmpty, session.filterReady {
            searchMac()
        } else {
            stopMacSearch()
        }
        view.show(ShelfView.Display(searching: session.searching, filter: session.query.filter, scope: session.query.scope,
                                    results: results, macApps: session.macApps))
    }

    private var currentResults: ShelfResults {
        guard session.query.hasText || session.query.filter != nil else { return .page }
        return ShelfResults.of(session.query, pages: pages, current: pages[lastPageIndex].id,
                               facts: currentFacts(filtered: session.query.filter != nil), now: Date())
    }

    private func currentFacts(filtered: Bool) -> [String: AppFacts] {
        allApps.reduce(into: [:]) { facts, app in
            var fact = AppFacts(name: view.name(of: app), missing: view.missing[app.path] != nil)
            if filtered {
                let metadata = session.facts?[app.path]
                fact.running = session.running?.contains(app.bundleID) == true
                fact.lastUsed = metadata?.lastUsed
                fact.category = metadata?.category
            }
            facts[app.path] = fact
        }
    }

    private var categories: [String] {
        ShelfResults.categories(pages: pages, current: pages[lastPageIndex].id, scope: session.query.scope, facts: currentFacts(filtered: true))
    }

    /// Unknown until the facts land; then whether Spotlight has any last-used date at all.
    private var datesKnown: Bool {
        session.facts.map { $0.values.contains { $0.lastUsed != nil } } ?? true
    }

    private func loadFacts() {
        guard session.facts == nil, session.factsTask == nil else { return }
        let apps = allApps
        session.factsTask = Task { [weak self] in
            guard !Task.isCancelled else { return }
#if HOTBAR_ICON_BENCH
            QueryProbe.snapshots += 1
            let snap = MachTime.absoluteNs()
#endif
            let running = await ShelfFacts.runningBundleIDs()
            guard !Task.isCancelled, let self else { return }
            session.running = running
#if HOTBAR_ICON_BENCH
            QueryProbe.snapshot = MachTime.absoluteNs() - snap
            QueryProbe.runningReady = MachTime.absoluteNs()
#endif
            if session.query.filter == .running {
                refreshResults()
                logFilter()
            }
            let facts = await ShelfFacts.read(apps)
            guard !Task.isCancelled else { return }
            session.factsTask = nil
            session.facts = facts
#if HOTBAR_ICON_BENCH
            QueryProbe.factsReady = MachTime.absoluteNs()
            QueryProbe.paths = facts.count
#endif
            if session.filterMenuOpen {
                view.updateFilterMenu(categories: categories, datesKnown: datesKnown, filter: session.query.filter)
            }
            guard let filter = session.query.filter, filter != .running else { return }
            refreshResults()
            logFilter()
        }
    }

    /// No matches in Hotbar: Spotlight looks for apps on this Mac, once per text.
    private func searchMac() {
        let text = session.query.text
        guard text != session.macRequest?.text else { return }
        let id = UUID()
        session.macRequest = (text, id)
#if HOTBAR_ICON_BENCH
        QueryProbe.fallbacks += 1
#endif
        session.macApps = []
        let excluding = Set(allApps.map(\.path))
        let scale = NSScreen.screens.map(\.backingScaleFactor).max() ?? 2
        macSearch.search(text, excluding: excluding, limit: 6, scale: scale) { [weak self] apps in
            guard let self, session.macRequest?.id == id else { return }
            session.macApps = apps
            refreshResults()
        }
    }

    private func stopMacSearch() {
        guard session.macRequest != nil else { return }
        session.macRequest = nil
        session.macApps = []
        macSearch.stop()
    }

    private func logSearch() {
        stateLog?.record(.search, reason: session.query.text, index: currentResults.numbered.count)
    }

    private func logFilter() {
        guard let filter = session.query.filter, session.filterReady else { return }
        let scope = session.query.scope == .thisPage ? "this_page" : "all_pages"
        stateLog?.record(.filter, reason: "\(filter.logName)/\(scope)", index: currentResults.numbered.count)
    }
}

extension ShelfFilter {
    /// The filter line's name: running, recently_used, not_used or category:<Name>.
    var logName: String {
        switch self {
        case .running: "running"
        case .recentlyUsed: "recently_used"
        case .notUsed: "not_used"
        case let .category(name): "category:\(name)"
        }
    }
}
