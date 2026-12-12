import AppKit
import Carbon.HIToolbox
import HotbarCore

/// The shelf's keys (architecture.md, VoiceOver, keyboard; Paper 14e): Esc, ⌘F, arrows over a focus ring, Return,
/// Page Up/Down, number keys, and a letter that starts a search. The panel hands every key-down here first, so they
/// work while the search field has the keys too. Keys never animate.
extension ShelfView {
    /// Returns true when the key was the shelf's; false leaves it to the search field or the system. A number key acts on
    /// its key-up, and any other key going down while it's held cancels it.
    func handleKey(_ event: NSEvent) -> Bool {
        if event.type == .keyUp { return releaseDigit(event) }
        guard event.type == .keyDown else { return false }
        if let held = heldDigit {
            if event.keyCode == held.keyCode, event.isARepeat { return true }
            setHeldDigit(nil)
        }
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        let code = Int(event.keyCode)
        if code == kVK_Escape, flags.isEmpty {
            onEvent?(.escape)
            return true
        }
        if isFilterShortcut(event) {
            onEvent?(.filterMenu)
            return true
        }
        guard flags.isEmpty || flags == .shift else { return false }
        switch code {
        case kVK_LeftArrow: return moveFocus(.left)
        case kVK_RightArrow: return moveFocus(.right)
        case kVK_UpArrow: return moveFocus(.up)
        case kVK_DownArrow: return moveFocus(.down)
        case kVK_Return, kVK_ANSI_KeypadEnter:
            openFocused()
            return true
        case kVK_PageUp:
            pageKey(-1)
            return true
        case kVK_PageDown:
            pageKey(1)
            return true
        default:
            break
        }
        guard let characters = event.characters, let scalar = characters.unicodeScalars.first else { return false }
        if numberKeys, flags.isEmpty, characters.count == 1, let digit = Int(characters), (1...9).contains(digit) {
            pressDigit(digit, keyCode: event.keyCode)
            return true
        }
        guard display?.searching != true else { return false }
        let starts = CharacterSet.letters.contains(scalar) || (!numberKeys && CharacterSet.decimalDigits.contains(scalar))
        guard starts else { return false }
        beginSearch(characters)
        return true
    }

    func isFilterShortcut(_ event: NSEvent) -> Bool {
        event.type == .keyDown && event.modifierFlags.intersection([.command, .control, .option, .shift]) == .command
            && event.charactersIgnoringModifiers?.lowercased() == "f"
    }

    /// The ring hides when the pointer moves or the shelf scrolls.
    func hideFocus() {
        resultsView.hideRing()
        hidePageFocus()
    }

    func hidePageFocus() {
        guard focus != nil else { return }
        focus = nil
        focusFill.isHidden = true
        focusRing.isHidden = true
    }

    /// Whether the plain page shows, with or without an empty search field above it.
    private var pageShows: Bool { !showsResults }

    // MARK: Arrows

    private func moveFocus(_ arrow: GridFocus.Arrow) -> Bool {
        if pageShows {
            guard let next = GridFocus.move(focus, arrow, count: pages[strip.page].items.count) else { return true }
            setPageFocus(next)
            onEvent?(.focus(next, reason: "arrow"))
            return true
        }
        if resultsView.showsRows {
            guard arrow == .up || arrow == .down, !resultsView.rows.isEmpty else { return true }
            let current = resultsView.highlighted ?? 0
            let next = min(max(current + (arrow == .down ? 1 : -1), 0), resultsView.rows.count - 1)
            resultsView.setHighlight(next, ring: false)
            onEvent?(.focus(next, reason: "arrow"))
            return true
        }
        let count = resultsView.shown.count
        guard count > 0 else { return true }
        let next: Int?
        if case .sections = resultsView.content {
            next = sectionMove(from: resultsView.highlighted ?? 0, arrow)
        } else {
            next = GridFocus.move(resultsView.showsRing ? resultsView.highlighted : nil, arrow, count: count)
        }
        guard let next else { return true }
        resultsView.setHighlight(next, ring: true)
        onEvent?(.focus(next, reason: "arrow"))
        return true
    }

    /// Left and right step through the results in order; up and down move to the nearest tile in the row above or below,
    /// across sections.
    private func sectionMove(from index: Int, _ arrow: GridFocus.Arrow) -> Int {
        let boxes = resultsView.boxes
        switch arrow {
        case .left: return max(index - 1, 0)
        case .right: return min(index + 1, boxes.count - 1)
        case .up, .down:
            let rows = Array(Set(boxes.map(\.minY))).sorted()
            guard let row = rows.firstIndex(of: boxes[index].minY) else { return index }
            let target = row + (arrow == .down ? 1 : -1)
            guard rows.indices.contains(target) else { return index }
            let candidates = boxes.indices.filter { boxes[$0].minY == rows[target] }
            return candidates.min { abs(boxes[$0].midX - boxes[index].midX) < abs(boxes[$1].midX - boxes[index].midX) } ?? index
        }
    }

    /// The ring and the selected fill over a cell of the plain page (Paper aLT4), placed with no motion.
    private func setPageFocus(_ index: Int) {
        focus = index
        let cell = layout.cell(index)
        focusFill.frame = cell
        focusRing.frame = cell.insetBy(dx: -3.5, dy: -3.5)
        focusRing.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.7).cgColor
        focusFill.isHidden = false
        focusRing.isHidden = false
    }

    // MARK: Opening

    /// Return opens the focused tile, or the highlighted result or row.
    private func openFocused() {
        if pageShows {
            if let focus { openPageTile(focus, reason: "return") }
            return
        }
        guard let index = resultsView.highlighted else { return }
        if resultsView.showsRows {
            if index < resultsView.rows.count { onEvent?(.openMacApp(resultsView.rows[index], reason: "return")) }
            return
        }
        let isSearch = if case .sections = resultsView.content { true } else { false }
        guard isSearch || resultsView.showsRing, index < resultsView.shown.count else { return }
        onEvent?(.openResult(resultsView.shown[index], reason: "return"))
    }

    /// 1 to 9 going down: like a mouse-down on that tile of the committed page, or on that result.
    private func pressDigit(_ digit: Int, keyCode: UInt16) {
        let index = digit - 1
        if pageShows {
            guard index < pages[strip.page].items.count else { return }
            setHeldDigit(HeldDigit(keyCode: keyCode, index: index, onPage: true))
            return
        }
        guard !resultsView.showsRows, index < resultsView.shown.count else { return }
        setHeldDigit(HeldDigit(keyCode: keyCode, index: index, onPage: false))
        if case .sections = resultsView.content { resultsView.setHighlight(index, ring: false) }
    }

    /// The held number key coming up: like a mouse-up on what it pressed.
    private func releaseDigit(_ event: NSEvent) -> Bool {
        guard let held = heldDigit, event.keyCode == held.keyCode else { return false }
        setHeldDigit(nil)
        if held.onPage {
            if pageShows { openPageTile(held.index, reason: "number") }
        } else if !pageShows, !resultsView.showsRows, held.index < resultsView.shown.count {
            onEvent?(.openResult(resultsView.shown[held.index], reason: "number"))
        }
        return true
    }

    /// Like a mouse-up on the tile: a launch, or the missing-app popover.
    private func openPageTile(_ index: Int, reason: String) {
        guard pages[strip.page].items.indices.contains(index) else { return }
        let app = app(index)
        if FileManager.default.fileExists(atPath: app.path) {
            onEvent?(.launch(app, reason: reason))
        } else {
            onEvent?(.missing(app, index: index))
        }
    }

    // MARK: Pages

    /// Page Up/Down switch pages at once, or page the filter's grid. A shown ring keeps its cell on the new page.
    private func pageKey(_ step: Int) {
        if showsResults {
            if turnResults(step) { hideFocus() }
            return
        }
        guard display == nil else { return }
        let target = strip.page + step
        guard (0..<pages.count).contains(target) else { return }
        let focused = focus
        switchPage(to: target, .key)
        guard let focused else { return }
        let count = pages[target].items.count
        guard count > 0 else { return hideFocus() }
        let next = min(focused, count - 1)
        setPageFocus(next)
        onEvent?(.focus(next, reason: "page"))
    }
}
