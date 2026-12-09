import AppKit
import HotbarCore

/// The shelf's search, filter and results (DESIGN.md, Filter and No results; Paper 4, 14b–e, 15): the header changes
/// mode, the page strip's title, tiles and dots hide while results show, and the results view draws them. None of this
/// runs on the open or flip path; closing the shelf puts the plain page back.
extension ShelfView {
    var showsResults: Bool { !resultsView.isHidden }

    /// Shows a search or filter, or the plain page for nil. Only what changed is redrawn.
    func show(_ display: Display?, force: Bool = false) {
        guard display != nil || self.display != nil || force else { return }
        let old = self.display
        self.display = display
        let results = display?.results ?? .page
        let accent = pages[strip.page].accent
        header.show(searching: display?.searching ?? false, filter: display?.filter, count: results.numbered.count, accent: accent)
        strip.setTitleHidden(display != nil && (display?.searching == true || display?.filter != nil))
        let body = results != .page
        strip.setPageHidden(body)
        pageBadgeLayers.forEach { $0.isHidden = body }
        resultsView.isHidden = !body
        if display?.searching != true, let editor = header.field.currentEditor(), window?.firstResponder === editor {
            window?.makeFirstResponder(self)
        }
        if display != nil { hidePageFocus() }
        guard body else { return }
        if force || old?.results != results || old?.macApps != display?.macApps || old?.scope != display?.scope {
            if old?.results != results { resultsPage = 0 }
            renderResults()
        }
    }

    /// The search field opens with `text` and takes keys.
    func beginSearch(_ text: String) {
        onEvent?(.search(text))
        header.focusField(text)
    }

    func wireHeader() {
        header.onAction = { [weak self] action in
            guard let self else { return }
            switch action {
            case .search: beginSearch("")
            case .filter: onEvent?(.filterMenu)
            case .settings: onEvent?(.settings)
            case .clearFilter: onEvent?(.clearFilter)
            case let .text(text): onEvent?(.search(text))
            }
        }
        resultsView.onAdd = { [weak self] app in self?.onEvent?(.addMacApp(app)) }
        resultsView.onAllPages = { [weak self] in self?.onEvent?(.allPages) }
    }

    /// The filter's grid holds one shelf of results.
    var gridCapacity: Int { layout.rows * ShelfLayout.columns }

    private func renderResults() {
        guard let display else { return }
        let content: ShelfResultsView.Content
        switch display.results {
        case .page:
            return
        case let .search(sections) where sections.isEmpty:
            content = .noMatches(display.macApps, page: pages[strip.page].title)
        case let .search(sections):
            content = .sections(sections.map { .init(title: library.page($0.page)?.title ?? "", apps: $0.apps) })
        case let .filtered(apps) where apps.isEmpty:
            content = .empty(display.filter?.emptyLine(display.scope) ?? "", allPages: display.scope == .thisPage)
        case let .filtered(apps):
            let pages = max(1, (apps.count + gridCapacity - 1) / gridCapacity)
            resultsPage = min(resultsPage, pages - 1)
            let start = resultsPage * gridCapacity
            content = .grid(Array(apps[start..<min(start + gridCapacity, apps.count)]))
        }
        resultsView.render(content, layout: layout, icon: { [icons] in icons[$0]?.plain }, scale: iconScale, name: { [unowned self] in name(of: $0) },
                           accent: pages[strip.page].accent, badges: numberKeys)
        var sections: [ShelfResultsView.Section]?
        if case let .sections(shown) = content { sections = shown }
        resultsView.buildAccessibility(sections: sections, name: { [unowned self] in name(of: $0) }, open: { [weak self] index in
            guard let self, index < resultsView.shown.count else { return }
            onEvent?(.openResult(resultsView.shown[index], reason: "click"))
        }, openRow: { [weak self] index in
            guard let self, index < resultsView.rows.count else { return }
            onEvent?(.openMacApp(resultsView.rows[index], reason: "click"))
        })
    }

    /// The filter's grid pages: a wheel notch or a trackpad swipe moves one shelf of results, at once.
    func scrollResults(_ event: NSEvent) {
        guard case let .filtered(apps) = display?.results, apps.count > gridCapacity else { return }
        let step: Int
        switch event.phase {
        case .ended:
            step = (resultsSwipe ?? 0) > 0 ? -1 : (resultsSwipe ?? 0) < 0 ? 1 : 0
            resultsSwipe = nil
        case .began, .changed:
            resultsSwipe = (resultsSwipe ?? 0) + event.scrollingDeltaY
            return
        case []:
            step = event.scrollingDeltaY > 0 ? -1 : event.scrollingDeltaY < 0 ? 1 : 0
        default:
            return
        }
        turnResults(step)
    }

    /// Moves the filter's grid one shelf of results; returns whether it moved.
    @discardableResult
    func turnResults(_ step: Int) -> Bool {
        guard step != 0, case let .filtered(apps) = display?.results else { return false }
        let pages = (apps.count + gridCapacity - 1) / gridCapacity
        let target = resultsPage + step
        guard (0..<pages).contains(target) else { return false }
        resultsPage = target
        renderResults()
        return true
    }

    // MARK: Pointer on results

    func resultsDown(at point: NSPoint) {
        let local = resultsView.convert(point, from: self)
        resultsView.hideRing()
        if resultsView.showsRows {
            guard let row = resultsView.row(at: local) else { return }
            resultsPress = .row(row)
            resultsView.setHighlight(row, ring: false)
        } else if let tile = resultsView.tile(at: local) {
            resultsPress = .tile(tile)
            if case .sections = resultsView.content { resultsView.setHighlight(tile, ring: false) }
        }
    }

    func resultsUp(at point: NSPoint, pressed: ResultsPress) {
        let local = resultsView.convert(point, from: self)
        switch pressed {
        case let .tile(index):
            guard resultsView.tile(at: local) == index, index < resultsView.shown.count else { return }
            onEvent?(.openResult(resultsView.shown[index], reason: "click"))
        case let .row(index):
            guard resultsView.row(at: local) == index, index < resultsView.rows.count else { return }
            onEvent?(.openMacApp(resultsView.rows[index], reason: "click"))
        }
    }

    // MARK: Filter menu

    /// The system menu under the filter button, like the page menu (Paper 14b): All Apps, the filters, Category ›, then
    /// This Page / All Pages. `datesKnown` false greys the two that need Spotlight's dates.
    func popUpFilterMenu(filter: ShelfFilter?, scope: FilterScope, categories: [String], datesKnown: Bool) {
        filterMenu.appearance = NSAppearance(named: .darkAqua)
        filterMenu.autoenablesItems = false
        filterMenu.removeAllItems()
        let all = filterItem("All Apps", tag: 0, on: filter == nil)
        filterMenu.addItem(all)
        filterMenu.addItem(.separator())
        filterMenu.addItem(filterItem(ShelfFilter.running.name, tag: 1, on: filter == .running))
        filterMenu.addItem(filterItem(ShelfFilter.recentlyUsed.name, tag: 2, on: filter == .recentlyUsed))
        filterMenu.addItem(filterItem(ShelfFilter.notUsed.name, tag: 3, on: filter == .notUsed))
        let category = NSMenuItem(title: "Category", action: nil, keyEquivalent: "")
        category.submenu = NSMenu()
        filterMenu.addItem(category)
        filterMenu.addItem(.separator())
        filterMenu.addItem(filterItem("This Page", tag: 200, on: scope == .thisPage))
        filterMenu.addItem(filterItem("All Pages", tag: 201, on: scope == .allPages))
        updateFilterMenu(categories: categories, datesKnown: datesKnown, filter: filter)
        header.setFilterHighlight(true)
        let button = header.filterButton.frame
        filterMenu.popUp(positioning: nil, at: NSPoint(x: button.minX, y: button.minY - 4), in: header)
        header.setFilterHighlight(false)
    }

    /// Facts that land while the menu is open fill the Category submenu and settle the date filters.
    func updateFilterMenu(categories: [String], datesKnown: Bool, filter: ShelfFilter?) {
        filterCategories = categories
        filterMenu.item(withTag: 2)?.isEnabled = datesKnown
        filterMenu.item(withTag: 3)?.isEnabled = datesKnown
        guard let submenu = filterMenu.items.first(where: { $0.submenu != nil })?.submenu else { return }
        submenu.appearance = NSAppearance(named: .darkAqua)
        submenu.autoenablesItems = false
        submenu.removeAllItems()
        for (index, name) in categories.enumerated() {
            submenu.addItem(filterItem(name, tag: 100 + index, on: filter == .category(name)))
        }
        filterMenu.items.first { $0.submenu != nil }?.isEnabled = !categories.isEmpty
    }

    private func filterItem(_ title: String, tag: Int, on: Bool) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: #selector(pickFilterItem(_:)), keyEquivalent: "")
        item.target = self
        item.tag = tag
        item.state = on ? .on : .off
        return item
    }

    @objc private func pickFilterItem(_ item: NSMenuItem) {
        switch item.tag {
        case 0: onEvent?(.filterPicked(nil))
        case 1: onEvent?(.filterPicked(.running))
        case 2: onEvent?(.filterPicked(.recentlyUsed))
        case 3: onEvent?(.filterPicked(.notUsed))
        case 200: onEvent?(.scopePicked(.thisPage))
        case 201: onEvent?(.scopePicked(.allPages))
        case let tag where tag >= 100 && tag - 100 < filterCategories.count: onEvent?(.filterPicked(.category(filterCategories[tag - 100])))
        default: break
        }
    }

    // MARK: Plain-shelf badges

    /// Behind `pageBadges`: a badge on each page's first nine cells, built with the page and carried by the strip, so a
    /// flip or an open moves nothing new.
    func refreshPageBadges() {
        guard Self.pageBadges else { return }
        pageBadgeLayers.forEach { $0.removeFromSuperlayer() }
        pageBadgeLayers = []
        guard numberKeys else { return }
        for (index, page) in pages.enumerated() {
            let host = strip.pageLayer(index)
            for cell in 0..<min(9, page.items.count) {
                let box = layout.cell(cell).offsetBy(dx: -layout.viewport.minX, dy: -layout.viewport.minY)
                let badge = ShelfResultsView.badge(cell + 1, at: CGPoint(x: box.minX + 18, y: box.maxY - 14 - 18), accent: page.accent, scale: iconScale)
                host.addSublayer(badge)
                pageBadgeLayers.append(badge)
            }
        }
    }
}
