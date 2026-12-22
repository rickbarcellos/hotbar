import Foundation

public enum Trigger: String, Hashable, Sendable {
    case hotkey
    case dock
    case reopenOther = "reopen_other"
    /// A page's own shortcut: it opens the shelf on that page, switches to it, or closes the shelf already on it.
    case pageShortcut = "page_shortcut"

    var isReopen: Bool { self == .dock || self == .reopenOther }
}

public enum HideReason: String, Hashable, Sendable {
    case esc
    case outsideClick = "outside_click"
    case sameTrigger = "same_trigger"
    case launch
    case pointerLeft = "pointer_left"
}

public struct Shown: Hashable, Sendable {
    public var page: PageID
    public var query: String
    public let trigger: Trigger
    public internal(set) var adding: Adding?

    public init(page: PageID, query: String = "", trigger: Trigger, adding: Adding? = nil) {
        self.page = page
        self.query = query
        self.trigger = trigger
        self.adding = adding
    }
}

public enum Dismissal: Hashable, Sendable {
    case esc
    case sameTrigger
    case launch
    /// `at` is the click's mouse-down time until its mouse-up arrives, then the mouse-up time.
    case outsideClick(inDockBand: Bool, at: TimeInterval)
    /// Closes on Pointer leaves: the pointer left and stayed out for the Dock's auto-hide wait.
    case pointerLeft

    public var reason: HideReason {
        switch self {
        case .esc: .esc
        case .sameTrigger: .sameTrigger
        case .launch: .launch
        case .outsideClick: .outsideClick
        case .pointerLeft: .pointerLeft
        }
    }
}

public enum TriggerOutcome: Hashable, Sendable {
    case show
    case hide
    /// A Dock reopen that only finishes the click that just closed the shelf.
    case swallow
    /// A page shortcut for another page while the shelf is shown: it stays open on that page.
    case switchPage
}

public enum ShelfState: Hashable, Sendable {
    case hidden(lastDismissal: Dismissal?)
    case shown(Shown)

    public static let reopenSwallowWindow: TimeInterval = 0.5

    public var isShown: Bool {
        if case .shown = self { true } else { false }
    }

    /// A trigger toggles the shelf, except a reopen within `reopenSwallowWindow` of an outside click
    /// in the Dock band: that reopen is the same Dock click, so the shelf stays closed. A page shortcut for another
    /// page while the shelf is shown switches to that page instead of closing it.
    public mutating func trigger(_ trigger: Trigger, page: PageID, at now: TimeInterval) -> TriggerOutcome {
        switch self {
        case var .shown(shown) where trigger == .pageShortcut && shown.page != page:
            shown.page = page
            self = .shown(shown)
            return .switchPage
        case .shown:
            self = .hidden(lastDismissal: .sameTrigger)
            return .hide
        case let .hidden(.outsideClick(inDockBand: true, at: at)?) where trigger.isReopen && now - at < Self.reopenSwallowWindow:
            self = .hidden(lastDismissal: nil)
            return .swallow
        case .hidden:
            self = .shown(Shown(page: page, trigger: trigger))
            return .show
        }
    }

    /// A flip or the page menu chose another page. Returns false when the shelf is hidden or already on it.
    public mutating func select(_ page: PageID) -> Bool {
        guard case var .shown(shown) = self, shown.page != page else { return false }
        shown.page = page
        self = .shown(shown)
        return true
    }

    /// Returns false when the shelf was already hidden.
    public mutating func dismiss(_ dismissal: Dismissal) -> Bool {
        guard isShown else { return false }
        self = .hidden(lastDismissal: dismissal)
        return true
    }

    /// Records the mouse-up of the outside click that closed the shelf, so the swallow window runs from it.
    public mutating func mouseUp(at time: TimeInterval) {
        if case let .hidden(.outsideClick(inDockBand, _)?) = self {
            self = .hidden(lastDismissal: .outsideClick(inDockBand: inDockBand, at: time))
        }
    }
}
