import AppKit
import HotbarCore
import QuartzCore

/// The launch bounces in flight, one per app path (DESIGN.md, Motion; `LaunchBounce` holds the numbers and rules).
/// Each is one Core Animation keyframe animation on the clicked icon's layer, repeated at most three times, so the
/// render server runs it with no timer or display link here. The launched process's `isFinishedLaunching` (or
/// `isTerminated`) ends it: the animation is swapped for a copy that finishes the hop in flight and lands at rest.
final class LaunchBounces: NSObject, CAAnimationDelegate {
    static let key = "bounce.launch"

    private struct Bounce {
        let app: AppRef
        let layer: CALayer
        /// When the first hop started, in the layer's time.
        let start: CFTimeInterval
        /// The animation now on the layer, by its tag: Core Animation copies what it's given, so identity can't tell.
        var token: Int
        var hops = LaunchBounce.maxHops
        var observer: CFRunLoopObserver?
        var ending: String?
    }

    var stateLog: StateLog?
    #if DEBUG
    /// E2E only: GitHub's macOS image has Reduce Motion on, and `HOTBAR_IGNORE_REDUCE_MOTION=1` lets a case see the bounce.
    private static let ignoresReduceMotion = ProcessInfo.processInfo.environment["HOTBAR_IGNORE_REDUCE_MOTION"] == "1"
    #endif
    /// The bounce bench measures the bounce whatever the Reduce Motion setting.
    var forcesMotion = false
    private var bounces: [String: Bounce] = [:]
    private var nextToken = 0

    var reducesMotion: Bool {
        #if DEBUG
        if Self.ignoresReduceMotion { return false }
        #endif
        return !forcesMotion && NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    var isEmpty: Bool { bounces.isEmpty }

    /// Starts the bounce on `layer`. A second click on an icon already bouncing leaves it alone.
    @discardableResult
    func start(_ app: AppRef, on layer: CALayer) -> CFTimeInterval {
        if let current = bounces[app.path] { return current.start }
        let start = layer.convertTime(CACurrentMediaTime(), from: nil)
        let token = tag()
        layer.add(Self.animation(on: layer, begin: start, hops: LaunchBounce.maxHops, delegate: self, token: token), forKey: Self.key)
        bounces[app.path] = Bounce(app: app, layer: layer, start: start, token: token)
        stateLog?.record(.bounce, reason: "start", app: app.bundleID, index: LaunchBounce.maxHops)
        return start
    }

    /// Follows the launched process; it lands once that process has finished launching or has gone.
    func follow(_ app: AppRef, process: NSRunningApplication) {
        guard var bounce = bounces[app.path], bounce.ending == nil, bounce.observer == nil else { return }
        let observer = CFRunLoopObserverCreateWithHandler(kCFAllocatorDefault, CFRunLoopActivity.beforeWaiting.rawValue, true, 0) {
            [weak self] _, _ in
            MainActor.assumeIsolated {
                guard process.isFinishedLaunching || process.isTerminated else { return }
                self?.land(app.path, reason: process.isTerminated ? "terminated" : "launched")
            }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        bounce.observer = observer
        bounces[app.path] = bounce
    }

    /// Finishes the hop in flight and lands; a bounce past its last hop is already landing.
    func land(_ path: String, reason: String) {
        guard var bounce = bounces[path], bounce.ending == nil else { return }
        if let observer = bounce.observer { CFRunLoopObserverInvalidate(observer) }
        bounce.observer = nil
        bounce.ending = reason
        let elapsed = bounce.layer.convertTime(CACurrentMediaTime(), from: nil) - bounce.start
        if let hop = LaunchBounce.finishingHop(after: elapsed), hop + 1 < bounce.hops {
            bounce.hops = hop + 1
            bounce.token = tag()
            bounce.layer.add(Self.animation(on: bounce.layer, begin: bounce.start, hops: bounce.hops, delegate: self, token: bounce.token),
                             forKey: Self.key)
        }
        bounces[path] = bounce
        stateLog?.record(.bounce, reason: reason, app: bounce.app.bundleID, index: bounce.hops)
    }

    /// The shelf hid: every icon goes back to rest at once.
    func removeAll(reason: String) {
        for bounce in bounces.values {
            bounce.layer.removeAnimation(forKey: Self.key)
            end(bounce, reason: reason)
        }
        bounces = [:]
    }

    nonisolated func animationDidStop(_ anim: CAAnimation, finished: Bool) {
        let stopped = anim.value(forKey: Self.tagKey) as? Int
        MainActor.assumeIsolated {
            guard let stopped, let (path, bounce) = bounces.first(where: { $0.value.token == stopped }) else { return }
            bounces[path] = nil
            end(bounce, reason: bounce.ending ?? (finished ? "capped" : "removed"))
        }
    }

    private func tag() -> Int {
        nextToken += 1
        return nextToken
    }

    private func end(_ bounce: Bounce, reason: String) {
        if let observer = bounce.observer { CFRunLoopObserverInvalidate(observer) }
        stateLog?.record(.bounceEnd, reason: reason, app: bounce.app.bundleID, index: bounce.hops)
    }

    /// `hops` symmetric parabolas from `begin`: up with a quadratic ease-out, down with a quadratic ease-in. The two
    /// Bézier timing functions are the exact quadratics raised to cubics. A copy with fewer hops and the same `begin`
    /// is at the same height and speed at any moment, which is what lets a stop land without a jump.
    nonisolated static let tagKey = "hotbar.bounce"

    static func animation(on layer: CALayer, begin: CFTimeInterval, hops: Int, delegate: (any CAAnimationDelegate)?, token: Int = 0) -> CAAnimation {
        let lift = LaunchBounce.lift * upward(layer)
        let animation = CAKeyframeAnimation(keyPath: "transform.translation.y")
        animation.values = [0, lift, 0]
        animation.keyTimes = [0, 0.5, 1]
        animation.timingFunctions = [
            CAMediaTimingFunction(controlPoints: 1 / 3, 2 / 3, 2 / 3, 1),
            CAMediaTimingFunction(controlPoints: 1 / 3, 0, 2 / 3, 1 / 3),
        ]
        animation.duration = LaunchBounce.hop
        animation.repeatCount = Float(hops)
        animation.beginTime = begin
        animation.preferredFrameRateRange = frameRateRange(layer)
        animation.delegate = delegate
        animation.setValue(token, forKey: tagKey)
        return animation
    }

    /// +1 where the layer's superlayer has y going up the screen (the page strip), −1 where it goes down (the flipped
    /// results view), so the icon always rises.
    static func upward(_ layer: CALayer) -> Double {
        guard let parent = layer.superlayer else { return 1 }
        let a = parent.convert(CGPoint.zero, to: nil), b = parent.convert(CGPoint(x: 0, y: 1), to: nil)
        return b.y >= a.y ? 1 : -1
    }

    /// The fastest display's own rate, like the page strip's springs; a slower display caps it.
    private static func frameRateRange(_ layer: CALayer) -> CAFrameRateRange {
        let fps = Float(NSScreen.screens.map(\.maximumFramesPerSecond).max() ?? 120)
        return CAFrameRateRange(minimum: min(80, fps), maximum: fps, preferred: fps)
    }
}
