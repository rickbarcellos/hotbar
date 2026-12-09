import AppKit
import HotbarCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var shelf: ShelfController?
    private var hotKeys: HotKeyCenter?
    private var bench: OpenBench?
    private var flipBench: FlipBench?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let loaded = LibraryFile.load()
        let shelf = ShelfController(loaded: loaded)
        self.shelf = shelf
        var bindings: [(shortcut: Shortcut, action: () -> Void)] = [(.defaultToggle, { [weak shelf] in shelf?.trigger(.hotkey) })]
        for (page, shortcut) in loaded.library.pageShortcuts.enumerated() {
            guard let shortcut else { continue }
            bindings.append((shortcut, { [weak shelf] in shelf?.trigger(.pageShortcut, page: page) }))
        }
        hotKeys = HotKeyCenter(bindings)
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
}
