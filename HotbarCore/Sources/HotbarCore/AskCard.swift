import Foundation

/// A calendar day in the user's calendar, counted from the era's start, so "the next day" survives a time-zone change.
public struct UseDay: Hashable, Comparable, Codable, Sendable {
    public let ordinal: Int

    public init(ordinal: Int) {
        self.ordinal = ordinal
    }

    /// The date's day in the calendar's time zone. `ordinality(of:in:for:)` counts days in GMT whatever the calendar's
    /// zone, so this asks it about noon GMT on the same calendar date.
    public init(_ date: Date, calendar: Calendar = .current) {
        var noon = calendar.dateComponents([.era, .year, .month, .day], from: date)
        noon.hour = 12
        var gmt = calendar
        gmt.timeZone = .gmt
        ordinal = gmt.date(from: noon).flatMap { gmt.ordinality(of: .day, in: .era, for: $0) } ?? 0
    }

    public static func < (a: UseDay, b: UseDay) -> Bool { a.ordinal < b.ordinal }
}

/// The one-time ask (Paper 18a–b, Note aO00), saved in UserDefaults. It shows on every open of the second day the
/// shelf opens, the first calendar day after the first one, until a button is pressed; the next day of use it's done
/// either way, and done never changes. Nothing here touches the network.
public enum AskCard: Hashable, Codable, Sendable {
    /// Before the first open, `firstDay` is nil.
    case pending(firstDay: UseDay?)
    case showing(UseDay)
    case done

    /// Whether an open on this day shows the card.
    public func shows(on day: UseDay) -> Bool {
        switch self {
        case let .pending(first?): day > first
        case let .showing(shown): day == shown
        case .pending(nil), .done: false
        }
    }

    /// The state once the shelf has opened on this day.
    public func opened(on day: UseDay) -> AskCard {
        switch self {
        case .pending(nil): .pending(firstDay: day)
        case let .pending(first?): day > first ? .showing(day) : self
        case let .showing(shown): day == shown ? self : .done
        case .done: .done
        }
    }
}
