#if canImport(CoreGraphics)
import CoreGraphics
#else
import Foundation
#endif
import Testing
import HotbarCore

struct ShelfLayoutTests {
    @Test(arguments: [(0, 1, 200.0), (1, 1, 200), (6, 1, 200), (7, 2, 296), (16, 3, 392), (24, 4, 488), (30, 4, 488)])
    func growsWithTheFullestPage(_ items: Int, _ rows: Int, _ height: CGFloat) {
        let layout = ShelfLayout(fullestPage: items)
        #expect(layout.rows == rows)
        #expect(layout.size == CGSize(width: 640, height: height))
    }

    @Test func matchesPaperShelfOne() {
        let layout = ShelfLayout(fullestPage: 16)
        #expect(layout.size == CGSize(width: 640, height: 392))
        let top = layout.size.height
        #expect(layout.icon(0) == CGRect(x: 48, y: top - 89 - 64, width: 64, height: 64))
        #expect(layout.icon(5).maxX == ShelfLayout.width - 48)
        #expect(layout.icon(15) == CGRect(x: 48 + 3 * 96, y: top - 89 - 64 - 2 * 96, width: 64, height: 64))
    }

    @Test func eachCellIsItsIconsWholeHitArea() {
        let layout = ShelfLayout(fullestPage: 24)
        for index in 0..<24 {
            let cell = layout.cell(index)
            #expect(cell.width == 96 && cell.height == 96)
            #expect(cell.contains(layout.icon(index)))
            #expect(layout.index(at: CGPoint(x: cell.midX, y: cell.midY)) == index)
            #expect(layout.index(at: CGPoint(x: cell.minX + 1, y: cell.maxY - 1)) == index)
            #expect(layout.index(at: CGPoint(x: cell.maxX - 1, y: cell.minY + 1)) == index)
        }
    }

    @Test func neighboursSplitTheGapBetweenIcons() {
        let layout = ShelfLayout(fullestPage: 24)
        let left = layout.icon(6), right = layout.icon(7), below = layout.icon(12)
        let between = (left.maxX + right.minX) / 2
        #expect(layout.index(at: CGPoint(x: between - 0.5, y: left.midY)) == 6)
        #expect(layout.index(at: CGPoint(x: between + 0.5, y: left.midY)) == 7)
        let gap = (left.minY + below.maxY) / 2
        #expect(layout.index(at: CGPoint(x: left.midX, y: gap + 0.5)) == 6)
        #expect(layout.index(at: CGPoint(x: left.midX, y: gap - 0.5)) == 12)
    }

    @Test(arguments: [(1, 144.0), (2, 240), (3, 336), (4, 432)])
    func theViewportRunsFromTheSeparatorToTheBottomEdge(_ rows: Int, _ pitch: CGFloat) {
        let layout = ShelfLayout(fullestPage: rows * 6)
        #expect(layout.viewport == CGRect(x: 0, y: 0, width: 640, height: layout.size.height - 56))
        #expect(layout.pitch == pitch)
        #expect(layout.pitch == CGFloat(rows) * 96 + 48)
        #expect(layout.viewport.contains(layout.grid))
    }

    @Test(arguments: [CGPoint(x: 31, y: 100), CGPoint(x: 608, y: 100), CGPoint(x: 100, y: 31), CGPoint(x: 100, y: 450), CGPoint(x: 300, y: 470)])
    func headerAndMarginsHitNothing(_ point: CGPoint) {
        #expect(ShelfLayout(fullestPage: 24).index(at: point) == nil)
    }
}
