import AppKit
import Carbon.HIToolbox
import QuartzCore

/// Implicit actions are off; only animations added by name may run.
nonisolated final class NoActionLayer: CALayer {
    override func action(forKey event: String) -> (any CAAction)? { nil }

    override func add(_ anim: CAAnimation, forKey key: String?) {
        assert(key == "flip", "unexpected animation key \(key ?? "nil")")
        super.add(anim, forKey: key)
    }
}

nonisolated final class NoActionTextLayer: CATextLayer {
    override func action(forKey event: String) -> (any CAAction)? { nil }
}

final class ShelfView: NSView {
    static let size = NSSize(width: 624, height: 488)
    private static let cell: CGFloat = 96
    private static let tile: CGFloat = 72
    private static let columns = 6
    private static let rows = 4
    private static let radius: CGFloat = 24
    private static let opacity: CGFloat = 0.6
    private static let nearBlack = NSColor(srgbRed: 0.055, green: 0.055, blue: 0.063, alpha: 1)
    private static var pitch: CGFloat { cell * CGFloat(rows) }

    var onEscape: (() -> Void)?

    private let stage = NSView()
    private let strip = NoActionLayer()
    private let pages = 1

    init(title: String) {
        super.init(frame: NSRect(origin: .zero, size: Self.size))
        wantsLayer = true
        addSubview(makeBackdrop())
        stage.frame = bounds
        stage.layer = NoActionLayer()
        stage.wantsLayer = true
        addSubview(stage)
        buildStage(title: title)
    }

    required init?(coder: NSCoder) { nil }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == UInt16(kVK_Escape) { onEscape?() }
    }

    func setPage(_ page: Int) {
        strip.position = CGPoint(x: 0, y: -Self.pitch * CGFloat(pages - 1 - page))
    }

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

    private func buildStage(title text: String) {
        guard let s = stage.layer else { return }
        let b = bounds

        let tint = NoActionLayer()
        tint.frame = b
        tint.cornerRadius = Self.radius
        tint.cornerCurve = .continuous
        tint.backgroundColor = Self.nearBlack.withAlphaComponent(Self.opacity).cgColor
        s.addSublayer(tint)

        let title = NoActionTextLayer()
        title.frame = CGRect(x: 28, y: b.height - 40, width: 300, height: 20)
        title.string = text
        title.font = NSFont.systemFont(ofSize: 15, weight: .semibold)
        title.fontSize = 15
        title.foregroundColor = NSColor(white: 1, alpha: 0.85).cgColor
        title.contentsScale = 2
        s.addSublayer(title)

        let viewport = NoActionLayer()
        viewport.frame = CGRect(x: 24, y: 52, width: Self.cell * CGFloat(Self.columns), height: Self.pitch)
        viewport.masksToBounds = true
        s.addSublayer(viewport)
        strip.anchorPoint = .zero
        strip.bounds = CGRect(x: 0, y: 0, width: viewport.bounds.width, height: Self.pitch * CGFloat(pages))
        setPage(0)
        viewport.addSublayer(strip)

        let inset = (Self.cell - Self.tile) / 2
        for page in 0..<pages {
            for index in 0..<(Self.columns * Self.rows) {
                let row = index / Self.columns, column = index % Self.columns
                let tile = NoActionLayer()
                tile.frame = CGRect(
                    x: CGFloat(column) * Self.cell + inset,
                    y: CGFloat(pages - 1 - page) * Self.pitch + CGFloat(Self.rows - 1 - row) * Self.cell + inset,
                    width: Self.tile, height: Self.tile)
                tile.cornerRadius = 16
                tile.cornerCurve = .continuous
                tile.backgroundColor = NSColor(white: 1, alpha: 0.08).cgColor
                strip.addSublayer(tile)
            }
        }

        for index in 0..<pages {
            let dot = NoActionLayer()
            dot.frame = CGRect(x: b.midX - CGFloat(pages) * 7 + CGFloat(index) * 14 + 4, y: 22, width: 6, height: 6)
            dot.cornerRadius = 3
            dot.backgroundColor = NSColor(white: 1, alpha: index == 0 ? 0.9 : 0.3).cgColor
            s.addSublayer(dot)
        }

        let border = NoActionLayer()
        border.frame = b
        border.cornerRadius = Self.radius
        border.cornerCurve = .continuous
        border.borderWidth = 0.5
        border.borderColor = NSColor(white: 1, alpha: 0.14).cgColor
        s.addSublayer(border)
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
