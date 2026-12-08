import AppKit
import HotbarCore
import os

/// Owns the shelf's panel and `ShelfState`. Triggers and dismissals come in here; the state decides, this applies it.
final class ShelfController {
    let panel: ShelfPanel
    private(set) var state = ShelfState.hidden(lastDismissal: nil)
    var placement = Placement.dock(.centre)

    private let view: ShelfView
    private let page: Page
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

    init(page: Page) {
        self.page = page
        view = ShelfView(title: page.title)
        panel = ShelfPanel(contentView: view)
        stateLog = StateLog.open(panel: panel)
        view.onEscape = { [weak self] in self?.dismiss(.esc) }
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

    func trigger(_ trigger: Trigger) {
        let outcome = state.trigger(trigger, page: page.id, at: ProcessInfo.processInfo.systemUptime)
        stateLog?.record(.trigger, trigger: trigger, reason: outcome == .swallow ? "swallowed" : nil)
        switch outcome {
        case .show: show(trigger)
        case .hide: hide(.sameTrigger)
        case .swallow: hideAppIfNoOtherWindows()
        }
    }

    func dismiss(_ dismissal: Dismissal) {
        guard state.dismiss(dismissal) else { return }
        hide(dismissal.reason)
    }

    // MARK: Show and hide

    /// The frame-critical half: placement, the page strip, order in. `finishShow` runs after Core Animation's commit.
    private func show(_ trigger: Trigger) {
        let interval = signposter.beginInterval("show", id: signposter.makeSignpostID())
        place(savingDockAnchor: trigger == .dock)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        view.setPage(0)
        CATransaction.commit()
        panel.orderFrontRegardless()
        finishShowPending = true
        signposter.endInterval("show", interval)
        stateLog?.record(.show, trigger: trigger)
    }

    /// makeKey and the outside-click monitor are WindowServer round trips the first frame doesn't need.
    private func finishShow() {
        guard state.isShown else { return }
        let interval = signposter.beginInterval("finishShow", id: signposter.makeSignpostID())
        panel.makeKey()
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
        stateLog?.record(.hide, reason: reason.rawValue)
        hideAppIfNoOtherWindows()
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

    /// A Dock click activated Hotbar; closing hands focus back unless another Hotbar window is open.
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
        let frame = band(on: screen).shelfFrame(size: ShelfView.size, placement: placement, dockAnchor: dockAnchors[display], freeOrigin: nil)
        if panel.frame != frame { panel.setFrame(frame, display: false) }
    }

    private func band(on screen: NSScreen) -> DockBand {
        DockBand(screen: screen.frame, visible: screen.visibleFrame, dock: dockPreferences)
    }

    private func screensChanged() {
        dockPreferences = .read()
        placeAnchors()
        if state.isShown { place(savingDockAnchor: false) }
    }

    private static func screen(containing point: NSPoint) -> NSScreen? {
        NSScreen.screens.first { NSMouseInRect(point, $0.frame, false) } ?? NSScreen.main
    }

    // MARK: Launch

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
