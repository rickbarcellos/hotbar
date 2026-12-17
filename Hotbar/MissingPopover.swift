import AppKit
import HotbarCore

/// Paper 16's missing-app popover: a title, Use <path> when exactly one other copy has the app's bundle ID, then
/// Locate… and Remove. A child window above the shelf that never takes focus, so Esc still reaches the shelf.
final class MissingPopover {
    enum Choice {
        case use(AppRef)
        case locate
        case remove
    }

    private static let width: CGFloat = 260
    private static let padding: CGFloat = 14
    private static let gap: CGFloat = 12
    private static let arrow: CGFloat = 7
    private static let titleFont = NSFont.systemFont(ofSize: 13, weight: .semibold)

    private var panel: NSPanel?
    private var choose: ((Choice) -> Void)?
    private var offer: Relink = .locate
    private(set) var app: AppRef?

    var isShown: Bool { panel != nil }

    /// Opens under `icon` (screen points), its arrow on the icon's centre, kept on the icon's screen. Where there is no
    /// room below, above the Dock, it opens above the icon instead.
    /// A library this run can't save shows every choice disabled (Paper 19h).
    func show(for app: AppRef, name: String, relink: Relink, enabled: Bool, below icon: NSRect, over parent: NSWindow,
              choose: @escaping (Choice) -> Void) {
        close()
        self.app = app
        self.choose = choose
        offer = relink
        let inner = Self.width - 2 * Self.padding
        var rows: [NSView] = []
        let title = NSTextField(labelWithString: relink == .locate ? hotbarText("%@ is missing", name) : hotbarText("%@ moved", name))
        title.font = Self.titleFont
        title.textColor = .white
        title.lineBreakMode = .byTruncatingTail
        title.frame.size = NSSize(width: inner, height: 16)
        rows.append(title)
        if case let .use(copy) = relink {
            let use = ShelfView.pillButton(hotbarText("Use %@", (copy.path as NSString).abbreviatingWithTildeInPath), primary: true)
            use.frame.size.width = inner
            (use.cell as? NSButtonCell)?.lineBreakMode = .byTruncatingMiddle
            use.target = self
            use.action = #selector(pickUse)
            rows.append(use)
        }
        let locate = ShelfView.pillButton(hotbarText("Locate…"), primary: relink == .locate)
        locate.target = self
        locate.action = #selector(pickLocate)
        let remove = ShelfView.pillButton(hotbarText("Remove"))
        remove.target = self
        remove.action = #selector(pickRemove)
        let half = (inner - 8) / 2
        locate.frame = NSRect(x: 0, y: 0, width: half, height: 24)
        remove.frame = NSRect(x: half + 8, y: 0, width: half, height: 24)
        let pair = NSView(frame: NSRect(x: 0, y: 0, width: inner, height: 24))
        pair.addSubview(locate)
        pair.addSubview(remove)
        rows.append(pair)
        if !enabled {
            for button in [rows.compactMap { $0 as? NSButton }, [locate, remove]].joined() { ShelfView.disable(button) }
        }

        let box = rows.reduce(2 * Self.padding - Self.gap) { $0 + $1.frame.height + Self.gap }
        let size = NSSize(width: Self.width, height: box + Self.arrow)
        let screen = parent.screen?.visibleFrame ?? .infinite
        let x = min(max(icon.midX - Self.width / 2, screen.minX + 8), screen.maxX - 8 - Self.width)
        let below = icon.minY - 12 - box
        let up = below >= screen.minY + 8
        let frame = NSRect(x: x.rounded(), y: (up ? below : icon.maxY + 12 - Self.arrow).rounded(), width: size.width, height: size.height)
        let content = PopoverBackground(frame: NSRect(origin: .zero, size: size), box: box,
                                        arrowX: min(max(icon.midX - frame.minX, 20), Self.width - 20), up: up)
        var y = (up ? box : box + Self.arrow) - Self.padding
        for row in rows {
            y -= row.frame.height
            row.frame.origin = NSPoint(x: Self.padding, y: y)
            content.addSubview(row)
            y -= Self.gap
        }

        let panel = PopoverPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.level = NSWindow.Level(rawValue: parent.level.rawValue + 1)
        panel.collectionBehavior = parent.collectionBehavior
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .none
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.contentView = content
        parent.addChildWindow(panel, ordered: .above)
        panel.orderFrontRegardless()
        self.panel = panel
    }

    func close() {
        guard let panel else { return }
        panel.parent?.removeChildWindow(panel)
        panel.orderOut(nil)
        self.panel = nil
        app = nil
        choose = nil
    }

    @objc private func pickUse() {
        guard case let .use(copy) = offer else { return }
        pick(.use(copy))
    }

    @objc private func pickLocate() { pick(.locate) }

    @objc private func pickRemove() { pick(.remove) }

    private func pick(_ choice: Choice) {
        let choose = choose
        close()
        choose?(choice)
    }
}

private final class PopoverPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// #2A2A2C at 95% in a 14 pt rounded box with a hairline edge, and the arrow pointing at the icon, on top or underneath.
private final class PopoverBackground: NSView {
    init(frame: NSRect, box: CGFloat, arrowX: CGFloat, up: Bool) {
        super.init(frame: frame)
        wantsLayer = true
        let shape = CAShapeLayer()
        let path = CGMutablePath()
        let r: CGFloat = 14
        let minX: CGFloat = 0.5, maxX = frame.width - 0.5
        let minY = (up ? 0 : frame.height - box) + 0.5, maxY = minY + box - 1
        let tip = up ? frame.height - 0.5 : 0.5
        path.move(to: CGPoint(x: minX + r, y: minY))
        if !up {
            path.addLine(to: CGPoint(x: arrowX - 7, y: minY))
            path.addLine(to: CGPoint(x: arrowX, y: tip))
            path.addLine(to: CGPoint(x: arrowX + 7, y: minY))
        }
        path.addArc(tangent1End: CGPoint(x: maxX, y: minY), tangent2End: CGPoint(x: maxX, y: maxY), radius: r)
        path.addArc(tangent1End: CGPoint(x: maxX, y: maxY), tangent2End: CGPoint(x: minX, y: maxY), radius: r)
        if up {
            path.addLine(to: CGPoint(x: arrowX + 7, y: maxY))
            path.addLine(to: CGPoint(x: arrowX, y: tip))
            path.addLine(to: CGPoint(x: arrowX - 7, y: maxY))
        }
        path.addArc(tangent1End: CGPoint(x: minX, y: maxY), tangent2End: CGPoint(x: minX, y: minY), radius: r)
        path.addArc(tangent1End: CGPoint(x: minX, y: minY), tangent2End: CGPoint(x: maxX, y: minY), radius: r)
        path.closeSubpath()
        shape.path = path
        shape.fillColor = NSColor(srgbRed: 0.165, green: 0.165, blue: 0.173, alpha: 0.95).cgColor
        shape.strokeColor = NSColor(white: 1, alpha: 0.15).cgColor
        shape.lineWidth = 0.5
        shape.actions = ["path": NSNull(), "bounds": NSNull(), "position": NSNull()]
        layer?.addSublayer(shape)
    }

    required init?(coder: NSCoder) { nil }
}
