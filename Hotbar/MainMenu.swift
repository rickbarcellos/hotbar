import AppKit
import HotbarCore

/// The menu bar in code (Paper 12): Hotbar, File with Close only, Edit so text fields work, Window and Help. Help is
/// the app's help menu, so macOS adds its Search field.
enum MainMenu {
    static func install(target: AppDelegate) {
        let main = NSMenu()

        let app = submenu(in: main, "Hotbar")
        app.addItem(item(hotbarText("About Hotbar"), #selector(NSApplication.orderFrontStandardAboutPanel(_:))))
        #if HOTBAR_UPDATE_REHEARSAL || HOTBAR_UPDATE_RELEASE
        app.addItem(item(updateText("Check for Updates…"), #selector(AppDelegate.checkForUpdates(_:)), target: target))
        #endif
        app.addItem(.separator())
        app.addItem(item(hotbarText("Settings…"), #selector(AppDelegate.showSettings(_:)), ",", target: target))
        app.addItem(.separator())
        app.addItem(item(hotbarText("Hide Hotbar"), #selector(NSApplication.hide(_:)), "h"))
        app.addItem(item(hotbarText("Hide Others"), #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]))
        app.addItem(item(hotbarText("Show All"), #selector(NSApplication.unhideAllApplications(_:))))
        app.addItem(.separator())
        app.addItem(item(hotbarText("Quit Hotbar"), #selector(NSApplication.terminate(_:)), "q"))

        let file = submenu(in: main, hotbarText("File"))
        file.addItem(item(hotbarText("Close"), #selector(NSWindow.performClose(_:)), "w"))

        let edit = submenu(in: main, hotbarText("Edit"))
        edit.addItem(item(hotbarText("Undo"), Selector(("undo:")), "z"))
        edit.addItem(item(hotbarText("Redo"), Selector(("redo:")), "z", [.command, .shift]))
        edit.addItem(.separator())
        edit.addItem(item(hotbarText("Cut"), #selector(NSText.cut(_:)), "x"))
        edit.addItem(item(hotbarText("Copy"), #selector(NSText.copy(_:)), "c"))
        edit.addItem(item(hotbarText("Paste"), #selector(NSText.paste(_:)), "v"))
        edit.addItem(item(hotbarText("Select All"), #selector(NSText.selectAll(_:)), "a"))

        let window = submenu(in: main, hotbarText("Window"))
        window.addItem(item(hotbarText("Minimize"), #selector(NSWindow.performMiniaturize(_:)), "m"))
        window.addItem(item(hotbarText("Zoom"), #selector(NSWindow.performZoom(_:))))
        window.addItem(.separator())
        window.addItem(item(hotbarText("Bring All to Front"), #selector(NSApplication.arrangeInFront(_:))))

        let help = submenu(in: main, hotbarText("Help"))
        help.addItem(item(hotbarText("Send Feedback…"), #selector(AppDelegate.sendFeedback(_:)), target: target))
        help.addItem(.separator())
        help.addItem(item(hotbarText("Hotbar Website"), #selector(AppDelegate.openWebsite(_:)), target: target))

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
