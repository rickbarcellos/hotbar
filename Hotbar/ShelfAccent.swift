import AppKit
import HotbarCore

extension Colorway {
    /// The shelf's accent on a page in this colourway: its top card (Paper 08 Colourways, --hb-cw-<name>-1). Ink's cards
    /// are near-black and would vanish on the shelf, so Ink takes its tile's white instead.
    var accent: NSColor {
        switch self {
        case .original, .ivory: Self.color(0xFFC94D)
        case .ink, .graphite: Self.color(0xF5F5F7)
        case .frost: Self.color(0xD7ECFF)
        case .tide: Self.color(0x5CD6FF)
        case .fern: Self.color(0xD4F27A)
        case .ember: Self.color(0xFFA27A)
        }
    }

    private static func color(_ hex: Int) -> NSColor {
        NSColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}

extension Page {
    /// Badges, the filter's highlight and the drop marker on this page.
    var accent: NSColor {
        (colorway ?? .original).accent
    }
}
