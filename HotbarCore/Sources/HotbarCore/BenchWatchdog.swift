import Foundation

/// When the flip bench gives up instead of waiting forever: icons that never land, a display link that stops ticking
/// (it stops whenever the shelf's panel leaves the screen), or the hard cap. Times are seconds on one clock.
public struct BenchWatchdog: Sendable {
    public enum Stage: Sendable {
        case icons
        case flipping
    }

    public static let iconLimit: TimeInterval = 11
    public static let stallLimit: TimeInterval = 5
    public static let hardCap: TimeInterval = 180

    public private(set) var stage = Stage.icons
    private let startedAt: TimeInterval
    private var stageAt: TimeInterval
    private var lastTick: TimeInterval?
    private var screensChangedAt: TimeInterval?

    public init(at now: TimeInterval) {
        startedAt = now
        stageAt = now
    }

    /// The display link is running from here on.
    public mutating func flipping(at now: TimeInterval) {
        stage = .flipping
        stageAt = now
    }

    public mutating func ticked(at now: TimeInterval) {
        lastTick = now
    }

    public mutating func screensChanged(at now: TimeInterval) {
        screensChangedAt = now
    }

    /// Nil while the run is healthy, otherwise why it stopped.
    public func stall(at now: TimeInterval) -> String? {
        if now - startedAt >= Self.hardCap { return "hard cap: still running after \(Int(Self.hardCap)) s" }
        switch stage {
        case .icons:
            return now - stageAt >= Self.iconLimit ? "icons never ready in \(Int(Self.iconLimit)) s" : nil
        case .flipping:
            guard now - (lastTick ?? stageAt) >= Self.stallLimit else { return nil }
            var reason = lastTick == nil ? "the display link never ticked in \(Int(Self.stallLimit)) s"
                : "no display-link tick for \(Int(Self.stallLimit)) s"
            if let changed = screensChangedAt {
                reason += "; screens changed \(String(format: "%.1f", now - changed)) s before"
            }
            return reason
        }
    }
}
