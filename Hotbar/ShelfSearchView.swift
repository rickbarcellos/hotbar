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
        if heldDigit?.onPage == true || results == .page || !numberKeys { setHeldDigit(nil) }
        let accent = pages[strip.page].accent
        header.show(searching: display?.searching ?? false, filter: display?.filter, count: results.numbered.count, accent: accent)
        strip.setTitleHidden(display != nil && (display?.searching == true || display?.filter != nil))
        let body = results != .page
        if body && !showsResults { update { $0 = GridPointer() } }
        strip.setPageHidden(body)
        resultsView.isHidden = !body
        if display?.searching != true, let editor = header.field.currentEditor(), window?.firstResponder === editor {
            window?.makeFirstResponder(self)
        }
        if display != nil { hidePageFocus() }
        guard body else { return removeResultsStrip() }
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

    /// Draws the results. A filter's pages go on their own strip, rebuilt unless `rebuildingStrip` is false because only
    /// the page changed; the results view keeps the shown page's cells for the ring, clicks and VoiceOver.
    private func renderResults(rebuildingStrip: Bool = true) {
        guard let display else { return }
        let content: ShelfResultsView.Content
        var filterPages: [[AppRef]]?
        switch display.results {
        case .page:
            return
        case let .search(sections) where sections.isEmpty:
            content = .noMatches(display.macApps, page: pages[strip.page].title, full: pages[strip.page].items.count >= Page.capacity)
        case let .search(sections):
            content = .sections(sections.map { .init(title: library.page($0.page)?.title ?? "", apps: $0.apps) })
        case let .filtered(apps) where apps.isEmpty:
            content = .empty(display.filter?.emptyLine(display.scope) ?? "", allPages: display.scope == .thisPage)
        case let .filtered(apps):
            let shelves = stride(from: 0, to: apps.count, by: gridCapacity).map { Array(apps[$0..<min($0 + gridCapacity, apps.count)]) }
            resultsPage = min(resultsPage, shelves.count - 1)
            filterPages = shelves
            content = .grid(shelves[resultsPage])
        }
        if let filterPages {
            if rebuildingStrip || resultsStrip == nil { buildResultsStrip(filterPages) }
        } else {
            removeResultsStrip()
        }
        let previous = resultsView.shown
        resultsView.render(content, layout: layout, icon: { [icons] in icons[$0]?.plain }, scale: iconScale, name: { [unowned self] in name(of: $0) },
                           accent: pages[strip.page].accent, badges: numberKeys)
        if let held = heldDigit {
            let index = held.index
            if index >= previous.count || index >= resultsView.shown.count || previous[index] != resultsView.shown[index] {
                setHeldDigit(nil)
            } else if case .sections = content {
                resultsView.setHighlight(index, ring: false)
            }
        }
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

    // MARK: Filter pages

    /// The filter's pages of one shelf each, on a strip of their own with its dots, so the trackpad and the wheel turn
    /// them with the shelf's springs (Paper 20h). Built when the results change, never on the open or flip path.
    private func buildResultsStrip(_ pages: [[AppRef]]) {
        removeResultsStrip()
        let strip = PageStrip(pages: pages.map { Page(title: "", items: $0) }, layout: layout, on: resultsView.filterStage, placeholder: Self.placeholder)
        strip.setTitleHidden(true)
        strip.host = self
        strip.onCommit = { [weak self] page, _, _ in self?.resultsTurned(to: page) }
        strip.show(resultsPage)
        resultsStrip = (strip, pages)
        fillResultsStrip()
    }

    func removeResultsStrip() {
        guard resultsStrip != nil else { return }
        resultsView.filterStage.sublayers?.forEach { $0.removeFromSuperlayer() }
        resultsStrip = nil
    }

    /// The filter's tiles show the shelf's icons, and pick up ones that land later.
    func fillResultsStrip() {
        guard let (strip, pages) = resultsStrip else { return }
        for (page, apps) in pages.enumerated() {
            for (tile, app) in zip(strip.tiles[page], apps) {
                guard let icon = icons[app.path]?.plain else { continue }
                tile.contentsScale = iconScale
                tile.contents = icon
            }
        }
    }

    /// A trackpad flip or a wheel notch committed another page of results.
    private func resultsTurned(to page: Int) {
        resultsPage = page
        hideFocus()
        renderResults(rebuildingStrip: false)
    }

    /// Page Up/Down: the filter's next or previous page at once. Returns whether it moved.
    @discardableResult
    func turnResults(_ step: Int) -> Bool {
        guard let (strip, pages) = resultsStrip, pages.indices.contains(resultsPage + step), step != 0 else { return false }
        resultsPage += step
        strip.show(resultsPage)
        renderResults(rebuildingStrip: false)
        return true
    }

    /// A result's icon layer: the filter strip's tile on the shown results page, or the search tile's icon.
    private func resultIconLayer(_ index: Int) -> CALayer? {
        if let (strip, pages) = resultsStrip, case .grid = resultsView.content {
            return pages.indices.contains(resultsPage) && index < strip.tiles[resultsPage].count ? strip.tiles[resultsPage][index] : nil
        }
        return resultsView.iconLayer(index)
    }

    /// The result under a point in the shelf: the filter's tile where its strip is on screen now, or the results view's.
    private func resultTile(at point: NSPoint) -> Int? {
        if let resultsStrip, case .grid = resultsView.content { return resultsStrip.strip.tileIndex(at: point) }
        return resultsView.tile(at: resultsView.convert(point, from: self))
    }

    // MARK: Pointer on results

    func resultsDown(at point: NSPoint) {
        let local = resultsView.convert(point, from: self)
        resultsView.hideRing()
        if resultsView.showsRows {
            guard let row = resultsView.row(at: local) else { return }
            resultsPress = .row(row)
            resultsView.setHighlight(row, ring: false)
        } else if let tile = resultTile(at: point) {
            resultsPress = .tile(tile)
            if case .sections = resultsView.content { resultsView.setHighlight(tile, ring: false) }
        }
    }

    func resultsUp(at point: NSPoint, pressed: ResultsPress) {
        let local = resultsView.convert(point, from: self)
        switch pressed {
        case let .tile(index):
            guard resultTile(at: point) == index, index < resultsView.shown.count else { return }
            onEvent?(.openResult(resultsView.shown[index], reason: "click", tile: resultIconLayer(index)))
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
}
