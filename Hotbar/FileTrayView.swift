import AppKit
import HotbarCore

/// The tray's window: a line of controls, and over or under it the list of names when that's open.
final class FileTrayPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    private unowned let tray: FileTray
    private let row: FileTrayRow
    var dragging: Bool { row.session != nil }

    init(tray: FileTray) {
        self.tray = tray
        row = FileTrayRow(tray: tray)
        super.init(contentRect: row.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        contentView = row
        title = hotbarText("File Tray")
        level = tray.shelf.panel.level
        collectionBehavior = tray.shelf.panel.collectionBehavior
        animationBehavior = .none
        isOpaque = false
        backgroundColor = .clear
        hidesOnDeactivate = false
        hasShadow = true
        isReleasedWhenClosed = false
    }

    private var line: CGRect { row.convert(row.line, to: nil).offsetBy(dx: frame.minX, dy: frame.minY) }

    func refresh() {
        level = tray.shelf.panel.level
        if isVisible, let area = screen?.visibleFrame { place(line, in: area) } else { row.refresh() }
    }

    /// Puts the line of controls at `line`, wider if a card needs it, and the open list beside it.
    func place(_ line: CGRect, in area: CGRect) {
        row.refresh()
        let width = tray.compact ? row.cardWidth : line.width
        let line = width == line.width ? line : TrayLayout.card(at: line.origin, width: width, in: area)
        var opened = (frame: line, listAbove: true)
        if let list = row.listHeight { opened = TrayLayout.opened(line, list: list, attachedTo: tray.compact ? nil : tray.shelf.panel.frame, in: area) }
        if frame != opened.frame { setFrame(opened.frame, display: false) }
        row.arrange(listAbove: opened.listAbove)
    }

    func cardFrame(in area: CGRect) -> CGRect {
        row.trayLayout.cardFrame(from: line, in: area)
    }
}

private final class TrayGrip: NSView {
    override func draw(_ dirtyRect: NSRect) {
        NSColor.secondaryLabelColor.setFill()
        for x in [CGFloat(14), 20] {
            for y in [CGFloat(21), 26, 31] {
                NSBezierPath(ovalIn: NSRect(x: x - 1.3, y: y - 1.3, width: 2.6, height: 2.6)).fill()
            }
        }
    }
}

/// One file's icon, or up to three fanned out for several.
private final class TrayPile: NSView {
    /// Room around the front icon for the corners of the ones behind it.
    static let margin: CGFloat = 7
    var images: [NSImage] = [] {
        didSet { needsDisplay = true }
    }

    override func draw(_ dirtyRect: NSRect) {
        let icon = bounds.insetBy(dx: Self.margin, dy: Self.margin)
        let behind: [(degrees: CGFloat, x: CGFloat, y: CGFloat, alpha: CGFloat)] = [(-9, 3, 2, 0.75), (8, -3, 1, 0.9)]
        for (place, image) in images.enumerated() {
            guard place < images.count - 1, let context = NSGraphicsContext.current?.cgContext else {
                image.draw(in: icon)
                break
            }
            let card = behind[place]
            context.saveGState()
            context.translateBy(x: icon.midX + card.x, y: icon.midY + card.y)
            context.rotate(by: card.degrees * .pi / 180)
            image.draw(in: CGRect(x: -icon.width / 2, y: -icon.height / 2, width: icon.width, height: icon.height), from: .zero, operation: .sourceOver, fraction: card.alpha)
            context.restoreGState()
        }
    }
}

private final class FileTrayRow: NSView, NSDraggingSource {
    private static let height = TrayLayout.rowSize.height
    unowned let tray: FileTray
    private let face = NSView()
    private let grip = TrayGrip(frame: NSRect(x: 0, y: 0, width: 29, height: FileTrayRow.height))
    private let pile = TrayPile()
    private let label = NSTextField(labelWithString: "")
    private let chevron = ShelfButton(frame: NSRect(x: 0, y: 12, width: 20, height: 28))
    private let hint = NSTextField(labelWithString: hotbarText("Drag to copy"))
    private let clear = ShelfView.pillButton(hotbarText("Clear"), height: 28)
    private let clearCard = FileTrayRow.textButton(hotbarText("Clear"))
    private let hide = FileTrayRow.textButton(hotbarText("Hide"))
    private let scroll = NSScrollView()
    private lazy var names = FileTrayNames(tray: tray) { [weak self] id, image, event in self?.lift(id, from: image, event) }
    private var lines: [FileTray.Line] = []
    private var press: TrayLayout.Press?
    private(set) var session: NSDraggingSession?

    init(tray: FileTray) {
        self.tray = tray
        super.init(frame: NSRect(origin: .zero, size: TrayLayout.rowSize))
        face.frame = bounds
        face.appearance = NSAppearance(named: .darkAqua)
        addSubview(face)
        grip.wantsLayer = true
        grip.setAccessibilityElement(true)
        grip.setAccessibilityRole(.image)
        grip.setAccessibilityLabel(hotbarText("Drag to move"))
        pile.setAccessibilityElement(false)
        label.maximumNumberOfLines = 1
        label.lineBreakMode = .byTruncatingMiddle
        hint.font = .systemFont(ofSize: 13)
        hint.textColor = .lightGray
        hint.sizeToFit()
        chevron.isBordered = false
        chevron.imagePosition = .imageOnly
        chevron.contentTintColor = NSColor(white: 1, alpha: 0.76)
        for view in [grip, pile, label, hint] { face.addSubview(view) }
        for (button, action) in [(clear, #selector(clearFiles)), (clearCard, #selector(clearFiles)), (hide, #selector(hideTray)), (chevron, #selector(toggleList))] {
            button.refusesFirstResponder = true
            button.target = self
            button.action = action
            face.addSubview(button)
        }
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.appearance = NSAppearance(named: .darkAqua)
        scroll.documentView = names
        scroll.isHidden = true
        addSubview(scroll)
        registerForDraggedTypes([.fileURL] + NSFilePromiseReceiver.readableDraggedTypes.map { .init($0) })
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.inVisibleRect, .mouseEnteredAndExited, .activeAlways], owner: self))
    }

    required init?(coder: NSCoder) { nil }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseEntered(with event: NSEvent) { tray.look() }
    override func mouseExited(with event: NSEvent) { tray.recheckPointer() }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        return hit is NSButton || hit.isDescendant(of: scroll) ? hit : self
    }

    // MARK: Layout

    /// The line of controls, with the list over or under it.
    var line: CGRect { face.frame }

    var trayLayout: TrayLayout {
        TrayLayout(dropX: tray.dropX, clearWidth: clear.frame.width, hintWidth: hint.frame.width)
    }

    /// The names, and the rule and the window's edge beside them. Nil while the list is closed.
    var listHeight: CGFloat? {
        tray.isListOpen ? list(width: 0).height + 2 : nil
    }

    private func list(width: CGFloat) -> TrayList {
        TrayList(count: lines.count, columns: tray.compact ? 1 : 2, width: width)
    }

    private var icon: CGRect { tray.compact ? TrayLayout.cardIcon : trayLayout.icon }
    private var labelStart: CGFloat { icon.maxX + TrayLayout.titleGap + (lines.count > 1 ? 2 : 0) }
    /// The text and the margin a label keeps on both sides of it.
    private var labelWidth: CGFloat { ceil(label.attributedStringValue.size().width) + 5 }

    var cardWidth: CGFloat {
        guard lines.count > 1 else { return TrayLayout.cardSize.width }
        let buttons = hide.frame.width + (tray.isListOpen ? clearCard.frame.width : 0)
        return max(TrayLayout.cardSize.width, labelStart + labelWidth + chevron.frame.width + buttons + 6)
    }

    func refresh() {
        lines = tray.lines
        let summary = tray.summary, only = lines.count == 1 ? lines.first : nil
        if !tray.canDrag && !tray.canOpenList || window?.isVisible != true { press = nil }
        label.stringValue = summary ?? only?.status ?? only?.name ?? hotbarText(tray.compact ? "Drop files here" : "Drop in Tray")
        label.font = lines.isEmpty ? .systemFont(ofSize: 13) : .systemFont(ofSize: summary == nil && only?.status != nil ? 13 : 14, weight: .semibold)
        label.alignment = lines.isEmpty && !tray.compact ? .center : .left
        label.textColor = tray.isTargeted ? accent : .labelColor
        label.setAccessibilityHelp(tray.compact && tray.canDrag ? hint.stringValue : nil)
        let ready = lines.filter { $0.status == nil }
        pile.images = (ready.isEmpty ? lines : ready).suffix(3).map(\.image)
        pile.alphaValue = !lines.isEmpty && lines.allSatisfy(\.isLeaving) ? FileTrayNames.leavingAlpha : 1
        chevron.image = NSImage(systemSymbolName: tray.isListOpen ? "chevron.up" : "chevron.down", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 10, weight: .semibold))
        chevron.setAccessibilityLabel(hotbarText(tray.isListOpen ? "Hide files" : "Show files"))
        clear.isEnabled = tray.canClear
        clearCard.isEnabled = tray.canClear
        needsDisplay = true
    }

    func arrange(listAbove: Bool) {
        let compact = tray.compact, many = lines.count > 1, isOpen = tray.isListOpen
        face.frame = NSRect(x: 0, y: listAbove ? 0 : bounds.height - Self.height, width: bounds.width, height: Self.height)
        if scroll.isHidden == isOpen { scroll.isHidden = !isOpen }
        if isOpen {
            scroll.frame = NSRect(x: 1, y: listAbove ? Self.height + 1 : 1, width: bounds.width - 2, height: bounds.height - Self.height - 2)
            names.show(lines, in: list(width: scroll.frame.width))
        }

        grip.isHidden = !compact
        hide.isHidden = !compact
        clearCard.isHidden = !compact || !isOpen
        clear.isHidden = compact || lines.isEmpty
        hint.isHidden = compact || !tray.canDrag
        chevron.isHidden = !many
        pile.isHidden = lines.isEmpty
        hide.setFrameOrigin(NSPoint(x: bounds.width - hide.frame.width - 6, y: 10))
        clearCard.setFrameOrigin(NSPoint(x: hide.frame.minX - clearCard.frame.width, y: 10))
        let placement = trayLayout
        clear.setFrameOrigin(NSPoint(x: placement.clearX, y: 12))
        hint.setFrameOrigin(NSPoint(x: placement.hintX, y: 18))
        pile.frame = icon.insetBy(dx: -TrayPile.margin, dy: -TrayPile.margin)
        if lines.isEmpty {
            label.frame = compact ? NSRect(x: TrayLayout.cardIcon.minX, y: 17, width: hide.frame.minX - 3 - TrayLayout.cardIcon.minX, height: 18) : face.bounds.insetBy(dx: 12, dy: 17)
        } else {
            let end = compact ? (isOpen ? clearCard : hide).frame.minX - (many ? 0 : 3) : placement.titleEnd
            let room = max(0, end - labelStart - (many ? chevron.frame.width : 0))
            label.frame = NSRect(x: labelStart, y: 17, width: many ? min(labelWidth, room) : room, height: 18)
            chevron.setFrameOrigin(NSPoint(x: label.frame.maxX + (compact ? 0 : 6), y: 12))
        }
        needsDisplay = true
    }

    private var accent: NSColor { tray.shelf.pages[tray.shelf.lastPageIndex].accent }

    override func draw(_ dirtyRect: NSRect) {
        dirtyRect.fill(using: .clear)
        let radius: CGFloat = tray.compact ? 15 : 13
        let edge = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: radius, yRadius: radius)
        NSColor(white: 0.09, alpha: 1).setFill()
        edge.fill()
        if tray.isListOpen {
            NSColor(white: 1, alpha: 0.08).setFill()
            NSRect(x: 1, y: face.frame.minY > 0 ? face.frame.minY - 1 : face.frame.maxY, width: bounds.width - 2, height: 1).fill(using: .sourceOver)
        }
        if tray.isEmpty || tray.isTargeted {
            edge.setLineDash([4, 3], count: 2, phase: 0)
            edge.lineWidth = 1.5
            (tray.isTargeted ? accent : NSColor.lightGray).setStroke()
        } else {
            NSColor(white: 1, alpha: 0.18).setStroke()
        }
        edge.stroke()
    }

    /// Words alone, 32 pt tall, as Hide on the card.
    private static func textButton(_ title: String) -> ShelfButton {
        let button = ShelfButton(frame: .zero), font = NSFont.systemFont(ofSize: 13, weight: .medium)
        button.isBordered = false
        button.title = title
        button.font = font
        button.contentTintColor = .labelColor
        button.frame.size = NSSize(width: ceil((title as NSString).size(withAttributes: [.font: font]).width) + 12, height: 32)
        return button
    }

    @objc private func clearFiles() { close(clear: true) }
    @objc private func hideTray() { close(clear: false) }

    private func close(clear: Bool) {
        tray.close(clear: clear)
        tray.recheckPointer()
    }

    @objc private func toggleList() {
        tray.toggleList()
        if tray.isListOpen { names.scroll(.zero) }
    }

    // MARK: Files coming in

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        tray.offer(FileTray.candidates(sender), sender)
        return tray.hover(sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { tray.hover(sender) }
    override func draggingExited(_ sender: NSDraggingInfo?) { tray.hoverEnded() }
    override func draggingEnded(_ sender: NSDraggingInfo) { tray.ended(sender.draggingSequenceNumber) }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard tray.park(sender) else { return false }
        if !ShelfView.apps(on: sender.draggingPasteboard).isEmpty { NSSound.beep() }
        return true
    }

    // MARK: Files going out

    override func mouseDown(with event: NSEvent) {
        press = nil
        let point = face.convert(event.locationInWindow, from: nil)
        if tray.compact && grip.frame.contains(point) {
            window?.performDrag(with: event)
        } else if tray.canDrag || tray.canOpenList, let window {
            press = TrayLayout.Press(icon: icon, point: point, screenPoint: window.convertPoint(toScreen: event.locationInWindow))
        }
    }

    /// A click on the pile or its count opens the list, like the chevron.
    override func mouseUp(with event: NSEvent) {
        guard press != nil else { return }
        press = nil
        if tray.canOpenList, icon.union(label.frame).insetBy(dx: -4, dy: -10).contains(face.convert(event.locationInWindow, from: nil)) { toggleList() }
    }

    override func mouseDragged(with event: NSEvent) {
        let point = face.convert(event.locationInWindow, from: nil)
        guard let press, let window, tray.canDrag,
              let image = press.lift(at: point, screenPoint: window.convertPoint(toScreen: event.locationInWindow), threshold: ShelfView.dragThreshold) else { return }
        self.press = nil
        lift(nil, from: face.convert(image, to: self), event)
    }

    /// Starts a drag of one file, or of every one that's ready.
    private func lift(_ id: TrayContents.Entry.ID?, from image: CGRect, _ event: NSEvent) {
        guard session == nil else { return }
        let items = tray.begin(id).compactMap { line -> NSDraggingItem? in
            guard let url = line.url else { return nil }
            let item = NSDraggingItem(pasteboardWriter: url as NSURL)
            item.setDraggingFrame(image, contents: line.image)
            return item
        }
        guard !items.isEmpty else { return }
        session = beginDraggingSession(with: items, event: event, source: self)
        session?.animatesToStartingPositionsOnCancelOrFail = false
        session?.draggingFormation = .pile
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? .copy : []
    }

    func ignoreModifierKeys(for session: NSDraggingSession) -> Bool { true }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        guard session === self.session else { return }
        self.session = nil
        tray.finish(copy: operation == .copy)
        tray.recheckPointer()
    }
}
