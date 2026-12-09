#if canImport(CoreGraphics)
import CoreGraphics
#else
import Foundation
#endif
import Testing
import HotbarCore

private let layout = ShelfLayout(fullestPage: 24)

private func heights(_ count: Int, _ position: Double) -> [CGFloat] {
    PageDots.frames(count: count, position: position, in: layout).map(\.height)
}

struct PageDotsTests {
    @Test func matchesPaperShelfOneAtRest() {
        let frames = PageDots.frames(count: 4, position: 0, in: layout)
        #expect(frames == [
            CGRect(x: 613, y: 231, width: 6, height: 20),
            CGRect(x: 613, y: 219, width: 6, height: 6),
            CGRect(x: 613, y: 207, width: 6, height: 6),
            CGRect(x: 613, y: 195, width: 6, height: 6),
        ])
        #expect(frames[0].maxX == ShelfLayout.width - 21)
        #expect((frames[0].maxY + frames[3].minY) / 2 == layout.grid.midY)
    }

    @Test(arguments: [(0, [20.0, 6, 6, 6]), (1, [6, 20, 6, 6]), (2, [6, 6, 20, 6]), (3, [6, 6, 6, 20])])
    func theCurrentPageIsTheCapsule(_ page: Int, _ expected: [CGFloat]) {
        #expect(heights(4, Double(page)) == expected)
        #expect(PageDots.emphasis(count: 4, position: Double(page)) == (0..<4).map { $0 == page ? 1 : 0 })
    }

    @Test func halfwayTwoNeighboursShareTheStretch() {
        #expect(PageDots.emphasis(count: 4, position: 1.5) == [0, 0.5, 0.5, 0])
        #expect(heights(4, 1.5) == [6, 13, 13, 6])
        #expect(PageDots.emphasis(count: 3, position: 0.25) == [0.75, 0.25, 0])
    }

    @Test(arguments: [(-0.7, 0.0), (-3, 0), (3.4, 3), (9, 3)])
    func positionsPastTheEndsClampToThem(_ position: Double, _ clamped: Double) {
        #expect(PageDots.emphasis(count: 4, position: position) == PageDots.emphasis(count: 4, position: clamped))
        #expect(PageDots.frames(count: 4, position: position, in: layout) == PageDots.frames(count: 4, position: clamped, in: layout))
    }

    @Test func theColumnKeepsItsHeightAndOrderThroughAFlip() {
        for step in 0...40 {
            let frames = PageDots.frames(count: 5, position: Double(step) / 10, in: layout)
            #expect(abs(frames[0].maxY - frames[4].minY - (5 * 6 + 14 + 4 * 6)) < 1e-9)
            for (upper, lower) in zip(frames, frames.dropFirst()) {
                #expect(abs(upper.minY - lower.maxY - 6) < 1e-9)
            }
        }
    }

    @Test func aSinglePageShowsNoDots() {
        #expect(PageDots.frames(count: 1, position: 0, in: layout).isEmpty)
        #expect(PageDots.frames(count: 0, position: 0, in: layout).isEmpty)
        #expect(PageDots.emphasis(count: 0, position: 0).isEmpty)
    }
}
