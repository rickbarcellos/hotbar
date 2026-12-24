import AppKit
import Carbon.HIToolbox
import HotbarCore
import QuartzCore

/// Implicit actions are off; only animations added by name may run, and every name starts with "flip" or "drag".
nonisolated final class NoActionLayer: CALayer {
    override func action(forKey event: String) -> (any CAAction)? { nil }

    override func add(_ anim: CAAnimation, forKey key: String?) {
        assert(key.map { $0.hasPrefix("flip") || $0.hasPrefix("drag") } == true, "unexpected animation key \(key ?? "nil")")
        super.add(anim, forKey: key)
    }
}

nonisolated final class NoActionTextLayer: CATextLayer {
    override func action(forKey event: String) -> (any CAAction)? { nil }
}

nonisolated final class NoActionShapeLayer: CAShapeLayer {
    override func action(forKey event: String) -> (any CAAction)? { nil }
}

/// A button that takes the click that also makes its window key.
final class ShelfButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

extension NSPasteboard.PasteboardType {
    /// An icon dragged on the shelf: its app's path. Private, so no other app accepts the drop and Finder never copies
    /// or trashes the app.
    static let hotbarTile = NSPasteboard.PasteboardType("app.hotbar.tile")
}

/// Every page on one strip under the committed page's title (Paper "1 Shelf"), with the pointer states of Paper
/// "11 States". The trackpad and the wheel flip pages here, icons drag in, around and out (ShelfDragging.swift), and a
/// notice strip can sit above the header (Paper 18a's pattern).
final class ShelfView: NSView, NSDraggingSource {
    enum Event {
        case escape
        /// Any mouse-down on the shelf, before it is handled.
        case pointerDown
        case press(AppRef)
        case label(AppRef)
        /// `reason` is click, number or return.
        case launch(AppRef, reason: String)
        /// Mouse-up on an icon whose app isn't on disk: never a launch.
        case missing(AppRef, index: Int)
        /// A flip, the page menu, a page shortcut or a held drag committed the page.
        case page(Int, PageChange)
        case menuOpened
        case menuClosed
        /// The page menu's Copy Picture.
        case copyPicture(Page)
        /// A right-click on the plain page under the header: the icon under it, or nil for empty space (Paper 20p, 20q).
        case contextMenu(Int?, NSEvent)
        case drag(DragEvent)
        case fileOffer(NSDraggingInfo)
        case fileDragEnded(Int)
        /// A drop to apply; reason is the remove line's reason.
        case edit([Edit], reason: String?)
        /// The notice strip's button, or nil for its ×.
        case notice(NoticeButton?)
        /// A drag of the header let go, with free placement.
        case moved
        /// The search field opened or its text changed.
        case search(String)
        case filterMenu
        case filterPicked(ShelfFilter?)
        case scopePicked(FilterScope)
        /// The filter title's or token's ×.
        case clearFilter
        case settings
        /// A result opened; `reason` is click, number or return.
        case openResult(AppRef, reason: String)
        case openMacApp(MacApp, reason: String)
        case addMacApp(MacApp)
        case allPages
        /// The keyboard moved the focus ring; `reason` is arrow or page.
        case focus(Int, reason: String)
        case askCard(AskCardStrip.Action)
        /// The header's + and Done.
        case addApps, doneAdding
        /// A click on the open slot, for the Add App panel.
        case addApp
    }

    /// What a search or a filter shows instead of the plain page.
    struct Display {
        var searching = false
        var filter: ShelfFilter?
        var scope = FilterScope.thisPage
        var results = ShelfResults.page
        var macApps: [MacApp] = []
    }

    enum DragEvent {
        case entered(AppRef)
        case began(AppRef, page: PageID, index: Int)
        case refused(DropRefusal, AppRef, page: PageID)
        case ended(String)
    }

    enum NoticeButton {
        case showFile, savePicture

        var title: String {
            switch self {
            case .showFile: hotbarText("Show File")
            case .savePicture: hotbarText("Save…")
            }
        }
    }

    struct Notice {
        let text: String
        let button: NoticeButton?
    }

    static let radius: CGFloat = 24
    static let noticeHeight: CGFloat = 56
    private static let nearBlack = NSColor(srgbRed: 0.055, green: 0.055, blue: 0.063, alpha: 1)
    static let labelFont = NSFont.systemFont(ofSize: 13, weight: .medium)
    private static let labelHeight: CGFloat = 24
    private static let labelPadding: CGFloat = 10
    private static let labelMaxWidth: CGFloat = 240
    /// From the top of a 64 pt icon image to the top of the app's tile drawn inside it.
    private static let iconInset: CGFloat = 6
    /// From the top of the app's tile to the bottom of its name label.
    private static let labelGap: CGFloat = 17
    /// How far the pointer moves with the button down on an icon before the icon lifts into a drag.
    static let dragThreshold: CGFloat = 5
    static let placeholder = placeholderImage()
    private static let badge = badgeImage()

    private(set) var layout: ShelfLayout
    private(set) var strip: PageStrip
    var onEvent: ((Event) -> Void)?

    private(set) var library: Library
    /// False for a library this run must not save: every drop is refused.
    let writable: Bool
    var pages: [Page] { library.pages }
    private var shortcuts: [Shortcut?]
    private let stage = NSView()
    private var blur: NSVisualEffectView?
    /// The tint's alpha, from Settings: 40% to 100%. At 100% the blur under it is hidden.
    private var opacity: CGFloat = CGFloat(Settings().opacity)
    /// Free placement: the header's empty area drags the shelf (DESIGN.md, Placement).
    var movable = false
    /// Where a header drag started: the pointer and the window's origin, in screen points.
    private var move: (pointer: NSPoint, origin: NSPoint)?
    let header: ShelfHeader
    let resultsView: ShelfResultsView
    let filterMenu = NSMenu()
    var filterCategories: [String] = []
    /// The filter's pages of one shelf each, on a strip of their own that flips like the shelf's pages (Paper 20h). Nil
    /// unless a filter with results shows.
    var resultsStrip: (strip: PageStrip, pages: [[AppRef]])?
    /// Nil on the plain page.
    var display: Display?
    /// The filter's grid shows one shelf of results at a time; Page Up/Down and the wheel or trackpad page through them.
    var resultsPage = 0
    /// 1 to 9 open the matching tile or result (Settings › Shortcuts). Only search results show their numbers.
    var numberKeys = false {
        didSet { if numberKeys != oldValue, let display { show(display, force: true) } }
    }
    /// The number key held down and the cell it pressed: on the plain page its tile darkens until the key comes up
    /// (Paper 20g), and on results the press waits for the key-up too.
    private(set) var heldDigit: HeldDigit?

    struct HeldDigit {
        let keyCode: UInt16
        let index: Int
        let onPage: Bool
    }
    /// The keyboard's cell on the plain page, shown with the ring until the pointer moves.
    var focus: Int?
    let focusFill = NoActionLayer()
    let focusRing = NoActionLayer()
    /// The result under a mouse-down, opened if the mouse-up lands on it too.
    var resultsPress: ResultsPress?
    /// VoiceOver's elements and the page they were built for, nil until it asks after a change (ShelfAccessibility.swift).
    var accessibilityTiles: (page: Int, plain: Bool, elements: [NSAccessibilityElement])?

    enum ResultsPress {
        case tile(Int), row(Int)
    }
    private let tint = NoActionLayer()
    private let border = NoActionLayer()
    private let pageMenu = NSMenu()
    private let copyPicture = NSMenuItem(title: "", action: #selector(copyPagePicture), keyEquivalent: "")
    let label = NoActionLayer()
    private let labelText = NoActionTextLayer()
    /// Where an app dragged in from outside will land (Paper 66I-1): a dashed 64 pt tile in the page's accent.
    let marker = NoActionShapeLayer()
    /// Rasterized icons by app path, so an app on several pages is drawn once.
    private(set) var icons: [String: ShelfIcon] = [:]
    /// Apps not on disk, by path, with what the popover offers.
    private(set) var missing: [String: Relink] = [:]
    private(set) var iconScale: CGFloat = 2
    private var pointer = GridPointer()
    private var wheel = PageWheel()
    private var resultsWheel = PageWheel()
    private var labelTimer: Timer?
    private var gridArea: NSTrackingArea?
    private var noticeView: NSView?
    private var askStrip: AskCardStrip?
    /// The ask hides while the search field is open (Captain, 2026-12-09).
    private var askHidden = false
    private(set) var notice: Notice?
    /// Where the button went down on an icon, until the pointer moves far enough to drag it.
    var pressPoint: NSPoint?
    var drag: ShelfDragState? {
        didSet { if (drag == nil) != (oldValue == nil) { showSlots() } }
    }
    /// Set once something asks for the tray.
    weak var fileTray: FileTray?
    /// A file is over the shelf or the tray, and letting go puts it in the tray: the whole shelf is outlined, never one app.
    var takesFile = false {
        didSet { if takesFile != oldValue { showBorder() } }
    }
    private(set) var adding = false
    private var pressedSlot = false
    /// The drop the next library update lands: the page, the item index and the point it falls from.
    var landing: (page: Int, index: Int, point: CGPoint)?

    /// `shortcuts` are `Library.pageShortcuts`, shown beside each page in the page menu.
    init(library: Library, writable: Bool, shortcuts: [Shortcut?]) {
        self.library = library
        self.writable = writable
        self.shortcuts = shortcuts
        layout = ShelfLayout(fullestPage: library.pages.map(\.items.count).max() ?? 0)
        let stageLayer = NoActionLayer()
        strip = PageStrip(pages: library.pages, layout: layout, on: stageLayer, placeholder: Self.placeholder)
        header = ShelfHeader(frame: NSRect(x: 0, y: layout.size.height - ShelfLayout.header, width: layout.size.width, height: ShelfLayout.header))
        resultsView = ShelfResultsView(frame: NSRect(origin: .zero, size: layout.viewport.size))
        super.init(frame: NSRect(origin: .zero, size: layout.size))
        wantsLayer = true
        let blur = makeBackdrop()
        self.blur = blur
        addSubview(blur)
        stage.frame = bounds
        stage.autoresizingMask = [.width, .height]
        stage.layer = stageLayer
        stage.wantsLayer = true
        addSubview(stage)
        buildStage()
        buildMenu()
        attachStrip()
        addSubview(resultsView)
        resultsView.isHidden = true
        addSubview(header)
        wireHeader()
        registerForDraggedTypes([.fileURL, .hotbarTile] + NSFilePromiseReceiver.readableDraggedTypes.map { .init($0) })
    }

    required init?(coder: NSCoder) { nil }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// Every click lands here, not on the backdrop or the stage, except buttons and the search field.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        return hit is NSButton || hit === header.field || hit is NSTextView ? hit : self
    }

    override func keyDown(with event: NSEvent) {
        if !handleKey(event) { super.keyDown(with: event) }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard isFilterShortcut(event) else { return super.performKeyEquivalent(with: event) }
        onEvent?(.filterMenu)
        return true
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation { dragEntered(sender) }
    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation { dragUpdated(sender) }
    override func draggingExited(_ sender: (any NSDraggingInfo)?) { dragExited(sender) }
    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool { performDrop(sender) }
    override func draggingEnded(_ sender: any NSDraggingInfo) {
        onEvent?(.fileDragEnded(sender.draggingSequenceNumber))
        dragEnded()
    }

    /// While adding, the header says the shelf stays open and offers Done, and each page shows where the next app goes.
    func setAdding(_ adding: Bool) {
        self.adding = adding
        header.adding = adding
        pressedSlot = false
        showSlots()
        invalidateAccessibility()
    }

    /// A drag shows its own landing place.
    private func showSlots() {
        strip.setSlots(shown: adding && drag == nil)
    }

    /// The open path: only the strip's precomputed state for the page.
    func open(on page: Int) {
        strip.place(page)
    }

    /// A page shortcut while the shelf is shown, or a page menu choice: an instant switch.
    func switchPage(to page: Int, _ change: PageChange) {
        let left = strip.page
        strip.show(page)
        pageChanged(from: left, change)
    }

    /// Checks the committed page in the page menu. Only items that change are touched.
    func syncMenu() {
        for item in pageMenu.items.prefix(pages.count) {
            let state: NSControl.StateValue = item.tag == strip.page ? .on : .off
            if item.state != state { item.state = state }
        }
    }

    /// Swaps placeholders for real icons in place. Icons are keyed by app path, so an app on several pages is
    /// rasterized once.
    func setIcons(_ rendered: [String: ShelfIcon], scale: CGFloat) {
        icons.merge(rendered) { $1 }
        invalidateAccessibility()
        iconScale = scale
        refreshTiles()
        showLabel(pointer.named)
        if !resultsView.isHidden { resultsView.refreshIcons({ [icons] in icons[$0]?.plain }, scale: scale) }
        fillResultsStrip()
    }

    /// Paths whose icon hasn't been rasterized at the current scale.
    func unrendered(_ apps: [AppRef]) -> [AppRef] {
        apps.filter { icons[$0.path] == nil }
    }

    /// The app's name for the popover and the open panel: the label's name, or the bundle's file name.
    func name(of app: AppRef) -> String {
        icons[app.path]?.name ?? URL(fileURLWithPath: app.path).deletingPathExtension().lastPathComponent
    }

    /// Whether any icon has landed, for the flip bench.
    var hasIcons: Bool { !icons.isEmpty }

    /// The apps that aren't on disk changed: their tiles go grey with "?", and returning ones come back.
    func setMissing(_ missing: [String: Relink]) {
        guard missing != self.missing else { return }
        self.missing = missing
        invalidateAccessibility()
        refreshTiles()
    }

    /// Back to rest for the next open: nothing pressed, no label, a flip in flight ended on its page, and an outside
    /// drag that never said it ended let go.
    func reset() {
        if let drag, case .outside = drag.source { finishDrag("cancelled") }
        hidePageFocus()
        setHeldDigit(nil)
        update { $0 = GridPointer() }
        pressPoint = nil
        move = nil
        strip.settle()
        show(nil)
    }

    /// After an edit: changed pages' tiles move to their new cells. A new fullest page height, or pages added, removed,
    /// moved or renamed, rebuild the shelf on `page`, the committed page's new index. Returns true when it rebuilt.
    @discardableResult
    func update(_ library: Library, page: Int) -> Bool {
        let old = self.library
        self.library = library
        defer { landing = nil }
        invalidateAccessibility()
        let samePages = old.pages.map(\.id) == library.pages.map(\.id) && old.pages.map(\.title) == library.pages.map(\.title)
        if !samePages || shortcuts != library.pageShortcuts {
            shortcuts = library.pageShortcuts
            pageMenu.removeAllItems()
            buildMenu()
        }
        let fits = ShelfLayout(fullestPage: library.pages.map(\.items.count).max() ?? 0)
        guard fits == layout, samePages else {
            layout = fits
            rebuild(on: page)
            return true
        }
        for (index, page) in library.pages.enumerated() where page.items != old.pages[index].items {
            if index == strip.page, let focus,
               !page.items.indices.contains(focus) || page.items[focus] != old.pages[index].items[focus] {
                hidePageFocus()
            }
            strip.setItems(page.items, on: index, placeholder: Self.placeholder)
        }
        refreshTiles()
        if let landing {
            strip.land(landing.page, index: landing.index, from: strip.pagePoint(landing.point))
        }
        return false
    }

    // MARK: Tiles

    /// What a tile shows: the icon, darkened while pressed, or grey at 35% with a "?" badge when the app isn't on disk.
    private func refreshTiles() {
        for (page, tiles) in strip.tiles.enumerated() {
            for (index, tile) in tiles.enumerated() where index < pages[page].items.count {
                let path = pages[page].items[index].path
                let gone = missing[path] != nil
                if let icon = icons[path] {
                    tile.contentsScale = iconScale
                    tile.contents = gone ? icon.dimmed : page == strip.page && (index == pointer.darkened || index == heldTile) ? icon.pressed : icon.plain
                }
                setBadge(gone, on: tile)
            }
        }
    }

    private func setBadge(_ shown: Bool, on tile: NoActionLayer) {
        let current = tile.sublayers?.first { $0.name == "badge" }
        if shown, current == nil {
            let badge = NoActionLayer()
            badge.name = "badge"
            badge.contents = Self.badge
            badge.contentsScale = 2
            badge.frame = CGRect(x: ShelfLayout.icon - 4 - 10, y: ShelfLayout.icon - 4 - 10, width: 20, height: 20)
            tile.addSublayer(badge)
        } else if !shown {
            current?.removeFromSuperlayer()
        }
    }

    /// The image a tile shows now, for a drag image.
    func tileImage(page: Int, index: Int) -> CGImage? {
        let path = pages[page].items[index].path
        guard let icon = icons[path] else { return Self.placeholder }
        return missing[path] != nil ? icon.dimmed : icon.plain
    }

    /// The icon's frame on screen, for the missing-app popover.
    func iconScreenFrame(_ index: Int) -> NSRect? {
        guard let window else { return nil }
        return window.convertToScreen(convert(layout.icon(index), to: nil))
    }

    // MARK: Scrolling

    /// Trackpad gestures track and spring; momentum is ignored, so one swipe is one page. Scrolling without a phase is a
    /// wheel. A filter's pages turn the same way; search results never scroll.
    override func scrollWheel(with event: NSEvent) {
        guard event.momentumPhase.isEmpty else { return }
        if display == nil {
            scroll(strip, wheel: &wheel, with: event)
        } else if let resultsStrip {
            scroll(resultsStrip.strip, wheel: &resultsWheel, with: event)
        }
    }

    private func scroll(_ strip: PageStrip, wheel: inout PageWheel, with event: NSEvent) {
        let time = event.timestamp
        switch event.phase {
        case .began:
            hideFocus()
            strip.began(at: time)
            strip.changed(dx: event.scrollingDeltaX, dy: event.scrollingDeltaY, at: time)
        case .changed:
            strip.changed(dx: event.scrollingDeltaX, dy: event.scrollingDeltaY, at: time)
        case .ended:
            strip.ended(at: time)
        case .cancelled:
            strip.cancelled()
        case []:
            hideFocus()
            strip.notch(wheel.scroll(dy: event.scrollingDeltaY, precise: event.hasPreciseScrollingDeltas, at: time))
        default:
            break
        }
    }

    /// The menu's check moves, the controller hears of the change, then the pointer catches up with the new page.
    func pageChanged(from left: Int, _ change: PageChange) {
        hidePageFocus()
        syncMenu()
        onEvent?(.page(strip.page, change))
        guard change != .drag else { return }
        pointerFollowsPage(from: left)
    }

    /// A press on the page being left is cancelled, and the name label follows to the tile that lands under the pointer,
    /// including one in the same cell, which shows another app now.
    private func pointerFollowsPage(from left: Int) {
        for index in [pointer.darkened, heldTile].compactMap(\.self) where index < pages[left].items.count {
            guard let icon = icons[pages[left].items[index].path], missing[pages[left].items[index].path] == nil else { continue }
            strip.tiles[left][index].contents = icon.plain
        }
        heldDigit = nil
        pressPoint = nil
        let landing = window.flatMap { strip.landingTileIndex(at: convert($0.mouseLocationOutsideOfEventStream, from: nil)) }
        let named = pointer.named
        update {
            _ = $0.up(on: nil)
            $0.move(to: landing)
        }
        if let index = pointer.named, index == named, showLabel(index) { onEvent?(.label(app(index))) }
    }

    // MARK: Pointer

    override func mouseDown(with event: NSEvent) {
        onEvent?(.pointerDown)
        let point = convert(event.locationInWindow, from: nil)
        if !resultsView.isHidden, resultsView.frame.contains(point) { return resultsDown(at: point) }
        if display == nil, strip.titleArea.contains(point) { return popUpPageMenu() }
        if movable, headerArea.contains(point), let window {
            move = (NSEvent.mouseLocation, window.frame.origin)
            return
        }
        if event.modifierFlags.contains(.control) { return rightMouseDown(with: event) }
        if display == nil, strip.isSlot(at: point) {
            pressedSlot = true
            return
        }
        let icon = icon(at: event)
        pressPoint = icon == nil ? nil : point
        update { $0.down(on: icon) }
        if let icon { onEvent?(.press(app(icon))) }
    }

    override func rightMouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard display == nil, resultsView.isHidden, layout.viewport.contains(point) else { return }
        update { $0.leave() }
        onEvent?(.contextMenu(icon(at: event), event))
    }

    /// Within the threshold the press holds (and dragging off and back restores it); past it the icon lifts into a drag.
    override func mouseDragged(with event: NSEvent) {
        if let move, let window {
            let pointer = NSEvent.mouseLocation
            window.setFrameOrigin(NSPoint(x: move.origin.x + pointer.x - move.pointer.x, y: move.origin.y + pointer.y - move.pointer.y))
            return
        }
        let point = convert(event.locationInWindow, from: nil)
        if let start = pressPoint, let index = pointer.pressed, hypot(point.x - start.x, point.y - start.y) > Self.dragThreshold,
           index < pages[strip.page].items.count {
            pressPoint = nil
            return beginIconDrag(index, event: event)
        }
        let icon = icon(at: event)
        update { $0.drag(to: icon) }
    }

    /// A launch opens the app from its saved path. An app that isn't there opens the missing-app popover instead.
    override func mouseUp(with event: NSEvent) {
        if move != nil {
            move = nil
            onEvent?(.moved)
            return
        }
        if let pressed = resultsPress {
            resultsPress = nil
            return resultsUp(at: convert(event.locationInWindow, from: nil), pressed: pressed)
        }
        if pressedSlot {
            pressedSlot = false
            if strip.isSlot(at: convert(event.locationInWindow, from: nil)) { onEvent?(.addApp) }
            return
        }
        pressPoint = nil
        let icon = icon(at: event)
        var launch: Int?
        update { launch = $0.up(on: icon) }
        guard let launch else { return }
        let app = app(launch)
        if FileManager.default.fileExists(atPath: app.path) {
            onEvent?(.launch(app, reason: "click"))
        } else {
            onEvent?(.missing(app, index: launch))
        }
    }

    override func mouseMoved(with event: NSEvent) {
        hideFocus()
        let icon = icon(at: event)
        update { $0.move(to: icon) }
    }

    override func mouseEntered(with event: NSEvent) {
        mouseMoved(with: event)
    }

    override func mouseExited(with event: NSEvent) {
        update { $0.leave() }
    }

    /// The header row under any strip above it.
    var headerArea: CGRect {
        CGRect(x: 0, y: layout.size.height - ShelfLayout.header, width: layout.size.width, height: ShelfLayout.header)
    }

    /// Holds or lets go of a number key. A tile it holds on the plain page darkens like a mouse-down, unless its app is
    /// missing; letting go puts back what the pointer shows.
    func setHeldDigit(_ held: HeldDigit?) {
        let old = heldTile
        heldDigit = held
        guard old != heldTile else { return }
        let tiles = strip.tiles[strip.page]
        if let index = old, index < tiles.count, !isMissing(index), let icon = icon(index) {
            tiles[index].contents = index == pointer.darkened ? icon.pressed : icon.plain
        }
        if let index = heldTile, index < tiles.count, !isMissing(index), let icon = icon(index) { tiles[index].contents = icon.pressed }
    }

    private var heldTile: Int? {
        heldDigit.flatMap { $0.onPage ? $0.index : nil }
    }

    private func icon(at event: NSEvent) -> Int? {
        strip.tileIndex(at: convert(event.locationInWindow, from: nil))
    }

    /// Indexes are on the committed page. A press left over from the page before a switch can be past its end.
    private func icon(_ index: Int) -> ShelfIcon? {
        index < pages[strip.page].items.count ? icons[pages[strip.page].items[index].path] : nil
    }

    private func isMissing(_ index: Int) -> Bool {
        index < pages[strip.page].items.count && missing[pages[strip.page].items[index].path] != nil
    }

    func app(_ index: Int) -> AppRef {
        pages[strip.page].items[index]
    }

    /// Applies one pointer change: the darkened tile, the label's timer, and the label.
    func update(_ change: (inout GridPointer) -> Void) {
        let old = pointer
        change(&pointer)
        if old.darkened != pointer.darkened {
            let tiles = strip.tiles[strip.page]
            if let index = old.darkened, index != heldTile, index < tiles.count, !isMissing(index), let icon = icon(index) { tiles[index].contents = icon.plain }
            if let index = pointer.darkened, index < tiles.count, !isMissing(index), let icon = icon(index) { tiles[index].contents = icon.pressed }
        }
        if old.label != pointer.label {
            labelTimer?.invalidate()
            labelTimer = nil
            if case let .due(index) = pointer.label { scheduleLabel(index) }
        }
        if old.named != pointer.named, showLabel(pointer.named), let index = pointer.named {
            onEvent?(.label(app(index)))
        }
    }

    private func scheduleLabel(_ index: Int) {
        let timer = Timer(timeInterval: GridPointer.labelDelay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.update { $0.labelDelayPassed(on: index) } }
        }
        RunLoop.main.add(timer, forMode: .common)
        labelTimer = timer
    }

    /// A Dock-style name label centred above the icon, kept inside the shelf. Returns whether it shows.
    @discardableResult
    private func showLabel(_ index: Int?) -> Bool {
        guard drag == nil, let index, let name = icon(index)?.name else {
            if drag == nil { label.isHidden = true }
            return false
        }
        showMessage(name, above: index)
        return true
    }

    /// The label's pill with any text above a cell of the shown page: an app's name, or why a drop is refused.
    func showMessage(_ text: String, above index: Int) {
        let textWidth = ceil((text as NSString).size(withAttributes: [.font: Self.labelFont]).width)
        let width = min(textWidth + 2 * Self.labelPadding, Self.labelMaxWidth)
        let icon = layout.icon(index)
        let x = min(max(icon.midX - width / 2, 8), bounds.width - 8 - width)
        label.frame = CGRect(x: x.rounded(), y: icon.maxY - Self.iconInset + Self.labelGap, width: width, height: Self.labelHeight)
        let line = ceil(Self.labelFont.ascender - Self.labelFont.descender)
        labelText.frame = CGRect(x: Self.labelPadding, y: ((Self.labelHeight - line) / 2).rounded(), width: width - 2 * Self.labelPadding, height: line)
        labelText.contentsScale = window?.backingScaleFactor ?? 2
        labelText.string = text
        label.isHidden = false
    }

    // MARK: Page menu

    /// The system menu under the title (Paper 5MX-1, 6K9-1), with the chevron pointing up while it's open.
    func popUpPageMenu() {
        let page = pages[strip.page]
        copyPicture.title = hotbarText("Copy Picture of “%@”", page.title)
        copyPicture.isEnabled = page.items.contains { missing[$0.path] == nil }
        strip.setMenuOpen(true)
        onEvent?(.menuOpened)
        pageMenu.popUp(positioning: nil, at: NSPoint(x: 13, y: layout.size.height - 48), in: self)
        strip.setMenuOpen(false)
        onEvent?(.menuClosed)
    }

    @objc private func pickPage(_ item: NSMenuItem) {
        guard item.tag != strip.page else { return }
        switchPage(to: item.tag, .menu)
    }

    @objc private func copyPagePicture() {
        onEvent?(.copyPicture(pages[strip.page]))
    }

    private func buildMenu() {
        pageMenu.appearance = NSAppearance(named: .darkAqua)
        pageMenu.autoenablesItems = false
        for (index, page) in pages.enumerated() {
            let item = NSMenuItem(title: page.title, action: #selector(pickPage(_:)), keyEquivalent: "")
            if index < shortcuts.count, let shortcut = shortcuts[index], let key = shortcut.menuKey {
                item.keyEquivalent = key
                item.keyEquivalentModifierMask = shortcut.menuModifiers
            }
            item.target = self
            item.tag = index
            item.state = index == strip.page ? .on : .off
            pageMenu.addItem(item)
        }
        pageMenu.addItem(.separator())
        copyPicture.target = self
        pageMenu.addItem(copyPicture)
    }

    // MARK: Notice

    /// The strip above the header, when one shows: the notice, or the ask.
    var stripHeight: CGFloat {
        notice != nil || showsAskCard ? Self.noticeHeight : 0
    }

    var showsAskCard: Bool { askStrip != nil && !askHidden }

    /// The ask's strip, built when the controller decides the next open shows it, never while opening. The notice wins.
    func setAskCard(_ shown: Bool) {
        let shown = shown && notice == nil
        guard shown != (askStrip != nil) else { return }
        askStrip?.removeFromSuperview()
        askStrip = nil
        if shown {
            let strip = AskCardStrip(width: layout.size.width)
            strip.frame.origin.y = layout.size.height
            strip.isHidden = askHidden
            strip.onAction = { [weak self] in self?.onEvent?(.askCard($0)) }
            addSubview(strip)
            askStrip = strip
        }
        setFrameSize(NSSize(width: layout.size.width, height: layout.size.height + stripHeight))
        layoutChrome()
    }

    func setAskHidden(_ hidden: Bool) {
        guard hidden != askHidden else { return }
        askHidden = hidden
        askStrip?.isHidden = hidden
        setFrameSize(NSSize(width: layout.size.width, height: layout.size.height + stripHeight))
        layoutChrome()
    }

    /// One line above the header with a button and ×. The shelf grows 56 pt upward for it and shrinks back without it.
    func setNotice(_ notice: Notice?) {
        self.notice = notice
        noticeView?.removeFromSuperview()
        noticeView = nil
        if notice != nil {
            askStrip?.removeFromSuperview()
            askStrip = nil
        }
        setFrameSize(NSSize(width: layout.size.width, height: layout.size.height + stripHeight))
        layoutChrome()
        guard let notice else { return }
        let height = Self.noticeHeight
        let view = NSView(frame: NSRect(x: 0, y: layout.size.height, width: bounds.width, height: height))
        let inset = ShelfLayout.gridLeft + (ShelfLayout.cell - ShelfLayout.icon) / 2
        let close = ShelfButton(frame: NSRect(x: bounds.width - inset + 14 - 28, y: (height - 28) / 2, width: 28, height: 28))
        close.isBordered = false
        close.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: hotbarText("Close"))?
            .withSymbolConfiguration(.init(pointSize: 11, weight: .semibold))
        close.contentTintColor = NSColor(white: 1, alpha: 0.7)
        close.setAccessibilityTitle(hotbarText("Close"))
        close.target = self
        close.action = #selector(closeNotice)
        view.addSubview(close)
        var textRight = close.frame.minX - 8
        if let button = notice.button {
            let pill = Self.pillButton(button.title)
            pill.frame.origin = NSPoint(x: close.frame.minX - 8 - pill.frame.width, y: (height - pill.frame.height) / 2)
            pill.target = self
            pill.action = #selector(pressNoticeButton)
            view.addSubview(pill)
            textRight = pill.frame.minX - 12
        }
        let text = NSTextField(labelWithString: notice.text)
        text.font = Self.labelFont
        text.textColor = NSColor(white: 1, alpha: 0.85)
        text.lineBreakMode = .byTruncatingTail
        text.sizeToFit()
        text.frame = NSRect(x: inset, y: ((height - text.frame.height) / 2).rounded(), width: textRight - inset, height: text.frame.height)
        view.addSubview(text)
        let separator = NSView(frame: NSRect(x: inset, y: 0, width: bounds.width - 2 * inset, height: 1))
        separator.wantsLayer = true
        separator.layer?.backgroundColor = NSColor(white: 1, alpha: 0.07).cgColor
        view.addSubview(separator)
        addSubview(view)
        view.setAccessibilityElement(true)
        view.setAccessibilityRole(.group)
        view.setAccessibilityLabel(notice.text)
        text.setAccessibilityElement(false)
        noticeView = view
    }

    @objc private func closeNotice() {
        onEvent?(.notice(nil))
    }

    @objc private func pressNoticeButton() {
        onEvent?(.notice(notice?.button))
    }

    /// A 24 pt rounded button with 12 pt sides, white at 12% (Paper 16's secondary button), or Paper 15's 22 pt Add button
    /// with the other sizes.
    static func pillButton(_ title: String, primary: Bool = false, height: CGFloat = 24, radius: CGFloat = 7, fontSize: CGFloat = 13,
                           padding: CGFloat = 12) -> ShelfButton {
        let button = ShelfButton(frame: .zero)
        button.isBordered = false
        button.wantsLayer = true
        button.layer?.cornerRadius = radius
        button.layer?.cornerCurve = .continuous
        button.layer?.backgroundColor = primary ? NSColor(srgbRed: 0.04, green: 0.52, blue: 1, alpha: 1).cgColor : NSColor(white: 1, alpha: 0.12).cgColor
        let font = NSFont.systemFont(ofSize: fontSize)
        button.attributedTitle = NSAttributedString(string: title, attributes: [.font: font, .foregroundColor: NSColor.white])
        button.setAccessibilityTitle(title)
        let width = ceil((title as NSString).size(withAttributes: [.font: font]).width) + 2 * padding
        button.frame.size = NSSize(width: width, height: height)
        return button
    }

    /// Paper 19h's disabled pill: white at 6%, its title at 30%. Paper 20f's full-page pill is white at 4%.
    static func disable(_ button: NSButton, fill: CGFloat = 0.06) {
        button.isEnabled = false
        button.layer?.backgroundColor = NSColor(white: 1, alpha: fill).cgColor
        let title = NSMutableAttributedString(attributedString: button.attributedTitle)
        title.addAttribute(.foregroundColor, value: NSColor(white: 1, alpha: 0.3), range: NSRange(location: 0, length: title.length))
        button.attributedTitle = title
    }

    // MARK: Build

    private func makeBackdrop() -> NSVisualEffectView {
        let blur = NSVisualEffectView(frame: bounds)
        blur.material = .hudWindow
        blur.blendingMode = .behindWindow
        blur.state = .active
        blur.appearance = NSAppearance(named: .darkAqua)
        blur.maskImage = Self.maskImage()
        blur.autoresizingMask = [.width, .height]
        return blur
    }

    /// Settings' opacity: the tint's alpha, with the blur hidden at 100% (architecture.md, Opacity).
    func setOpacity(_ value: Double) {
        let value = CGFloat(value)
        guard value != opacity else { return }
        opacity = value
        tint.backgroundColor = Self.nearBlack.withAlphaComponent(value).cgColor
        blur?.isHidden = value >= 1
    }

    /// The tint and border follow the whole view, notice strip included.
    private func layoutChrome() {
        tint.frame = bounds
        border.frame = bounds
    }

    /// The strip's titles, chevron, viewport and dots are already on the stage; the tint and separator go under them.
    private func buildStage() {
        guard let s = stage.layer else { return }
        let b = CGRect(origin: .zero, size: layout.size)

        tint.cornerRadius = Self.radius
        tint.cornerCurve = .continuous
        tint.backgroundColor = Self.nearBlack.withAlphaComponent(opacity).cgColor
        s.insertSublayer(tint, at: 0)

        let inset = ShelfLayout.gridLeft + (ShelfLayout.cell - ShelfLayout.icon) / 2
        let separator = NoActionLayer()
        separator.frame = CGRect(x: inset, y: b.height - ShelfLayout.header, width: b.width - 2 * inset, height: 1)
        separator.backgroundColor = NSColor(white: 1, alpha: 0.07).cgColor
        s.insertSublayer(separator, above: tint)

        border.cornerRadius = Self.radius
        border.cornerCurve = .continuous
        showBorder()
        s.addSublayer(border)
        layoutChrome()

        label.cornerRadius = 7
        label.cornerCurve = .continuous
        label.backgroundColor = NSColor(white: 0.17, alpha: 0.96).cgColor
        label.borderWidth = 0.5
        label.borderColor = NSColor(white: 1, alpha: 0.12).cgColor
        label.isHidden = true
        labelText.font = Self.labelFont
        labelText.fontSize = Self.labelFont.pointSize
        labelText.foregroundColor = NSColor.white.cgColor
        labelText.alignmentMode = .center
        labelText.truncationMode = .end
        label.addSublayer(labelText)

        marker.path = CGPath(roundedRect: CGRect(x: 0.75, y: 0.75, width: ShelfLayout.icon - 1.5, height: ShelfLayout.icon - 1.5),
                             cornerWidth: 16, cornerHeight: 16, transform: nil)
        setMarkerAccent(Colorway.original.accent)
        marker.lineWidth = 1.5
        marker.lineDashPattern = [4, 3]
        marker.isHidden = true
        s.addSublayer(marker)
        s.addSublayer(label)

        focusFill.cornerRadius = 14
        focusFill.cornerCurve = .continuous
        focusFill.backgroundColor = NSColor(white: 1, alpha: 0.14).cgColor
        focusFill.isHidden = true
        s.insertSublayer(focusFill, above: tint)
        focusRing.cornerRadius = 17.5
        focusRing.cornerCurve = .continuous
        focusRing.borderWidth = 3.5
        focusRing.isHidden = true
        s.addSublayer(focusRing)
    }

    private func showBorder() {
        border.borderWidth = takesFile ? 2 : 0.5
        border.borderColor = takesFile ? pages[strip.page].accent.cgColor : NSColor(white: 1, alpha: 0.14).cgColor
    }

    /// The drop marker takes the committed page's accent when a drag starts.
    func setMarkerAccent(_ accent: NSColor) {
        marker.fillColor = accent.withAlphaComponent(0.08).cgColor
        marker.strokeColor = accent.cgColor
    }

    private func attachStrip() {
        strip.host = self
        strip.onCommit = { [weak self] _, left, change in self?.pageChanged(from: left, change) }
        if let gridArea { removeTrackingArea(gridArea) }
        let area = NSTrackingArea(rect: layout.grid, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways], owner: self)
        addTrackingArea(area)
        gridArea = area
    }

    /// A new fullest page height or new pages: the stage and strip are built again for the new layout, as at launch.
    private func rebuild(on page: Int) {
        stage.layer?.sublayers?.forEach { $0.removeFromSuperlayer() }
        strip = PageStrip(pages: pages, layout: layout, on: stage.layer ?? NoActionLayer(), placeholder: Self.placeholder)
        strip.show(page)
        setFrameSize(NSSize(width: layout.size.width, height: layout.size.height + stripHeight))
        buildStage()
        attachStrip()
        showSlots()
        if let notice { setNotice(notice) }
        askStrip?.frame.origin.y = layout.size.height
        header.frame.origin.y = layout.size.height - ShelfLayout.header
        resultsView.frame = NSRect(origin: .zero, size: layout.viewport.size)
        focus = nil
        refreshTiles()
        syncMenu()
        if let display { show(display, force: true) }
    }

    /// The tile an icon will fill, faint, shown until the icons are rasterized.
    private static func placeholderImage() -> CGImage? {
        let scale: CGFloat = 2
        let side = Int(ShelfLayout.icon * scale)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        let body = CGRect(x: 0, y: 0, width: side, height: side).insetBy(dx: iconInset * scale, dy: iconInset * scale)
        context.setFillColor(CGColor(gray: 1, alpha: 0.08))
        context.addPath(CGPath(roundedRect: body, cornerWidth: body.width * 0.225, cornerHeight: body.width * 0.225, transform: nil))
        context.fillPath()
        return context.makeImage()
    }

    /// Paper 16's missing badge: a 20 pt #3A3A3C circle in a 1.5 pt dark ring with a bold white "?".
    private static func badgeImage() -> CGImage? {
        let scale: CGFloat = 2, side = 20 * scale
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: Int(side), height: Int(side), bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        let circle = CGRect(x: 0, y: 0, width: side, height: side)
        context.setFillColor(CGColor(srgbRed: 0.078, green: 0.078, blue: 0.078, alpha: 1))
        context.fillEllipse(in: circle)
        context.setFillColor(CGColor(srgbRed: 0.227, green: 0.227, blue: 0.235, alpha: 1))
        context.fillEllipse(in: circle.insetBy(dx: 1.5 * scale, dy: 1.5 * scale))
        let text = NSAttributedString(string: "?", attributes: [
            .font: NSFont.systemFont(ofSize: 12 * scale, weight: .bold), .foregroundColor: NSColor.white,
        ])
        let size = text.size()
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        text.draw(at: NSPoint(x: (side - size.width) / 2, y: (side - size.height) / 2))
        NSGraphicsContext.restoreGraphicsState()
        return context.makeImage()
    }

    private static func maskImage() -> NSImage? {
        let side = Int(radius * 2 + 2)
        let scale = 2
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: side * scale, height: side * scale, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        context.addPath(CGPath(roundedRect: CGRect(x: 0, y: 0, width: side, height: side),
                               cornerWidth: radius, cornerHeight: radius, transform: nil))
        context.fillPath()
        guard let mask = context.makeImage() else { return nil }
        let image = NSImage(cgImage: mask, size: NSSize(width: side, height: side))
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }
}

private extension Shortcut {
    private static let keys: [Int: String] = [
        kVK_ANSI_0: "0", kVK_ANSI_1: "1", kVK_ANSI_2: "2", kVK_ANSI_3: "3", kVK_ANSI_4: "4",
        kVK_ANSI_5: "5", kVK_ANSI_6: "6", kVK_ANSI_7: "7", kVK_ANSI_8: "8", kVK_ANSI_9: "9",
        kVK_ANSI_A: "a", kVK_ANSI_B: "b", kVK_ANSI_C: "c", kVK_ANSI_D: "d", kVK_ANSI_E: "e", kVK_ANSI_F: "f",
        kVK_ANSI_G: "g", kVK_ANSI_H: "h", kVK_ANSI_I: "i", kVK_ANSI_J: "j", kVK_ANSI_K: "k", kVK_ANSI_L: "l",
        kVK_ANSI_M: "m", kVK_ANSI_N: "n", kVK_ANSI_O: "o", kVK_ANSI_P: "p", kVK_ANSI_Q: "q", kVK_ANSI_R: "r",
        kVK_ANSI_S: "s", kVK_ANSI_T: "t", kVK_ANSI_U: "u", kVK_ANSI_V: "v", kVK_ANSI_W: "w", kVK_ANSI_X: "x",
        kVK_ANSI_Y: "y", kVK_ANSI_Z: "z",
    ]

    /// The menu shows digits and letters; other keys show no equivalent.
    var menuKey: String? {
        Self.keys[Int(keyCode)]
    }

    var menuModifiers: NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if modifiers.contains(.command) { flags.insert(.command) }
        if modifiers.contains(.shift) { flags.insert(.shift) }
        if modifiers.contains(.option) { flags.insert(.option) }
        if modifiers.contains(.control) { flags.insert(.control) }
        return flags
    }
}
