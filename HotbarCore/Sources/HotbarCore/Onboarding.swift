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

/// What First page shows: the three ways to get pages, the pages made for them, or the page they make.
public enum FirstPageScreen: String, Codable, Sendable {
    case offer, pages, own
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
    public static let recommendedPick = PagesPick.mostUsed
    /// The first page's title when it's skipped or before it's named: Settings' name for a new page.
    public static let untitled = hotbarText("Untitled")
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

    /// The library first run starts from: one empty page and no shortcut at all, so skipping the shortcut leaves none.
    /// Page shortcuts are opt-in (DESIGN.md): the user records one in Settings.
    public static func startingLibrary() -> Library {
        Library(emptyPage: untitled)
    }

    /// The First page screen that Continue on the offer leads to.
    public static func screen(for pick: PagesPick) -> FirstPageScreen {
        pick.version == nil ? .own : .pages
    }

    /// Whether Skip shows: on a step that has it and, on First page, only on the offer.
    public static func canSkip(_ step: OnboardingStep, draft: Draft) -> Bool {
        step.skippable && (step != .firstPage || draft.firstPageScreen == .offer)
    }

    /// Whether Continue is on: the shortcut needs one, the offer and the picks a pick, and a page of their own a name.
    public static func canContinue(_ step: OnboardingStep, library: Library, draft: Draft) -> Bool {
        switch step {
        case .welcome, .login, .done: true
        case .shortcut: library.toggleShortcut != nil && draft.numberKeys != nil
        case .firstPage:
            switch draft.firstPageScreen {
            case .offer: draft.pick != nil
            case .pages: true
            case .own: !draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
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
        public var pick: PagesPick?
        /// The First page screen that was left; nil in a draft from before there were three.
        public var screen: FirstPageScreen?
        public var organized: Organized?
        /// The pages First page has written, which its next answer replaces; nil before its first.
        public var written: [PageID]?

        /// The pages Organize made, with every edit since.
        public struct Organized: Hashable, Codable, Sendable {
            public let version: Organize.Version
            public let basis: Organize.Basis
            public var arrangement: PageArrangement

            public init(version: Organize.Version, basis: Organize.Basis, arrangement: PageArrangement) {
                self.version = version
                self.basis = basis
                self.arrangement = arrangement
            }
        }

        public init(title: String = "", apps: [AppRef] = [], icon: Colorway? = nil, opacity: Double? = nil, placement: Placement? = nil,
                    numberKeys: Bool? = nil, stayOpen: StayOpen? = nil, pick: PagesPick? = nil, screen: FirstPageScreen? = nil,
                    organized: Organized? = nil, written: [PageID]? = nil) {
            self.title = title
            self.apps = apps
            self.icon = icon
            self.opacity = opacity
            self.placement = placement
            self.numberKeys = numberKeys
            self.stayOpen = stayOpen
            self.pick = pick
            self.screen = screen
            self.organized = organized
            self.written = written
        }

        /// The First page screen to show. A page already started before there were three goes on where it was.
        public var firstPageScreen: FirstPageScreen {
            switch screen {
            case .pages where organized == nil: .offer
            case let screen?: screen
            case nil: title.isEmpty && apps.isEmpty ? .offer : .own
            }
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
        /// The pages Organize made, as arranged.
        case pages([Page])
        case skipFirstPage
        case icon(Colorway)
        case opacity(Double)
        case placement(Placement)
        case numberKeys(Bool)
        case stayOpen(StayOpen)
    }

    /// The edits an answer makes, which `Library.apply` takes as one all-or-nothing batch. First page's answers replace
    /// the pages it owns, given what it has `written`, and leave every other page alone. The first keeps its id and
    /// shortcut; its apps become the picked ones, in pick order, at most 24 and each path once.
    public static func edits(for answer: Answer, in library: Library, written: [PageID]? = nil) -> [Edit] {
        switch answer {
        case let .shortcut(shortcut):
            return [.setToggleShortcut(shortcut)]
        case .skipShortcuts:
            var settings = library.settings
            settings.numberKeys = false
            return [.setToggleShortcut(nil), .setSettings(settings)]
        case let .firstPage(title, apps):
            let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
            return firstPageEdits([Page(title: trimmed.isEmpty ? untitled : trimmed, items: apps)], in: library, written: written)
        case let .pages(pages):
            return firstPageEdits(pages, in: library, written: written)
        case .skipFirstPage:
            return firstPageEdits([Page(title: untitled)], in: library, written: written)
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

    /// The pages in the library that First page may replace: those it wrote, or the first before it has written any.
    private static func owned(in library: Library, written: [PageID]?) -> [PageID] {
        let ids = library.pages.map(\.id)
        return written.map { written in ids.filter(written.contains) } ?? [ids[0]]
    }

    /// The pages someone made elsewhere, in Settings, which First page leaves alone.
    public static func otherPages(in library: Library, written: [PageID]?) -> [Page] {
        let owned = owned(in: library, written: written)
        return library.pages.filter { !owned.contains($0.id) }
    }

    /// The pages First page owns once `edits` are applied, for `Draft.written`.
    public static func written(by edits: [Edit], in library: Library, before written: [PageID]?) -> [PageID] {
        edits.reduce(into: owned(in: library, written: written)) { ids, edit in
            switch edit {
            case let .addPage(page, _): ids.append(page.id)
            case let .removePage(id): ids.removeAll { $0 == id }
            default: break
            }
        }
    }

    /// Makes the pages First page owns exactly `pages`, together and in order, where the first of them was. That one
    /// lends its id to the first of `pages`, so there's always a page left when the others go.
    private static func firstPageEdits(_ pages: [Page], in library: Library, written: [PageID]?) -> [Edit] {
        let owned = owned(in: library, written: written)
        var wanted = pages.map { page in
            var seen: Set<String> = []
            let apps = page.items.filter { seen.insert($0.path).inserted }
            return Page(id: page.id, title: page.title, items: Array(apps.prefix(Page.capacity)))
        }
        if let first = owned.first, let page = wanted.first, !wanted.contains(where: { $0.id == first }) {
            wanted[0] = Page(id: first, title: page.title, items: page.items)
        }
        let removed = owned.filter { id in !wanted.contains { $0.id == id } }
        var edits = removed.map(Edit.removePage)
        var ids = library.pages.map(\.id).filter { !removed.contains($0) }
        let start = owned.first.flatMap(ids.firstIndex) ?? 0
        for (index, page) in wanted.enumerated() {
            let target = start + index
            guard let current = library.page(page.id), let at = ids.firstIndex(of: page.id) else {
                ids.insert(page.id, at: target)
                edits.append(.addPage(page, at: target))
                continue
            }
            if at != target {
                ids.insert(ids.remove(at: at), at: target)
                edits.append(.movePage(page.id, to: target))
            }
            edits += pageEdits(current, title: page.title, apps: page.items)
        }
        return edits
    }

    private static func pageEdits(_ page: Page, title: String, apps wanted: [AppRef]) -> [Edit] {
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
        caps.append(localizedKeyName ?? "?")
        return caps
    }
}
