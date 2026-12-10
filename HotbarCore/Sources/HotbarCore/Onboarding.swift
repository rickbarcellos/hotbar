import Foundation

/// First run's steps in order (Paper Onboarding PaA, flow v2 aTLK). Dock scroll waits for M7. `shortcut` is the
/// Shortcuts step: the toggle and Number keys open apps; `placement` also asks Closes on.
public enum OnboardingStep: String, CaseIterable, Codable, Sendable {
    case welcome, shortcut, firstPage, icon, look, placement, login, done

    /// Only these two have Skip; every other step waits for the user's pick (flow v2 aTLK).
    public var skippable: Bool { self == .shortcut || self == .firstPage }

    /// Back on every step after Welcome.
    public var hasBack: Bool { self != .welcome }

    /// The step dots: this step's place among the steps shown.
    public var dot: (index: Int, count: Int) {
        (Self.allCases.firstIndex(of: self) ?? 0, Self.allCases.count)
    }

    /// The step that Continue or Skip leads to, or nil after Done.
    public var next: OnboardingStep? {
        let all = Self.allCases
        guard let i = all.firstIndex(of: self), i + 1 < all.count else { return nil }
        return all[i + 1]
    }

    /// The step Back leads to; Welcome stays.
    public var previous: OnboardingStep {
        let all = Self.allCases
        guard let i = all.firstIndex(of: self), i > 0 else { return self }
        return all[i - 1]
    }
}

/// Where the user is in onboarding, saved in UserDefaults after every move, so quitting partway resumes there.
public enum OnboardingRecord: Hashable, Sendable {
    case at(OnboardingStep)
    case finished

    /// The UserDefaults string: a step's name, or "finished".
    public init?(stored: String?) {
        guard let stored else { return nil }
        if stored == "finished" { self = .finished } else if let step = OnboardingStep(rawValue: stored) { self = .at(step) } else { return nil }
    }

    public var stored: String {
        switch self {
        case let .at(step): step.rawValue
        case .finished: "finished"
        }
    }
}

/// What first run asks and what each answer writes. Nothing is assumed: every answer is the user's pick, written
/// through `Library.apply`, and a recommended option is only tagged.
public enum Onboarding {
    /// Tagged in their steps, never preselected (Paper PaA; Original decided by Sung 2026-12-10).
    public static let recommendedShortcut = Shortcut(keyCode: 0x31, modifiers: [.option, .shift])
    public static let recommendedIcon = Colorway.original
    public static let recommendedOpacity = 0.8
    public static let recommendedPlacement = Placement.dock(.centre)
    public static let recommendedLogin = true
    /// Number keys open apps is tagged Recommended inside Off (Paper 2d window A aS98), Closes on inside Click away
    /// (6c aUSY).
    public static let recommendedNumberKeys = false
    public static let recommendedStayOpen = StayOpen.standard
    /// The first page's title when it's skipped or before it's named: Settings' name for a new page.
    public static let untitled = "Untitled"
    /// How long Try it waits after the shortcut's modifiers go down before saying the press didn't come through.
    public static let trialTimeout: TimeInterval = 3

    /// The step to show at launch, or nil. A library that isn't there yet (no file, no backup) starts at Welcome
    /// unless a run was interrupted partway, which resumes at its step; a library that exists shows onboarding only to
    /// resume one. A run that can't write the library never shows it.
    public static func launchStep(record: OnboardingRecord?, freshLibrary: Bool, writable: Bool) -> OnboardingStep? {
        guard writable else { return nil }
        switch record {
        case let .at(step): return step
        case .finished, nil: return freshLibrary ? .welcome : nil
        }
    }

    /// The library first run starts from: one empty page with the first free page shortcut (DESIGN.md's ⌥⌘1) and no
    /// toggle, so skipping the shortcut leaves none.
    public static func startingLibrary() -> Library {
        var library = Library(emptyPage: untitled)
        try? library.apply(.setPageShortcut(library.pages[0].id, library.nextFreePageShortcut))
        return library
    }

    /// Whether Continue is on: the shortcut needs one, the first page a name, and the picks a pick.
    public static func canContinue(_ step: OnboardingStep, library: Library, draft: Draft) -> Bool {
        switch step {
        case .welcome, .login, .done: true
        case .shortcut: library.toggleShortcut != nil && draft.numberKeys != nil
        case .firstPage: !draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .icon: draft.icon != nil
        case .look: draft.opacity != nil
        case .placement: draft.placement != nil && draft.stayOpen != nil
        }
    }

    /// What a step holds before Continue: the page's name and apps, and each pick, nil until the user makes it. Back
    /// keeps every pick, and so does quitting partway: the draft is saved beside the record (Paper Resume aT7P).
    public struct Draft: Hashable, Codable, Sendable {
        public var title: String
        public var apps: [AppRef]
        public var icon: Colorway?
        public var opacity: Double?
        public var placement: Placement?
        public var numberKeys: Bool?
        public var stayOpen: StayOpen?

        public init(title: String = "", apps: [AppRef] = [], icon: Colorway? = nil, opacity: Double? = nil, placement: Placement? = nil,
                    numberKeys: Bool? = nil, stayOpen: StayOpen? = nil) {
            self.title = title
            self.apps = apps
            self.icon = icon
            self.opacity = opacity
            self.placement = placement
            self.numberKeys = numberKeys
            self.stayOpen = stayOpen
        }

        /// The saved draft, or an empty one when there's none or it can't be read.
        public init(stored: Data?) {
            self = stored.flatMap { try? JSONDecoder().decode(Draft.self, from: $0) } ?? Draft()
        }

        public var stored: Data? { try? JSONEncoder().encode(self) }

        /// A revisited First page shows what the library holds; an untitled page shows an empty name.
        public static func firstPage(of library: Library) -> Draft {
            let page = library.pages[0]
            return Draft(title: page.title == Onboarding.untitled ? "" : page.title, apps: page.items)
        }

        /// Adds the app, or takes it off when it's already picked. A 25th app or a second copy of a path is refused.
        public mutating func toggle(_ app: AppRef) {
            if let i = apps.firstIndex(where: { $0.path == app.path }) {
                apps.remove(at: i)
            } else {
                add(app)
            }
        }

        /// Moves a picked app to `cell` of the well by the shelf's own drop rule (M4's `dropOutcome`): the cell itself,
        /// or the end for a cell past the last app. Returns whether the order changed.
        @discardableResult public mutating func move(_ app: AppRef, to cell: Int) -> Bool {
            guard var library = well, let page = library.pages.first,
                  case let .apply(edits) = library.dropOutcome(of: .shelf(app, page: page.id), at: .cell(cell), on: page.id, writable: true),
                  (try? edits.forEach { try library.apply($0) }) != nil else { return false }
            apps = library.pages[0].items
            return true
        }

        /// The well's cells while `app` is dragged over `cell`, nil marking the gap it would drop into (M4's
        /// `dropPreview`).
        public func preview(moving app: AppRef, over cell: Int) -> [AppRef?] {
            guard let library = well, let page = library.pages.first else { return apps }
            let source = DragSource.shelf(app, page: page.id)
            let outcome = library.dropOutcome(of: source, at: .cell(cell), on: page.id, writable: true)
            return library.dropPreview(of: source, at: .cell(cell), on: page, outcome: outcome)
        }

        /// The picked apps as a one-page library, so the well reorders with the shelf's drop rules.
        private var well: Library? {
            try? Library(pages: [Page(id: PageID(rawValue: "well"), title: Onboarding.untitled, items: apps)])
        }

        /// Adds the app unless it's already there or the page is full. Returns whether it went in.
        @discardableResult public mutating func add(_ app: AppRef) -> Bool {
            guard apps.count < Page.capacity, !apps.contains(where: { $0.path == app.path }) else { return false }
            apps.append(app)
            return true
        }
    }

    /// One answer to one step.
    public enum Answer: Hashable, Sendable {
        /// A recorded or recommended shortcut, or nil for none.
        case shortcut(Shortcut?)
        /// Skip on Shortcuts: no toggle and number keys off.
        case skipShortcuts
        case firstPage(title: String, apps: [AppRef])
        case skipFirstPage
        case icon(Colorway)
        case opacity(Double)
        case placement(Placement)
        case numberKeys(Bool)
        case stayOpen(StayOpen)
    }

    /// The edits an answer makes, which `Library.apply` takes as one all-or-nothing batch. The first page keeps its id
    /// and shortcut; its apps become the picked ones, in pick order, at most 24 and each path once.
    public static func edits(for answer: Answer, in library: Library) -> [Edit] {
        let page = library.pages[0]
        switch answer {
        case let .shortcut(shortcut):
            return [.setToggleShortcut(shortcut)]
        case .skipShortcuts:
            var settings = library.settings
            settings.numberKeys = false
            return [.setToggleShortcut(nil), .setSettings(settings)]
        case let .firstPage(title, apps):
            let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
            return pageEdits(page, title: trimmed.isEmpty ? untitled : trimmed, apps: apps)
        case .skipFirstPage:
            return pageEdits(page, title: untitled, apps: [])
        case let .icon(colorway):
            var settings = library.settings
            settings.icon = colorway
            return [.setSettings(settings)]
        case let .opacity(value):
            var settings = library.settings
            settings.opacity = min(max((value * 100).rounded() / 100, Settings.opacityRange.lowerBound), Settings.opacityRange.upperBound)
            return [.setSettings(settings)]
        case let .placement(placement):
            var settings = library.settings
            settings.placement = placement
            return [.setSettings(settings)]
        case let .numberKeys(on):
            var settings = library.settings
            settings.numberKeys = on
            return [.setSettings(settings)]
        case let .stayOpen(stayOpen):
            var settings = library.settings
            settings.stayOpen = stayOpen
            return [.setSettings(settings)]
        }
    }

    private static func pageEdits(_ page: Page, title: String, apps: [AppRef]) -> [Edit] {
        var seen: Set<String> = []
        let wanted = apps.filter { seen.insert($0.path).inserted }.prefix(Page.capacity)
        var edits: [Edit] = page.title == title ? [] : [.renamePage(page.id, title: title)]
        var items = page.items
        for app in items where !wanted.contains(app) {
            edits.append(.removeApp(app, page: page.id))
        }
        items.removeAll { !wanted.contains($0) }
        for (index, app) in wanted.enumerated() {
            if let at = items.firstIndex(of: app) {
                guard at != index else { continue }
                items.remove(at: at)
                items.insert(app, at: index)
                edits.append(.moveApp(app, from: page.id, to: page.id, at: index))
            } else {
                items.insert(app, at: index)
                edits.append(.addApp(app, page: page.id, at: index))
            }
        }
        return edits
    }

    /// The Recommended row on Shortcut shows only when ⌥⇧Space could be the toggle on this Mac: no key Hotbar or macOS
    /// uses and, unless it already is the toggle, a test registration that succeeded.
    public static func offersRecommendedShortcut(in library: Library, system: [Shortcut: String], carbonTaken: Bool) -> Bool {
        ShortcutVerdict.of(recommendedShortcut, for: .toggle, in: library, system: system,
                           carbonTaken: library.toggleShortcut == recommendedShortcut ? false : carbonTaken) == .available
    }
}

/// Try it (Paper 2c): after a shortcut is set, the user presses it. The press reaching Hotbar is Works. When the
/// shortcut's modifiers go down and no press arrives within `Onboarding.trialTimeout`, another app has the keys.
public enum ShortcutTrial: Hashable, Sendable {
    case waiting
    case pressing(since: TimeInterval)
    case works
    case failed

    /// The shortcut's modifiers are all down.
    public func modifiersDown(at now: TimeInterval) -> ShortcutTrial {
        switch self {
        case .waiting, .failed: .pressing(since: now)
        case .pressing, .works: self
        }
    }

    /// Hotbar's hotkey fired.
    public func pressed() -> ShortcutTrial { .works }

    /// A clock tick: a press that hasn't arrived in time fails.
    public func tick(at now: TimeInterval) -> ShortcutTrial {
        if case let .pressing(since) = self, now - since >= Onboarding.trialTimeout { return .failed }
        return self
    }
}

extension Shortcut {
    /// The key caps Paper draws: each modifier in the system's order, then the key's name.
    public var caps: [String] {
        var caps: [String] = []
        if modifiers.contains(.control) { caps.append("⌃") }
        if modifiers.contains(.option) { caps.append("⌥") }
        if modifiers.contains(.shift) { caps.append("⇧") }
        if modifiers.contains(.command) { caps.append("⌘") }
        caps.append(keyName ?? "?")
        return caps
    }
}
