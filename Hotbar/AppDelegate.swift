import AppKit
import HotbarCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var shelf: ShelfController?
    private var hotKeys: HotKeyCenter?
    private var bench: OpenBench?
    private var flipBench: FlipBench?
    private var settings: SettingsWindow?
    private var feedback: FeedbackWindow?
    private var dockIcon = Colorway.original

    func applicationDidFinishLaunching(_ notification: Notification) {
        MainMenu.install(target: self)
        let loaded = LibraryFile.load()
        let shelf = ShelfController(loaded: loaded)
        self.shelf = shelf
        let hotKeys = HotKeyCenter(stateLog: shelf.stateLog)
        hotKeys.onPress = { [weak shelf] target in
            guard let shelf else { return }
            switch target {
            case .toggle:
                shelf.trigger(.hotkey)
            case let .page(id):
                guard let page = shelf.library.pages.firstIndex(where: { $0.id == id }) else { return }
                shelf.trigger(.pageShortcut, page: page)
            }
        }
        hotKeys.reconcile(shelf.library)
        self.hotKeys = hotKeys
        shelf.onLibraryChange = { [weak self] library in self?.libraryChanged(library) }
        shelf.onOpenSettings = { [weak self] in self?.openSettings(reason: "gear") }
        shelf.onOpenFeedback = { [weak self] reason in self?.openFeedback(reason: reason) }
        if shelf.library.settings.icon != .original {
            DispatchQueue.main.async { [weak self] in self?.updateDockIcon(shelf.library.settings.icon) }
        }
        bench = OpenBench(shelf: shelf)
        flipBench = FlipBench(shelf: shelf)
    }

    func applicationWillTerminate(_ notification: Notification) {
        shelf?.flush()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        shelf?.reopen()
        return false
    }

    @objc func showSettings(_ sender: Any?) {
        openSettings(reason: "menu")
    }

    @objc func sendFeedback(_ sender: Any?) {
        openFeedback(reason: "help")
    }

    @objc func openWebsite(_ sender: Any?) {
        NSWorkspace.shared.open(URL(string: "https://gethotbar.app")!)
    }

    private func libraryChanged(_ library: Library) {
        hotKeys?.reconcile(library)
        settings?.model.libraryChanged(library)
        updateDockIcon(library.settings.icon)
    }

    /// Off the open path: after launch and on a change of the setting only.
    private func updateDockIcon(_ colorway: Colorway) {
        guard colorway != dockIcon else { return }
        dockIcon = colorway
        IconColorway.applyToDock(colorway)
    }

    /// Built on first use, never at launch.
    private func openSettings(reason: String) {
        guard let shelf, let hotKeys else { return }
        let settings = settings ?? {
            let window = SettingsWindow(model: SettingsModel(shelf: shelf, hotKeys: hotKeys) { [weak self] in
                self?.openFeedback(reason: "settings")
            })
            window.onClose = { [weak shelf] in shelf?.stateLog?.record(.settingsClosed) }
            return window
        }()
        self.settings = settings
        settings.show()
        shelf.stateLog?.record(.settingsOpened, reason: reason)
    }

    /// Built on first use, never at launch.
    private func openFeedback(reason: String) {
        guard let shelf else { return }
        let feedback = feedback ?? {
            let window = FeedbackWindow(stateLog: shelf.stateLog)
            window.onClose = { [weak shelf] in shelf?.stateLog?.record(.feedbackClosed) }
            return window
        }()
        self.feedback = feedback
        feedback.show()
        shelf.stateLog?.record(.feedbackOpened, reason: reason)
    }
}
