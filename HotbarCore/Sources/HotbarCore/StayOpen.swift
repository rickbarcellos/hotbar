import Foundation

/// Closes on (Paper 20n aUZZ): Click away, Pointer leaves or Click Hotbar, the Settings choice that replaces Pin open.
public enum StayOpen: String, CaseIterable, Codable, Sendable {
    /// Click away, today's default and the recommended one: an outside click, a launch or Esc closes it.
    case standard
    /// Pointer leaves (20o aV68): closes as the Dock would when the pointer leaves, once it has been inside, and stays
    /// through launches; see `PointerStay`.
    case whilePointerInside
    /// Click Hotbar, the old Pin open (Paper 20k–m): stays through outside clicks and launches and floats above other
    /// windows until a click on Hotbar's Dock icon, the shortcut or Esc.
    case untilClicked

    public var closesOnOutsideClick: Bool { self != .untilClicked }
    /// A pointer-mode shelf stays while the pointer is still over it, so several apps can open from one visit.
    public var closesOnLaunch: Bool { self == .standard }
    public var closesWhenPointerLeaves: Bool { self == .whilePointerInside }
    public var floats: Bool { self == .untilClicked }

    /// A file from before this choice holds only `pinned`: on keeps the shelf until clicked, off is the default.
    public init(pinned: Bool) {
        self = pinned ? .untilClicked : .standard
    }
}

/// Pointer mode's leave rule, fed the pointer's position relative to the shelf. It arms only once the pointer has been
/// inside, so a shelf the shortcut opens away from the pointer doesn't close at once, and it closes `wait` after a
/// leave, as an auto-hiding Dock starts to slide away (Rick, 2026-12-10: "should match dock"). Closing has no motion
/// (DESIGN.md).
public struct PointerStay: Hashable, Sendable {
    /// The real Dock starts to hide about 0.05 s after the pointer leaves it, whatever its `autohide-delay` (which only
    /// delays showing) or `autohide-time-modifier` (run 48499461402, N3).
    public static let dockHideStart: TimeInterval = 0.05

    public let wait: TimeInterval
    public private(set) var armed = false
    /// When the pointer left, while it's still out; nil while it's inside or before it has ever been.
    public private(set) var leftAt: TimeInterval?

    public init(wait: TimeInterval = PointerStay.dockHideStart) {
        self.wait = wait
    }

    public mutating func pointer(inside: Bool, at time: TimeInterval) {
        if inside {
            armed = true
            leftAt = nil
        } else if armed, leftAt == nil {
            leftAt = time
        }
    }

    /// When the shelf closes if the pointer stays out: the moment to check again.
    public var deadline: TimeInterval? { leftAt.map { $0 + wait } }

    public func closes(at time: TimeInterval) -> Bool {
        deadline.map { time >= $0 } ?? false
    }
}
