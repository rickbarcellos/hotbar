import Foundation

/// Closes on (Paper 20n aUZZ): Click away, Pointer leaves or Click Hotbar, the Settings choice that replaces Pin open.
public enum StayOpen: String, CaseIterable, Codable, Sendable {
    /// Click away, today's default and the recommended one: an outside click, a launch or Esc closes it.
    case standard
    /// Pointer leaves (20o aV68): closes when the pointer leaves, once it has been inside, and stays through launches;
    /// see `PointerStay`.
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

/// The Dock's auto-hide timing, which pointer mode's wait follows, so the shelf goes when an auto-hiding Dock would
/// (Rick, 2026-12-10). Unset or unreadable values take the defaults in Apple's Dock payload schema: `autohide-delay`
/// 0.2 s and `autohide-time-modifier` 0.5 s.
public struct DockAutohideTiming: Hashable, Sendable {
    public static let standard = DockAutohideTiming(delay: 0.2, duration: 0.5)
    /// A Dock set to hide at once still leaves this long, so brushing past the shelf's edge doesn't close it.
    public static let shortest: TimeInterval = 0.1
    /// A Dock slowed far past any default still closes the shelf within this.
    public static let longest: TimeInterval = 5

    public var delay: TimeInterval
    public var duration: TimeInterval

    public init(delay: TimeInterval, duration: TimeInterval) {
        self.delay = delay
        self.duration = duration
    }

    /// The two values as `com.apple.dock` holds them: numbers, or strings a `defaults write -string` left.
    public init(autohideDelay: Any?, autohideTimeModifier: Any?) {
        delay = Self.seconds(autohideDelay) ?? Self.standard.delay
        duration = Self.seconds(autohideTimeModifier) ?? Self.standard.duration
    }

    /// How long after the pointer leaves the shelf closes: when the Dock would have finished hiding.
    public var leaveWait: TimeInterval {
        min(max(delay + duration, Self.shortest), Self.longest)
    }

    private static func seconds(_ value: Any?) -> TimeInterval? {
        let number: Double? = switch value {
        case let value as NSNumber: value.doubleValue
        case let value as String: Double(value.trimmingCharacters(in: .whitespaces))
        default: nil
        }
        guard let number, number.isFinite else { return nil }
        return max(number, 0)
    }
}

/// Pointer mode's leave rule, fed the pointer's position relative to the shelf. It arms only once the pointer has been
/// inside, so a shelf the shortcut opens away from the pointer doesn't close at once, and it waits `wait` after a
/// leave, so brushing past the edge and coming back keeps it open. Closing has no motion (DESIGN.md); only the wait
/// follows the Dock.
public struct PointerStay: Hashable, Sendable {
    public let wait: TimeInterval
    public private(set) var armed = false
    /// When the pointer left, while it's still out; nil while it's inside or before it has ever been.
    public private(set) var leftAt: TimeInterval?

    public init(dock: DockAutohideTiming = .standard) {
        wait = dock.leaveWait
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
