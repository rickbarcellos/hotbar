import AppKit
import HotbarCore
import UniformTypeIdentifiers

/// The names in the tray's open list. Dragging a name takes that file, and its × leaves it out. Only the lines in sight
/// are drawn, so a long list costs no more than a short one.
final class FileTrayNames: NSView {
    static let leavingAlpha: CGFloat = 0.32
    private static let icon: CGFloat = 22
    private unowned let tray: FileTray
    private let onLift: (TrayContents.Entry.ID, CGRect, NSEvent) -> Void
    private var lines: [FileTray.Line] = []
    private var list = TrayList(count: 0, columns: 1, width: 0)
    private var pointed: Int?
    private var press: (id: TrayContents.Entry.ID, onCross: Bool, lift: TrayLayout.Press)?
    private var elements: [NSAccessibilityElement]?

    init(tray: FileTray, onLift: @escaping (TrayContents.Entry.ID, CGRect, NSEvent) -> Void) {
        self.tray = tray
        self.onLift = onLift
        super.init(frame: .zero)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.inVisibleRect, .mouseMoved, .mouseEnteredAndExited, .activeAlways], owner: self))
    }

    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func show(_ lines: [FileTray.Line], in list: TrayList) {
        self.lines = lines
        self.list = list
        elements = nil
        setFrameSize(NSSize(width: list.width, height: list.contentHeight))
        findPointer()
        needsDisplay = true
    }

    // MARK: Drawing

    private static let truncated: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingMiddle
        return style
    }()

    private static func icon(in line: CGRect) -> CGRect {
        CGRect(x: line.minX + 7, y: line.midY - icon / 2, width: icon, height: icon)
    }

    override func draw(_ dirtyRect: NSRect) {
        for (index, line) in lines.enumerated() {
            let frame = list.line(index)
            guard frame.intersects(dirtyRect) else { continue }
            let alpha = line.isLeaving ? Self.leavingAlpha : 1, icon = Self.icon(in: frame), cross = TrayList.cross(in: frame)
            line.image.draw(in: icon, from: .zero, operation: .sourceOver, fraction: alpha, respectFlipped: true, hints: nil)
            var end = cross.minX
            if let status = line.status {
                let text = NSAttributedString(string: status, attributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor(white: 1, alpha: 0.55 * alpha)])
                let size = text.size(), x = line.name.isEmpty ? icon.maxX + 9 : end - ceil(size.width)
                text.draw(at: NSPoint(x: x, y: frame.midY - size.height / 2))
                end = x - 8
            }
            let name = NSAttributedString(string: line.name, attributes: [
                .font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor(white: 1, alpha: (line.status == nil ? 0.95 : 0.45) * alpha), .paragraphStyle: Self.truncated,
            ])
            let height = ceil(name.size().height)
            name.draw(in: CGRect(x: icon.maxX + 9, y: frame.midY - height / 2, width: max(0, end - icon.maxX - 9), height: height))
            guard index == pointed, tray.canClear else { continue }
            let mark = NSBezierPath(), box = CGRect(x: cross.midX - 3, y: cross.midY - 3, width: 6, height: 6)
            mark.move(to: box.origin)
            mark.line(to: NSPoint(x: box.maxX, y: box.maxY))
            mark.move(to: NSPoint(x: box.minX, y: box.maxY))
            mark.line(to: NSPoint(x: box.maxX, y: box.minY))
            mark.lineWidth = 1.5
            mark.lineCapStyle = .round
            NSColor(white: 1, alpha: 0.7).setStroke()
            mark.stroke()
        }
    }

    // MARK: Pointer

    override func mouseMoved(with event: NSEvent) { findPointer() }
    override func mouseEntered(with event: NSEvent) { findPointer() }
    override func mouseExited(with event: NSEvent) { findPointer() }

    /// Scrolling moves the lines under a still pointer.
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        findPointer()
    }

    private func findPointer() {
        let point = window.map { convert($0.mouseLocationOutsideOfEventStream, from: nil) }
        let now = point.flatMap { visibleRect.contains($0) ? list.index(at: $0) : nil }
        guard now != pointed else { return }
        pointed = now
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        press = nil
        let point = convert(event.locationInWindow, from: nil)
        guard let window, let index = list.index(at: point) else { return }
        let frame = list.line(index)
        press = (lines[index].id, TrayList.cross(in: frame).contains(point),
                 TrayLayout.Press(icon: Self.icon(in: frame), point: point, screenPoint: window.convertPoint(toScreen: event.locationInWindow)))
    }

    override func mouseDragged(with event: NSEvent) {
        guard let press, !press.onCross, let window,
              let image = press.lift.lift(at: convert(event.locationInWindow, from: nil), screenPoint: window.convertPoint(toScreen: event.locationInWindow),
                                          threshold: ShelfView.dragThreshold) else { return }
        self.press = nil
        onLift(press.id, convert(image, to: enclosingScrollView?.superview), event)
    }

    override func mouseUp(with event: NSEvent) {
        guard let press else { return }
        self.press = nil
        let point = convert(event.locationInWindow, from: nil)
        guard press.onCross, let index = list.index(at: point), lines[index].id == press.id, TrayList.cross(in: list.line(index)).contains(point) else { return }
        tray.remove(press.id)
    }

    // MARK: VoiceOver

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .list }
    override func accessibilityLabel() -> String? { hotbarText("File Tray") }

    override func accessibilityChildren() -> [Any]? {
        let elements = elements ?? makeElements()
        self.elements = elements
        return elements
    }

    /// An element's place in its parent counts up from the bottom, and this view's lines run down from the top.
    private func inParent(_ area: CGRect) -> CGRect {
        CGRect(x: area.minX, y: bounds.height - area.maxY, width: area.width, height: area.height)
    }

    private func makeElements() -> [NSAccessibilityElement] {
        lines.enumerated().flatMap { index, line -> [NSAccessibilityElement] in
            let frame = list.line(index), cross = TrayList.cross(in: frame)
            let text = NSAccessibilityElement()
            text.setAccessibilityRole(.staticText)
            text.setAccessibilityValue([line.name, line.status ?? ""].filter { !$0.isEmpty }.joined(separator: ", "))
            text.setAccessibilityFrameInParentSpace(inParent(CGRect(x: frame.minX, y: frame.minY, width: cross.minX - frame.minX, height: frame.height)))
            let remove = ShelfPressElement()
            remove.setAccessibilityRole(.button)
            remove.setAccessibilityLabel(hotbarText("Remove %@", line.name))
            remove.setAccessibilityFrameInParentSpace(inParent(cross))
            remove.press = { [weak self] in self?.tray.remove(line.id) }
            for element in [text, remove] { element.setAccessibilityParent(self) }
            return [text, remove]
        }
    }
}

enum TrayIcon {
    /// The icon of the file's type, from its name alone: a file's own icon or preview would mean opening it. One that can't
    /// be dragged out is dim, and one that's gone also has a "?", as an app that's gone has on the shelf.
    static func image(for entry: TrayContents.Entry) -> NSImage {
        let icon = NSWorkspace.shared.icon(for: entry.file.map { type(of: $0.url) } ?? .data)
        guard !entry.isReady else { return icon }
        let isMissing = entry.file?.problem == .missing
        return NSImage(size: NSSize(width: 32, height: 32), flipped: false) { frame in
            icon.draw(in: frame, from: .zero, operation: .sourceOver, fraction: 0.35)
            guard isMissing else { return true }
            let badge = NSRect(x: 16, y: 0, width: 16, height: 16)
            NSColor(white: 0.09, alpha: 1).setFill()
            NSBezierPath(ovalIn: badge).fill()
            NSColor(srgbRed: 0.227, green: 0.227, blue: 0.235, alpha: 1).setFill()
            NSBezierPath(ovalIn: badge.insetBy(dx: 1.5, dy: 1.5)).fill()
            let mark = NSAttributedString(string: "?", attributes: [.font: NSFont.systemFont(ofSize: 10, weight: .bold), .foregroundColor: NSColor.white]), size = mark.size()
            mark.draw(at: NSPoint(x: badge.midX - size.width / 2, y: badge.midY - size.height / 2))
            return true
        }
    }

    private static func type(of url: URL) -> UTType {
        guard url.hasDirectoryPath else { return UTType(filenameExtension: url.pathExtension) ?? .data }
        guard let package = UTType(filenameExtension: url.pathExtension, conformingTo: .package), !package.isDynamic else { return .folder }
        return package
    }
}
