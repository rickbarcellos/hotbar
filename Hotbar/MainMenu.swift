import AppKit

/// The menu bar in code (Paper 12): Hotbar, File with Close only, Edit so text fields work, Window and Help. Help is
/// the app's help menu, so macOS adds its Search field.
enum MainMenu {
    static func install(target: AppDelegate) {
        let main = NSMenu()

        let app = submenu(in: main, "Hotbar")
        app.addItem(item("About Hotbar", #selector(NSApplication.orderFrontStandardAboutPanel(_:))))
        app.addItem(.separator())
        app.addItem(item("Settings…", #selector(AppDelegate.showSettings(_:)), ",", target: target))
        app.addItem(.separator())
        app.addItem(item("Hide Hotbar", #selector(NSApplication.hide(_:)), "h"))
        app.addItem(item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]))
        app.addItem(item("Show All", #selector(NSApplication.unhideAllApplications(_:))))
        app.addItem(.separator())
        app.addItem(item("Quit Hotbar", #selector(NSApplication.terminate(_:)), "q"))

        let file = submenu(in: main, "File")
        file.addItem(item("Close", #selector(NSWindow.performClose(_:)), "w"))

        let edit = submenu(in: main, "Edit")
        edit.addItem(item("Undo", Selector(("undo:")), "z"))
        edit.addItem(item("Redo", Selector(("redo:")), "z", [.command, .shift]))
        edit.addItem(.separator())
        edit.addItem(item("Cut", #selector(NSText.cut(_:)), "x"))
        edit.addItem(item("Copy", #selector(NSText.copy(_:)), "c"))
        edit.addItem(item("Paste", #selector(NSText.paste(_:)), "v"))
        edit.addItem(item("Select All", #selector(NSText.selectAll(_:)), "a"))

        let window = submenu(in: main, "Window")
        window.addItem(item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"))
        window.addItem(item("Zoom", #selector(NSWindow.performZoom(_:))))
        window.addItem(.separator())
        window.addItem(item("Bring All to Front", #selector(NSApplication.arrangeInFront(_:))))

        let help = submenu(in: main, "Help")
        help.addItem(item("Send Feedback…", #selector(AppDelegate.sendFeedback(_:)), target: target))
        help.addItem(.separator())
        help.addItem(item("Hotbar Website", #selector(AppDelegate.openWebsite(_:)), target: target))

        NSApp.mainMenu = main
        NSApp.windowsMenu = window
        NSApp.helpMenu = help
    }

    private static func submenu(in main: NSMenu, _ title: String) -> NSMenu {
        let menu = NSMenu(title: title)
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = menu
        main.addItem(item)
        return menu
    }

    private static func item(_ title: String, _ action: Selector, _ key: String = "",
                             _ modifiers: NSEvent.ModifierFlags = .command, target: AnyObject? = nil) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        item.target = target
        return item
    }
}
