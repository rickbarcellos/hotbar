import AppKit
import ApplicationServices

@main @MainActor
enum OptOut {
    static let label = "Check for updates automatically"

    static func main() {
        _ = NSApplication.shared.setActivationPolicy(.accessory)
        Task { @MainActor in
            exit(await run())
        }
        NSApplication.shared.run()
    }

    static func say(_ parts: Any...) {
        Swift.print(parts.map { "\($0)" }.joined(separator: " "))
        fflush(stdout)
    }

    static func wall() -> String { String(format: "%.3f", Date().timeIntervalSince1970) }

    static func backdate(_ seconds: Double) -> Int32 {
        let date = Date(timeIntervalSinceNow: -seconds)
        CFPreferencesSetValue("SULastCheckTime" as CFString, date as NSDate, identifier as CFString,
                              kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        guard CFPreferencesSynchronize(identifier as CFString, kCFPreferencesCurrentUser, kCFPreferencesAnyHost),
              let stored = preference("SULastCheckTime") as? Date else {
            say("ERR backdate")
            return 1
        }
        say("OK backdate", String(format: "%.3f", stored.timeIntervalSince1970), wall())
        return 0
    }

    static func automatic(_ ui: ReleaseControls) throws -> (AXUIElement, AXUIElement) {
        let window = try ui.focused("General")
        let nodes = try ui.descendants(window)
        let toggle = try ui.one(nodes.filter {
            [kAXCheckBoxRole, "AXSwitch"].contains(ui.role($0)) && ui.named($0, label)
        })
        return (window, toggle)
    }

    static func value(_ ui: ReleaseControls, _ toggle: AXUIElement) -> Int? {
        (ui.get(toggle, kAXValueAttribute) as NSNumber?)?.intValue
    }

    static func texts(_ ui: ReleaseControls) throws -> [String] {
        let window = try ui.focused("General")
        return try ui.descendants(window).filter { ui.role($0) == kAXStaticTextRole }.compactMap {
            (ui.get($0, kAXValueAttribute) as String?).map { String($0.prefix(120)) }
        }
    }

    static func settingsOpen(_ ui: ReleaseControls) -> Bool {
        let windows: [AXUIElement] = ui.get(ui.root, kAXWindowsAttribute) ?? []
        return windows.contains { (ui.get($0, kAXTitleAttribute) as String?) == "General" }
    }

    static func menu(_ ui: ReleaseControls, _ title: String) async throws {
        guard let bar: AXUIElement = ui.get(ui.root, kAXMenuBarAttribute), ui.mine(bar) else {
            throw ReleaseControls.Stop.missing
        }
        let top = try ui.one(ui.children(bar).filter { ui.role($0) == kAXMenuBarItemRole && ui.named($0, "Hotbar") })
        _ = try ui.act(top)
        let item = try await ui.wait {
            let lists = try ui.children(top).filter { ui.role($0) == kAXMenuRole }
            guard !lists.isEmpty else { throw ReleaseControls.Pending.menuList }
            let items = try ui.children(try ui.one(lists)).filter {
                ui.role($0) == kAXMenuItemRole && ui.named($0, title)
            }
            guard !items.isEmpty else { throw ReleaseControls.Pending.menuItem }
            return try ui.one(items)
        }
        _ = try ui.act(item)
    }

    static func perform(_ command: [String], _ ui: ReleaseControls, _ app: NSRunningApplication) async throws -> String {
        switch command.first ?? "" {
        case "settings":
            try await ui.openSettings()
            return wall()
        case "state":
            let (_, toggle) = try await ui.wait { try automatic(ui) }
            return "\(value(ui, toggle) ?? -1)"
        case "set":
            guard command.count == 2, let wanted = Int(command[1]), [0, 1].contains(wanted) else {
                throw ReleaseControls.Stop.unsupported
            }
            let (window, toggle) = try await ui.wait { try automatic(ui) }
            let before = value(ui, toggle) ?? -1
            if before != wanted { _ = try ui.act(toggle, in: window) }
            let pressed = wall()
            _ = try await ui.wait { () throws -> Int in
                let (_, current) = try automatic(ui)
                guard value(ui, current) == wanted else { throw ReleaseControls.Pending.buttonDisabled }
                return wanted
            }
            return "\(before) \(wanted) \(pressed)"
        case "texts":
            let found = try await ui.wait { try texts(ui) }
            let data = try JSONEncoder().encode(found)
            return String(decoding: data, as: UTF8.self)
        case "close":
            let window = try ui.focused("General")
            guard let button: AXUIElement = ui.get(window, kAXCloseButtonAttribute), ui.mine(button) else {
                throw ReleaseControls.Stop.missing
            }
            guard AXUIElementPerformAction(button, kAXPressAction as CFString) == .success else {
                throw ReleaseControls.Stop.delivery
            }
            let deadline = ContinuousClock.now.advanced(by: .seconds(4))
            while settingsOpen(ui), ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(60))
            }
            guard !settingsOpen(ui) else { throw ReleaseControls.Stop.context }
            return wall()
        case "menucheck":
            try await menu(ui, "Check for Updates…")
            return wall()
        case "offered":
            let deadline = ContinuousClock.now.advanced(by: .seconds(20))
            var last: any Error = ReleaseControls.Stop.missing
            while ContinuousClock.now < deadline {
                do {
                    try await ui.observe(.offered)
                    return wall()
                } catch {
                    last = error
                    try await Task.sleep(for: .milliseconds(250))
                }
            }
            throw last
        case "decline":
            _ = try ui.press(.decline)
            let deadline = ContinuousClock.now.advanced(by: .seconds(8))
            var last: any Error = ReleaseControls.Stop.missing
            while ContinuousClock.now < deadline {
                do {
                    try await ui.observe(.idle)
                    return wall()
                } catch {
                    last = error
                    try await Task.sleep(for: .milliseconds(250))
                }
            }
            throw last
        case "quit":
            _ = app.terminate()
            let deadline = ContinuousClock.now.advanced(by: .seconds(10))
            while !app.isTerminated, ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(100))
            }
            return "\(app.isTerminated) \(wall())"
        case "alive":
            return "\(!app.isTerminated && NSRunningApplication(processIdentifier: app.processIdentifier) != nil)"
        default:
            throw ReleaseControls.Stop.unsupported
        }
    }

    static func run() async -> Int32 {
        let arguments = CommandLine.arguments
        if arguments.count == 3, arguments[1] == "backdate", let seconds = Double(arguments[2]) {
            return backdate(seconds)
        }
        guard arguments.count == 3, arguments[1] == "drive" else { return 64 }
        let location = URL(fileURLWithPath: arguments[2], isDirectory: true)
        let app: NSRunningApplication
        let ui: ReleaseControls
        do {
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            app = try await NSWorkspace.shared.openApplication(at: location, configuration: configuration)
            let deadline = ContinuousClock.now.advanced(by: .seconds(20))
            while !app.isFinishedLaunching || !app.isActive {
                guard !app.isTerminated, ContinuousClock.now < deadline else { throw ReleaseControls.Stop.launch }
                try await Task.sleep(for: .milliseconds(60))
            }
            say("LAUNCHED", app.processIdentifier, wall())
            try await Task.sleep(for: .milliseconds(800))
            ui = try ReleaseControls(app: app, location: location, portuguese: false) {}
            say("READY", wall())
        } catch {
            say("ERR launch", error)
            return 1
        }
        do {
            for try await line in FileHandle.standardInput.bytes.lines {
                let command = line.split(separator: " ").map(String.init)
                guard let name = command.first else { continue }
                do {
                    let answer = try await perform(command, ui, app)
                    say("OK", name, answer)
                } catch {
                    say("ERR", name, error, ui.stage)
                    ui.dump()
                }
                if name == "quit" { break }
            }
        } catch {
            say("ERR stdin", error)
        }
        if !app.isTerminated { _ = app.terminate() }
        return 0
    }
}
