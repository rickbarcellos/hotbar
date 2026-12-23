import AppKit
import HotbarCore
import Observation
import ServiceManagement
import SwiftUI

/// What the Settings window shows and changes. Every change is one `ShelfController.apply` and, when it applied, one
/// `setting_changed` line; the library comes back through `libraryChanged`.
@Observable
final class SettingsModel {
    enum Tab: String, CaseIterable {
        case general, pages, shortcuts

        var title: String {
            switch self {
            case .general: hotbarText("General")
            case .pages: hotbarText("Pages")
            case .shortcuts: hotbarText("Shortcuts")
            }
        }

        var symbol: String {
            switch self {
            case .general: "gearshape"
            case .pages: "rectangle.stack"
            case .shortcuts: "command"
            }
        }
    }

    var tab = Tab.general
    private(set) var library: Library
    /// Read from the system on every appearance and after every change, never assumed.
    private(set) var login = SMAppService.Status.notRegistered
    private(set) var dockEdge = DockEdge.bottom
    let recorder: ShortcutRecorder
    var writable: Bool { shelf.view.writable }
    /// The pages Organize added last, until Settings closes or Organize opens again.
    private(set) var organized: [Page] = []
    @ObservationIgnored var showShortcuts: (() -> Void)?
    @ObservationIgnored let openFeedback: () -> Void
    @ObservationIgnored private let shelf: ShelfController

    init(shelf: ShelfController, hotKeys: HotKeyCenter, openFeedback: @escaping () -> Void) {
        self.shelf = shelf
        self.openFeedback = openFeedback
        library = shelf.library
        recorder = ShortcutRecorder(shelf: shelf, hotKeys: hotKeys)
    }

    func libraryChanged(_ library: Library) {
        self.library = library
    }

    func refresh() {
        login = LoginItem.status
        dockEdge = DockPreferences.read().edge
    }

    func setLogin(_ on: Bool) {
        login = LoginItem.set(on, stateLog: shelf.stateLog)
    }

    func change(_ settings: HotbarCore.Settings, log: String) {
        change([.setSettings(settings)], log: log)
    }

    func pair(_ bundleID: String, with page: PageID?) {
        var settings = library.settings
        settings.companionPages[bundleID] = page
        change(settings, log: page == nil ? "companion_removed" : "companion_set")
    }

    /// A switch for one setting, logged as "<log>=true|false".
    func toggle(_ field: WritableKeyPath<HotbarCore.Settings, Bool>, log: String) -> Binding<Bool> {
        Binding { [self] in
            library.settings[keyPath: field]
        } set: { [self] on in
            var next = library.settings
            next[keyPath: field] = on
            guard next != library.settings else { return }
            change(next, log: "\(log)=\(on)")
        }
    }

    func change(_ edits: [Edit], log: String, page: PageID? = nil) {
        let before = shelf.library
        shelf.apply(edits, reason: nil)
        guard shelf.library != before else { return }
        library = shelf.library
        shelf.stateLog?.record(.settingChanged, reason: log, page: page)
    }

    /// "Untitled", appended with no shortcut (Paper 20b); the row's recorder shows Record.
    func addPage() -> PageID {
        let page = Page.added()
        change([.addPage(page)], log: "page_added", page: page.id)
        return page.id
    }

    // MARK: Organize

    /// Reads this Mac's apps and how often each was opened, only once someone picks and presses Continue.
    func readUsage() async -> AppUsage {
        shelf.stateLog?.record(.organize, reason: "read")
        return await AppUsageReader.read()
    }

    /// Puts the new pages after the ones there are. False when nothing was added.
    func add(_ pages: [Page]) -> Bool {
        change(pages.map { .addPage($0) }, log: "pages_organized=\(pages.count)")
        guard let last = pages.last, library.page(last.id) != nil else { return false }
        organized = pages
        return true
    }

    /// What Undo beside Organize… does; nil when it isn't offered.
    var undoOrganize: [Edit]? { Organize.undo(adding: organized, in: library) }

    func takeBackOrganized() {
        if let edits = undoOrganize { change(edits, log: "pages_organized_undone") }
        forgetOrganized()
    }

    func forgetOrganized() {
        organized = []
    }
}

extension SMAppService.Status {
    var logName: String {
        switch self {
        case .enabled: "enabled"
        case .requiresApproval: "requires_approval"
        case .notFound: "not_found"
        default: "not_registered"
        }
    }
}

/// The Settings window (Paper 9a–f): built on first use, dark, normal level, with General, Pages and Shortcuts as
/// preference-style toolbar tabs. The window takes its content's size, so a tab switch or a hidden row resizes it
/// without animation. It moves to the active Space whenever Hotbar activates, so using Hotbar never switches Spaces.
final class SettingsWindow: NSObject, NSWindowDelegate, NSToolbarDelegate {
    let model: SettingsModel
    var onClose: (() -> Void)?
    private let window: NSWindow

    init(model: SettingsModel) {
        self.model = model
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 620, height: 400),
                          styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: true)
        super.init()
        window.appearance = NSAppearance(named: .darkAqua)
        window.collectionBehavior = .moveToActiveSpace
        window.isReleasedWhenClosed = false
        model.showShortcuts = { [weak self] in self?.select(.shortcuts) }
        window.contentView = NSHostingView(rootView: SettingsView(model: model))
        let toolbar = NSToolbar(identifier: "Settings")
        toolbar.delegate = self
        toolbar.displayMode = .iconAndLabel
        toolbar.allowsUserCustomization = false
        window.toolbar = toolbar
        window.toolbarStyle = .preference
        select(.general)
        window.delegate = self
        window.center()
        window.setFrameAutosaveName("Settings")
    }

    var isVisible: Bool { window.isVisible }

    func show() {
        model.refresh()
        NSApp.unhide(nil)
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    func select(_ tab: SettingsModel.Tab) {
        model.recorder.stop()
        model.tab = tab
        window.title = tab.title
        window.toolbar?.selectedItemIdentifier = NSToolbarItem.Identifier(tab.rawValue)
    }

    @objc private func selectItem(_ item: NSToolbarItem) {
        guard let tab = SettingsModel.Tab(rawValue: item.itemIdentifier.rawValue) else { return }
        select(tab)
    }

    func windowWillClose(_ notification: Notification) {
        #if HOTBAR_UPDATE_REHEARSAL || HOTBAR_UPDATE_RELEASE
        HotbarUpdates.shared.closeSettings()
        #endif
        model.recorder.stop()
        model.forgetOrganized()
        onClose?()
    }

    func windowDidBecomeKey(_ notification: Notification) {
        model.refresh()
    }

    func windowDidResignKey(_ notification: Notification) {
        model.recorder.stop()
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        SettingsModel.Tab.allCases.map { NSToolbarItem.Identifier($0.rawValue) }
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbarSelectableItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier identifier: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        guard let tab = SettingsModel.Tab(rawValue: identifier.rawValue) else { return nil }
        let item = NSToolbarItem(itemIdentifier: identifier)
        item.label = tab.title
        item.image = NSImage(systemSymbolName: tab.symbol, accessibilityDescription: tab.title)
        item.target = self
        item.action = #selector(selectItem(_:))
        return item
    }
}
