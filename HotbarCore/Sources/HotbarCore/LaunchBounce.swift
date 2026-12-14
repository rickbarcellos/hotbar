import Foundation

/// The Dock's launch bounce on a shelf icon (DESIGN.md, Motion): a click that launches an app that isn't running lifts
/// its icon about 18 pt in a symmetric parabola, 700 ms per hop (350 up, 350 down), up to three hops, and stops when the
/// app finishes launching by finishing the hop in flight. macOS 27's Dock uses the same curve and half-period, and its
/// lift formula, (tile − 8) × 0.2 + 6, gives 17.2 pt on Hotbar's 64 pt tile.
public enum LaunchBounce {
    public static let lift: Double = 18
    public static let hop: TimeInterval = 0.7
    public static let maxHops = 3

    /// Only a click bounces: not Return or a number key, not with Reduce Motion on, not for an app that's already
    /// running (that click only activates it), and not in Click away, which closes the shelf on launch.
    public static func plays(reason: String, stayOpen: StayOpen, reduceMotion: @autoclosure () -> Bool,
                             alreadyRunning: @autoclosure () -> Bool) -> Bool {
        reason == "click" && !stayOpen.closesOnLaunch && !reduceMotion() && !alreadyRunning()
    }

    /// The hop a bounce `elapsed` seconds in is making, which it finishes before it lands, so a stop never jumps; nil
    /// once every hop has run.
    public static func finishingHop(after elapsed: TimeInterval) -> Int? {
        let index = Int((max(elapsed, 0) / hop).rounded(.down))
        return index < maxHops ? index : nil
    }

    /// Points above rest `elapsed` seconds after the bounce started, for one that lands after `hops` hops.
    public static func height(at elapsed: TimeInterval, hops: Int = maxHops) -> Double {
        guard elapsed > 0, elapsed < Double(min(hops, maxHops)) * hop else { return 0 }
        let s = elapsed / hop - (elapsed / hop).rounded(.down)
        return lift * 4 * s * (1 - s)
    }
}
