import AppKit
import HotbarCore
import os

/// Owns the shelf's panel and `ShelfState`. Triggers, dismissals and launches come in here; the state decides, this applies it.
final class ShelfController {
    nonisolated private static let log = Logger(subsystem: "app.hotbar.Hotbar", category: "launch")

    let panel: ShelfPanel
    private(set) var state = ShelfState.hidden(lastDismissal: nil)
    var placement: Placement { library.settings.placement }
    /// The flip bench keeps the shelf open through outside clicks and hears about every other hide.
    var ignoresOutsideClicks = false
    var onHide: ((HideReason) -> Void)?
    /// After every edit that applied, from the shelf or from another window.
    var onLibraryChange: ((Library) -> Void)?
    /// The header's Settings button; the shelf has already closed.
    var onOpenSettings: (() -> Void)?
    /// The ask card's Send feedback, with where it came from for the state log.
    var onOpenFeedback: ((String) -> Void)?

    let view: ShelfView
    private(set) var library: Library
    var pages: [Page] { library.pages }
    /// Nil for a run that must never write the library: every edit is refused.
    private let writer: LibraryWriter?
    /// Where an unreadable library was moved aside, for the notice's Show File.
    private let kept: URL?
    private let popover = MissingPopover()
    private var presenceCheck: Task<Void, Never>?
    private var wakeObserver: (any NSObjectProtocol)?
    /// The committed page, an index into `pages`: the next toggle opens on it.
    private var lastPage = 0
    private var iconScale: CGFloat = 0
    private let signposter = OSSignposter(subsystem: "app.hotbar.Hotbar", category: "open")
    let stateLog: StateLog?
    private var dockPreferences = DockPreferences.read()
    private var dockAnchors: [CGDirectDisplayID: CGPoint] = [:]
    /// Free placement's origin per display, relative to the screen's bottom-left corner, saved when a drag ends.
    private var freeOrigins = ShelfController.readFreeOrigins()
    private var outsideClickMonitor: Any?
    private var mouseUpMonitor: Any?
    /// Closes on Pointer leaves: the leave rule, the tracking area's owner and the check due when the wait ends.
    private var pointerStay: PointerStay?
    private var pointerWatcher: PointerWatcher?
    private var pointerMonitor: Any?
    private var pointerInside = false
    private var pointerCheck: DispatchWorkItem?
    /// The page menu, a context menu or an icon drag is up: Pointer leaves waits for it to end.
    private var menuOpen = false
    private var dragging = false
    /// An open panel (Locate…, Add App…) is up over the shelf: it stays open whatever Closes on says (Paper 20r).
    private var openPanelUp = false
    private let menuActions = MenuActions()
    private var finishShowPending = false
    /// Onboarding's Look and Done steps show the shelf beside their window, which keeps key.
    private var takesKeyOnShow = true
    private var commitObserver: CFRunLoopObserver?
    private var screenObserver: (any NSObjectProtocol)?
    private var activationObserver: (any NSObjectProtocol)?
    private var anchors: [NSWindow] = []
    /// The last app other than Hotbar to become active: where closing a Dock-opened shelf hands focus back.
    private var previousApp: NSRunningApplication?
    /// The search or filter on the shelf now (ShelfControllerSearch.swift).
    var session = SearchSession()
    let macSearch = MacAppSearch()
    private var askCard = AskCardStore.load()
    /// The day an open last showed the notice strip: the ask waits for the next day (Paper 20i).
    private var noticeDay: UseDay?
    private var dayObserver: (any NSObjectProtocol)?
    #if DEBUG
    private let dockProbe = DockProbe()
    #endif

    /// Opens on the library's first page until a flip, the page menu or a page shortcut commits another. A load that
    /// found a problem says so in the notice strip.
    init(loaded: LibraryFile.Loaded) {
        library = loaded.library
        writer = loaded.writer
        kept = loaded.kept
        view = ShelfView(library: library, writable: loaded.writer != nil, shortcuts: library.pageShortcuts)
        panel = ShelfPanel(contentView: view)
        stateLog = StateLog.open(panel: panel)
        view.onEvent = { [weak self] in self?.viewEvent($0) }
        applySettings()
        if let notice = loaded.notice {
            view.setNotice(notice.strip(showsFile: loaded.kept != nil))
            stateLog?.record(.notice, reason: notice.reason)
        }
        decideAskCard()
        prepareIcons()
        checkPresence()
        installCommitObserver()
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.screensChanged() }
        }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.checkPresence()
                self?.decideAskCard()
            }
        }
        dayObserver = NotificationCenter.default.addObserver(forName: .NSCalendarDayChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.decideAskCard() }
        }
        trackPreviousApp()
        warm()
        placeAnchors()
    }

    // MARK: Triggers

    /// A Dock click when the pointer is in the Dock's band; otherwise Finder, Spotlight or `open`.
    func reopen() {
        let pointer = NSEvent.mouseLocation
        let inDockBand = Self.screen(containing: pointer).map { band(on: $0).contains(pointer) } ?? false
        trigger(inDockBand ? .dock : .reopenOther)
    }

    /// The toggles open on the last committed page; a page shortcut names its page.
    func trigger(_ trigger: Trigger, page: Int? = nil) {
        let page = page ?? lastPage
        let outcome = state.trigger(trigger, page: pages[page].id, at: ProcessInfo.processInfo.systemUptime)
        stateLog?.record(.trigger, trigger: trigger, reason: outcome == .swallow ? "swallowed" : nil, page: pages[page].id)
        switch outcome {
        case .show: show(trigger, page: page)
        case .hide: hide(.sameTrigger)
        case .swallow: handBack()
        case .switchPage: switchPage(to: page)
        }
    }

    func dismiss(_ dismissal: Dismissal) {
        guard state.dismiss(dismissal) else { return }
        hide(dismissal)
    }

    /// Opens the shelf where its placement puts it, leaving keyboard focus with the onboarding window.
    func showBesideOnboarding() {
        guard !state.isShown else { return }
        takesKeyOnShow = false
        trigger(.reopenOther)
        if !state.isShown { takesKeyOnShow = true }
    }

    /// Closes a shelf onboarding opened, leaving focus with the onboarding window.
    func closeForOnboarding() {
        if state.dismiss(.esc) { hide(.esc, logged: "onboarding", handsBack: false) }
    }

    /// Onboarding finished with the shelf open: it takes keyboard focus as if just opened.
    func takeKeyIfShown() {
        if state.isShown { panel.makeKey() }
    }

    // MARK: Show and hide

    /// The frame-critical half: placement, the page strip, order in. `finishShow` runs after Core Animation's commit.
    private func show(_ trigger: Trigger, page: Int) {
        let interval = signposter.beginInterval("show", id: signposter.makeSignpostID())
        #if DEBUG
        dockProbe.onShow(trigger: trigger, panel: panel)
        #endif
        place(savingDockAnchor: trigger == .dock)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        view.open(on: page)
        CATransaction.commit()
        panel.orderFrontRegardless()
        finishShowPending = true
        lastPage = page
        signposter.endInterval("show", interval)
        stateLog?.record(.show, trigger: trigger, page: pages[page].id)
    }

    /// A page shortcut for another page while the shelf is open. Keys never animate.
    private func switchPage(to page: Int) {
        endSession()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        view.switchPage(to: page, .shortcut)
        CATransaction.commit()
    }

    /// makeKey and the outside-click monitor are WindowServer round trips the first frame doesn't need.
    private func finishShow() {
        guard state.isShown else { return }
        let interval = signposter.beginInterval("finishShow", id: signposter.makeSignpostID())
        panel.warming = false
        if takesKeyOnShow { panel.makeKey() }
        takesKeyOnShow = true
        view.syncMenu()
        countAskDay()
        if outsideClickMonitor == nil {
            outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) {
                [weak self] event in self?.outsideClick(event)
            }
        }
        if library.settings.stayOpen.closesWhenPointerLeaves { watchPointer() }
        signposter.endInterval("finishShow", interval)
    }

    /// A launch lets the launched app take focus. An outside click away from the Dock already gave the clicked app
    /// focus, so Hotbar only steps aside. Everything else hands focus back. Presence is checked again once the shelf is
    /// gone, never on the way in.
    /// `logged` names a close the dismissal doesn't, and `handsBack` false leaves focus alone for a Hotbar window that
    /// opens next.
    private func hide(_ dismissal: Dismissal, logged: String? = nil, handsBack: Bool = true) {
        finishShowPending = false
        if let monitor = outsideClickMonitor {
            NSEvent.removeMonitor(monitor)
            outsideClickMonitor = nil
        }
        stopWatchingPointer()
        closePopover()
        panel.orderOut(nil)
        #if DEBUG
        dockProbe.onHide(panel: panel)
        #endif
        endSession()
        view.reset()
        stateLog?.record(.hide, reason: logged ?? dismissal.reason.rawValue, page: pages[lastPage].id)
        decideAskCard()
        switch dismissal {
        case _ where !handsBack, .launch: break
        case .outsideClick(inDockBand: false, _): if NSApp.isActive, !otherWindowOpen { NSApp.hide(nil) }
        case .esc, .sameTrigger, .pointerLeft, .outsideClick(inDockBand: true, _): handBack()
        }
        checkPresence()
        onHide?(dismissal.reason)
    }

    /// Only a left press in the Dock band can be a Dock click on Hotbar, so only it arms the swallow window. A right or
    /// middle press there still hands focus back, but never waits for a left mouse-up that belongs to a later click.
    /// A shelf kept until clicked stays open (Paper 20l); a click on Hotbar's Dock icon then closes it as a trigger.
    private func outsideClick(_ event: NSEvent) {
        guard !ignoresOutsideClicks, library.settings.stayOpen.closesOnOutsideClick else { return }
        let pointer = NSEvent.mouseLocation
        let inDockBand = Self.screen(containing: pointer).map { band(on: $0).contains(pointer) } ?? false
        let armed = inDockBand && event.type == .leftMouseDown
        guard state.dismiss(.outsideClick(inDockBand: armed, at: event.timestamp)) else { return }
        if armed { watchMouseUp() }
        hide(.outsideClick(inDockBand: inDockBand, at: event.timestamp))
    }

    /// The Dock sends its reopen after the click's mouse-up, so the swallow window runs from there.
    private func watchMouseUp() {
        if let monitor = mouseUpMonitor { NSEvent.removeMonitor(monitor) }
        mouseUpMonitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp) { [weak self] event in
            guard let self else { return }
            state.mouseUp(at: event.timestamp)
            if let monitor = mouseUpMonitor { NSEvent.removeMonitor(monitor) }
            mouseUpMonitor = nil
        }
    }

    /// A Dock click activated Hotbar, so closing hands focus back to the app that was in front before, unless another
    /// Hotbar window is open. With no such app, one that quit or refuses, or one with no window on this Space (activating
    /// it would switch Spaces), Hotbar hides and macOS picks. After a launch the launched app takes focus instead, so this
    /// runs only if the launch fails.
    private func handBack() {
        guard NSApp.isActive, !otherWindowOpen else { return }
        if let app = previousApp, !app.isTerminated, Self.hasWindowOnScreen(app) {
            NSApp.yieldActivation(to: app)
            if app.activate(from: .current, options: []) {
                stateLog?.record(.handBack, app: app.bundleIdentifier)
                return
            }
        }
        NSApp.hide(nil)
        stateLog?.record(.handBack, reason: "hide")
    }

    /// Only on close, never on the open path: one window-list read, with no window names, so no permission.
    private static func hasWindowOnScreen(_ app: NSRunningApplication) -> Bool {
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return windows.contains {
            ($0[kCGWindowOwnerPID as String] as? Int32) == app.processIdentifier && ($0[kCGWindowLayer as String] as? Int) == 0
        }
    }

    private var otherWindowOpen: Bool {
        NSApp.windows.contains { $0 !== panel && !anchors.contains($0) && $0.isVisible }
    }

    /// Seeds from the app in front at launch and follows every activation of another app. Nothing on the open path.
    private func trackPreviousApp() {
        let own = ProcessInfo.processInfo.processIdentifier
        if let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier != own { previousApp = front }
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] notification in
            guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.processIdentifier != own
            else { return }
            MainActor.assumeIsolated { self?.previousApp = app }
        }
    }

    // MARK: Placement

    /// On the display under the pointer, or on `shown`: an edit or the notice closing resizes the shelf where it is, even
    /// when the pointer let go of an icon on another display.
    private func place(savingDockAnchor: Bool, on shown: NSScreen? = nil) {
        let pointer = NSEvent.mouseLocation
        guard let screen = shown ?? Self.screen(containing: pointer) else { return }
        let display = screen.displayID
        if savingDockAnchor { dockAnchors[display] = pointer }
        let placement = placement
        let frame = band(on: screen).shelfFrame(size: view.layout.size, strip: view.stripHeight, placement: placement, dockAnchor: dockAnchors[display],
                                                freeOrigin: placement == .free ? freeOrigins[display] : nil)
        if panel.frame != frame { panel.setFrame(frame, display: false) }
    }

    /// A drag of the header let go: the shelf opens there on this display from now on.
    private func saveFreeOrigin() {
        guard let screen = panel.screen else { return }
        freeOrigins[screen.displayID] = CGPoint(x: panel.frame.minX - screen.frame.minX, y: panel.frame.minY - screen.frame.minY)
        let saved = freeOrigins.reduce(into: [String: [Double]]()) { $0[String($1.key)] = [$1.value.x, $1.value.y] }
        UserDefaults.standard.set(saved, forKey: Self.freeOriginsKey)
    }

    private static let freeOriginsKey = "freeOrigins"

    private static func readFreeOrigins() -> [CGDirectDisplayID: CGPoint] {
        let saved = UserDefaults.standard.dictionary(forKey: freeOriginsKey) as? [String: [Double]] ?? [:]
        return saved.reduce(into: [:]) { origins, entry in
            guard let display = CGDirectDisplayID(entry.key), entry.value.count == 2 else { return }
            origins[display] = CGPoint(x: entry.value[0], y: entry.value[1])
        }
    }

    private func band(on screen: NSScreen) -> DockBand {
        DockBand(screen: screen.frame, visible: screen.visibleFrame, dock: dockPreferences)
    }

    private func screensChanged() {
        dockPreferences = .read()
        placeAnchors()
        prepareIcons()
        if state.isShown { place(savingDockAnchor: false) }
    }

    private static func screen(containing point: NSPoint) -> NSScreen? {
        NSScreen.screens.first { NSMouseInRect(point, $0.frame, false) } ?? NSScreen.main
    }

    // MARK: Icons and launching

    private func viewEvent(_ event: ShelfView.Event) {
        switch event {
        case .escape: escape()
        case .pointerDown: closePopover()
        case let .press(app): stateLog?.record(.press, app: app.bundleID)
        case let .label(app): stateLog?.record(.label, app: app.bundleID)
        case let .launch(app, reason): launch(app, reason: reason)
        case let .missing(app, index): openPopover(app, index: index)
        case let .page(page, change): committed(page, change)
        case .menuOpened:
            menuOpen = true
            stateLog?.record(.menuOpened)
        case .menuClosed:
            menuOpen = false
            stateLog?.record(.menuClosed)
            #if DEBUG
            dockProbe.onMenuClosed(isShown: state.isShown)
            #endif
            recheckPointer()
        case let .contextMenu(index, event): contextMenu(index, event: event)
        case let .drag(drag): dragged(drag)
        case let .edit(edits, reason): apply(edits, reason: reason)
        case let .notice(action): closeNotice(showingFile: action == .showFile)
        case .moved: saveFreeOrigin()
        case let .search(text): searchChanged(text)
        case .filterMenu: openFilterMenu()
        case let .filterPicked(filter): pickFilter(filter)
        case let .scopePicked(scope): pickScope(scope)
        case .allPages: pickScope(.allPages)
        case .clearFilter: clearFilter("x")
        case .settings: openSettings()
        case let .openResult(app, reason): launch(app, reason: reason)
        case let .openMacApp(app, reason): launch(app.app, reason: reason)
        case let .addMacApp(app): addFromMac(app)
        case let .focus(index, reason): stateLog?.record(.focus, reason: reason, index: index)
        case let .askCard(action): askCardPicked(action)
        }
    }

    /// A flip, the page menu, a page shortcut or a held drag committed another page. A popover over the page left closes.
    private func committed(_ page: Int, _ change: PageChange) {
        _ = state.select(pages[page].id)
        lastPage = page
        stateLog?.record(.page, reason: change.rawValue, page: pages[page].id)
        closePopover()
    }

    /// The header's Settings button: the shelf closes without handing focus back, since the Settings window takes it.
    private func openSettings() {
        if state.dismiss(.esc) { hide(.esc, logged: "settings", handsBack: false) }
        onOpenSettings?()
    }

    /// Mouse-up on an icon. The launch request goes out first, then the shelf closes in the same run-loop turn, unless
    /// it's pinned (Paper 20m). The app opens from its saved path, never another copy that shares its bundle ID.
    func launch(_ app: AppRef, reason: String) {
        let interval = signposter.beginInterval("launch", id: signposter.makeSignpostID())
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSApp.yieldActivation(toApplicationWithBundleIdentifier: app.bundleID)
        NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: app.path), configuration: configuration) { [weak self] _, error in
            guard let error else { return }
            Self.log.error("Opening \(app.path) failed: \(error.localizedDescription)")
            Task { @MainActor in self?.handBack() }
        }
        signposter.endInterval("launch", interval)
        stateLog?.record(.launch, reason: reason, app: app.bundleID)
        if library.settings.stayOpen.closesOnLaunch { dismiss(.launch) }
    }

    /// Rasterizes every page's icons off the main actor at the sharpest screen's scale, each app once however many pages
    /// hold it. Until they land, and if a shortcut opens the shelf first, the tiles show placeholders that the icons
    /// replace in place.
    private func prepareIcons() {
        let scale = NSScreen.screens.map(\.backingScaleFactor).max() ?? 2
        guard scale != iconScale else { return }
        iconScale = scale
        renderIcons(allApps)
    }

    /// Each app on any page, once.
    var allApps: [AppRef] {
        var seen: Set<String> = []
        return pages.flatMap(\.items).filter { seen.insert($0.path).inserted }
    }

    private func renderIcons(_ apps: [AppRef]) {
        guard !apps.isEmpty else { return }
        let scale = iconScale
        Task { [weak self] in
            let icons = await ShelfIcon.render(apps, scale: scale)
            guard let self, scale == iconScale else { return }
            var rendered: [String: ShelfIcon] = [:]
            for (app, icon) in zip(apps, icons) { rendered[app.path] = icon }
            view.setIcons(rendered, scale: scale)
        }
    }

    // MARK: Editing and saving

    private func dragged(_ drag: ShelfView.DragEvent) {
        switch drag {
        case let .entered(app): stateLog?.record(.dragEntered, app: app.bundleID, page: pages[view.strip.page].id)
        case let .began(app, page, index):
            dragging = true
            stateLog?.record(.dragBegan, app: app.bundleID, page: page, index: index)
        case let .refused(refusal, app, page): stateLog?.record(.refused, reason: refusal.reason, app: app.bundleID, page: page)
        case let .ended(result):
            dragging = false
            stateLog?.record(.dragEnded, reason: result)
            recheckPointer()
        }
    }

    /// Applies a drop or a popover choice, then writes the file in the background. `reason` names a removal (drag_out,
    /// remove) or a relink (use, locate); `page` is the clicked tile's page for a relink. A run that can't save refuses.
    func apply(_ edits: [Edit], reason: String?, page: PageID? = nil) {
        guard let writer else {
            if let app = edits.lazy.compactMap(\.app).first {
                stateLog?.record(.refused, reason: DropRefusal.readOnly.reason, app: app.bundleID, page: page ?? pages[view.strip.page].id)
            }
            return
        }
        var next = library
        var lines: [EditLine] = []
        do {
            for edit in edits {
                if let line = EditLine(edit, in: next, reason: reason, page: page) { lines.append(line) }
                try next.apply(edit)
            }
        } catch {
            Self.log.error("Edit refused: \(String(describing: error))")
            return
        }
        let committed = pages[lastPage].id
        library = next
        lastPage = pages.firstIndex { $0.id == committed } ?? min(lastPage, pages.count - 1)
        for line in lines {
            stateLog?.record(line.event, reason: line.reason, app: line.app.bundleID, page: line.page, index: line.index, from: line.from,
                             path: line.path)
        }
        applySettings()
        if view.update(library, page: lastPage), state.isShown { place(savingDockAnchor: false, on: panel.screen) }
        if session.isActive { refreshResults() }
        renderIcons(view.unrendered(allApps))
        checkPresence()
        onLibraryChange?(library)
        writer.save(library) { [weak self] error in
            if let error {
                self?.stateLog?.record(.saveFailed, reason: error.localizedDescription)
            } else {
                self?.stateLog?.record(.saved)
            }
        }
    }

    /// The settings the shelf draws or behaves by, from the library. Placement is read on the next open.
    private func applySettings() {
        panel.setPinned(library.settings.stayOpen.floats)
        view.setOpacity(library.settings.opacity)
        view.movable = library.settings.placement == .free
        view.numberKeys = library.settings.numberKeys
    }

    /// The committed page, for the search's Add to <page> and results.
    var lastPageIndex: Int { lastPage }
    var popoverShown: Bool { popover.isShown }

    func dismissPopover() {
        closePopover()
    }

    /// Waits for the last write, for quitting.
    func flush() {
        writer?.flush()
    }

    // MARK: Missing apps

    /// A stat per app off the main actor, at launch, after every close, on wake and after an edit. A check that a
    /// newer one replaced is dropped.
    private func checkPresence() {
        let apps = allApps
        presenceCheck?.cancel()
        presenceCheck = Task { [weak self] in
            let missing = await Presence.check(apps)
            guard !Task.isCancelled else { return }
            self?.setMissing(missing)
        }
    }

    /// Logs each tile that became missing, then dims them. An app that came back is drawn again from its bundle.
    private func setMissing(_ missing: [String: Relink]) {
        let old = view.missing
        renderIcons(allApps.filter { old[$0.path] != nil && missing[$0.path] == nil })
        for page in pages {
            for (index, app) in page.items.enumerated() where old[app.path] == nil {
                guard let relink = missing[app.path] else { continue }
                stateLog?.record(.missing, reason: relink.reason, app: app.bundleID, page: page.id, index: index)
            }
        }
        view.setMissing(missing)
    }

    /// Mouse-up on a tile whose app isn't on disk. LaunchServices is asked again here, so the offer is current.
    private func openPopover(_ app: AppRef, index: Int) {
        let relink = Presence.relink(app)
        var missing = view.missing
        missing[app.path] = relink
        setMissing(missing)
        guard let icon = view.iconScreenFrame(index) else { return }
        let page = pages[view.strip.page].id
        popover.show(for: app, name: view.name(of: app), relink: relink, enabled: writer != nil, below: icon, over: panel) { [weak self] choice in
            guard let self else { return }
            stateLog?.record(.popoverClosed, app: app.bundleID)
            switch choice {
            case let .use(copy): apply([.relinkApp(app, to: copy)], reason: "use", page: page)
            case .remove: apply([.removeApp(app, page: page)], reason: "remove", page: page)
            case .locate: locate(app, page: page)
            }
        }
        stateLog?.record(.popoverOpened, reason: relink.reason, app: app.bundleID)
    }

    private func closePopover() {
        guard let app = popover.app else { return }
        popover.close()
        stateLog?.record(.popoverClosed, app: app.bundleID)
    }

    /// An open panel above the shelf, apps only, starting in /Applications. Hotbar activates for it, so it takes keys.
    private func locate(_ app: AppRef, page: PageID) {
        chooseApp(title: "Locate \(view.name(of: app))", prompt: nil) { [weak self] url in
            let copy = AppRef(bundleID: Bundle(url: url)?.bundleIdentifier ?? app.bundleID, path: url.standardizedFileURL.path)
            self?.apply([.relinkApp(app, to: copy)], reason: "locate", page: page)
        }
    }

    /// Add App… (Paper 20r): the app goes at the end of the page.
    private func addApp(to page: PageID) {
        chooseApp(title: "Add App", prompt: "Add") { [weak self] url in
            guard let bundleID = Bundle(url: url)?.bundleIdentifier else { return }
            self?.apply([.addApp(AppRef(bundleID: bundleID, path: url.standardizedFileURL.path), page: page)], reason: nil)
        }
    }

    private func chooseApp(title: String, prompt: String?, chosen: @escaping (URL) -> Void) {
        let open = NSOpenPanel()
        open.title = title
        if let prompt { open.prompt = prompt }
        open.allowedContentTypes = [.applicationBundle]
        open.allowsMultipleSelection = false
        open.canChooseDirectories = false
        open.directoryURL = URL(fileURLWithPath: "/Applications")
        open.level = NSWindow.Level(rawValue: panel.level.rawValue + 1)
        open.appearance = NSAppearance(named: .darkAqua)
        open.collectionBehavior = .moveToActiveSpace
        openPanelUp = true
        NSApp.activate()
        open.begin { [weak self] response in
            self?.openPanelUp = false
            if response == .OK, let url = open.url { chosen(url) }
            self?.recheckPointer()
        }
    }

    // MARK: Context menus

    /// A right-click on the plain page (Paper 20p, 20q): empty space offers Add App…, greyed on a full page; an app
    /// offers Open, Show in Finder and Remove; a missing app repeats its popover's choices.
    private func contextMenu(_ index: Int?, event: NSEvent) {
        let page = pages[view.strip.page]
        let actions = menuActions
        let menu = NSMenu()
        menu.appearance = NSAppearance(named: .darkAqua)
        menu.autoenablesItems = false
        let kind: String
        if let index, index < page.items.count {
            let app = page.items[index]
            if FileManager.default.fileExists(atPath: app.path) {
                kind = "app"
                menu.addItem(actions.item("Open") { [weak self] in self?.launch(app, reason: "menu") })
                menu.addItem(actions.item("Show in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: app.path)])
                })
                menu.addItem(.separator())
            } else {
                kind = "missing"
                menu.addItem(actions.item("\(view.name(of: app)) is missing", enabled: false) {})
                menu.addItem(.separator())
                if case let .use(copy) = Presence.relink(app) {
                    let path = (copy.path as NSString).abbreviatingWithTildeInPath
                    menu.addItem(actions.item("Use \u{201C}\(path)\u{201D}", enabled: writer != nil) { [weak self] in
                        self?.apply([.relinkApp(app, to: copy)], reason: "use", page: page.id)
                    })
                }
                menu.addItem(actions.item("Locate\u{2026}", enabled: writer != nil) { [weak self] in self?.locate(app, page: page.id) })
            }
            menu.addItem(actions.item("Remove from \u{201C}\(page.title)\u{201D}", enabled: writer != nil) { [weak self] in
                self?.apply([.removeApp(app, page: page.id)], reason: "remove", page: page.id)
            })
        } else {
            kind = "empty"
            menu.addItem(actions.item("Add App\u{2026}", enabled: writer != nil && page.items.count < Page.capacity) { [weak self] in
                self?.addApp(to: page.id)
            })
        }
        menuOpen = true
        stateLog?.record(.menuOpened, reason: kind, page: page.id)
        NSMenu.popUpContextMenu(menu, with: event, for: view)
        menuOpen = false
        stateLog?.record(.menuClosed, reason: kind)
        recheckPointer()
    }

    // MARK: Closes on Pointer leaves

    /// Paper 20o: the shelf goes when the pointer leaves, as an auto-hiding Dock starts to (PointerStay.dockHideStart).
    private func watchPointer() {
        stopWatchingPointer()
        var stay = PointerStay()
        pointerInside = panel.frame.contains(NSEvent.mouseLocation)
        stay.pointer(inside: pointerInside, at: CACurrentMediaTime())
        pointerStay = stay
        let watcher = PointerWatcher { [weak self] in self?.pointerMoved() }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: watcher)
        view.addTrackingArea(area)
        watcher.area = area
        pointerWatcher = watcher
        pointerMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged, .rightMouseDragged]) {
            [weak self] _ in self?.pointerMoved()
        }
    }

    /// Where the pointer is decides, not which window is under it: a window that opens over the shelf under a still
    /// pointer (a launched app's) sends the tracking area an exit, but the pointer hasn't left.
    private func pointerMoved() {
        let inside = panel.frame.contains(NSEvent.mouseLocation)
        guard inside != pointerInside else { return }
        pointerInside = inside
        pointer(inside: inside)
    }

    private func stopWatchingPointer() {
        pointerCheck?.cancel()
        pointerCheck = nil
        if let area = pointerWatcher?.area { view.removeTrackingArea(area) }
        pointerWatcher = nil
        if let pointerMonitor { NSEvent.removeMonitor(pointerMonitor) }
        pointerMonitor = nil
        pointerStay = nil
    }

    private func pointer(inside: Bool) {
        guard var stay = pointerStay else { return }
        stay.pointer(inside: inside, at: CACurrentMediaTime())
        pointerStay = stay
        pointerCheck?.cancel()
        pointerCheck = nil
        if let deadline = stay.deadline { scheduleCheck(at: deadline) }
    }

    private func scheduleCheck(at deadline: TimeInterval) {
        let check = DispatchWorkItem { [weak self] in self?.checkPointer() }
        pointerCheck = check
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, deadline - CACurrentMediaTime()), execute: check)
    }

    /// The wait ran out with the pointer still away. A menu, a drag or an open panel holds the shelf until it ends.
    private func checkPointer() {
        pointerCheck = nil
        guard state.isShown, var stay = pointerStay, stay.closes(at: CACurrentMediaTime()) else { return }
        if panel.frame.contains(NSEvent.mouseLocation) {
            stay.pointer(inside: true, at: CACurrentMediaTime())
            pointerStay = stay
            pointerInside = true
            return
        }
        guard !menuOpen, !dragging, !openPanelUp, !popover.isShown, !session.filterMenuOpen else { return }
        dismiss(.pointerLeft)
    }

    /// Something that held the shelf open ended: if the pointer is still away, the wait starts over.
    private func recheckPointer() {
        guard state.isShown, pointerStay != nil, pointerCheck == nil, !panel.frame.contains(NSEvent.mouseLocation) else { return }
        pointer(inside: true)
        pointer(inside: false)
        pointerInside = false
    }

    // MARK: Ask card

    /// Whether the next open shows the ask: at launch, after every close, on a new day and on wake, never while opening,
    /// so the strip is in place before the shelf orders in. Not on a day the notice showed.
    private func decideAskCard() {
        guard !state.isShown else { return }
        let today = AskCardStore.today
        view.setAskCard(askCard != .done && askCard.shows(on: today) && noticeDay != today)
    }

    /// After the first frame: this open counts as a day of use, unless a notice strip took the top of the shelf.
    private func countAskDay() {
        if view.notice != nil { noticeDay = AskCardStore.today }
        guard askCard != .done, view.notice == nil else { return }
        let next = askCard.opened(on: AskCardStore.today)
        if next != askCard {
            askCard = next
            AskCardStore.save(next)
        }
        if view.showsAskCard { stateLog?.record(.askCard, reason: "shown") }
    }

    /// Any button ends the ask for good, and the strip goes with the header, grid and dots staying put (Paper 18b). Star
    /// opens the repository in the browser; Send feedback closes the shelf for the Feedback window, which would
    /// otherwise open under it.
    private func askCardPicked(_ action: AskCardStrip.Action) {
        askCard = .done
        AskCardStore.save(.done)
        stateLog?.record(.askCard, reason: action.rawValue)
        view.setAskCard(false)
        if state.isShown { resizeKeepingHeader() }
        switch action {
        case .star:
            if let url = URL(string: "https://github.com/rickbarcellos/hotbar") { NSWorkspace.shared.open(url) }
        case .feedback:
            if state.dismiss(.esc) { hide(.esc, logged: "feedback", handsBack: false) }
            onOpenFeedback?("ask_card")
        case .close:
            break
        }
    }

    /// The search field hides the ask while it's open.
    func setAskHidden(_ hidden: Bool) {
        let before = view.stripHeight
        view.setAskHidden(hidden)
        if state.isShown, view.stripHeight != before { resizeKeepingHeader() }
    }

    /// The strip above the header came or went: the header, grid and dots stay where they are, and a shelf that would
    /// leave the screen moves down just enough.
    private func resizeKeepingHeader() {
        var frame = panel.frame
        frame.size.height = view.frame.height
        if let visible = panel.screen?.visibleFrame, frame.maxY > visible.maxY - DockBand.gap {
            frame.origin.y = max(visible.minY, visible.maxY - DockBand.gap - frame.height)
        }
        panel.setFrame(frame, display: true)
    }

    // MARK: Notice

    /// Show File reveals the kept file in Finder. Either button closes the strip and the shelf shrinks back at once.
    private func closeNotice(showingFile: Bool) {
        if showingFile, let kept { NSWorkspace.shared.activateFileViewerSelecting([kept]) }
        view.setNotice(nil)
        stateLog?.record(.noticeClosed)
        if state.isShown { place(savingDockAnchor: false, on: panel.screen) }
    }

    /// Orders the panel in off-screen once so the first real open finds the window server, material and text caches warm.
    /// It refuses key meanwhile, so the launch activating Hotbar never makes it key.
    private func warm() {
        panel.warming = true
        panel.setFrameOrigin(NSPoint(x: -30000, y: -30000))
        panel.orderFrontRegardless()
        Timer.scheduledTimer(withTimeInterval: 0.4, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.panel.warming = false
                guard !self.state.isShown else { return }
                self.panel.orderOut(nil)
            }
        }
    }

    /// A Dock click activates Hotbar, and Stage Manager moves the current stage into the strip when the active app
    /// has no window on it. One invisible, click-through window per display keeps Hotbar on every stage.
    private func placeAnchors() {
        anchors.forEach { $0.orderOut(nil) }
        anchors = NSScreen.screens.map { screen in
            let anchor = NSWindow(contentRect: NSRect(origin: screen.frame.origin, size: NSSize(width: 1, height: 1)), styleMask: .borderless, backing: .buffered, defer: false)
            anchor.isOpaque = false
            anchor.backgroundColor = .clear
            anchor.ignoresMouseEvents = true
            anchor.canHide = false
            anchor.level = panel.level
            anchor.collectionBehavior = panel.collectionBehavior
            anchor.orderFrontRegardless()
            return anchor
        }
    }

    /// Runs after Core Animation's own before-waiting commit observer (order 2,000,000).
    private func installCommitObserver() {
        let observer = CFRunLoopObserverCreateWithHandler(kCFAllocatorDefault, CFRunLoopActivity.beforeWaiting.rawValue, true, CFIndex.max) {
            [weak self] _, _ in
            MainActor.assumeIsolated {
                guard let self, self.finishShowPending else { return }
                self.finishShowPending = false
                self.finishShow()
            }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        commitObserver = observer
    }
}

/// The state-log line for one edit, read before it applies, so a removal knows the cell it leaves.
private struct EditLine {
    let event: StateLog.Event
    let reason: String?
    let app: AppRef
    let page: PageID
    var index: Int?
    var from: PageID?
    var path: String?

    init?(_ edit: Edit, in library: Library, reason: String?, page clicked: PageID?) {
        switch edit {
        case let .addApp(app, page, at):
            (event, self.reason, self.app, self.page) = (.add, nil, app, page)
            index = at ?? library.page(page)?.items.count
            path = app.path
        case let .moveApp(app, from, to, at):
            (event, self.reason, self.app, page, index, self.from) = (.move, nil, app, to, at, from)
        case let .removeApp(app, page):
            (event, self.reason, self.app, self.page) = (.remove, reason, app, page)
            index = library.page(page)?.items.firstIndex(of: app)
        case let .relinkApp(old, to):
            guard let page = clicked ?? library.pages.first(where: { $0.items.contains(old) })?.id else { return nil }
            (event, self.reason, app, self.page, path) = (.relink, reason, to, page, to.path)
        default:
            return nil
        }
    }
}

extension LibraryLoadPlan.Notice {
    var reason: String {
        switch self {
        case .restored: "restored"
        case .startedOver: "started_over"
        case .readOnly: "read_only"
        }
    }

    /// The notice strip's line, with Show File when the unreadable file was kept.
    func strip(showsFile: Bool) -> ShelfView.Notice {
        switch self {
        case .restored: ShelfView.Notice(text: "Couldn't read your library. Restored the backup.", showsFile: showsFile)
        case .startedOver: ShelfView.Notice(text: "Couldn't read your library. Started a new one.", showsFile: showsFile)
        case .readOnly: ShelfView.Notice(text: "This library is from a newer Hotbar. Changes won't be saved.", showsFile: false)
        }
    }
}

extension DropRefusal {
    var reason: String {
        switch self {
        case .full: "full"
        case .duplicate: "duplicate"
        case .readOnly: "read_only"
        }
    }
}

extension Relink {
    var reason: String {
        switch self {
        case .use: "use"
        case .locate: "locate"
        }
    }
}

extension Edit {
    /// The app an app edit is about.
    var app: AppRef? {
        switch self {
        case let .addApp(app, _, _), let .removeApp(app, _), let .moveApp(app, _, _, _): app
        case let .relinkApp(_, to): to
        default: nil
        }
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }
}

extension DockPreferences {
    /// Keeps the defaults for a key the Dock never wrote: a bottom Dock, and 64 pt tiles, the larger of the
    /// two factory sizes reported, because a guess that's too large only lifts the shelf.
    static func read() -> DockPreferences {
        let defaults = UserDefaults(suiteName: "com.apple.dock")
        var preferences = DockPreferences()
        if let edge = defaults?.string(forKey: "orientation").flatMap(DockEdge.init(rawValue:)) { preferences.edge = edge }
        if let tileSize = defaults?.object(forKey: "tilesize") as? Double, tileSize > 0 { preferences.tileSize = tileSize }
        return preferences
    }
}

/// Owns Pointer leaves' tracking area on the shelf; each enter and exit asks for the pointer's place again.
private final class PointerWatcher: NSResponder {
    let changed: () -> Void
    var area: NSTrackingArea?

    init(_ changed: @escaping () -> Void) {
        self.changed = changed
        super.init()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func mouseEntered(with event: NSEvent) { changed() }
    override func mouseExited(with event: NSEvent) { changed() }
}

/// The context menu's target: each item runs the closure it holds as its represented object.
private final class MenuActions: NSObject {
    func item(_ title: String, enabled: Bool = true, run: @escaping () -> Void) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: #selector(fire), keyEquivalent: "")
        item.target = self
        item.representedObject = run
        item.isEnabled = enabled
        return item
    }

    @objc private func fire(_ item: NSMenuItem) {
        (item.representedObject as? () -> Void)?()
    }
}

#if DEBUG
/// Temporary spike probe gated on /tmp/hotbar_dock_probe_mode; does nothing when absent.
private final class DockProbe {
    private static let modePath = "/tmp/hotbar_dock_probe_mode"
    private static let logPath = "/tmp/hotbar_dock_probe.jsonl"
    private let hi = dlopen("/System/Library/Frameworks/ApplicationServices.framework/Frameworks/HIServices.framework/HIServices", RTLD_NOW)
    private let sky = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW)

    private var activeMode: String?
    private var savedLevel: NSWindow.Level?
    private var savedBehavior: NSWindow.CollectionBehavior?
    private var savedTileSize: Float?
    private var savedMagSize: Float?
    private var savedPresentation: NSApplication.PresentationOptions?
    private var attentionRequest: Int?
    private var dragWindowID: UInt32?

    private typealias GetFloat = @convention(c) () -> Float
    private typealias SetFloatCommit = @convention(c) (Float, UInt32) -> Int32
    private typealias SendDragWin = @convention(c) (Int32, UInt32) -> Int32
    private typealias MainConn = @convention(c) () -> Int32
    private typealias GetDockRect = @convention(c) (Int32, UnsafeMutablePointer<CGRect>, UnsafeMutablePointer<Int32>) -> Int32
    private typealias SetDockRect = @convention(c) (Int32, CGRect, Int32) -> Int32

    private func sym<T>(_ handle: UnsafeMutableRawPointer?, _ name: String, _ type: T.Type) -> T? {
        guard let handle, let p = dlsym(handle, name) else { return nil }
        return unsafeBitCast(p, to: type)
    }

    private func record(_ dict: [String: Any]) {
        var d = dict
        d["t_ns"] = MachTime.continuousNs()
        guard let data = try? JSONSerialization.data(withJSONObject: d, options: [.sortedKeys]) else { return }
        var out = data
        out.append(0x0A)
        let fd = Darwin.open(Self.logPath, O_WRONLY | O_APPEND | O_CREAT, 0o644)
        guard fd >= 0 else { return }
        _ = out.withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) }
        Darwin.close(fd)
    }

    func onShow(trigger: Trigger, panel: ShelfPanel) {
        guard let raw = try? String(contentsOfFile: Self.modePath, encoding: .utf8) else { return }
        let mode = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !mode.isEmpty, mode != "baseline" else {
            record(["phase": "show", "mode": mode, "trigger": trigger.rawValue])
            return
        }
        // Modes suffixed _any trigger on hotkey too; otherwise Dock click only.
        let anyTrigger = mode.hasSuffix("_any")
        let base = anyTrigger ? String(mode.dropLast(4)) : mode
        guard anyTrigger || trigger == .dock else {
            record(["phase": "show_skipped", "mode": mode, "trigger": trigger.rawValue])
            return
        }
        activeMode = base
        switch base {
        case "appkit_presentation":
            let before = NSApp.currentSystemPresentationOptions.rawValue
            savedPresentation = NSApp.presentationOptions
            NSApp.presentationOptions = []
            record(["phase": "show", "mode": base, "before_sys_pres": before, "after_sys_pres": NSApp.currentSystemPresentationOptions.rawValue])
        case "appkit_level_dock":
            savedLevel = panel.level
            savedBehavior = panel.collectionBehavior
            panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) + 1)
            panel.collectionBehavior.insert(.stationary)
            record(["phase": "show", "mode": base, "level": panel.level.rawValue])
        case "appkit_level_screensaver":
            savedLevel = panel.level
            panel.level = .screenSaver
            record(["phase": "show", "mode": base, "level": panel.level.rawValue])
        case "hitoolbox_menu", "hitoolbox_menu_repost":
            let pid = ProcessInfo.processInfo.processIdentifier
            DistributedNotificationCenter.default().postNotificationName(
                Notification.Name("com.apple.HIToolbox.beginMenuTrackingNotification"),
                object: nil,
                userInfo: ["ToolboxMessageEventData": NSNumber(value: pid)],
                deliverImmediately: true
            )
            record(["phase": "show", "mode": base, "pid": pid])
        case "hitoolbox_menu_nopid":
            DistributedNotificationCenter.default().postNotificationName(
                Notification.Name("com.apple.HIToolbox.beginMenuTrackingNotification"),
                object: nil,
                userInfo: nil,
                deliverImmediately: true
            )
            record(["phase": "show", "mode": base])
        case "coredock_tilesize", "coredock_tilesize_rounded":
            if let get = sym(hi, "CoreDockGetTileSize", GetFloat.self),
               let set = sym(hi, "CoreDockSetTileSize", SetFloatCommit.self) {
                let raw = get()
                let sz: Float
                if base == "coredock_tilesize_rounded" {
                    let px = (Double(raw) * 112.0 + 16.0).rounded()
                    sz = Float((px - 16.0 + 0.25) / 112.0)
                } else {
                    sz = raw
                }
                savedTileSize = sz
                let rc = set(sz, 0)
                record(["phase": "show", "mode": base, "raw_tile_size": Double(raw), "tile_size": Double(sz), "rc": rc])
            } else {
                record(["phase": "show", "mode": base, "error": "missing_symbol"])
            }
        case "coredock_magsize":
            if let get = sym(hi, "CoreDockGetMagnificationSize", GetFloat.self),
               let set = sym(hi, "CoreDockSetMagnificationSize", SetFloatCommit.self) {
                let sz = get()
                savedMagSize = sz
                let rc = set(sz, 0)
                record(["phase": "show", "mode": base, "mag_size": Double(sz), "rc": rc])
            } else {
                record(["phase": "show", "mode": base, "error": "missing_symbol"])
            }
        case "coredock_drag_window":
            if let send = sym(hi, "CoreDockSendDragWindowMessage", SendDragWin.self) {
                let wid = UInt32(panel.windowNumber)
                dragWindowID = wid
                let rc = send(1, wid)
                record(["phase": "show", "mode": base, "wid": wid, "rc": rc])
            } else {
                record(["phase": "show", "mode": base, "error": "missing_symbol"])
            }
        case "dock_drag_notif":
            DistributedNotificationCenter.default().postNotificationName(
                Notification.Name("com.apple.dock.drag.started"),
                object: nil, userInfo: nil, deliverImmediately: true
            )
            record(["phase": "show", "mode": base])
        case "skylight_dock_rect":
            if let mc = sym(sky, "SLSMainConnectionID", MainConn.self),
               let getR = sym(sky, "SLSGetDockRectWithOrientation", GetDockRect.self),
               let setR = sym(sky, "SLSSetDockRectWithOrientation", SetDockRect.self) {
                let cid = mc()
                var r = CGRect.zero
                var orient: Int32 = 0
                let grc = getR(cid, &r, &orient)
                let src = setR(cid, r, orient)
                record(["phase": "show", "mode": base, "get_rc": grc, "set_rc": src, "orient": orient,
                        "rect": [r.minX, r.minY, r.width, r.height]])
            } else {
                record(["phase": "show", "mode": base, "error": "missing_symbol"])
            }
        case "user_attention":
            let req = NSApp.requestUserAttention(.criticalRequest)
            attentionRequest = req
            record(["phase": "show", "mode": base, "req": req, "app_active": NSApp.isActive])
        default:
            activeMode = nil
            record(["phase": "show_unknown", "mode": base])
        }
    }

    func onHide(panel: ShelfPanel) {
        guard let mode = activeMode else { return }
        activeMode = nil
        switch mode {
        case "appkit_presentation":
            if let saved = savedPresentation { NSApp.presentationOptions = saved; savedPresentation = nil }
            record(["phase": "hide", "mode": mode])
        case "appkit_level_dock", "appkit_level_screensaver":
            if let lvl = savedLevel { panel.level = lvl; savedLevel = nil }
            if let beh = savedBehavior { panel.collectionBehavior = beh; savedBehavior = nil }
            record(["phase": "hide", "mode": mode])
        case "hitoolbox_menu", "hitoolbox_menu_nopid", "hitoolbox_menu_repost":
            DistributedNotificationCenter.default().postNotificationName(
                Notification.Name("com.apple.HIToolbox.endMenuTrackingNotification"),
                object: nil, userInfo: nil, deliverImmediately: true
            )
            record(["phase": "hide", "mode": mode])
        case "coredock_tilesize", "coredock_tilesize_rounded":
            if let sz = savedTileSize, let set = sym(hi, "CoreDockSetTileSize", SetFloatCommit.self) {
                let rc = set(sz, 1)
                savedTileSize = nil
                record(["phase": "hide", "mode": mode, "tile_size": Double(sz), "rc": rc])
            }
        case "coredock_magsize":
            if let sz = savedMagSize, let set = sym(hi, "CoreDockSetMagnificationSize", SetFloatCommit.self) {
                let rc = set(sz, 1)
                savedMagSize = nil
                record(["phase": "hide", "mode": mode, "mag_size": Double(sz), "rc": rc])
            }
        case "coredock_drag_window":
            if let wid = dragWindowID, let send = sym(hi, "CoreDockSendDragWindowMessage", SendDragWin.self) {
                let rc = send(2, wid)
                dragWindowID = nil
                record(["phase": "hide", "mode": mode, "wid": wid, "rc": rc])
            }
        case "dock_drag_notif":
            DistributedNotificationCenter.default().postNotificationName(
                Notification.Name("com.apple.dock.drag.ended"),
                object: nil, userInfo: nil, deliverImmediately: true
            )
            record(["phase": "hide", "mode": mode])
        case "user_attention":
            if let req = attentionRequest { NSApp.cancelUserAttentionRequest(req); attentionRequest = nil }
            record(["phase": "hide", "mode": mode])
        default:
            record(["phase": "hide", "mode": mode])
        }
    }

    func onMenuClosed(isShown: Bool) {
        guard isShown, activeMode == "hitoolbox_menu_repost" else { return }
        let pid = ProcessInfo.processInfo.processIdentifier
        DistributedNotificationCenter.default().postNotificationName(
            Notification.Name("com.apple.HIToolbox.beginMenuTrackingNotification"),
            object: nil,
            userInfo: ["ToolboxMessageEventData": NSNumber(value: pid)],
            deliverImmediately: true
        )
        record(["phase": "menu_closed_repost", "mode": "hitoolbox_menu_repost", "pid": pid])
    }
}
#endif
