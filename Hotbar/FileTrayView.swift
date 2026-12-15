import AppKit
import HotbarCore
import QuartzCore

final class FileTrayPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    private let row: FileTrayRow
    var dragging: Bool { row.session != nil }

    init(tray: FileTray) {
        row = FileTrayRow(tray: tray)
        super.init(contentRect: row.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        contentView = row
        title = hotbarText("File Tray")
        level = tray.shelf.panel.level
        animationBehavior = .none
        isOpaque = false
        backgroundColor = .clear
        hidesOnDeactivate = false
        hasShadow = true
        isReleasedWhenClosed = false
    }

    func refresh() {
        level = row.tray.shelf.panel.level
        row.refresh()
    }

    func cardFrame(in area: CGRect) -> CGRect {
        row.trayLayout.cardFrame(from: frame, in: area)
    }
}

private final class TrayGrip: NSView {
    func show(_ visible: Bool) {
        let entering = visible && isHidden
        isHidden = !visible
        guard visible, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            layer?.removeAnimation(forKey: "dragGrip")
            return
        }
        guard entering else { return }
        let reveal = CABasicAnimation(keyPath: "transform.translation.x")
        reveal.fromValue = 6
        reveal.toValue = 0
        reveal.duration = 0.15
        reveal.timingFunction = CAMediaTimingFunction(controlPoints: 0.23, 1, 0.32, 1)
        layer?.add(reveal, forKey: "dragGrip")
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.secondaryLabelColor.setFill()
        for x in [CGFloat(14), 20] {
            for y in [CGFloat(21), 26, 31] {
                NSBezierPath(ovalIn: NSRect(x: x - 1.3, y: y - 1.3, width: 2.6, height: 2.6)).fill()
            }
        }
    }
}

private final class FileTrayRow: NSView, NSDraggingSource {
    unowned let tray: FileTray
    private let face = NSView()
    private let grip = TrayGrip(frame: NSRect(x: 0, y: 0, width: 29, height: 52))
    private let icon = NSImageView()
    private let label = NSTextField(labelWithString: "")
    private let hint = NSTextField(labelWithString: hotbarText("Drag to copy"))
    private let clear = ShelfView.pillButton(hotbarText("Clear"), height: 28)
    private let hide = ShelfButton(frame: .zero)
    private var glass: NSGlassEffectView?
    private var press: TrayLayout.Press?
    private(set) var session: NSDraggingSession?
    private var targeted = false {
        didSet {
            guard targeted != oldValue else { return }
            updatePromptColor()
            needsDisplay = true
        }
    }

    init(tray: FileTray) {
        self.tray = tray
        super.init(frame: NSRect(origin: .zero, size: TrayLayout.rowSize))
        autoresizingMask = [.width, .height]
        face.autoresizingMask = [.width, .height]
        face.frame = bounds
        addSubview(face)
        grip.wantsLayer = true
        grip.isHidden = true
        grip.setAccessibilityElement(true)
        grip.setAccessibilityRole(.image)
        grip.setAccessibilityLabel(hotbarText("Drag to move"))
        face.addSubview(grip)
        icon.image = NSImage(systemSymbolName: "doc.text.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 22, weight: .regular))
        icon.contentTintColor = .labelColor
        icon.setAccessibilityElement(false)
        face.addSubview(icon)
        label.maximumNumberOfLines = 1
        label.lineBreakMode = .byTruncatingMiddle
        face.addSubview(label)
        hint.font = .systemFont(ofSize: 13)
        hint.textColor = .lightGray
        hint.sizeToFit()
        face.addSubview(hint)
        hide.isBordered = false
        hide.title = hotbarText("Hide")
        let hideFont = NSFont.systemFont(ofSize: 13, weight: .medium)
        hide.font = hideFont
        hide.contentTintColor = .labelColor
        let hideWidth = ceil((hide.title as NSString).size(withAttributes: [.font: hideFont]).width)
        hide.frame.size = NSSize(width: max(52, hideWidth + 8), height: 32)
        for button in [clear, hide] {
            button.refusesFirstResponder = true
            button.target = self
            button.action = #selector(closeRow(_:))
            face.addSubview(button)
        }
        registerForDraggedTypes([.fileURL])
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.inVisibleRect, .mouseEnteredAndExited, .activeAlways], owner: self))
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(displayOptionsChanged(_:)), name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
    }

    required init?(coder: NSCoder) { nil }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseExited(with event: NSEvent) { tray.recheckPointer() }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard super.hitTest(point) != nil else { return nil }
        for button in [clear, hide] where !button.isHidden && button.bounds.contains(button.convert(point, from: superview)) {
            return button
        }
        return self
    }

    var trayLayout: TrayLayout {
        TrayLayout(dropX: tray.dropX, clearWidth: clear.frame.width, hintWidth: hint.frame.width)
    }

    func refresh() {
        let compact = tray.compact
        let filename = tray.filename
        let status = tray.status
        let empty = filename == nil
        if !empty || window?.isVisible != true { targeted = false }
        if !tray.canPress || window?.isVisible != true { press = nil }
        updateMaterial()
        grip.show(compact)
        hide.isHidden = !compact
        hide.setFrameOrigin(NSPoint(x: bounds.width - hide.frame.width - 6, y: 10))
        clear.isHidden = compact || empty
        clear.isEnabled = tray.canClear
        let placement = trayLayout
        clear.setFrameOrigin(NSPoint(x: placement.clearX, y: 12))
        hint.isHidden = compact || !tray.canDrag
        hint.setFrameOrigin(NSPoint(x: placement.hintX, y: 18))
        icon.isHidden = empty
        icon.frame = compact ? TrayLayout.cardIcon : placement.icon
        label.stringValue = status ?? filename?.components(separatedBy: .newlines).joined(separator: " ") ?? hotbarText("Drop in Tray")
        label.setAccessibilityHelp(compact && tray.canDrag ? hint.stringValue : nil)
        label.font = empty ? .systemFont(ofSize: 13) : .systemFont(ofSize: status == nil ? 14 : 13, weight: .semibold)
        label.alignment = empty ? .center : .left
        if empty && !compact {
            label.frame = bounds.insetBy(dx: 12, dy: 17)
        } else {
            let start = icon.frame.maxX + TrayLayout.titleGap
            let end = compact ? hide.frame.minX - 3 : placement.titleEnd
            label.frame = NSRect(x: start, y: 17, width: max(0, end - start), height: 18)
        }
        updatePromptColor()
        needsDisplay = true
    }

    @objc private func displayOptionsChanged(_ notification: Notification) {
        if tray.compact {
            updateMaterial()
            grip.show(true)
        }
    }

    private func updateMaterial() {
        let useGlass = tray.compact && !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        if useGlass, glass == nil {
            face.removeFromSuperview()
            face.appearance = nil
            let glass = NSGlassEffectView(frame: bounds)
            glass.style = .regular
            glass.cornerRadius = 15
            if #available(macOS 27.0, *) { glass.effectIsInteractive = false }
            glass.autoresizingMask = [.width, .height]
            glass.contentView = face
            addSubview(glass)
            self.glass = glass
        } else if !useGlass {
            if let glass {
                glass.contentView = nil
                glass.removeFromSuperview()
                self.glass = nil
                addSubview(face)
            }
            face.appearance = NSAppearance(named: .darkAqua)
        }
        face.frame = bounds
        needsDisplay = true
    }

    @objc private func closeRow(_ sender: NSButton) {
        tray.close(clear: sender === clear)
        tray.recheckPointer()
    }

    private var accent: NSColor { tray.shelf.pages[tray.shelf.lastPageIndex].accent }

    private func updatePromptColor() {
        label.textColor = targeted ? accent : .labelColor
    }

    override func draw(_ dirtyRect: NSRect) {
        dirtyRect.fill(using: .clear)
        guard glass == nil else { return }
        let radius: CGFloat = tray.compact ? 15 : 13
        let edge = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: radius, yRadius: radius)
        NSColor(white: 0.09, alpha: 1).setFill()
        edge.fill()
        if tray.filename == nil {
            edge.setLineDash([4, 3], count: 2, phase: 0)
            edge.lineWidth = 1.5
            (targeted ? accent : NSColor.lightGray).setStroke()
        } else {
            NSColor(white: 1, alpha: 0.18).setStroke()
        }
        edge.stroke()
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        targeted = bounds.contains(convert(sender.draggingLocation, from: nil)) && tray.accepts(sender)
        return targeted ? .copy : []
    }

    override func draggingExited(_ sender: NSDraggingInfo?) { targeted = false }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        targeted = false
        tray.ended(sender.draggingSequenceNumber)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        defer { targeted = false }
        return draggingUpdated(sender) == .copy && tray.park(sender)
    }

    override func mouseDown(with event: NSEvent) {
        press = nil
        let point = convert(event.locationInWindow, from: nil)
        if tray.compact && grip.frame.contains(point) {
            window?.performDrag(with: event)
        } else if tray.canPress, let window {
            press = TrayLayout.Press(icon: icon.frame, point: point, screenPoint: window.convertPoint(toScreen: event.locationInWindow))
        }
    }

    override func mouseUp(with event: NSEvent) { press = nil }

    override func mouseDragged(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let press, let window, session == nil, tray.canDrag,
              let frame = press.lift(at: point, screenPoint: window.convertPoint(toScreen: event.locationInWindow), threshold: ShelfView.dragThreshold),
              let image = icon.image, let promise = tray.begin() else { return }
        self.press = nil
        let item = NSDraggingItem(pasteboardWriter: promise)
        item.setDraggingFrame(frame, contents: image)
        session = beginDraggingSession(with: [item], event: event, source: self)
        session?.animatesToStartingPositionsOnCancelOrFail = false
        refresh()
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
        refresh()
    }
}
