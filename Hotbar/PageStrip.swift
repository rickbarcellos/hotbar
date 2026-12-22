import AppKit
import HotbarCore
import QuartzCore

/// How the committed page changed, as the state log names it.
enum PageChange: String {
    case trackpad, wheel, menu, shortcut, drag, key
}

/// Every page's tiles on one strip inside a masked viewport, with each page's title, the chevron and the page dots
/// (architecture.md, Page flips and Motion rules). Everything is built once at launch; a flip only moves layers that
/// exist. The scroll handler and the flip bench drive it through the same methods.
final class PageStrip {
    private enum Motion {
        case spring(perceptualDuration: Double, bounce: Double, velocity: Double)
        /// Reduce Motion: a short settle with no bounce.
        case reduced
    }

    private static let titleFont = NSFont.systemFont(ofSize: 17, weight: .semibold)
    private static let chevronSize: CGFloat = 10
    private static let chevronGap: CGFloat = 6
    private static let titlePadding: CGFloat = 8
    /// The outgoing page's opacity once a turn settles (Paper 3b).
    private static let faded = 0.28

    let layout: ShelfLayout
    let count: Int
    /// The committed page: its title shows and only its tiles take clicks.
    private(set) var page = 0
    /// The settling time of the last flip's animations, for the flip bench.
    private(set) var settlingDuration: CFTimeInterval = 0
    /// A flip or a wheel notch committed a page: the new page and the one it left.
    var onCommit: ((_ page: Int, _ left: Int, PageChange) -> Void)?
    weak var host: NSView?
    /// The flip bench measures the springs whatever the Reduce Motion setting (GitHub's macOS image has it on).
    var forcesSprings = false

    /// Each page's tiles in item order, and the app path each one shows, so a reorder moves the same layer.
    private(set) var tiles: [[NoActionLayer]] = []
    private var paths: [[String]] = []
    private let viewport = NoActionLayer()
    private let strip = NoActionLayer()
    private var pages: [NoActionLayer] = []
    /// Each page's open slot while adding, built the first time adding starts.
    private var slots: [NoActionShapeLayer] = []
    private var titles: [NoActionTextLayer] = []
    private let chevron = NoActionShapeLayer()
    private var dots: [NoActionLayer] = []
    private var chevronFrames: [CGRect] = []
    private var titleAreas: [CGRect] = []
    private let restDots: [[CGRect]]
    private let restDotOpacity: [[Float]]
    private let chevronDown = PageStrip.chevronPath(up: false)
    private let chevronUp = PageStrip.chevronPath(up: true)
    private var gesture: PageGesture?
    private var wheelNotches = 0

    /// Adds the titles, chevron, viewport and dots to `stage` in that order.
    init(pages: [Page], layout: ShelfLayout, on stage: CALayer, placeholder: CGImage?) {
        self.layout = layout
        count = pages.count
        restDots = (0..<pages.count).map { PageDots.frames(count: pages.count, position: Double($0), in: layout) }
        restDotOpacity = (0..<pages.count).map { PageDots.emphasis(count: pages.count, position: Double($0)).map(Self.dotOpacity) }
        buildTitles(pages, on: stage)
        buildStrip(pages, on: stage, placeholder: placeholder)
        buildDots(on: stage)
        titles.first?.isHidden = false
        chevron.frame = chevronFrames.first ?? .zero
        applyRestDots(0)
    }

    var pitch: CGFloat { layout.pitch }

    /// Where the strip is on screen now, mid-animation included.
    var presentedOffset: CGFloat {
        guard strip.animationKeys() != nil, let presented = strip.presentation() else { return strip.position.y }
        return presented.position.y
    }

    // MARK: Opening and instant switches

    /// The open path. `settle()` ran when the shelf hid, so only precomputed state flips, and only for another page.
    func place(_ index: Int) {
        if index != page {
            switchTitle(to: index)
            applyRestDots(index)
        }
        strip.position = CGPoint(x: 0, y: offset(index))
    }

    /// Page shortcuts and the page menu: no motion (motion review finding 5).
    func show(_ index: Int) {
        gesture = nil
        removeAnimations()
        if index != page { switchTitle(to: index) }
        applyRestDots(index)
        strip.position = CGPoint(x: 0, y: offset(index))
    }

    /// Closing mid-flip ends it on the committed page.
    func settle() {
        show(page)
    }

    /// Search and filter put their own header over the committed page's title and chevron.
    func setTitleHidden(_ hidden: Bool) {
        titles[page].isHidden = hidden
        chevron.isHidden = hidden
    }

    /// Results show in place of the pages and their dots.
    func setPageHidden(_ hidden: Bool) {
        viewport.isHidden = hidden
        dots.forEach { $0.isHidden = hidden }
    }

    /// Where a press opens the page menu: the committed page's title and chevron, padded, inside the header.
    var titleArea: CGRect {
        titleAreas[page]
    }

    /// The chevron points up while the page menu is open, swapped with no tween (motion review finding 14).
    func setMenuOpen(_ open: Bool) {
        chevron.path = open ? chevronUp : chevronDown
    }

    // MARK: Trackpad

    /// A new touch catches the strip where it is on screen and tracks from there.
    func began(at time: TimeInterval) {
        let start = presentedOffset
        removeAnimations()
        strip.position = CGPoint(x: 0, y: start)
        applyDots(at: start)
        gesture = PageGesture(origin: page, count: count, pitch: pitch, start: start)
    }

    /// Follows the fingers 1:1. The title keeps the starting page until release.
    func changed(dx: CGFloat, dy: CGFloat, at time: TimeInterval) {
        guard var current = gesture else { return }
        current.track(dx: dx, dy: dy, at: time)
        gesture = current
        guard current.axis == .vertical else { return }
        strip.position = CGPoint(x: 0, y: current.offset)
        applyDots(at: current.offset)
    }

    func ended(at time: TimeInterval) {
        guard let released = gesture else { return }
        gesture = nil
        let target = released.target(at: time)
        release(to: target, velocity: released.springVelocity(to: target, at: time))
    }

    func cancelled() {
        guard gesture != nil else { return }
        gesture = nil
        release(to: page, velocity: 0)
    }

    /// A turn commits now and springs there with the release velocity; otherwise the strip snaps back.
    private func release(to target: Int, velocity: Double) {
        let left = page
        let reduced = reducesMotion
        let motion: Motion = if reduced {
            .reduced
        } else if target != left {
            .spring(perceptualDuration: 0.4, bounce: 0.1, velocity: velocity)
        } else {
            .spring(perceptualDuration: 0.25, bounce: 0, velocity: velocity)
        }
        if target != left { switchTitle(to: target) }
        animate(to: target, motion: motion, stripKey: "flip", dotKey: "flip.dot")
        guard target != left else { return }
        fade(left, motion: motion)
        onCommit?(target, left, .trackpad)
    }

    // MARK: Wheel

    /// One page per notch, committed at once. Each notch adds an additive spring, so quick notches stack and land several
    /// pages away smoothly (motion review finding 6). Nothing happens past the first or last page.
    func notch(_ step: Int) {
        let target = page + step
        guard gesture == nil, step != 0, (0..<count).contains(target) else { return }
        let left = page
        switchTitle(to: target)
        pages[target].removeAnimation(forKey: "flip.fade")
        if reducesMotion {
            removeAnimations()
            applyRestDots(target)
            strip.position = CGPoint(x: 0, y: offset(target))
            settlingDuration = 0
        } else {
            wheelNotches += 1
            let key = "flip.wheel.\(wheelNotches)"
            let motion = Motion.spring(perceptualDuration: 0.3, bounce: 0, velocity: 0)
            animate(to: target, motion: motion, stripKey: key, dotKey: key)
            fade(left, motion: motion)
        }
        onCommit?(target, left, .wheel)
    }

    /// Read when a flip releases or a notch lands, never on the open path.
    private var reducesMotion: Bool {
        !forcesSprings && NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    // MARK: Hit-testing

    /// The committed page's tile under the point, where the strip is on screen now. The outgoing page takes no clicks.
    func tileIndex(at point: CGPoint) -> Int? {
        tileIndex(at: point, stripAt: presentedOffset)
    }

    /// The committed page's tile that will be under the point once the strip lands.
    func landingTileIndex(at point: CGPoint) -> Int? {
        tileIndex(at: point, stripAt: offset(page))
    }

    private func tileIndex(at point: CGPoint, stripAt offset: CGFloat) -> Int? {
        cellIndex(at: point, stripAt: offset).flatMap { $0 < tiles[page].count ? $0 : nil }
    }

    private func cellIndex(at point: CGPoint, stripAt offset: CGFloat) -> Int? {
        guard layout.viewport.contains(point) else { return nil }
        return layout.index(at: CGPoint(x: point.x, y: point.y - (offset - self.offset(page))))
    }

    /// Whether the point is on the committed page's open slot.
    func isSlot(at point: CGPoint) -> Bool {
        guard slots.indices.contains(page), !slots[page].isHidden, let cell = cellIndex(at: point, stripAt: presentedOffset) else { return false }
        return cell == tiles[page].count
    }

    /// The committed page's open slot in the shelf view, for VoiceOver.
    var slotFrame: CGRect? {
        slots.indices.contains(page) && !slots[page].isHidden ? layout.icon(tiles[page].count) : nil
    }

    // MARK: Moving layers

    private func offset(_ index: Int) -> CGFloat {
        CGFloat(index) * pitch
    }

    /// The commit moment: the title, the chevron and hit-testing switch together, with no crossfade.
    private func switchTitle(to index: Int) {
        titles[page].isHidden = true
        titles[index].isHidden = false
        chevron.frame = chevronFrames[index]
        page = index
    }

    private func removeAnimations() {
        strip.removeAllAnimations()
        pages.forEach { $0.removeAllAnimations() }
        dots.forEach { $0.removeAllAnimations() }
    }

    private func applyRestDots(_ index: Int) {
        for (i, dot) in dots.enumerated() {
            dot.frame = restDots[index][i]
            dot.opacity = restDotOpacity[index][i]
        }
    }

    private func applyDots(at offset: CGFloat) {
        let position = Double(offset / pitch)
        let frames = PageDots.frames(count: count, position: position, in: layout)
        let emphasis = PageDots.emphasis(count: count, position: position)
        for (i, dot) in dots.enumerated() {
            dot.frame = frames[i]
            dot.opacity = Self.dotOpacity(emphasis[i])
        }
    }

    /// Sets the models to the target and adds animations that carry each layer from where it was. They're additive, so
    /// they stack with any still running and the presented strip never jumps. Dots use the strip's exact curve, and
    /// their frames are affine in the strip offset within a page, so they stay linked to it.
    private func animate(to target: Int, motion: Motion, stripKey: String, dotKey: String) {
        let range = frameRateRange()
        let from = strip.position.y
        strip.position = CGPoint(x: 0, y: offset(target))
        let move = animation("position.y", from: Double(from - offset(target)), to: 0, additive: true, motion: motion, range: range)
        strip.add(move, forKey: stripKey)
        settlingDuration = move.duration
        let old = dots.map { (y: $0.position.y, height: $0.bounds.height, opacity: $0.opacity) }
        applyRestDots(target)
        for (dot, was) in zip(dots, old) {
            let deltas = (y: Double(was.y - dot.position.y), height: Double(was.height - dot.bounds.height),
                          opacity: Double(was.opacity - dot.opacity))
            guard deltas.y != 0 || deltas.height != 0 || deltas.opacity != 0 else { continue }
            let group = CAAnimationGroup()
            group.animations = [
                animation("position.y", from: deltas.y, to: 0, additive: true, motion: motion, range: range),
                animation("bounds.size.height", from: deltas.height, to: 0, additive: true, motion: motion, range: range),
                animation("opacity", from: deltas.opacity, to: 0, additive: true, motion: motion, range: range),
            ]
            group.duration = move.duration
            group.preferredFrameRateRange = range
            dot.add(group, forKey: dotKey)
        }
    }

    /// The page being left dims as it goes (Paper 3b), on the same curve. Its model opacity stays 1, and it is out of
    /// view by the time the animation ends.
    private func fade(_ index: Int, motion: Motion) {
        pages[index].add(animation("opacity", from: 1, to: Self.faded, additive: false, motion: motion, range: frameRateRange()),
                         forKey: "flip.fade")
    }

    private func animation(_ keyPath: String, from: Double, to: Double, additive: Bool, motion: Motion,
                           range: CAFrameRateRange) -> CABasicAnimation {
        let animation: CABasicAnimation
        switch motion {
        case let .spring(perceptualDuration, bounce, velocity):
            let spring = CASpringAnimation(perceptualDuration: perceptualDuration, bounce: bounce)
            spring.initialVelocity = velocity
            spring.duration = spring.settlingDuration
            animation = spring
        case .reduced:
            animation = CABasicAnimation()
            animation.duration = 0.15
            animation.timingFunction = CAMediaTimingFunction(controlPoints: 0.23, 1, 0.32, 1)
        }
        animation.keyPath = keyPath
        animation.fromValue = from
        animation.toValue = to
        animation.isAdditive = additive
        animation.preferredFrameRateRange = range
        return animation
    }

    /// The display's own rate, not a fixed 120 (a 180 Hz external would get two of every three vsyncs).
    private func frameRateRange() -> CAFrameRateRange {
        let fps = Float(host?.window?.screen?.maximumFramesPerSecond ?? 120)
        return CAFrameRateRange(minimum: min(80, fps), maximum: fps, preferred: fps)
    }

    private static func dotOpacity(_ emphasis: Double) -> Float {
        Float(0.3 + 0.55 * emphasis)
    }

    // MARK: Build

    /// One title per page, measured and drawn once here so a commit or an open only flips `isHidden`. The chevron sits
    /// 6 pt after the title, centred on its cap height (Paper 5IH-1).
    private func buildTitles(_ pages: [Page], on stage: CALayer) {
        let font = Self.titleFont
        let height = layout.size.height
        let line = ceil(font.ascender - font.descender)
        let top = ShelfLayout.header / 2 - (font.ascender - font.capHeight / 2)
        let x = ShelfLayout.gridLeft + (ShelfLayout.cell - ShelfLayout.icon) / 2
        let y = (height - top - line).rounded()
        let maxWidth = ShelfLayout.width / 2
        let header = CGRect(x: 0, y: height - ShelfLayout.header, width: ShelfLayout.width, height: ShelfLayout.header)
        for page in pages {
            let title = NoActionTextLayer()
            title.frame = CGRect(x: x, y: y, width: maxWidth, height: line)
            title.string = page.title
            title.font = font
            title.fontSize = font.pointSize
            title.foregroundColor = NSColor(white: 1, alpha: 0.85).cgColor
            title.truncationMode = .end
            title.contentsScale = 2
            title.isHidden = true
            title.displayIfNeeded()
            stage.addSublayer(title)
            titles.append(title)
            let width = min(ceil((page.title as NSString).size(withAttributes: [.font: font]).width), maxWidth)
            let chevronFrame = CGRect(x: x + width + Self.chevronGap, y: height - ShelfLayout.header / 2 - Self.chevronSize / 2,
                                      width: Self.chevronSize, height: Self.chevronSize)
            chevronFrames.append(chevronFrame)
            let text = CGRect(x: x, y: y, width: width, height: line)
            titleAreas.append(text.union(chevronFrame).insetBy(dx: -Self.titlePadding, dy: -Self.titlePadding).intersection(header))
        }
        chevron.path = chevronDown
        chevron.fillColor = nil
        chevron.strokeColor = NSColor(white: 1, alpha: 0.55).cgColor
        chevron.lineWidth = 1.6
        chevron.lineCap = .round
        chevron.lineJoin = .round
        chevron.contentsScale = 2
        stage.addSublayer(chevron)
    }

    /// Page n sits n pitches below page 0, so the strip's position is the offset itself and later pages move up into view.
    private func buildStrip(_ pages: [Page], on stage: CALayer, placeholder: CGImage?) {
        viewport.frame = layout.viewport
        viewport.masksToBounds = true
        viewport.cornerRadius = ShelfView.radius
        viewport.cornerCurve = .continuous
        viewport.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        stage.addSublayer(viewport)
        strip.anchorPoint = .zero
        strip.bounds = CGRect(origin: .zero, size: layout.viewport.size)
        strip.position = .zero
        viewport.addSublayer(strip)
        for (n, page) in pages.enumerated() {
            let layer = NoActionLayer()
            layer.allowsGroupOpacity = false
            layer.frame = CGRect(x: 0, y: -offset(n), width: layout.viewport.width, height: pitch)
            strip.addSublayer(layer)
            self.pages.append(layer)
            tiles.append(page.items.indices.map { index in
                let tile = makeTile(placeholder)
                tile.frame = tileFrame(index)
                layer.addSublayer(tile)
                return tile
            })
            paths.append(page.items.map(\.path))
        }
    }

    private func makeTile(_ placeholder: CGImage?) -> NoActionLayer {
        let tile = NoActionLayer()
        tile.contents = placeholder
        tile.contentsScale = 2
        return tile
    }

    /// The icon's frame in its page layer at a cell.
    private func tileFrame(_ cell: Int) -> CGRect {
        layout.icon(cell).offsetBy(dx: -layout.viewport.minX, dy: -layout.viewport.minY)
    }

    // MARK: Filling

    /// After an edit: the page's tiles follow its new items. A tile keeps its layer while its app stays on the page and
    /// springs to its new cell, and a relinked app keeps the tile in its cell; a new app gets a tile with the
    /// placeholder; a removed one fades out (Emil motion review, Removal) unless it was already hidden under a drag.
    func setItems(_ items: [AppRef], on page: Int, placeholder: CGImage?) {
        var reusable: [String: NoActionLayer] = [:]
        for (path, tile) in zip(paths[page], tiles[page]) { reusable[path] = tile }
        let kept = Set(items.map(\.path))
        let next = items.enumerated().map { index, app in
            if let tile = reusable.removeValue(forKey: app.path) { return tile }
            if index < paths[page].count, !kept.contains(paths[page][index]), let tile = reusable.removeValue(forKey: paths[page][index]) {
                return tile
            }
            let tile = makeTile(placeholder)
            tile.frame = tileFrame(index)
            return tile
        }
        for tile in reusable.values { fadeOut(tile) }
        for tile in next where tile.superlayer == nil { pages[page].addSublayer(tile) }
        tiles[page] = next
        paths[page] = items.map(\.path)
        arrange(page, cells: items.indices.map { $0 }, animated: true)
        if slots.indices.contains(page), !slots[page].isHidden { placeSlot(page) }
    }

    /// The cell after each page's last app, dashed with a +, and Drag apps here beside it on an empty page. A page whose
    /// rows are full shows none.
    func setSlots(shown: Bool) {
        if !shown { return slots.forEach { $0.isHidden = true } }
        if slots.isEmpty {
            slots = pages.map { page in
                let slot = Self.makeSlot()
                page.addSublayer(slot)
                return slot
            }
        }
        pages.indices.forEach(placeSlot)
    }

    private func placeSlot(_ page: Int) {
        let cell = tiles[page].count
        slots[page].isHidden = cell >= layout.rows * ShelfLayout.columns
        slots[page].frame = tileFrame(cell)
        slots[page].sublayers?.first?.isHidden = cell > 0
    }

    private static func makeSlot() -> NoActionShapeLayer {
        let side = ShelfLayout.icon
        let slot = NoActionShapeLayer()
        let path = CGMutablePath()
        let box = CGRect(x: 6.75, y: 6.75, width: side - 13.5, height: side - 13.5)
        path.addRoundedRect(in: box, cornerWidth: 12, cornerHeight: 12)
        slot.path = path
        slot.fillColor = NSColor(white: 1, alpha: 0.04).cgColor
        slot.strokeColor = NSColor(white: 1, alpha: 0.4).cgColor
        slot.lineWidth = 1.5
        slot.lineDashPattern = [4, 3]
        let font = NSFont.systemFont(ofSize: 15)
        let line = ceil(font.ascender - font.descender)
        let hint = NoActionTextLayer()
        hint.string = hotbarText("Drag apps here")
        hint.font = font
        hint.fontSize = font.pointSize
        hint.foregroundColor = NSColor(white: 1, alpha: 0.76).cgColor
        hint.contentsScale = 2
        hint.frame = CGRect(x: side + 12, y: ((side - line) / 2).rounded(), width: ShelfLayout.width / 2, height: line)
        slot.addSublayer(hint)
        let plus = NoActionLayer()
        plus.contents = ShelfGlyph.plus.tinted(NSColor(white: 1, alpha: 0.76)).layerContents(forContentsScale: 2)
        plus.contentsScale = 2
        plus.frame = CGRect(x: (side - 16) / 2, y: (side - 16) / 2, width: 16, height: 16)
        slot.addSublayer(plus)
        return slot
    }

    /// Puts each of the page's tiles, in item order, at a cell; nil hides the tile (the icon a drag picked up).
    /// Animated moves spring from where each tile is on screen (perceptualDuration 0.3, bounce 0), so they retarget
    /// smoothly as a drag crosses cells.
    func arrange(_ page: Int, cells: [Int?], animated: Bool) {
        let spring = animated && !reducesMotion
        for (tile, cell) in zip(tiles[page], cells) {
            guard let cell else {
                tile.isHidden = true
                continue
            }
            let target = tileFrame(cell)
            let wasHidden = tile.isHidden
            tile.isHidden = false
            guard tile.frame.origin != target.origin else { continue }
            let from = (tile.presentation() ?? tile).position
            tile.frame = target
            guard spring, !wasHidden else { continue }
            tile.add(slide(from: from, to: tile.position, perceptualDuration: 0.3, bounce: 0), forKey: "drag.slide")
        }
    }

    /// A dropped icon lands from under the pointer (`point` in the strip's page layer) into its cell, scaling down from
    /// the lifted size (perceptualDuration 0.35, bounce 0.15).
    func land(_ page: Int, index: Int, from point: CGPoint) {
        guard index < tiles[page].count, !reducesMotion else { return }
        let tile = tiles[page][index]
        tile.removeAnimation(forKey: "drag.slide")
        tile.add(slide(from: point, to: tile.position, perceptualDuration: 0.35, bounce: 0.15), forKey: "drag.land")
        let scale = CASpringAnimation(perceptualDuration: 0.35, bounce: 0.15)
        scale.keyPath = "transform.scale"
        scale.fromValue = 1.1
        scale.toValue = 1
        scale.duration = scale.settlingDuration
        tile.add(scale, forKey: "drag.land.scale")
    }

    /// The shown page layer's point for a point in the host view, for land(from:).
    func pagePoint(_ point: CGPoint) -> CGPoint {
        CGPoint(x: point.x - layout.viewport.minX, y: point.y - layout.viewport.minY)
    }

    private func slide(from: CGPoint, to: CGPoint, perceptualDuration: Double, bounce: Double) -> CABasicAnimation {
        let spring = CASpringAnimation(perceptualDuration: perceptualDuration, bounce: bounce)
        spring.keyPath = "position"
        spring.fromValue = NSValue(point: NSPoint(x: from.x - to.x, y: from.y - to.y))
        spring.toValue = NSValue(point: .zero)
        spring.isAdditive = true
        spring.duration = spring.settlingDuration
        spring.preferredFrameRateRange = frameRateRange()
        return spring
    }

    /// Opacity to 0 and scale to 0.95 over 200 ms, then the layer goes.
    private func fadeOut(_ tile: NoActionLayer) {
        guard !tile.isHidden, !reducesMotion else { return tile.removeFromSuperlayer() }
        CATransaction.begin()
        CATransaction.setCompletionBlock { tile.removeFromSuperlayer() }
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
        tile.add(group, forKey: "drag.remove")
        CATransaction.commit()
    }

    private func buildDots(on stage: CALayer) {
        dots = (restDots.first ?? []).map { _ in
            let dot = NoActionLayer()
            dot.cornerRadius = PageDots.width / 2
            dot.backgroundColor = NSColor.white.cgColor
            stage.addSublayer(dot)
            return dot
        }
    }

    /// Paper's 10×10 chevron, drawn in its y-down coordinates and flipped into the layer's y-up space.
    private static func chevronPath(up: Bool) -> CGPath {
        let (side, tip): (CGFloat, CGFloat) = up ? (6.25, 3.25) : (3.75, 6.75)
        let path = CGMutablePath()
        path.addLines(between: [CGPoint(x: 2, y: side), CGPoint(x: 5, y: tip), CGPoint(x: 8, y: side)],
                      transform: CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: chevronSize))
        return path
    }
}
