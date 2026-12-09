import AppKit
import HotbarCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var shelf: ShelfController?
    private var hotKeys: HotKeyCenter?
    private var bench: OpenBench?
    private var flipBench: FlipBench?
    private var settings: SettingsWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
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

    private func libraryChanged(_ library: Library) {
        hotKeys?.reconcile(library)
        settings?.model.libraryChanged(library)
    }

    /// Built on first use, never at launch.
    private func openSettings(reason: String) {
        guard let shelf, let hotKeys else { return }
        let settings = settings ?? {
            let window = SettingsWindow(model: SettingsModel(shelf: shelf, hotKeys: hotKeys, openFeedback: {}))
            window.onClose = { [weak shelf] in shelf?.stateLog?.record(.settingsClosed) }
            return window
        }()
        self.settings = settings
        settings.show()
        shelf.stateLog?.record(.settingsOpened, reason: reason)
    }
}
