import AppKit
import HotbarCore

/// Icon 16 in each colourway (Paper 4NR-0, colours from 08 Colourways): four rounded cards fanned from one corner, the
/// top card first in `cards`, on a squircle tile. Each card's edge is the tile colour, so the cards read apart.
nonisolated enum IconColorway {
    struct Palette {
        /// Top to bottom: --hb-cw-<name>-1 to -4.
        let cards: [NSColor]
        let tile: NSColor
    }

    static func name(_ colorway: Colorway) -> String {
        switch colorway {
        case .original: hotbarText("Original")
        case .ivory: hotbarText("Ivory")
        case .ink: hotbarText("Ink")
        case .graphite: hotbarText("Graphite")
        case .frost: hotbarText("Frost")
        case .tide: hotbarText("Tide")
        case .fern: hotbarText("Fern")
        case .ember: hotbarText("Ember")
        }
    }

    static func palette(_ colorway: Colorway) -> Palette {
        let brand = [0xFFC94D, 0xFF6A3D, 0xE0428F, 0x8E3CF7]
        let (cards, tile): ([Int], Int) = switch colorway {
        case .original: (brand, 0x161616)
        case .ivory: (brand, 0xFAF9F5)
        case .ink: ([0x161616, 0x161616, 0x161616, 0x161616], 0xF5F5F7)
        case .graphite: ([0xF5F5F7, 0xB4B4BA, 0x76767C, 0x48484D], 0x161616)
        case .frost: ([0xD7ECFF, 0xB3D7F7, 0x8DBEEC, 0x6AA3DD], 0x161616)
        case .tide: ([0x5CD6FF, 0x2F9BFF, 0x3B5BF5, 0x4A35D1], 0x161616)
        case .fern: ([0xD4F27A, 0x7FD96B, 0x2DB37A, 0x138070], 0x161616)
        case .ember: ([0xFFA27A, 0xF45138, 0xCC2645, 0x85163A], 0x161616)
        }
        return Palette(cards: cards.map(color), tile: color(tile))
    }

    /// The tile filling the whole image, for swatches.
    static func image(_ colorway: Colorway, size: CGFloat) -> NSImage {
        NSImage(size: NSSize(width: size, height: size), flipped: true) { rect in
            draw(colorway, in: rect)
            return true
        }
    }

    /// The tile on the macOS icon grid (824 of 1024), with the grid's drop shadow, for the Dock. The image is 128 pt, the
    /// Dock's largest tile, because AppKit draws all of it on the main thread when it's set: 1 ms, against 44 ms at 1024 pt.
    static func dockImage(_ colorway: Colorway) -> NSImage {
        NSImage(size: NSSize(width: 128, height: 128), flipped: true) { rect in
            let unit = rect.width / 1024
            let shadow = NSShadow()
            shadow.shadowColor = NSColor.black.withAlphaComponent(0.3)
            shadow.shadowOffset = NSSize(width: 0, height: -10 * unit)
            shadow.shadowBlurRadius = 20 * unit
            NSGraphicsContext.saveGraphicsState()
            shadow.set()
            let tile = rect.insetBy(dx: 100 * unit, dy: 100 * unit)
            palette(colorway).tile.setFill()
            NSBezierPath(roundedRect: tile, xRadius: tile.width * cornerRatio, yRadius: tile.width * cornerRatio).fill()
            NSGraphicsContext.restoreGraphicsState()
            draw(colorway, in: tile)
            return true
        }
    }

    /// Sets the Dock icon. Original is the bundle's own icon.
    @MainActor static func applyToDock(_ colorway: Colorway) {
        NSApp.applicationIconImage = colorway == .original ? nil : dockImage(colorway)
    }

    /// 57.3 on a 256 tile.
    private static let cornerRatio: CGFloat = 0.2238

    /// Draws in a flipped context, in the board's 100-unit space: each card is 62 × 32 at (20, 50) with a 9 radius,
    /// turned about (20, 82) by 0°, −10°, −20° and −30° from the bottom card up.
    static func draw(_ colorway: Colorway, in rect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let palette = palette(colorway)
        let radius = rect.width * cornerRatio
        context.saveGState()
        NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).addClip()
        palette.tile.setFill()
        rect.fill()
        context.translateBy(x: rect.minX, y: rect.minY)
        context.scaleBy(x: rect.width / 100, y: rect.height / 100)
        for (index, card) in palette.cards.enumerated().reversed() {
            context.saveGState()
            context.translateBy(x: 20, y: 82)
            context.rotate(by: -CGFloat(palette.cards.count - 1 - index) * 10 * .pi / 180)
            context.translateBy(x: -20, y: -82)
            let path = NSBezierPath(roundedRect: NSRect(x: 20, y: 50, width: 62, height: 32), xRadius: 9, yRadius: 9)
            path.lineWidth = 2.5
            card.setFill()
            path.fill()
            palette.tile.setStroke()
            path.stroke()
            context.restoreGState()
        }
        context.restoreGState()
    }

    private static func color(_ hex: Int) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}
