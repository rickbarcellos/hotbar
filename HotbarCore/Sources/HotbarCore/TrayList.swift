import Foundation

/// Where each name sits in the tray's open list, from its top left: one column on the card and two beside the shelf, read
/// across.
public struct TrayList: Hashable, Sendable {
    public static let lineHeight: CGFloat = 32
    private static let inset: CGFloat = 5
    private static let gutter: CGFloat = 4
    /// The half line shows that there's more to scroll to.
    private static let mostRows: CGFloat = 6.5
    public let count: Int
    public let columns: Int
    public let width: CGFloat

    public init(count: Int, columns: Int, width: CGFloat) {
        self.count = count
        self.columns = columns
        self.width = width
    }

    private var rows: CGFloat { CGFloat((count + columns - 1) / columns) }
    public var contentHeight: CGFloat { rows * Self.lineHeight + 2 * Self.inset }
    public var height: CGFloat { min(rows, Self.mostRows) * Self.lineHeight + 2 * Self.inset }

    public func line(_ index: Int) -> CGRect {
        let columnWidth = (width - 2 * Self.inset - CGFloat(columns - 1) * Self.gutter) / CGFloat(columns)
        return CGRect(x: Self.inset + CGFloat(index % columns) * (columnWidth + Self.gutter), y: Self.inset + CGFloat(index / columns) * Self.lineHeight,
                      width: columnWidth, height: Self.lineHeight)
    }

    public func index(at point: CGPoint) -> Int? {
        let row = Int(((point.y - Self.inset) / Self.lineHeight).rounded(.down))
        guard row >= 0 else { return nil }
        return (row * columns..<(row + 1) * columns).first { $0 < count && line($0).contains(point) }
    }

    /// The × that takes a file out of the tray, at the end of its line.
    public static func cross(in line: CGRect) -> CGRect {
        CGRect(x: line.maxX - 28, y: line.midY - 12, width: 24, height: 24)
    }
}
