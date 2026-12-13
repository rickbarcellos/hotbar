import AppKit
import HotbarCore

final class MenuGrid: NSView {
    var crossed: ((Bool) -> Void)?

    override func mouseEntered(with event: NSEvent) { crossed?(true) }
    override func mouseExited(with event: NSEvent) { crossed?(false) }
}

final class HoverDelegate: NSResponder, NSApplicationDelegate, NSPopoverDelegate, NSMenuDelegate {
    let folder: URL
    let events: FileHandle
    lazy var shelf = ShelfController(loaded: LibraryFile.load())
    let shelfMenu = NSMenu()
    let item = NSMenuItem(title: "Shelf", action: nil, keyEquivalent: "")
    let popover = NSPopover()
    let grid = MenuGrid()
    var anchor: NSWindow?
    var mode = ""
    var launched = false
    var entered = false
    var handoff: NSTrackingArea?
    var localKeys: Any?

    init(folder: URL) throws {
        self.folder = folder
        let url = folder.appending(path: "host.jsonl")
        if !FileManager.default.fileExists(atPath: url.path) { FileManager.default.createFile(atPath: url.path, contents: nil) }
        events = try FileHandle(forWritingTo: url)
        super.init()
        events.seekToEndOfFile()
    }

    required init?(coder: NSCoder) { nil }

    func record(_ name: String) {
        let pointer = NSEvent.mouseLocation
        let height = NSScreen.screens.first?.frame.height ?? 0
        var row: [String: Any] = ["event": name, "mode": mode, "t": MachTime.continuousNs(), "pointer": [pointer.x, height - pointer.y]]
        if let window = shelf.view.window {
            let f = window.convertToScreen(shelf.view.convert(shelf.view.bounds, to: nil))
            row["grid"] = [f.minX, height - f.maxY, f.width, f.height]
            row["visible"] = window.isVisible
        }
        if let data = try? JSONSerialization.data(withJSONObject: row) {
            events.write(data + Data([10]))
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let original = shelf.view.onEvent
        shelf.view.onEvent = { [weak self] event in
            guard let self else { return }
            switch event {
            case .press: record("press")
            case .label: record("label")
            case .launch(let app, _): launched = true; record(app.bundleID == "com.apple.calculator" ? "calculator" : "otherLaunch")
            case .page: record("page")
            case .contextMenu: record("context")
            case .search: record("search")
            case .focus: record("focus")
            case .escape: record("escape")
            default: break
            }
            original?(event)
            switch event {
            case .escape, .launch:
                if popover.isShown { popover.close() }
                if item.view != nil { shelfMenu.cancelTracking() }
                if let handoff {
                    shelf.view.removeTrackingArea(handoff)
                    self.handoff = nil
                    shelf.panel.orderOut(nil)
                    record("abortedHandoff")
                }
            default: break
            }
        }
        shelfMenu.autoenablesItems = false
        shelfMenu.delegate = self
        shelfMenu.addItem(item)
        localKeys = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .scrollWheel]) { [weak self] event in
            self?.record(event.type == .keyDown ? "keyDown" : "wheel")
            return event
        }
        grid.addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: grid, userInfo: nil))
        grid.crossed = { [weak self] inside in
            guard let self else { return }
            record(inside ? "enter" : "exit")
            if inside { entered = true }
            if !inside, entered, mode == "leave" { shelfMenu.cancelTrackingWithoutAnimation() }
        }
        popover.behavior = .transient
        popover.animates = false
        popover.delegate = self
        record("ready")
    }

    func menuWillOpen(_ menu: NSMenu) { record("willOpen") }
    func menuDidClose(_ menu: NSMenu) { record("didClose") }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        record("terminate")
        if item.view != nil { shelfMenu.cancelTrackingWithoutAnimation() }
        return .terminateNow
    }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        record("dockMenu")
        let dock = NSMenu()
        dock.addItem(withTitle: "Show Shelf", action: #selector(showPanel), keyEquivalent: "").target = self
        return dock
    }

    @objc func showPanel() {
        record("dockAction")
        shelf.reopen()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard let screen = NSScreen.screens.first, let kind = try? String(contentsOf: folder.appending(path: "mode"), encoding: .utf8) else { return false }
        mode = kind
        launched = false
        entered = false
        record("reopen")
        if mode == "panel" {
            shelf.reopen()
            return false
        }
        let band = DockBand(screen: screen.frame, visible: screen.visibleFrame, dock: .read())
        let f = band.shelfFrame(size: shelf.view.layout.size, placement: shelf.placement, dockAnchor: NSEvent.mouseLocation, freeOrigin: nil)
        if mode == "entry" || mode == "clear" || mode == "unwind" {
            let inset: CGFloat = mode == "entry" ? 0 : mode == "clear" ? 54 : 110
            shelf.view.open(on: 0)
            shelf.panel.setFrame(f, display: false)
            var covered = shelf.view.bounds
            covered.origin.y += inset
            covered.size.height -= inset
            let area = NSTrackingArea(rect: covered, options: [.mouseEnteredAndExited, .activeAlways], owner: self, userInfo: nil)
            handoff = area
            shelf.view.addTrackingArea(area)
            shelf.panel.orderFrontRegardless()
            shelf.panel.makeKey()
            record("panel")
            return false
        }
        let delay = mode == "late" ? 0.55 : 0
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { self.present(f) }
        return false
    }

    override func mouseEntered(with event: NSEvent) {
        guard let area = handoff, event.trackingArea === area else { return }
        handoff = nil
        shelf.view.removeTrackingArea(area)
        record("handoff")
        DispatchQueue.main.async {
            let f = self.shelf.panel.frame
            self.shelf.panel.orderOut(nil)
            self.present(f)
        }
    }

    func present(_ f: CGRect) {
        let view = shelf.view
        shelf.panel.contentView = nil
        view.frame = NSRect(origin: .zero, size: f.size)
        view.open(on: 0)
        grid.frame = view.frame
        grid.addSubview(view)
        let sample = Timer(timeInterval: 0.15, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.record("settled") }
        }
        RunLoop.main.add(sample, forMode: .common)
        if mode == "popover" {
            let base = NSWindow(contentRect: NSRect(x: f.midX, y: f.minY, width: 1, height: 1), styleMask: .borderless, backing: .buffered, defer: false)
            base.isOpaque = false
            base.backgroundColor = .clear
            base.ignoresMouseEvents = true
            base.orderFrontRegardless()
            anchor = base
            let vc = NSViewController()
            vc.view = grid
            popover.contentViewController = vc
            popover.contentSize = f.size
            if let position = base.contentView {
                popover.show(relativeTo: position.bounds, of: position, preferredEdge: .maxY)
            }
            record("popover")
            return
        }
        item.view = grid
        record("popup")
        let selected = shelfMenu.popUp(positioning: item, at: NSPoint(x: f.minX, y: f.maxY), in: nil)
        record(selected ? "selected" : "cancelled")
        item.view = nil
        finish()
    }

    func popoverDidClose(_ notification: Notification) {
        record("popoverClosed")
        anchor?.orderOut(nil)
        anchor = nil
        popover.contentViewController = nil
        finish()
    }

    func finish() {
        shelf.view.removeFromSuperview()
        shelf.endSession()
        shelf.view.reset()
        shelf.panel.contentView = shelf.view
        shelf.panel.makeFirstResponder(shelf.view)
        if !launched, NSApp.isActive { NSApp.hide(nil) }
        record("finish")
    }
}

let environment = ProcessInfo.processInfo.environment
guard let path = environment["HOVER_FIXTURE"], environment["HOTBAR_LIBRARY"] != nil else { exit(2) }
let hover = try HoverDelegate(folder: URL(fileURLWithPath: path))
NSApplication.shared.delegate = hover
NSApplication.shared.run()
