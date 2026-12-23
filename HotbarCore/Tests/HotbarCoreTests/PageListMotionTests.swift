import Foundation
import Testing
import HotbarCore

private let row = PageListMotion.rowHeight
private let frame = 1.0 / 120

private func pages(_ count: Int) -> [PageID] { (0..<count).map { PageID(rawValue: "p\($0)") } }

/// A list, a clock and a hand, driven at 120 frames a second.
private struct Rig {
    var list: PageListMotion
    var time = 0.0
    let ids: [PageID]

    init(_ count: Int = 6, reduceMotion: Bool = false) {
        ids = pages(count)
        list = PageListMotion(ids)
        list.reduceMotion = reduceMotion
    }

    func y(_ page: Int) -> Double { list.pose(of: ids[page]).y }
    func places() -> [Double] { list.order.map { list.pose(of: $0).y / row } }

    @discardableResult
    mutating func run(_ seconds: Double, _ watch: (Rig) -> Void = { _ in }) -> Rig {
        for _ in 0..<Int((seconds / frame).rounded()) {
            time += frame
            list.step(frame)
            watch(self)
        }
        return self
    }

    /// Presses the middle of a row's name and moves down by `rows` over `seconds`.
    mutating func drag(_ page: Int, by rows: Double, x: Double = 100, sideways: Double = 0, over seconds: Double = 0.3) {
        let start = CGPoint(x: x, y: y(page) - list.scroll + row / 2)
        list.press(at: start)
        let steps = Int((seconds / frame).rounded())
        for n in 1...steps {
            let part = Double(n) / Double(steps)
            time += frame
            list.drag(to: CGPoint(x: start.x + sideways * part, y: start.y + rows * row * part), at: time)
            list.step(frame)
        }
    }
}

struct PageListMotionTests {
    @Test func aDropPutsThePageInTheOpenGap() {
        var rig = Rig()
        rig.drag(4, by: -3)
        #expect(rig.list.hand == .dragging(rig.ids[4]))
        #expect(rig.list.release(at: rig.time) == .movePage(rig.ids[4], to: 1))
        #expect(rig.list.order == [0, 4, 1, 2, 3, 5].map { rig.ids[$0] })
        rig.run(2)
        #expect(rig.list.isAtRest)
        #expect(rig.list.raised.isEmpty)
        #expect(rig.places() == [0, 1, 2, 3, 4, 5])
    }

    @Test func aPressThatBarelyMovesIsAClick() {
        var rig = Rig()
        rig.list.press(at: CGPoint(x: 100, y: 60))
        rig.list.drag(to: CGPoint(x: 102, y: 61), at: 0.01)
        #expect(rig.list.hand == .pressing(rig.ids[1]))
        #expect(rig.list.release(at: 0.02) == nil)
        #expect(rig.list.isAtRest)
    }

    @Test func aPageLetGoWhereItWasDoesntMove() {
        var rig = Rig()
        rig.drag(2, by: 0.4)
        #expect(rig.list.release(at: rig.time) == nil)
        rig.run(2)
        #expect(rig.list.order == rig.ids)
        #expect(rig.places() == [0, 1, 2, 3, 4, 5])
    }

    @Test func escPutsThePageBackAndTheRestOfTheDragDoesNothing() {
        var rig = Rig()
        rig.drag(4, by: -3)
        rig.list.cancel()
        #expect(rig.list.hand == .empty)
        rig.list.drag(to: CGPoint(x: 100, y: 10), at: rig.time)
        #expect(rig.list.hand == .empty)
        #expect(rig.list.release(at: rig.time) == nil)
        rig.run(2)
        #expect(rig.list.order == rig.ids)
        #expect(rig.places() == [0, 1, 2, 3, 4, 5])
        #expect(rig.list.isAtRest)
    }

    @Test func thePageStaysInFrontAndSolidUntilItsHome() {
        var rig = Rig()
        rig.drag(5, by: -4)
        rig.list.cancel()
        let page = rig.ids[5]
        rig.run(2) { rig in
            let away = abs(rig.y(5) - 5 * row)
            guard away > 8 else { return }
            #expect(rig.list.raised == [page])
            #expect(rig.list.pose(of: page).cover == 1)
        }
    }

    @Test func theOthersMakeRoomPastHalfARowAndThreePoints() {
        var rig = Rig()
        rig.drag(0, by: 0.5 + 2 / row)
        rig.run(1)
        #expect(rig.y(1) == row)
        _ = rig.list.release(at: rig.time)
        rig.run(2)
        rig.drag(0, by: 0.5 + 4 / row)
        rig.run(1)
        #expect(rig.y(1) == 0)
    }

    @Test func theOthersBounceAboutThreePoints() {
        var rig = Rig()
        rig.drag(0, by: 1, over: 0.02)
        var highest = row
        rig.run(1) { highest = min(highest, $0.y(1)) }
        #expect((-3.2 ... -2.5).contains(highest))
        #expect(rig.y(1) == 0)
    }

    @Test func rowsThatMoveTogetherStartNearestFirst() {
        var rig = Rig()
        rig.drag(5, by: -5, over: frame)
        rig.run(0.05)
        let moved = (0...4).map { rig.y($0) - Double($0) * row }
        #expect(moved[0] > moved[2])
        #expect(moved[2] > moved[4])
    }

    @Test func aLiftedRowIsLargerAndTiltsBehindTheHand() {
        var rig = Rig()
        rig.drag(4, by: -3, x: 30, over: 0.25)
        let moving = rig.list.pose(of: rig.ids[4])
        #expect(moving.degrees > 0.5)
        #expect(moving.degrees < 1.43)
        rig.run(1.5)
        let resting = rig.list.pose(of: rig.ids[4])
        #expect(abs(resting.degrees) < 0.01)
        #expect(resting.scale == 1.025)
        #expect(resting.lift == 1)
    }

    @Test func heldByTheOtherEndItTiltsTheOtherWay() {
        var rig = Rig()
        rig.drag(4, by: -3, x: 540, over: 0.25)
        #expect(rig.list.pose(of: rig.ids[4]).degrees < -0.5)
    }

    @Test func itFollowsThePointerSidewaysOnlyALittle() {
        var rig = Rig()
        rig.drag(1, by: 1, sideways: 400)
        #expect((27.0 ... 28.0).contains(rig.list.pose(of: rig.ids[1]).x))
    }

    @Test func draggingPastAnEndMovesOnePointInFive() {
        var rig = Rig()
        rig.drag(1, by: -6)
        #expect(abs(rig.y(1) + row) < 0.001)
        _ = rig.list.release(at: rig.time)
        rig.run(2)
        rig.drag(1, by: 9)
        #expect(abs(rig.y(1) - 5.8 * row) < 0.001)
    }

    @Test func aLandingPushesItsNeighborsAndTheyComeBack() {
        var rig = Rig()
        rig.drag(0, by: 2)
        rig.run(1)
        _ = rig.list.release(at: rig.time)
        var above = 0.0, below = 0.0
        rig.run(2) { rig in
            above = min(above, rig.y(2) - row)
            below = max(below, rig.y(3) - 3 * row)
        }
        #expect((-3.0 ... -1.5).contains(above))
        #expect((1.5 ... 3.0).contains(below))
        #expect(rig.places() == [0, 1, 2, 3, 4, 5])
    }

    @Test func aDropStartsAtTheHandsSpeedButNotAfterAPause() {
        var thrown = Rig()
        thrown.drag(0, by: 2.4, over: 0.15)
        _ = thrown.list.release(at: thrown.time)
        let before = thrown.y(0)
        thrown.run(frame)
        #expect(thrown.y(0) > before)

        var paused = Rig()
        paused.drag(0, by: 2.4, over: 0.15)
        paused.run(0.2)
        _ = paused.list.release(at: paused.time)
        let still = paused.y(0)
        paused.run(frame)
        #expect(paused.y(0) < still)
    }

    @Test func aRowCaughtWhileLandingStaysWhereItIs() {
        var rig = Rig()
        rig.drag(5, by: -4)
        _ = rig.list.release(at: rig.time)
        rig.run(0.05)
        let y = rig.y(5)
        rig.list.press(at: CGPoint(x: 300, y: y + 20))
        #expect(rig.list.hand == .dragging(rig.ids[5]))
        rig.list.step(frame)
        #expect(abs(rig.y(5) - y) < 0.001)
        rig.list.drag(to: CGPoint(x: 300, y: 4 * row + 20), at: rig.time)
        rig.run(0.5)
        #expect(rig.list.release(at: rig.time) == .movePage(rig.ids[5], to: 4))
    }

    @Test func aLongListScrollsWhileAPageIsHeldAtItsEdge() {
        var rig = Rig(12)
        let view = PageListMotion.viewport(12)
        rig.drag(0, by: view / row, over: 0.2)
        let start = rig.list.scroll
        rig.run(0.1)
        #expect(abs(rig.list.scroll - start - 42) < 0.001)
        rig.run(2)
        #expect(rig.list.scroll == 12 * row - view)
        #expect(rig.list.release(at: rig.time) == .movePage(rig.ids[0], to: 11))
        rig.drag(0, by: -view / row, over: 0.2)
        rig.run(3)
        #expect(rig.list.scroll == 0)
        #expect(rig.list.release(at: rig.time) == .movePage(rig.ids[0], to: 0))
        rig.run(2)
        #expect(rig.list.order == rig.ids)
    }

    @Test func eightPagesDontScroll() {
        var rig = Rig(8)
        rig.drag(0, by: 9)
        rig.run(1)
        #expect(rig.list.scroll == 0)
    }

    @Test func withReduceMotionOnlyTheHeldRowMoves() {
        var rig = Rig(reduceMotion: true)
        rig.drag(4, by: -3, x: 30, sideways: 200)
        let held = rig.list.pose(of: rig.ids[4])
        #expect(held.lift == 1)
        #expect(held.scale == 1)
        #expect(held.degrees == 0)
        #expect(held.x == 0)
        #expect(abs(held.y - row) < 0.001)
        #expect((1...3).allSatisfy { rig.y($0) == Double($0 + 1) * row })
        #expect(rig.list.release(at: rig.time) == .movePage(rig.ids[4], to: 1))
        #expect(rig.list.isAtRest)
        #expect(rig.places() == [0, 1, 2, 3, 4, 5])
        #expect(rig.list.pose(of: rig.ids[4]).lift == 0)
    }

    @Test func withReduceMotionEscIsAtOnce() {
        var rig = Rig(reduceMotion: true)
        rig.drag(4, by: -3)
        rig.list.cancel()
        #expect(rig.list.isAtRest)
        #expect(rig.places() == [0, 1, 2, 3, 4, 5])
        #expect(rig.list.order == rig.ids)
    }

    @Test func aChangeFromElsewhereIsAtOnceAndEndsTheDrag() {
        var rig = Rig()
        rig.drag(4, by: -3)
        let next = [1, 0, 2, 3, 5].map { rig.ids[$0] }
        rig.list.show(next)
        #expect(rig.list.hand == .empty)
        #expect(rig.list.isAtRest)
        #expect(rig.places() == [0, 1, 2, 3, 4])
        rig.list.drag(to: CGPoint(x: 100, y: 10), at: rig.time)
        #expect(rig.list.release(at: rig.time) == nil)
        #expect(rig.list.order == next)
    }

    @Test func removingPagesKeepsTheScrollInRange() {
        var rig = Rig(12)
        rig.list.scrolled(to: 400)
        #expect(rig.list.scroll == 12 * row - PageListMotion.viewport(12))
        rig.list.show(Array(rig.ids.prefix(8)))
        #expect(rig.list.scroll == 0)
        #expect(rig.list.page(at: CGPoint(x: 100, y: 10)) == rig.ids[0])
    }

    @Test func aPressBelowTheLastPageHoldsNothing() {
        var rig = Rig(3)
        rig.list.press(at: CGPoint(x: 100, y: 3 * row + 1))
        #expect(rig.list.hand == .empty)
        #expect(rig.list.release(at: 0) == nil)
    }
}
