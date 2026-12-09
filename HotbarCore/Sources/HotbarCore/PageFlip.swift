import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// One trackpad gesture on the page strip (architecture.md, Page flips and Motion rules). Offsets are points along the
/// strip toward later pages, so page n rests at n × pitch. The strip follows the fingers 1:1 once the gesture locks to
/// the vertical axis, resists past the neighbouring pages, and on release picks a page by velocity or distance.
public struct PageGesture: Sendable {
    /// Points of travel before the gesture picks an axis.
    public static let axisLock: CGFloat = 4
    /// How far the strip moves per point of overscroll past the pages one swipe can reach.
    public static let resistance: CGFloat = 0.2
    public static let velocityWindow: TimeInterval = 0.05
    /// Points per millisecond.
    public static let flickVelocity = 0.11
    /// The share of a pitch past which a slow release still turns the page.
    public static let commitDistance: CGFloat = 0.4

    public enum Axis: Hashable, Sendable {
        case undecided, vertical, horizontal
    }

    private struct Sample: Sendable {
        let time: TimeInterval
        let offset: CGFloat
    }

    public let origin: Int
    public let count: Int
    public let pitch: CGFloat
    public private(set) var axis = Axis.undecided
    private let start: CGFloat
    /// From the previous page to the next, widened to the start when a caught flip began outside it, so a catch never jumps.
    private let reach: ClosedRange<CGFloat>
    private var across: CGFloat = 0
    private var travel: CGFloat = 0
    private var samples: [Sample] = []

    public init(origin: Int, count: Int, pitch: CGFloat, start: CGFloat) {
        self.origin = origin
        self.count = count
        self.pitch = pitch
        self.start = start
        let previous = CGFloat(max(0, origin - 1)) * pitch
        let next = CGFloat(min(count - 1, origin + 1)) * pitch
        reach = min(previous, start)...max(next, start)
    }

    /// `dx` and `dy` are `NSEvent.scrollingDeltaX` and `scrollingDeltaY`. A positive `dy` moves the content down,
    /// toward earlier pages. A horizontal gesture never moves the strip.
    public mutating func track(dx: CGFloat, dy: CGFloat, at time: TimeInterval) {
        across += dx
        travel -= dy
        if axis == .undecided, abs(across) + abs(travel) >= Self.axisLock {
            axis = abs(travel) >= abs(across) ? .vertical : .horizontal
        }
        guard axis == .vertical else { return }
        samples.removeAll { time - $0.time > Self.velocityWindow }
        samples.append(Sample(time: time, offset: offset))
    }

    public var offset: CGFloat {
        guard axis == .vertical else { return start }
        let raw = start + travel
        if raw < reach.lowerBound { return reach.lowerBound - Self.resistance * (reach.lowerBound - raw) }
        if raw > reach.upperBound { return reach.upperBound + Self.resistance * (raw - reach.upperBound) }
        return raw
    }

    /// The strip's velocity toward later pages in points per millisecond over the last `velocityWindow`, or 0 without
    /// two samples in it.
    public func velocity(at time: TimeInterval) -> Double {
        let recent = samples.filter { time - $0.time <= Self.velocityWindow }
        guard let first = recent.first, let last = recent.last, last.time > first.time else { return 0 }
        return Double(last.offset - first.offset) / ((last.time - first.time) * 1000)
    }

    /// A flick turns toward its direction from wherever the strip is; a slow release turns past `commitDistance` and
    /// otherwise snaps back. Never further than one page from the origin.
    public func target(at time: TimeInterval) -> Int {
        guard axis == .vertical else { return origin }
        let velocity = velocity(at: time)
        let rest = CGFloat(origin) * pitch
        let page = if abs(velocity) >= Self.flickVelocity {
            Int(velocity > 0 ? (offset / pitch).rounded(.up) : (offset / pitch).rounded(.down))
        } else if abs(offset - rest) >= Self.commitDistance * pitch {
            offset > rest ? origin + 1 : origin - 1
        } else {
            origin
        }
        return min(max(page, origin - 1, 0), origin + 1, count - 1)
    }

    /// `CASpringAnimation.initialVelocity` for a spring from `offset` to the target page: the release velocity in points
    /// per second divided by the distance left, positive toward the target.
    public func springVelocity(to target: Int, at time: TimeInterval) -> Double {
        let distance = Double(CGFloat(target) * pitch - offset)
        guard abs(distance) >= 0.5 else { return 0 }
        return velocity(at: time) * 1000 / distance
    }
}

/// Scrolling with no gesture phase: a mouse wheel turns one page per notch, and phase-less precise scrolling one page
/// per `preciseStep` points. Steps are +1 toward later pages and -1 toward earlier ones.
public struct PageWheel: Sendable {
    public static let notch: CGFloat = 0.1
    public static let preciseStep: CGFloat = 30
    /// Precise scrolling that pauses this long starts counting again.
    public static let quiet: TimeInterval = 0.3

    private var accumulated: CGFloat = 0
    private var last = -TimeInterval.infinity

    public init() {}

    public mutating func scroll(dy: CGFloat, precise: Bool, at time: TimeInterval) -> Int {
        guard precise else { return abs(dy) >= Self.notch ? (dy < 0 ? 1 : -1) : 0 }
        if time - last > Self.quiet { accumulated = 0 }
        last = time
        accumulated -= dy
        guard abs(accumulated) >= Self.preciseStep else { return 0 }
        let step = accumulated > 0 ? 1 : -1
        accumulated -= CGFloat(step) * Self.preciseStep
        return step
    }
}
