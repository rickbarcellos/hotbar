import Foundation

/// Adding apps to a page. The shelf stays open whatever Closes on says, so someone can go to other windows, find several
/// apps and drag them in one after another.
public enum Adding: Hashable, Sendable {
    /// The shown page is empty. Turning to another page before an app lands ends it.
    case emptyPage
    /// Asked for with +, or an app landed. Only Done, a launch or closing the shelf ends it.
    case started
}

extension StayOpen {
    /// Adding holds the shelf open the way Click Hotbar does, without changing the setting.
    public func during(_ adding: Adding?) -> StayOpen {
        adding == nil ? self : .untilClicked
    }
}

extension ShelfState {
    /// Nil while the shelf is hidden, so every close ends it.
    public var adding: Adding? {
        if case let .shown(shown) = self { shown.adding } else { nil }
    }

    /// The shelf opened on a page or turned to one. An empty page starts adding by itself.
    public mutating func turned(toEmptyPage empty: Bool) {
        guard adding != .started else { return }
        setAdding(empty ? .emptyPage : nil)
    }

    /// + or an app dropped from another window.
    public mutating func startAdding() {
        setAdding(.started)
    }

    /// An app landed on the open shelf without a drop. On a page that was empty, more are likely to follow.
    public mutating func appLanded() {
        if adding == .emptyPage { setAdding(.started) }
    }

    /// Done, or a launch. The shelf goes back to its Closes on.
    public mutating func endAdding() {
        setAdding(nil)
    }

    private mutating func setAdding(_ adding: Adding?) {
        guard case var .shown(shown) = self else { return }
        shown.adding = adding
        self = .shown(shown)
    }
}

/// A left press outside the shelf whose button is still down. Letting go makes it a click, which may close the shelf, or
/// the end of a drag and drop, which never does.
public struct OutsidePress: Hashable, Sendable {
    public let inDockBand: Bool
    public let at: TimeInterval
    /// The drag pasteboard's change count at the press. Every drag and drop writes to that pasteboard as it starts, so
    /// the count alone tells one from a click. What it holds is never read.
    private let dragCount: Int

    public init(inDockBand: Bool, at: TimeInterval, dragCount: Int) {
        self.inDockBand = inDockBand
        self.at = at
        self.dragCount = dragCount
    }

    public func isClick(dragCount now: Int) -> Bool {
        now == dragCount
    }
}
