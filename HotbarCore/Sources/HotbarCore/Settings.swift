import Foundation

/// The shelf's preferences, saved in the library. Each field decodes to its default when absent, so a field added later
/// needs no schema change.
public struct Settings: Hashable, Sendable {
    /// The shelf's tint, from the clearest setting DESIGN.md allows to fully opaque.
    public static let opacityRange: ClosedRange<Double> = 0.4...1

    public var opacity: Double
    public var placement: Placement
    /// Off unregisters the toggle and every page shortcut (Paper 9c, Global shortcuts).
    public var globalShortcuts: Bool
    public var companionPages: [String: PageID] = [:]
    /// 1 to 9 open the matching app on the page or in the results (Paper 9c; Settings and onboarding call it Number keys open apps). Off until asked: with no
    /// marks on the shelf, 7 to 9 are hard to place on a six-wide grid.
    public var numberKeys: Bool
    public var stayOpen: StayOpen
    /// Pin open, as Settings and onboarding still show it until the stay-open board: on is `.untilClicked`.
    public var pinned: Bool {
        get { stayOpen == .untilClicked }
        set { stayOpen = StayOpen(pinned: newValue) }
    }
    /// The Dock icon's colourway while Hotbar runs. Original is the bundle's own icon.
    public var icon: Colorway

    public init(opacity: Double = 0.6, placement: Placement = .dock(.centre), globalShortcuts: Bool = true,
                numberKeys: Bool = false, stayOpen: StayOpen = .standard, icon: Colorway = .original) {
        self.opacity = opacity
        self.placement = placement
        self.globalShortcuts = globalShortcuts
        self.numberKeys = numberKeys
        self.stayOpen = stayOpen
        self.icon = icon
    }

    func restrictingCompanions(to pages: [Page]) -> Self {
        guard !companionPages.isEmpty else { return self }
        let ids = Set(pages.map(\.id))
        var settings = self
        settings.companionPages = companionPages.filter { !$0.key.isEmpty && ids.contains($0.value) }
        return settings
    }
}

extension Settings: Codable {
    private enum CodingKeys: String, CodingKey {
        case opacity, placement, globalShortcuts, numberKeys, stayOpen, pinned, icon, companionPages
    }

    private struct Destination: Decodable {
        let page: PageID?

        init(from decoder: any Decoder) {
            page = try? PageID(from: decoder)
        }
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = Settings()
        let opacity = try c.decodeIfPresent(Double.self, forKey: .opacity) ?? defaults.opacity
        self.opacity = min(max(opacity, Self.opacityRange.lowerBound), Self.opacityRange.upperBound)
        placement = (try? c.decodeIfPresent(Placement.self, forKey: .placement)) ?? defaults.placement
        globalShortcuts = try c.decodeIfPresent(Bool.self, forKey: .globalShortcuts) ?? defaults.globalShortcuts
        if let pairs = try? c.decode([String: Destination].self, forKey: .companionPages) {
            companionPages = pairs.compactMapValues(\.page)
        }
        numberKeys = try c.decodeIfPresent(Bool.self, forKey: .numberKeys) ?? defaults.numberKeys
        if let stayOpen = try? c.decodeIfPresent(StayOpen.self, forKey: .stayOpen) {
            self.stayOpen = stayOpen
        } else {
            stayOpen = StayOpen(pinned: (try? c.decodeIfPresent(Bool.self, forKey: .pinned)) ?? false)
        }
        icon = (try? c.decodeIfPresent(Colorway.self, forKey: .icon)) ?? defaults.icon
    }

    /// Writes `pinned` beside `stayOpen` so a build from before the choice still reads Pin open.
    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(opacity, forKey: .opacity)
        try c.encode(placement, forKey: .placement)
        try c.encode(globalShortcuts, forKey: .globalShortcuts)
        if !companionPages.isEmpty { try c.encode(companionPages, forKey: .companionPages) }
        try c.encode(numberKeys, forKey: .numberKeys)
        try c.encode(stayOpen, forKey: .stayOpen)
        try c.encode(pinned, forKey: .pinned)
        try c.encode(icon, forKey: .icon)
    }
}

extension DockAlignment: Codable {
    public init(from decoder: any Decoder) throws {
        switch try decoder.singleValueContainer().decode(String.self) {
        case "start": self = .start
        case "end": self = .end
        default: self = .centre
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(rawValue)
    }

    public var rawValue: String {
        switch self {
        case .start: "start"
        case .centre: "centre"
        case .end: "end"
        }
    }
}

/// Saved as `{"kind": "dock", "alignment": "centre"}`, `{"kind": "screenCentre"}` or `{"kind": "free"}`.
extension Placement: Codable {
    private enum CodingKeys: String, CodingKey {
        case kind, alignment
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        switch try c.decode(String.self, forKey: .kind) {
        case "dock": self = .dock(try c.decodeIfPresent(DockAlignment.self, forKey: .alignment) ?? .centre)
        case "screenCentre": self = .screenCentre
        case "free": self = .free
        default: throw DecodingError.dataCorruptedError(forKey: .kind, in: c, debugDescription: "unknown placement")
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case let .dock(alignment):
            try c.encode("dock", forKey: .kind)
            try c.encode(alignment, forKey: .alignment)
        case .screenCentre:
            try c.encode("screenCentre", forKey: .kind)
        case .free:
            try c.encode("free", forKey: .kind)
        }
    }
}

extension Shortcut {
    /// ⌃⌥⌘H: the toggle every library had before the shortcut recorder, kept for files from then and for a library
    /// started over after an unreadable one.
    public static let legacyToggle = Shortcut(keyCode: 0x04, modifiers: [.control, .option, .command])
}
