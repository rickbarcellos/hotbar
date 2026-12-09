#if canImport(CoreGraphics)
import CoreGraphics
#else
import Foundation
#endif

/// The page dots of Paper "1 Shelf" (5IW-1): a column 21 pt in from the shelf's right edge, centred on the grid, page 0
/// on top. A dot's emphasis follows the strip's position, so the current page's dot is a 6×20 capsule, the others 6×6,
/// and two neighbours share the stretch while a flip passes between them.
public enum PageDots {
    public static let width: CGFloat = 6
    public static let gap: CGFloat = 6
    public static let stretch: CGFloat = 14
    public static let rightInset: CGFloat = 21

    /// `max(0, 1 − |p − i|)` for each page i, with p the position in pages kept between the first and last page.
    public static func emphasis(count: Int, position: Double) -> [Double] {
        guard count > 0 else { return [] }
        let p = min(max(position, 0), Double(count - 1))
        return (0..<count).map { max(0, 1 - abs(p - Double($0))) }
    }

    /// The emphases always sum to one, so the column keeps its height. A single page shows no dots.
    public static func frames(count: Int, position: Double, in layout: ShelfLayout) -> [CGRect] {
        guard count >= 2 else { return [] }
        let heights = emphasis(count: count, position: position).map { width + stretch * CGFloat($0) }
        let column = heights.reduce(0, +) + gap * CGFloat(count - 1)
        let x = ShelfLayout.width - rightInset - width
        var top = layout.grid.midY + column / 2
        return heights.map { height in
            defer { top -= height + gap }
            return CGRect(x: x, y: top - height, width: width, height: height)
        }
    }
}
