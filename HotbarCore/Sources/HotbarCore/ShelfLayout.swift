#if canImport(CoreGraphics)
import CoreGraphics
#else
import Foundation
#endif

/// The shelf's geometry from Paper's "1 Shelf" (5FK-1) and "11 States" (aB5L): a 56 pt header, then six columns of
/// 96 pt cells with a 64 pt icon centred in each, so icons sit 48 pt from either side. Points are in the shelf view,
/// origin bottom-left.
public struct ShelfLayout: Hashable, Sendable {
    public static let columns = 6
    public static let maxRows = 4
    public static let width: CGFloat = 640
    public static let header: CGFloat = 56
    public static let cell: CGFloat = 96
    public static let icon: CGFloat = 64
    /// From the shelf's left edge to the first column, and from its top edge to the first row.
    public static let gridLeft: CGFloat = 32
    public static let gridTop: CGFloat = 73
    public static let gridBottom: CGFloat = 31

    public let rows: Int

    /// The shelf is as tall as the fullest page needs, from one row to four, so a flip never resizes it.
    public init(fullestPage items: Int) {
        rows = min(max(1, (items + Self.columns - 1) / Self.columns), Self.maxRows)
    }

    public var size: CGSize {
        CGSize(width: Self.width, height: Self.gridTop + CGFloat(rows) * Self.cell + Self.gridBottom)
    }

    /// Everything under the header's separator down to the shelf's bottom edge. Pages scroll inside it.
    public var viewport: CGRect {
        CGRect(x: 0, y: 0, width: Self.width, height: size.height - Self.header)
    }

    /// The distance between two pages on the strip, a whole viewport, so no neighbour shows at rest.
    public var pitch: CGFloat {
        viewport.height
    }

    public var grid: CGRect {
        CGRect(x: Self.gridLeft, y: Self.gridBottom, width: CGFloat(Self.columns) * Self.cell, height: CGFloat(rows) * Self.cell)
    }

    /// The icon's hit area: its whole cell, so neighbours split the gap between them and there are no dead zones.
    public func cell(_ index: Int) -> CGRect {
        let row = index / Self.columns, column = index % Self.columns
        return CGRect(x: grid.minX + CGFloat(column) * Self.cell, y: grid.maxY - CGFloat(row + 1) * Self.cell,
                      width: Self.cell, height: Self.cell)
    }

    public func icon(_ index: Int) -> CGRect {
        let inset = (Self.cell - Self.icon) / 2
        return cell(index).insetBy(dx: inset, dy: inset)
    }

    /// The cell under the point, counted from the top-left across, or nil outside the grid.
    public func index(at point: CGPoint) -> Int? {
        let g = grid
        guard point.x >= g.minX, point.x < g.maxX, point.y > g.minY, point.y <= g.maxY else { return nil }
        let column = Int((point.x - g.minX) / Self.cell)
        let row = Int((g.maxY - point.y) / Self.cell)
        return row * Self.columns + column
    }
}
