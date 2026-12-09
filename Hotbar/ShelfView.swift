import AppKit
import Carbon.HIToolbox
import HotbarCore
import QuartzCore

/// Implicit actions are off; only animations added by name may run, and every name starts with "flip".
nonisolated final class NoActionLayer: CALayer {
    override func action(forKey event: String) -> (any CAAction)? { nil }

    override func add(_ anim: CAAnimation, forKey key: String?) {
        assert(key?.hasPrefix("flip") == true, "unexpected animation key \(key ?? "nil")")
        super.add(anim, forKey: key)
    }
}

nonisolated final class NoActionTextLayer: CATextLayer {
    override func action(forKey event: String) -> (any CAAction)? { nil }
}

nonisolated final class NoActionShapeLayer: CAShapeLayer {
    override func action(forKey event: String) -> (any CAAction)? { nil }
}

/// Every page on one strip under the committed page's title (Paper "1 Shelf"), with the pointer states of Paper
/// "11 States". The trackpad and the wheel flip pages here.
final class ShelfView: NSView {
    enum Event {
        case escape
        case press(AppRef)
        case label(AppRef)
        case launch(AppRef)
        /// A flip committed the page.
        case page(Int, PageChange)
    }

    static let radius: CGFloat = 24
    private static let opacity: CGFloat = 0.6
    private static let nearBlack = NSColor(srgbRed: 0.055, green: 0.055, blue: 0.063, alpha: 1)
    private static let labelFont = NSFont.systemFont(ofSize: 13, weight: .medium)
    private static let labelHeight: CGFloat = 24
    private static let labelPadding: CGFloat = 10
    private static let labelMaxWidth: CGFloat = 240
    /// From the top of a 64 pt icon image to the top of the app's tile drawn inside it.
    private static let iconInset: CGFloat = 6
    /// From the top of the app's tile to the bottom of its name label.
    private static let labelGap: CGFloat = 17

    let layout: ShelfLayout
    let strip: PageStrip
    var onEvent: ((Event) -> Void)?

    private let pages: [Page]
    private let stage = NSView()
    private let label = NoActionLayer()
    private let labelText = NoActionTextLayer()
    private var icons: [[ShelfIcon?]]
    private var pointer = GridPointer()
    private var wheel = PageWheel()
    private var labelTimer: Timer?

    init(pages: [Page], layout: ShelfLayout) {
        self.pages = pages
        self.layout = layout
        icons = pages.map { $0.items.map { _ in nil } }
        let stageLayer = NoActionLayer()
        strip = PageStrip(pages: pages, layout: layout, on: stageLayer, placeholder: Self.placeholderImage())
        super.init(frame: NSRect(origin: .zero, size: layout.size))
        wantsLayer = true
        addSubview(makeBackdrop())
        stage.frame = bounds
        stage.layer = stageLayer
        stage.wantsLayer = true
        addSubview(stage)
        buildStage()
        strip.host = self
        strip.onCommit = { [weak self] page, left, change in self?.committed(page, left: left, change) }
        addTrackingArea(NSTrackingArea(rect: layout.grid, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways], owner: self))
    }

    required init?(coder: NSCoder) { nil }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// Every click lands here, not on the backdrop or the stage.
    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == UInt16(kVK_Escape) { onEvent?(.escape) }
    }

    /// The open path: only the strip's precomputed state for the page.
    func open(on page: Int) {
        strip.place(page)
    }

    /// A page shortcut while the shelf is shown: an instant switch.
    func switchPage(to page: Int) {
        let left = strip.page
        strip.show(page)
        pointerFollowsPage(from: left)
    }

    /// Swaps the placeholders for real icons in place. Icons are keyed by app path, so an app on several pages is
    /// rasterized once.
    func setIcons(_ rendered: [String: ShelfIcon], scale: CGFloat) {
        icons = pages.map { $0.items.map { rendered[$0.path] } }
        for (page, tiles) in strip.tiles.enumerated() {
            for (index, tile) in tiles.enumerated() {
                guard let icon = icons[page][index] else { continue }
                tile.contentsScale = scale
                tile.contents = page == strip.page && index == pointer.darkened ? icon.pressed : icon.plain
            }
        }
        showLabel(pointer.named)
    }

    /// Back to rest for the next open: nothing pressed, no label, and a flip in flight ended on its page.
    func reset() {
        update { $0 = GridPointer() }
        strip.settle()
    }

    // MARK: Scrolling

    /// Trackpad gestures track and spring; momentum is ignored, so one swipe is one page. Scrolling without a phase is a
    /// wheel.
    override func scrollWheel(with event: NSEvent) {
        guard event.momentumPhase.isEmpty else { return }
        let time = event.timestamp
        switch event.phase {
        case .began:
            strip.began(at: time)
            strip.changed(dx: event.scrollingDeltaX, dy: event.scrollingDeltaY, at: time)
        case .changed:
            strip.changed(dx: event.scrollingDeltaX, dy: event.scrollingDeltaY, at: time)
        case .ended:
            strip.ended(at: time)
        case .cancelled:
            strip.cancelled()
        case []:
            strip.notch(wheel.scroll(dy: event.scrollingDeltaY, precise: event.hasPreciseScrollingDeltas, at: time))
        default:
            break
        }
    }

    /// A flip committed: the controller hears it first, then the pointer catches up with the new page.
    private func committed(_ page: Int, left: Int, _ change: PageChange) {
        onEvent?(.page(page, change))
        pointerFollowsPage(from: left)
    }

    /// A press on the page being left is cancelled, and the name label follows to the tile that lands under the pointer.
    private func pointerFollowsPage(from left: Int) {
        if let index = pointer.darkened, let icon = icons[left][index] { strip.tiles[left][index].contents = icon.plain }
        let landing = window.flatMap { strip.landingTileIndex(at: convert($0.mouseLocationOutsideOfEventStream, from: nil)) }
        update {
            _ = $0.up(on: nil)
            $0.move(to: landing)
        }
    }

    // MARK: Pointer

    override func mouseDown(with event: NSEvent) {
        let icon = icon(at: event)
        update { $0.down(on: icon) }
        if let icon { onEvent?(.press(app(icon))) }
    }

    override func mouseDragged(with event: NSEvent) {
        let icon = icon(at: event)
        update { $0.drag(to: icon) }
    }

    override func mouseUp(with event: NSEvent) {
        let icon = icon(at: event)
        var launch: Int?
        update { launch = $0.up(on: icon) }
        if let launch { onEvent?(.launch(app(launch))) }
    }

    override func mouseMoved(with event: NSEvent) {
        let icon = icon(at: event)
        update { $0.move(to: icon) }
    }

    override func mouseEntered(with event: NSEvent) {
        mouseMoved(with: event)
    }

    override func mouseExited(with event: NSEvent) {
        update { $0.leave() }
    }

    private func icon(at event: NSEvent) -> Int? {
        strip.tileIndex(at: convert(event.locationInWindow, from: nil))
    }

    /// Indexes are on the committed page. A press left over from the page before a switch can be past its end.
    private func icon(_ index: Int) -> ShelfIcon? {
        index < icons[strip.page].count ? icons[strip.page][index] : nil
    }

    private func app(_ index: Int) -> AppRef {
        pages[strip.page].items[index]
    }

    /// Applies one pointer change: the darkened tile, the label's timer, and the label.
    private func update(_ change: (inout GridPointer) -> Void) {
        let old = pointer
        change(&pointer)
        if old.darkened != pointer.darkened {
            let tiles = strip.tiles[strip.page]
            if let index = old.darkened, let icon = icon(index) { tiles[index].contents = icon.plain }
            if let index = pointer.darkened, let icon = icon(index) { tiles[index].contents = icon.pressed }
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
        guard let index, let name = icon(index)?.name else {
            label.isHidden = true
            return false
        }
        let text = ceil((name as NSString).size(withAttributes: [.font: Self.labelFont]).width)
        let width = min(text + 2 * Self.labelPadding, Self.labelMaxWidth)
        let icon = layout.icon(index)
        let x = min(max(icon.midX - width / 2, 8), bounds.width - 8 - width)
        label.frame = CGRect(x: x.rounded(), y: icon.maxY - Self.iconInset + Self.labelGap, width: width, height: Self.labelHeight)
        let line = ceil(Self.labelFont.ascender - Self.labelFont.descender)
        labelText.frame = CGRect(x: Self.labelPadding, y: ((Self.labelHeight - line) / 2).rounded(), width: width - 2 * Self.labelPadding, height: line)
        labelText.contentsScale = window?.backingScaleFactor ?? 2
        labelText.string = name
        label.isHidden = false
        return true
    }

    // MARK: Build

    private func makeBackdrop() -> NSView {
        let blur = NSVisualEffectView(frame: bounds)
        blur.material = .hudWindow
        blur.blendingMode = .behindWindow
        blur.state = .active
        blur.appearance = NSAppearance(named: .darkAqua)
        blur.maskImage = Self.maskImage()
        blur.autoresizingMask = [.width, .height]
        return blur
    }

    /// The strip's titles, chevron, viewport and dots are already on the stage; the tint and separator go under them.
    private func buildStage() {
        guard let s = stage.layer else { return }
        let b = bounds

        let tint = NoActionLayer()
        tint.frame = b
        tint.cornerRadius = Self.radius
        tint.cornerCurve = .continuous
        tint.backgroundColor = Self.nearBlack.withAlphaComponent(Self.opacity).cgColor
        s.insertSublayer(tint, at: 0)

        let inset = ShelfLayout.gridLeft + (ShelfLayout.cell - ShelfLayout.icon) / 2
        let separator = NoActionLayer()
        separator.frame = CGRect(x: inset, y: b.height - ShelfLayout.header, width: b.width - 2 * inset, height: 1)
        separator.backgroundColor = NSColor(white: 1, alpha: 0.07).cgColor
        s.insertSublayer(separator, above: tint)

        let border = NoActionLayer()
        border.frame = b
        border.cornerRadius = Self.radius
        border.cornerCurve = .continuous
        border.borderWidth = 0.5
        border.borderColor = NSColor(white: 1, alpha: 0.14).cgColor
        s.addSublayer(border)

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
        s.addSublayer(label)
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
