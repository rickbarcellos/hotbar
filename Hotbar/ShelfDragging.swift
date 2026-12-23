import AppKit
import HotbarCore

/// One drag over the shelf, from pick-up or entry to drop. HotbarCore decides the zone, the outcome and the gap; this
/// carries them between AppKit's dragging callbacks.
struct ShelfDragState {
    let source: DragSource
    var zone = DragZone.outside
    var outcome = DropOutcome.nothing
    var dwell = DragDwell()
    /// The refusal last logged, so each one is logged once.
    var refusal: DropRefusal?
    var refusalPage: PageID?
    /// The pointer's offset from the centre of the icon it picked up, so a drop lands where the icon was drawn.
    var grab = CGPoint.zero
    /// An outside drag's sequence number. An entry with another one means the last drag ended unseen.
    var sequence: Int?
    /// Pages whose tiles moved for the gap, put back when the drag ends without a drop.
    var touched: Set<Int> = []
}

/// Drag in, reorder, drag across pages and drag out (architecture.md, Drag in, reorder, drag out; Emil motion review 10).
/// The shelf is the drop target for both its own icons and apps from outside, so one path handles both: the hovered
/// cell opens a gap, holding at an edge or a dot turns the page, and a drop applies the edit `Library.apply` allows.
extension ShelfView {
    // MARK: Picking up an icon

    /// The press becomes a drag: the icon leaves its cell at once and follows the pointer, 10% larger, as the system's
    /// drag image. Nothing launches.
    func beginIconDrag(_ index: Int, event: NSEvent) {
        let page = strip.page
        let app = app(index)
        update { _ = $0.up(on: nil) }
        let rest = layout.icon(index)
        let point = convert(event.locationInWindow, from: nil)
        drag = ShelfDragState(source: .shelf(app, page: pages[page].id), grab: CGPoint(x: point.x - rest.midX, y: point.y - rest.midY))
        onEvent?(.drag(.began(app, page: pages[page].id, index: index)))
        let item = NSPasteboardItem()
        item.setString(app.path, forType: .hotbarTile)
        let dragging = NSDraggingItem(pasteboardWriter: item)
        let lifted = rest.insetBy(dx: -rest.width * 0.05, dy: -rest.height * 0.05)
        dragging.setDraggingFrame(lifted, contents: tileImage(page: page, index: index).map { NSImage(cgImage: $0, size: lifted.size) })
        showPreview()
        let session = beginDraggingSession(with: [dragging], event: event, source: self)
        session.animatesToStartingPositionsOnCancelOrFail = false
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .withinApplication ? .move : []
    }

    /// A drop on the shelf has already finished the drag. Anything else ends here: let go off the shelf, the app leaves
    /// the page (never the Mac) and its icon fades where it was let go. Let go on the shelf, cancelled with Esc (the
    /// button is still down) or after the shelf closed, nothing changes and the icon springs back to its cell.
    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        guard let drag, let window, case let .shelf(app, from) = drag.source else { return }
        let point = convert(window.convertPoint(fromScreen: screenPoint), from: nil)
        let icon = CGPoint(x: point.x - drag.grab.x, y: point.y - drag.grab.y)
        if window.frame.contains(screenPoint) || !window.isVisible || !Self.letGo {
            return finishDrag(Self.letGo && isRefused(drag.outcome) ? "refused" : "cancelled", returningFrom: icon)
        }
        switch library.dropOutcome(of: drag.source, at: .outside, on: from, writable: writable) {
        case let .apply(edits):
            fadeAway(app, centredAt: NSPoint(x: screenPoint.x - drag.grab.x, y: screenPoint.y - drag.grab.y))
            finishDrag("removed", applying: edits, reason: "drag_out")
        case let .refused(refusal):
            onEvent?(.drag(.refused(refusal, app, page: from)))
            finishDrag("refused", returningFrom: icon)
        case .nothing:
            finishDrag("cancelled", returningFrom: icon)
        }
    }

    // MARK: Dropping

    func dragEntered(_ info: NSDraggingInfo) -> NSDragOperation {
        if let drag, case .outside = drag.source, drag.sequence != info.draggingSequenceNumber {
            finishDrag("cancelled")
        }
        if drag == nil {
            let apps = Self.apps(on: info.draggingPasteboard)
            guard let first = apps.first else {
                if FileTray.candidate(info) != nil {
                    onEvent?(.fileOffer(sequence: info.draggingSequenceNumber))
                }
                return dragUpdated(info)
            }
            guard !showsResults else { return [] }
            update { $0.leave() }
            setMarkerAccent(pages[strip.page].accent)
            drag = ShelfDragState(source: .outside(apps), sequence: info.draggingSequenceNumber)
            onEvent?(.drag(.entered(first)))
        }
        return dragUpdated(info)
    }

    /// Runs on every move and periodically while the pointer rests, which is what times a hold at an edge or a dot. A file
    /// goes to the tray wherever it is over the shelf. An app needs a page, so it can't drop on a search's or filter's results.
    func dragUpdated(_ info: NSDraggingInfo) -> NSDragOperation {
        guard var drag else { return fileTray?.hover(info) ?? [] }
        guard !showsResults else { return [] }
        let point = convert(info.draggingLocation, from: nil)
        var zone = layout.dragZone(at: point, bounds: bounds, page: strip.page, pageCount: strip.count)
        if let target = drag.dwell.update(zone, at: ProcessInfo.processInfo.systemUptime) {
            let left = strip.page
            strip.show(target)
            pageChanged(from: left, .drag)
            zone = layout.dragZone(at: point, bounds: bounds, page: strip.page, pageCount: strip.count)
        }
        drag.zone = zone
        drag.outcome = library.dropOutcome(of: drag.source, at: zone, on: pages[strip.page].id, writable: writable)
        self.drag = drag
        showPreview()
        showRefusal()
        guard case .apply = drag.outcome else { return [] }
        if case .shelf = drag.source { return .move }
        let offered = info.draggingSourceOperationMask
        return [NSDragOperation.copy, .link, .generic].first { offered.contains($0) } ?? []
    }

    /// AppKit also sends this when a drag it won't drop here is let go over the shelf; then the pointer is still inside
    /// and the drag keeps its outcome, so the end callback can tell a refused release from a cancelled one.
    func dragExited(_ info: (any NSDraggingInfo)?) {
        guard var drag else {
            fileTray?.hoverEnded()
            return
        }
        if let info, bounds.contains(convert(info.draggingLocation, from: nil)) { return }
        drag.zone = .outside
        drag.outcome = .nothing
        drag.dwell = DragDwell()
        drag.refusal = nil
        self.drag = drag
        showPreview()
        label.isHidden = true
    }

    /// A drop on a full page lands at the end of the next page with room, which the shelf switches to at once (Paper 7b).
    func performDrop(_ info: NSDraggingInfo) -> Bool {
        guard let drag else { return fileTray?.park(info) == true }
        guard case let .apply(edits) = drag.outcome, case let .cell(cell) = drag.zone else { return false }
        let point = convert(info.draggingLocation, from: nil)
        let from = CGPoint(x: point.x - drag.grab.x, y: point.y - drag.grab.y)
        if let target = pages.firstIndex(where: { $0.id == edits.first?.destination }), target != strip.page {
            switchPage(to: target, .drag)
            landing = (target, pages[target].items.count, from)
        } else {
            landing = (strip.page, library.dropIndex(of: drag.source, cell: cell, on: pages[strip.page]), from)
        }
        finishDrag("dropped", applying: edits, reason: nil)
        return true
    }

    /// An outside drag that ended anywhere without dropping here. The shelf's own drags end in the source callback.
    func dragEnded() {
        guard let drag, case .outside = drag.source else { return }
        finishDrag(Self.letGo && isRefused(drag.outcome) ? "refused" : "cancelled")
    }

    /// Whether the drag ended with the button let go rather than with Esc, which ends it with the button still down.
    private static var letGo: Bool { NSEvent.pressedMouseButtons & 1 == 0 }

    /// Clears the drag first, so a second callback for the same drag does nothing. Without an edit, every page the gap
    /// visited goes back to its own order, and an icon let go on the shown page springs home from `point`.
    func finishDrag(_ result: String, applying edits: [Edit]? = nil, reason: String? = nil, returningFrom point: CGPoint? = nil) {
        guard let drag else { return }
        self.drag = nil
        label.isHidden = true
        marker.isHidden = true
        if let edits {
            onEvent?(.edit(edits, reason: reason))
        }
        for page in drag.touched where page < pages.count {
            strip.arrange(page, cells: pages[page].items.indices.map { $0 }, animated: true)
        }
        if let point, case let .shelf(app, from) = drag.source, pages[strip.page].id == from,
           let index = pages[strip.page].items.firstIndex(of: app) {
            strip.land(strip.page, index: index, from: strip.pagePoint(point))
        }
        landing = nil
        onEvent?(.drag(.ended(result)))
    }

    /// Drag out: the icon fades where it was let go, opacity to 0 and scale to 0.95 over 200 ms (Emil motion review,
    /// Remove). No poof. A borderless, click-through window holds it, since the drag image is gone.
    private func fadeAway(_ app: AppRef, centredAt center: NSPoint) {
        guard let window, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
              let index = pages[strip.page].items.firstIndex(of: app), let image = tileImage(page: strip.page, index: index)
        else { return }
        let side = ShelfLayout.icon * 1.1
        let frame = NSRect(x: center.x - side / 2, y: center.y - side / 2, width: side, height: side)
        let ghost = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        ghost.isOpaque = false
        ghost.backgroundColor = .clear
        ghost.hasShadow = false
        ghost.ignoresMouseEvents = true
        ghost.animationBehavior = .none
        ghost.isReleasedWhenClosed = false
        ghost.level = window.level
        ghost.collectionBehavior = window.collectionBehavior
        let host = NSView(frame: NSRect(origin: .zero, size: frame.size))
        let icon = NoActionLayer()
        host.layer = icon
        host.wantsLayer = true
        icon.contents = image
        icon.contentsGravity = .resizeAspect
        ghost.contentView = host
        ghost.orderFrontRegardless()
        CATransaction.begin()
        CATransaction.setCompletionBlock { ghost.orderOut(nil) }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = 0
        let shrink = CABasicAnimation(keyPath: "transform.scale")
        shrink.fromValue = 1
        shrink.toValue = 0.95
        let group = CAAnimationGroup()
        group.animations = [fade, shrink]
        group.duration = 0.2
        group.timingFunction = CAMediaTimingFunction(controlPoints: 0.23, 1, 0.32, 1)
        group.fillMode = .forwards
        group.isRemovedOnCompletion = false
        icon.add(group, forKey: "drag.remove")
        CATransaction.commit()
    }

    /// The shown page's tiles make room where the drop would land; the picked-up icon's cell closes at once. An app
    /// from outside also gets the dashed placeholder at the insertion point, instantly (Emil motion review 10).
    private func showPreview() {
        guard var drag else { return }
        let page = strip.page
        let cells = library.dropPreview(of: drag.source, at: drag.zone, on: pages[page], outcome: drag.outcome)
        var cellOf: [String: Int] = [:]
        for (cell, app) in cells.enumerated() {
            if let app { cellOf[app.path] = cell }
        }
        strip.arrange(page, cells: pages[page].items.map { cellOf[$0.path] }, animated: true)
        if case .outside = drag.source, let gap = cells.firstIndex(where: { $0 == nil }) {
            marker.frame = layout.icon(gap)
            marker.isHidden = false
        } else {
            marker.isHidden = true
        }
        drag.touched.insert(page)
        self.drag = drag
    }

    /// A refused drop shows why above the hovered cell, in the name label's pill, and is logged once.
    private func showRefusal() {
        guard var drag else { return }
        guard case let .refused(refusal) = drag.outcome, case let .cell(cell) = drag.zone else {
            label.isHidden = true
            drag.refusal = nil
            self.drag = drag
            return
        }
        let page = pages[strip.page]
        let text = switch refusal {
        case .full: hotbarText("%@ is full", page.title)
        case .duplicate: hotbarText("Already on %@", page.title)
        case .readOnly: hotbarText("Read-only")
        }
        showMessage(text, above: min(cell, Page.capacity - 1))
        if drag.refusal != refusal || drag.refusalPage != page.id {
            drag.refusal = refusal
            drag.refusalPage = page.id
            if let app = draggedApps(drag.source).first { onEvent?(.drag(.refused(refusal, app, page: page.id))) }
        }
        self.drag = drag
    }

    private func draggedApps(_ source: DragSource) -> [AppRef] {
        switch source {
        case let .shelf(app, _): [app]
        case let .outside(apps): apps
        }
    }

    private func isRefused(_ outcome: DropOutcome) -> Bool {
        if case .refused = outcome { true } else { false }
    }

    /// The .app bundles among a drag's file URLs, each once, by the path the user dragged.
    static func apps(on pasteboard: NSPasteboard) -> [AppRef] {
        let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        var seen: Set<String> = []
        return urls.compactMap { url in
            let isApp = url.pathExtension == "app" || (try? url.resourceValues(forKeys: [.contentTypeKey]))?.contentType?.conforms(to: .applicationBundle) == true
            let path = url.standardizedFileURL.path
            guard isApp, seen.insert(path).inserted, let bundleID = Bundle(url: url)?.bundleIdentifier else { return nil }
            return AppRef(bundleID: bundleID, path: path)
        }
    }
}
