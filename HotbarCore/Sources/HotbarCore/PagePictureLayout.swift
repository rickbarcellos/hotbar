import Foundation

/// Where everything goes in the picture of a page: the page is the logo's front card, the other three fan out behind it
/// from its bottom left corner, and Hotbar's address sits below. Points from the top left.
public struct PagePictureLayout: Sendable {
    public static let width: CGFloat = 516
    /// X crops anything taller than 3:4.
    private static let tallest: CGFloat = 688
    public static let addressSize: CGFloat = 15

    public let height: CGFloat
    public let card: CGRect
    /// Degrees clockwise from one card to the next.
    public let fan: CGFloat
    public let titleSize: CGFloat
    public let nameSize: CGFloat
    public let nameWidth: CGFloat
    /// Each app's name, broken into the lines to draw.
    public let names: [[String]]
    /// One for each app, in the page's order.
    public let icons: [CGRect]
    /// The logo beside the address.
    public let mark: CGRect

    /// `width` measures a name at a text size.
    public init(apps: [String], width: (_ name: String, _ size: CGFloat) -> CGFloat) {
        let count = apps.count
        let columns = Self.columns(count)
        let rows = (count + columns - 1) / columns
        let dense = rows > 3
        let origin = CGPoint(x: 18, y: 16)
        let band: CGFloat = dense ? 54 : 66
        let cardWidth: CGFloat = dense ? 432 : 446
        let cell = (cardWidth - 2 * Self.side) / CGFloat(columns)
        fan = dense ? 1.35 : 1.9
        titleSize = dense ? 30 : 36
        let size: CGFloat = dense ? 14 : 16
        nameSize = size
        nameWidth = cell - 4
        names = apps.map { Self.lines($0, limit: 2) { width($0, size) <= cell - 4 } }

        let header = titleSize + (dense ? 28 : 40)
        let text = size * (names.contains { $0.count > 1 } ? 2.14 : 1.1) + (dense ? 6 : 16)
        let room = (Self.tallest - origin.y - band - header - Self.bottom) / CGFloat(max(rows, 1))
        let row = min(min(cell - 8, count == 1 ? 150 : 116) + text, room)
        let icon = row - text

        card = CGRect(origin: origin, size: CGSize(width: cardWidth, height: header + CGFloat(rows) * row + Self.bottom))
        height = card.maxY + band
        icons = (0..<count).map { index in
            CGRect(x: origin.x + Self.side + CGFloat(index % columns) * cell + (cell - icon) / 2,
                   y: origin.y + header + CGFloat(index / columns) * row, width: icon, height: icon)
        }
        let side = Self.addressSize * 1.45
        mark = CGRect(x: origin.x + 4, y: height - (row < 100 ? 24 : 30) - side / 2, width: side, height: side)
    }

    public var titleBaseline: CGPoint { CGPoint(x: card.minX + 24, y: card.minY + 18 + titleSize * 0.86) }
    public var titleWidth: CGFloat { card.width - 48 }

    /// The middle of one line of an app's name.
    public func nameBaseline(_ index: Int, line: Int) -> CGPoint {
        CGPoint(x: icons[index].midX, y: icons[index].minY + icons[index].height * 0.965 + nameSize * (0.86 + CGFloat(line) * 1.14))
    }

    public var addressBaseline: CGPoint {
        CGPoint(x: mark.maxX + Self.addressSize * 0.5, y: mark.midY + Self.addressSize * 0.36)
    }

    /// Breaks text at spaces into at most `limit` lines, and ends any line that's still too long with "…".
    public static func lines(_ text: String, limit: Int, fits: (String) -> Bool) -> [String] {
        guard limit > 1, !fits(text), let space = text.firstIndex(of: " ") else { return [shortened(text, fits: fits)] }
        var end = space
        while let next = text[text.index(after: end)...].firstIndex(of: " "), fits(String(text[..<next])) { end = next }
        return [shortened(String(text[..<end]), fits: fits)]
            + lines(String(text[text.index(after: end)...]), limit: limit - 1, fits: fits)
    }

    private static func shortened(_ text: String, fits: (String) -> Bool) -> String {
        guard !fits(text) else { return text }
        var kept = Substring(text)
        repeat {
            kept.removeLast()
            while kept.last == " " { kept.removeLast() }
        } while kept.count > 1 && !fits(kept + "…")
        return kept + "…"
    }

    private static let side: CGFloat = 12
    private static let bottom: CGFloat = 10

    /// Four across at most, so names stay readable on a phone.
    private static func columns(_ apps: Int) -> Int {
        switch apps {
        case ..<4: max(1, apps)
        case 4: 2
        case 5, 6, 9: 3
        default: 4
        }
    }
}
