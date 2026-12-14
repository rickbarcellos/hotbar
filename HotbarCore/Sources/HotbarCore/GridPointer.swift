import Foundation

/// The pointer over the shelf's icons (architecture.md, Pointer states): mouse-down darkens the icon, mouse-up on the
/// same icon launches it, and resting on an icon shows its name after `labelDelay`, then at once on its neighbours.
/// An icon is its index on the page; nil is an empty cell or anywhere outside the grid.
public struct GridPointer: Hashable, Sendable {
    public static let labelDelay: TimeInterval = 0.5

    public enum Label: Hashable, Sendable {
        /// No name shows; the next icon waits `labelDelay`.
        case cold
        /// The pointer rests on this icon, and its name shows once the delay passes.
        case due(Int)
        /// A name has shown since the pointer entered the grid, so names follow it at once. Nil between icons.
        case warm(Int?)
    }

    public private(set) var label = Label.cold
    /// The icon the button went down on, while the button is held.
    public private(set) var pressed: Int?
    /// The icon under the pointer.
    public private(set) var over: Int?
    /// The icon a click just launched: its name stays hidden until the pointer leaves it, as the Dock's does.
    public private(set) var hushed: Int?

    public init() {}

    /// The pressed icon while the pointer is still on it. Dragging off restores it; dragging back darkens it again.
    public var darkened: Int? {
        pressed == over ? pressed : nil
    }

    /// The icon whose name label shows.
    public var named: Int? {
        if case let .warm(icon) = label, icon != hushed { icon } else { nil }
    }

    public mutating func move(to icon: Int?) {
        if icon != hushed { hushed = nil }
        over = icon
        switch label {
        case .warm: label = .warm(icon)
        case .cold, .due: label = icon.map(Label.due) ?? .cold
        }
    }

    public mutating func labelDelayPassed(on icon: Int) {
        if label == .due(icon) { label = .warm(icon) }
    }

    /// The pointer left the grid, so the next name waits again.
    public mutating func leave() {
        over = nil
        hushed = nil
        label = .cold
    }

    /// A click launched the icon: its name hides, and stays hidden while the pointer rests on it.
    public mutating func launched(_ icon: Int) {
        hushed = icon
    }

    /// A press before the name shows keeps it from showing on the held icon.
    public mutating func down(on icon: Int?) {
        over = icon
        pressed = icon
        if case .due = label { label = .cold }
    }

    /// While the button is held, a name already showing follows the pointer, and none starts to wait.
    public mutating func drag(to icon: Int?) {
        over = icon
        label = if case .warm = label { .warm(icon) } else { .cold }
    }

    /// Releases the button and returns the icon to launch: the pressed one, when the button comes up on it.
    public mutating func up(on icon: Int?) -> Int? {
        let launch = pressed == icon ? pressed : nil
        pressed = nil
        move(to: icon)
        return launch
    }
}
