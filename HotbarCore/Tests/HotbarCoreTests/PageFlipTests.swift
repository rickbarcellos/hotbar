import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Testing
import HotbarCore

private let pitch: CGFloat = 432

private func gesture(origin: Int = 2, count: Int = 6, start: CGFloat? = nil) -> PageGesture {
    PageGesture(origin: origin, count: count, pitch: pitch, start: start ?? CGFloat(origin) * pitch)
}

/// Moves toward later pages by `points`, one event every 8 ms from `at`, `steps` events. Returns the last event's time.
@discardableResult
private func drag(_ g: inout PageGesture, _ points: CGFloat, steps: Int = 10, from at: TimeInterval = 1) -> TimeInterval {
    for step in 0..<steps {
        g.track(dx: 0, dy: -points / CGFloat(steps), at: at + Double(step) * 0.008)
    }
    return at + Double(steps - 1) * 0.008
}

struct PageGestureAxisTests {
    @Test func theStripWaitsForFourPointsBeforeMoving() {
        var g = gesture()
        g.track(dx: 1, dy: -1, at: 1)
        g.track(dx: 0.5, dy: 0, at: 1.008)
        #expect(g.axis == .undecided)
        #expect(g.offset == 2 * pitch)
        g.track(dx: 0, dy: -1.5, at: 1.016)
        #expect(g.axis == .vertical)
        #expect(g.offset == 2 * pitch + 2.5)
    }

    @Test func aMostlySidewaysGestureIsIgnored() {
        var g = gesture()
        g.track(dx: 3, dy: -1, at: 1)
        #expect(g.axis == .horizontal)
        drag(&g, 300, from: 1.008)
        #expect(g.offset == 2 * pitch)
        #expect(g.target(at: 1.1) == 2)
        #expect(g.velocity(at: 1.1) == 0)
    }

    @Test func equalTravelLocksVertical() {
        var g = gesture()
        g.track(dx: -2, dy: 2, at: 1)
        #expect(g.axis == .vertical)
        #expect(g.offset == 2 * pitch - 2)
    }

    @Test func anUndecidedGestureStaysOnItsPage() {
        var g = gesture()
        g.track(dx: 0, dy: -3, at: 1)
        #expect(g.target(at: 1.001) == 2)
        #expect(g.springVelocity(to: 2, at: 1.001) == 0)
    }
}

struct PageGestureTrackingTests {
    @Test func followsTheFingersOneToOne() {
        var g = gesture()
        drag(&g, 100)
        #expect(g.offset == 2 * pitch + 100)
        drag(&g, -250, from: 2)
        #expect(g.offset == 2 * pitch - 150)
    }

    @Test func resistsPastTheFirstPage() {
        var g = gesture(origin: 0)
        drag(&g, -50)
        #expect(abs(g.offset - -10) < 1e-9)
    }

    @Test func resistsPastTheLastPage() {
        var g = gesture(origin: 5)
        drag(&g, 50)
        #expect(abs(g.offset - (5 * pitch + 10)) < 1e-9)
    }

    @Test func oneSwipeNeverTracksPastTheNeighbours() {
        var forward = gesture()
        drag(&forward, pitch + 100)
        #expect(abs(forward.offset - (3 * pitch + 20)) < 1e-9)
        var back = gesture()
        drag(&back, -(pitch + 100))
        #expect(abs(back.offset - (pitch - 20)) < 1e-9)
    }

    @Test func aSinglePageResistsBothWays() {
        var g = gesture(origin: 0, count: 1)
        drag(&g, 40)
        #expect(abs(g.offset - 8) < 1e-9)
        drag(&g, -80, from: 2)
        #expect(abs(g.offset - -8) < 1e-9)
        #expect(g.target(at: 2.2) == 0)
    }

    @Test func aCatchOutsideTheReachStartsWhereTheStripIs() {
        var g = gesture(origin: 5, start: 5 * pitch + 6)
        #expect(g.offset == 5 * pitch + 6)
        g.track(dx: 0, dy: -4, at: 1)
        #expect(abs(g.offset - (5 * pitch + 6.8)) < 1e-9)
        g.track(dx: 0, dy: 10, at: 1.008)
        #expect(g.offset == 5 * pitch)
    }

    @Test func aCatchBehindTheReachKeepsItsPlace() {
        var g = gesture(origin: 4, start: 2.2 * pitch)
        g.track(dx: 0, dy: -5, at: 1)
        #expect(abs(g.offset - (2.2 * pitch + 5)) < 1e-9)
    }
}

struct PageGestureVelocityTests {
    @Test func measuresPointsPerMillisecond() {
        var g = gesture()
        let last = drag(&g, 80)
        #expect(abs(g.velocity(at: last) - 1) < 1e-9)
    }

    @Test func onlyTheLastFiftyMillisecondsCount() {
        var g = gesture()
        let fast = drag(&g, 200, steps: 10, from: 1)
        let slow = drag(&g, 40, steps: 10, from: fast + 0.008)
        #expect(abs(g.velocity(at: slow) - 0.5) < 1e-9)
    }

    @Test func needsTwoSamples() {
        var g = gesture()
        #expect(g.velocity(at: 1) == 0)
        g.track(dx: 0, dy: -10, at: 1)
        #expect(g.velocity(at: 1) == 0)
    }

    @Test func aPauseBeforeLiftingIsNoFlick() {
        var g = gesture()
        let last = drag(&g, 80)
        #expect(g.velocity(at: last + 0.06) == 0)
    }

    @Test func fingersMovingBackHaveNegativeVelocity() {
        var g = gesture()
        let last = drag(&g, -40)
        #expect(abs(g.velocity(at: last) - -0.5) < 1e-9)
    }
}

struct PageGestureTargetTests {
    @Test func aFlickTurnsThePage() {
        var forward = gesture()
        let a = drag(&forward, 30, steps: 4)
        #expect(forward.velocity(at: a) >= PageGesture.flickVelocity)
        #expect(forward.target(at: a) == 3)
        var back = gesture()
        let b = drag(&back, -30, steps: 4)
        #expect(back.target(at: b) == 1)
    }

    @Test func aFlickBackCancelsATurn() {
        var g = gesture()
        let out = drag(&g, 0.6 * pitch, steps: 20)
        let back = drag(&g, -40, steps: 4, from: out + 0.008)
        #expect(g.offset > 2.5 * pitch)
        #expect(g.target(at: back) == 2)
    }

    @Test func aSlowReleasePastFortyPercentTurns() {
        var forward = gesture()
        let a = drag(&forward, 0.45 * pitch)
        #expect(forward.target(at: a + 0.2) == 3)
        var back = gesture()
        let b = drag(&back, -0.45 * pitch)
        #expect(back.target(at: b + 0.2) == 1)
    }

    @Test func aSlowReleaseShortOfFortyPercentSnapsBack() {
        var g = gesture()
        let last = drag(&g, 0.35 * pitch)
        #expect(g.target(at: last + 0.2) == 2)
    }

    @Test func aSlowReleaseExactlyAtFortyPercentTurns() {
        var g = gesture(origin: 0)
        let last = drag(&g, 0.4 * pitch, steps: 1)
        #expect(g.target(at: last + 0.2) == 1)
    }

    @Test func neverTurnsMoreThanOnePage() {
        var g = gesture()
        let last = drag(&g, 2 * pitch)
        #expect(g.offset > 3 * pitch)
        #expect(g.target(at: last) == 3)
    }

    @Test func staysOnTheFirstAndLastPages() {
        var first = gesture(origin: 0)
        let a = drag(&first, -60, steps: 4)
        #expect(first.target(at: a) == 0)
        var last = gesture(origin: 5)
        let b = drag(&last, 60, steps: 4)
        #expect(last.target(at: b) == 5)
    }
}

struct PageGestureSpringTests {
    @Test func positiveWhileMovingTowardTheTarget() {
        var g = gesture()
        let last = drag(&g, 80)
        let expected = 1000 / Double(pitch - 80)
        #expect(abs(g.springVelocity(to: 3, at: last) - expected) < 1e-9)
    }

    @Test func positiveTowardAnEarlierTarget() {
        var g = gesture()
        let last = drag(&g, -80)
        #expect(g.springVelocity(to: 1, at: last) > 0)
    }

    @Test func negativeWhileMovingAwayFromTheTarget() {
        var g = gesture()
        let locked = drag(&g, 30, steps: 4)
        let last = drag(&g, 4, steps: 10, from: locked + 0.1)
        #expect(abs(g.velocity(at: last) - 0.05) < 1e-9)
        #expect(g.target(at: last) == 2)
        #expect(g.springVelocity(to: 2, at: last) < 0)
    }

    @Test func zeroWithinHalfAPoint() {
        var g = gesture()
        let last = drag(&g, 0.4, steps: 1)
        #expect(g.springVelocity(to: 2, at: last) == 0)
    }
}

struct PageWheelTests {
    @Test(arguments: [(-1.0, 1), (1, -1), (-0.1, 1), (0.1, -1), (0.05, 0), (-0.09, 0), (0, 0), (-12, 1)])
    func eachNotchIsOnePage(_ dy: CGFloat, _ step: Int) {
        var wheel = PageWheel()
        #expect(wheel.scroll(dy: dy, precise: false, at: 1) == step)
    }

    @Test func notchesNeverAccumulate() {
        var wheel = PageWheel()
        #expect((0..<5).map { wheel.scroll(dy: -1, precise: false, at: 1 + Double($0) * 0.01) } == [1, 1, 1, 1, 1])
    }

    @Test func preciseScrollingTurnsEveryThirtyPoints() {
        var wheel = PageWheel()
        let steps = [-10, -10, -10, -29, -1, 12, 18, 20, 20].enumerated().map {
            wheel.scroll(dy: CGFloat($0.element), precise: true, at: 1 + Double($0.offset) * 0.02)
        }
        #expect(steps == [0, 0, 1, 0, 1, 0, -1, 0, -1])
    }

    @Test func aQuietPauseStartsCountingAgain() {
        var wheel = PageWheel()
        #expect(wheel.scroll(dy: -20, precise: true, at: 1) == 0)
        #expect(wheel.scroll(dy: -20, precise: true, at: 1.31) == 0)
        #expect(wheel.scroll(dy: -10, precise: true, at: 1.5) == 1)
    }
}
