import Foundation

public struct PageID: RawRepresentable, Hashable, Codable, Sendable {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public init() {
        rawValue = UUID().uuidString
    }
}

public struct AppRef: Hashable, Codable, Sendable {
    public var bundleID: String
    public var path: String

    public init(bundleID: String, path: String) {
        self.bundleID = bundleID
        self.path = path
    }
}

/// A key combination: a virtual key code (`kVK_*`) and its modifiers.
public struct Shortcut: Hashable, Codable, Sendable {
    public struct Modifiers: OptionSet, Hashable, Codable, Sendable {
        public let rawValue: UInt8
        public init(rawValue: UInt8) { self.rawValue = rawValue }

        public static let command = Modifiers(rawValue: 1 << 0)
        public static let shift = Modifiers(rawValue: 1 << 1)
        public static let option = Modifiers(rawValue: 1 << 2)
        public static let control = Modifiers(rawValue: 1 << 3)
    }

    public var keyCode: UInt16
    public var modifiers: Modifiers

    public init(keyCode: UInt16, modifiers: Modifiers) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }
}

public enum Colorway: String, CaseIterable, Codable, Sendable {
    case original, ivory, ink, graphite, frost, tide, fern, ember
}

public struct Page: Identifiable, Hashable, Codable, Sendable {
    public static let capacity = 24

    public let id: PageID
    public var title: String
    public var items: [AppRef]
    /// Nil means none (Settings › Pages shows Record). Page shortcuts are opt-in: no page gets one unless the user records
    /// it, and a schema 1 file's pages keep the ⌥⌘N they had by position (`Library.positionalShortcuts`).
    public var shortcut: Shortcut?
    public var colorway: Colorway?

    public init(id: PageID = PageID(), title: String, items: [AppRef] = [], shortcut: Shortcut? = nil, colorway: Colorway? = nil) {
        self.id = id
        self.title = title
        self.items = items
        self.shortcut = shortcut
        self.colorway = colorway
    }

    /// The page Settings › Pages adds: "Untitled", empty and with no shortcut.
    public static func added() -> Page { Page(title: hotbarText("Untitled")) }
}

/// The user's pages. Every value satisfies the invariants in `validate`; `apply` is the only way to change one.
public struct Library: Hashable, Sendable {
    public private(set) var pages: [Page]
    public private(set) var toggleShortcut: Shortcut?
    public private(set) var settings: Settings

    public init(pages: [Page], toggleShortcut: Shortcut? = nil, settings: Settings = Settings()) throws(EditError) {
        try Library.validate(pages: pages, toggleShortcut: toggleShortcut, settings: settings)
        self.pages = pages
        self.toggleShortcut = toggleShortcut
        self.settings = settings.restrictingCompanions(to: pages)
    }

    /// One empty page, no shortcut and default settings, which every invariant allows.
    public init(emptyPage title: String) {
        pages = [Page(title: title)]
        toggleShortcut = nil
        settings = Settings()
    }

    public func page(_ id: PageID) -> Page? {
        pages.first { $0.id == id }
    }

    /// The Dock icon's color on a page: the page's own, or the one from Settings › General.
    public func iconColorway(on page: Page) -> Colorway {
        page.colorway ?? settings.icon
    }

    public var companionShortcut: Shortcut? {
        pages.count > 1 && settings.globalShortcuts ? toggleShortcut : nil
    }

    @inlinable
    public func companionPageIndex(for trigger: Trigger, shelfIsShown: Bool, frontmostBundleID: () -> String?) -> Int? {
        guard !settings.companionPages.isEmpty, trigger == .hotkey, !shelfIsShown, companionShortcut != nil,
              let id = frontmostBundleID(), let page = settings.companionPages[id] else { return nil }
        return pages.firstIndex { $0.id == page }
    }

    /// ⌥⌘1 to ⌥⌘9, the `kVK_ANSI_1` to `kVK_ANSI_9` key codes in key order.
    static let digitKeyCodes: [UInt16] = [0x12, 0x13, 0x14, 0x15, 0x17, 0x16, 0x1A, 0x1C, 0x19]

    /// Each page's shortcut, aligned with `pages`.
    public var pageShortcuts: [Shortcut?] {
        pages.map(\.shortcut)
    }

    /// What schema 1 meant by a page without its own shortcut: ⌥⌘N for the Nth of the first nine pages when no other page
    /// and not the toggle has that combination. A page past the ninth without its own got none.
    public static func positionalShortcuts(_ pages: [Page], toggle: Shortcut?) -> [Shortcut?] {
        var taken = Set(pages.compactMap(\.shortcut))
        if let toggle { taken.insert(toggle) }
        return pages.enumerated().map { index, page in
            if let shortcut = page.shortcut { return shortcut }
            guard index < Self.digitKeyCodes.count else { return nil }
            let positional = Shortcut(keyCode: Self.digitKeyCodes[index], modifiers: [.option, .command])
            return taken.contains(positional) ? nil : positional
        }
    }

    /// Applies the edit in full or, when it throws, not at all.
    public mutating func apply(_ edit: Edit) throws(EditError) {
        var pages = pages
        var toggleShortcut = toggleShortcut
        var settings = settings
        switch edit {
        case let .addPage(page, index):
            try insert(page, into: &pages, at: index ?? pages.count)
        case let .removePage(id):
            pages.remove(at: try position(of: id, in: pages))
            settings = settings.restrictingCompanions(to: pages)
        case let .renamePage(id, title):
            pages[try position(of: id, in: pages)].title = title
        case let .movePage(id, index):
            let page = pages.remove(at: try position(of: id, in: pages))
            try insert(page, into: &pages, at: index)
        case let .addApp(app, id, index):
            let p = try position(of: id, in: pages)
            try insert(app, into: &pages[p].items, at: index ?? pages[p].items.count)
        case let .removeApp(app, id):
            let p = try position(of: id, in: pages)
            pages[p].items.remove(at: try position(of: app, in: pages[p].items))
        case let .moveApp(app, source, destination, index):
            let s = try position(of: source, in: pages)
            let d = try position(of: destination, in: pages)
            pages[s].items.remove(at: try position(of: app, in: pages[s].items))
            try insert(app, into: &pages[d].items, at: index)
        case let .relinkApp(old, new):
            var found = false
            for p in pages.indices {
                guard let i = pages[p].items.firstIndex(of: old) else { continue }
                found = true
                if pages[p].items.indices.contains(where: { $0 != i && pages[p].items[$0].path == new.path }) {
                    pages[p].items.remove(at: i)
                } else {
                    pages[p].items[i] = new
                }
            }
            guard found else { throw .appNotFound(old) }
        case let .setPageShortcut(id, shortcut):
            pages[try position(of: id, in: pages)].shortcut = shortcut
        case let .setColorway(id, colorway):
            pages[try position(of: id, in: pages)].colorway = colorway
        case let .setToggleShortcut(shortcut):
            toggleShortcut = shortcut
        case let .setSettings(new):
            settings = new.restrictingCompanions(to: pages)
        }
        try Library.validate(pages: pages, toggleShortcut: toggleShortcut, settings: settings)
        self.pages = pages
        self.toggleShortcut = toggleShortcut
        self.settings = settings
    }

    static func validate(pages: [Page], toggleShortcut: Shortcut?, settings: Settings) throws(EditError) {
        guard !pages.isEmpty else { throw .noPages }
        guard Settings.opacityRange.contains(settings.opacity) else { throw .opacityOutOfRange(settings.opacity) }
        var ids: Set<PageID> = []
        var shortcuts: Set<Shortcut> = []
        if let toggleShortcut { shortcuts.insert(toggleShortcut) }
        for page in pages {
            guard ids.insert(page.id).inserted else { throw .duplicatePage(page.id) }
            guard page.items.count <= Page.capacity else { throw .pageFull(page.id) }
            var paths: Set<String> = []
            for app in page.items where !paths.insert(app.path).inserted {
                throw .duplicateApp(app.path, page: page.id)
            }
            if let shortcut = page.shortcut, !shortcuts.insert(shortcut).inserted {
                throw .shortcutTaken(shortcut)
            }
        }
    }

    private func position(of id: PageID, in pages: [Page]) throws(EditError) -> Int {
        guard let index = pages.firstIndex(where: { $0.id == id }) else { throw .pageNotFound(id) }
        return index
    }

    private func position(of app: AppRef, in items: [AppRef]) throws(EditError) -> Int {
        guard let index = items.firstIndex(of: app) else { throw .appNotFound(app) }
        return index
    }

    private func insert<T>(_ element: T, into array: inout [T], at index: Int) throws(EditError) {
        guard (0...array.count).contains(index) else { throw .indexOutOfRange(index) }
        array.insert(element, at: index)
    }
}
