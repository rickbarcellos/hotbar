import AppKit
import HotbarCore
import os

/// Owns the shelf's panel and `ShelfState`. Triggers, dismissals and launches come in here; the state decides, this applies it.
final class ShelfController {
    nonisolated private static let log = Logger(subsystem: "app.hotbar.Hotbar", category: "launch")

    let panel: ShelfPanel
    private(set) var state = ShelfState.hidden(lastDismissal: nil)
    var placement = Placement.dock(.centre)

    private let view: ShelfView
    private let pages: [Page]
    /// The committed page, an index into `pages`: the next toggle opens on it.
    private var lastPage = 0
    private var iconScale: CGFloat = 0
    private let signposter = OSSignposter(subsystem: "app.hotbar.Hotbar", category: "open")
    private let stateLog: StateLog?
    private var dockPreferences = DockPreferences.read()
    private var dockAnchors: [CGDirectDisplayID: CGPoint] = [:]
    private var outsideClickMonitor: Any?
    private var mouseUpMonitor: Any?
    private var finishShowPending = false
    private var commitObserver: CFRunLoopObserver?
    private var screenObserver: (any NSObjectProtocol)?
    private var anchors: [NSWindow] = []

    /// Opens on the library's first page until a flip, the page menu or a page shortcut commits another.
    init(library: Library) {
        pages = library.pages
        view = ShelfView(pages: pages, shortcuts: library.pageShortcuts, layout: ShelfLayout(fullestPage: pages.map(\.items.count).max() ?? 0))
        panel = ShelfPanel(contentView: view)
        stateLog = StateLog.open(panel: panel)
        view.onEvent = { [weak self] in self?.viewEvent($0) }
        prepareIcons()
        installCommitObserver()
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.screensChanged() }
        }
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
        stateLog?.record(.trigger, trigger: trigger, reason: outcome == .swallow ? "swallowed" : nil)
        switch outcome {
        case .show: show(trigger, page: page)
        case .hide: hide(.sameTrigger)
        case .swallow: hideAppIfNoOtherWindows()
        case .switchPage: switchPage(to: page)
        }
    }

    func dismiss(_ dismissal: Dismissal) {
        guard state.dismiss(dismissal) else { return }
        hide(dismissal.reason)
    }

    // MARK: Show and hide

    /// The frame-critical half: placement, the page strip, order in. `finishShow` runs after Core Animation's commit.
    private func show(_ trigger: Trigger, page: Int) {
        let interval = signposter.beginInterval("show", id: signposter.makeSignpostID())
        place(savingDockAnchor: trigger == .dock)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        view.open(on: page)
        CATransaction.commit()
        panel.orderFrontRegardless()
        finishShowPending = true
        lastPage = page
        signposter.endInterval("show", interval)
        stateLog?.record(.show, trigger: trigger)
    }

    /// A page shortcut for another page while the shelf is open. Keys never animate.
    private func switchPage(to page: Int) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        view.switchPage(to: page, .shortcut)
        CATransaction.commit()
    }

    /// makeKey and the outside-click monitor are WindowServer round trips the first frame doesn't need.
    private func finishShow() {
        guard state.isShown else { return }
        let interval = signposter.beginInterval("finishShow", id: signposter.makeSignpostID())
        panel.makeKey()
        view.syncMenu()
        if outsideClickMonitor == nil {
            outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) {
                [weak self] event in self?.outsideClick(event)
            }
        }
        signposter.endInterval("finishShow", interval)
    }

    private func hide(_ reason: HideReason) {
        finishShowPending = false
        if let monitor = outsideClickMonitor {
            NSEvent.removeMonitor(monitor)
            outsideClickMonitor = nil
        }
        panel.orderOut(nil)
        view.reset()
        stateLog?.record(.hide, reason: reason.rawValue)
        if reason != .launch { hideAppIfNoOtherWindows() }
    }

    private func outsideClick(_ event: NSEvent) {
        let pointer = NSEvent.mouseLocation
        let inDockBand = Self.screen(containing: pointer).map { band(on: $0).contains(pointer) } ?? false
        guard state.dismiss(.outsideClick(inDockBand: inDockBand, at: event.timestamp)) else { return }
        if inDockBand { watchMouseUp() }
        hide(.outsideClick)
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

    /// A Dock click activated Hotbar; closing hands focus back unless another Hotbar window is open. After a launch the
    /// launched app takes focus instead, so this runs only if the launch fails.
    private func hideAppIfNoOtherWindows() {
        let otherWindowOpen = NSApp.windows.contains { $0 !== panel && !anchors.contains($0) && $0.isVisible }
        if NSApp.isActive, !otherWindowOpen { NSApp.hide(nil) }
    }

    // MARK: Placement

    private func place(savingDockAnchor: Bool) {
        let pointer = NSEvent.mouseLocation
        guard let screen = Self.screen(containing: pointer) else { return }
        let display = screen.displayID
        if savingDockAnchor { dockAnchors[display] = pointer }
        let frame = band(on: screen).shelfFrame(size: view.layout.size, placement: placement, dockAnchor: dockAnchors[display], freeOrigin: nil)
        if panel.frame != frame { panel.setFrame(frame, display: false) }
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
        case .escape: dismiss(.esc)
        case let .press(app): stateLog?.record(.press, app: app.bundleID)
        case let .label(app): stateLog?.record(.label, app: app.bundleID)
        case let .launch(app): launch(app)
        case let .page(page, _): committed(page)
        case .menuOpened, .menuClosed: break
        }
    }

    /// A flip, the page menu or a page shortcut committed another page.
    private func committed(_ page: Int) {
        _ = state.select(pages[page].id)
        lastPage = page
    }

    /// Mouse-up on an icon. The launch request goes out first, then the shelf closes in the same run-loop turn.
    /// The app opens from its saved path, never another copy that shares its bundle ID.
    private func launch(_ app: AppRef) {
        let interval = signposter.beginInterval("launch", id: signposter.makeSignpostID())
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSApp.yieldActivation(toApplicationWithBundleIdentifier: app.bundleID)
        NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: app.path), configuration: configuration) { [weak self] _, error in
            guard let error else { return }
            Self.log.error("Opening \(app.path) failed: \(error.localizedDescription)")
            Task { @MainActor in self?.hideAppIfNoOtherWindows() }
        }
        signposter.endInterval("launch", interval)
        stateLog?.record(.launch, app: app.bundleID)
        dismiss(.launch)
    }

    /// Rasterizes every page's icons off the main actor at the sharpest screen's scale, each app once however many pages
    /// hold it. Until they land, and if a shortcut opens the shelf first, the tiles show placeholders that the icons
    /// replace in place.
    private func prepareIcons() {
        let scale = NSScreen.screens.map(\.backingScaleFactor).max() ?? 2
        guard scale != iconScale else { return }
        iconScale = scale
        var seen: Set<String> = []
        let apps = pages.flatMap(\.items).filter { seen.insert($0.path).inserted }
        Task { [weak self] in
            let icons = await ShelfIcon.render(apps, scale: scale)
            guard let self, scale == iconScale else { return }
            var rendered: [String: ShelfIcon] = [:]
            for (app, icon) in zip(apps, icons) { rendered[app.path] = icon }
            view.setIcons(rendered, scale: scale)
        }
    }

    /// Orders the panel in off-screen once so the first real open finds the window server, material and text caches warm.
    private func warm() {
        panel.setFrameOrigin(NSPoint(x: -30000, y: -30000))
        panel.orderFrontRegardless()
        Timer.scheduledTimer(withTimeInterval: 0.4, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !self.state.isShown else { return }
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
