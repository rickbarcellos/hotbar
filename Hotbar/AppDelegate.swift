import AppKit
import HotbarCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var shelf: ShelfController?
    private var hotKeys: HotKeyCenter?
    private var bench: OpenBench?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let shelf = ShelfController(page: Page(title: "Everyday"))
        self.shelf = shelf
        hotKeys = HotKeyCenter(shortcut: .defaultToggle) { [weak shelf] in shelf?.trigger(.hotkey) }
        bench = OpenBench(shelf: shelf)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        shelf?.reopen()
        return false
    }
}
