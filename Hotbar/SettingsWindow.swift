import AppKit
import HotbarCore
import Observation
import ServiceManagement
import SwiftUI
import os

/// What the Settings window shows and changes. Every change is one `ShelfController.apply` and, when it applied, one
/// `setting_changed` line; the library comes back through `libraryChanged`.
@Observable
final class SettingsModel {
    enum Tab: String, CaseIterable {
        case general, pages, shortcuts

        var title: String {
            switch self {
            case .general: "General"
            case .pages: "Pages"
            case .shortcuts: "Shortcuts"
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

    @ObservationIgnored private static let log = Logger(subsystem: "app.hotbar.Hotbar", category: "settings")
    /// ⌥⌘1 to ⌥⌘9, the positional defaults in page order.
    @ObservationIgnored private static let digitShortcuts: [Shortcut] = [0x12, 0x13, 0x14, 0x15, 0x17, 0x16, 0x1A, 0x1C, 0x19].map {
        Shortcut(keyCode: $0, modifiers: [.option, .command])
    }

    var tab = Tab.general
    private(set) var library: Library
    /// Read from the system on every appearance and after every change, never assumed.
    private(set) var login = SMAppService.Status.notRegistered
    private(set) var dockEdge = DockEdge.bottom
    let recorder: ShortcutRecorder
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
        login = SMAppService.mainApp.status
        dockEdge = DockPreferences.read().edge
    }

    func setLogin(_ on: Bool) {
        let before = SMAppService.mainApp.status
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            Self.log.error("Login item \(on ? "register" : "unregister", privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
        }
        refresh()
        shelf.stateLog?.record(.loginItem, reason: login.logName)
        if login != before { shelf.stateLog?.record(.settingChanged, reason: "login=\(login == .enabled ? "on" : "off")") }
    }

    func allowLogin() {
        SMAppService.openSystemSettingsLoginItems()
    }

    func change(_ settings: HotbarCore.Settings, log: String) {
        change([.setSettings(settings)], log: log)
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

    /// Appended, with the next free ⌥⌘N set explicitly when its positional default wouldn't be that one.
    func addPage() -> PageID {
        let index = library.pages.count
        let taken = Set(library.pageShortcuts.compactMap { $0 } + [library.toggleShortcut].compactMap { $0 })
        let free = Self.digitShortcuts.first { !taken.contains($0) }
        let positional = index < Self.digitShortcuts.count ? Self.digitShortcuts[index] : nil
        let page = Page(title: "Page \(index + 1)", shortcut: free == positional ? nil : free)
        change([.addPage(page)], log: "page_added", page: page.id)
        return page.id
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
/// without animation.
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
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: SettingsView(model: model))
        model.recorder.window = window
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

    private func select(_ tab: SettingsModel.Tab) {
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
        model.recorder.stop()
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
