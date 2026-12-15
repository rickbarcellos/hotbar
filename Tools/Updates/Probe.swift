import AppKit
import HotbarCore

protocol SPUUpdaterDelegate {}
protocol SPUUserDriver {}
enum SPUUserUpdateChoice { case dismiss, install, skip }
enum SPUUpdateCheck { case updates, updatesInBackground, other }
struct SPUUpdatePermissionRequest {}
struct SUUpdatePermissionResponse {
    let automaticUpdateChecks: Bool
    let sendSystemProfile: Bool
}
struct SPUDownloadData {}
struct SPUUserUpdateState {
    enum Stage { case notDownloaded, downloaded }
    let userInitiated: Bool
    let stage = Stage.notDownloaded
}
struct SUAppcastItem {
    enum Validation { case succeeded, failed }
    let signingValidationStatus = Validation.succeeded
    let versionString = "20"
    let installationType = "application"
    let isInformationOnlyUpdate = false
    let isDeltaUpdate = false
    let fileURL = URL(string: "http://127.0.0.1:41738/Hotbar.zip")
    let releaseNotesURL: URL? = nil
    let fullReleaseNotesURL: URL? = nil
    let infoURL: URL? = nil
}

@MainActor
final class SPUUpdater {
    static var current: SPUUpdater?
    static var starts = 0
    static var manual = 0
    static var scheduled = 0
    static var dismissed = 0
    static var cancelled = 0
    static var payloads = 0
    static var hold = false
    let driver: HotbarUpdates
    var userAgentString = ""
    var sendsSystemProfile = true
    var automaticallyChecksForUpdates = false
    let automaticallyDownloadsUpdates = false
    var sessionInProgress = false
    var canCheckForUpdates: Bool { !sessionInProgress }

    init(hostBundle: Bundle, applicationBundle: Bundle, userDriver: HotbarUpdates, delegate: HotbarUpdates) {
        precondition(userDriver === delegate)
        driver = userDriver
    }

    func start() throws {
        Self.starts += 1
        Self.current = self
    }

    func checkForUpdates() {
        precondition(begin(.updates))
        Self.manual += 1
        driver.showUserInitiatedUpdateCheck {
            Self.cancelled += 1
            self.finish(.updates)
        }
        if !Self.hold { deliver(.updates) }
        Self.hold = false
    }

    func begin(_ kind: SPUUpdateCheck) -> Bool {
        guard !sessionInProgress else { return false }
        do { try driver.updater(self, mayPerform: kind) } catch { return false }
        sessionInProgress = true
        return true
    }

    func deliver(_ kind: SPUUpdateCheck) {
        if kind == .updatesInBackground { Self.scheduled += 1 }
        driver.showUpdateFound(with: SUAppcastItem(), state: .init(userInitiated: kind == .updates)) { choice in
            if choice == .install {
                Self.payloads += 1
                if let trial = TrayTrial.current {
                    trial.installReply()
                    return
                }
            }
            if choice == .dismiss { Self.dismissed += 1 }
            self.finish(kind)
        }
    }

    func endInstall(failed: Bool) {
        precondition(sessionInProgress && driver.isInstalling)
        if failed { driver.showUpdaterError(CancellationError()) {} }
        finish(.updates)
    }

    private func finish(_ kind: SPUUpdateCheck) {
        sessionInProgress = false
        driver.updater(self, didFinishUpdateCycleFor: kind, error: nil)
    }
}

@MainActor
enum Probe {
    static var activations = 0
    static var keys = 0

    static func start(shelf: ShelfController, writable: Bool) {
        let library = shelf.library
        let env = ProcessInfo.processInfo.environment
        guard env["HOTBAR_TEST_HOST"] == "local",
              let path = env["HOTBAR_LIBRARY"], path.hasSuffix("/library.json"),
              writable, library.pages.map(\.title) == ["Fixture", "Third", "Second"],
              library.pages.allSatisfy({ !$0.items.isEmpty && $0.shortcut != nil }),
              library.settings.icon == .tide,
              library.settings.companionPages["com.apple.TextEdit"] == library.pages[2].id
        else { exit(2) }
        let directory = URL(fileURLWithPath: path).deletingLastPathComponent()
        if ["copyen", "copypt-BR", "clearen", "clearpt-BR"].contains(directory.lastPathComponent) {
            TrayTrial.current = TrayTrial(shelf: shelf, directory: directory,
                                          copying: directory.lastPathComponent.hasPrefix("copy"))
        }
        let center = NotificationCenter.default
        _ = center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { activations += 1 }
        }
        _ = center.addObserver(forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { keys += 1 }
        }
        next(directory)
    }

    static func next(_ directory: URL) {
        let file = directory.appendingPathComponent("request")
        if let request = try? String(contentsOf: file, encoding: .utf8),
           TrayTrial.current?.waiting(request) != true {
            do {
                try FileManager.default.removeItem(at: file)
                let answer = command(request) && (TrayTrial.current?.valid ?? (SPUUpdater.payloads == 0))
                try (answer ? "ok" : "fail").write(to: directory.appendingPathComponent("reply"),
                                                  atomically: true, encoding: .utf8)
            } catch { exit(3) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { next(directory) }
    }

    static func command(_ name: String) -> Bool {
        if name.hasPrefix("tray") { return TrayTrial.current?.command(name) == true }
        let updates = HotbarUpdates.shared
        let client = SPUUpdater.current
        let stored = UserDefaults.standard.string(forKey: "HotbarAutomaticUpdateChecks")
        let silent = !NSApp.isActive && NSApp.keyWindow == nil && activations == 0 && keys == 0
        let off = !updates.automatic && client?.automaticallyChecksForUpdates != true
        let on = updates.automatic && stored == "allowed" && client?.automaticallyChecksForUpdates == true
        let idle: Bool = if case .idle = updates.phase { true } else { false }
        switch name {
        case "modelFresh", "modelRevoked":
            guard idle, off, client == nil, SPUUpdater.starts == 0, SPUUpdater.manual == 0,
                  stored == (name == "modelFresh" ? nil : "off") else { return false }
            updates.check()
            guard command("offer") else { return false }
            updates.respond(install: false)
            return command(name == "modelFresh" ? "dismissed" : "manualAfterOff")
        case "modelDeclined":
            guard idle, off, stored == nil, client == nil, SPUUpdater.starts == 0 else { return false }
            updates.setAutomatic(true)
            return command("opted")
        case "modelAllowed":
            guard idle, on, SPUUpdater.starts == 1, SPUUpdater.manual == 0,
                  let client, client.begin(.updatesInBackground) else { return false }
            client.deliver(.updatesInBackground)
            guard case .available("20") = updates.phase, SPUUpdater.dismissed == 1,
                  SPUUpdater.scheduled == 1, !client.sessionInProgress else { return false }
            updates.setAutomatic(false)
            return command("disabled")
        case "fresh", "declined", "revoked":
            return idle && silent && off && stored == (name == "revoked" ? "off" : nil)
                && SPUUpdater.starts == 0 && SPUUpdater.manual == 0
        case "allowed":
            return idle && silent && on && SPUUpdater.starts == 1 && SPUUpdater.manual == 0
        case "settings", "menu":
            let action = name == "menu" ? #selector(AppDelegate.checkForUpdates(_:)) : #selector(AppDelegate.showSettings(_:))
            guard let menu = NSApp.mainMenu?.items.compactMap(\.submenu).first(where: { menu in
                menu.items.contains(where: { $0.action == action })
            }),
                  let index = menu.items.firstIndex(where: { $0.action == action }) else { return false }
            if name == "menu", menu.items[index].title != updateText("Check for Updates…") { return false }
            menu.performActionForItem(at: index)
            return true
        case "close":
            guard let window = NSApp.keyWindow else { return false }
            window.performClose(nil)
            return !window.isVisible
        case "hold":
            SPUUpdater.hold = true
            return true
        case "offer":
            guard case .offer("20", _) = updates.phase else { return false }
            return off && stored != "allowed" && SPUUpdater.manual == 1
        case "dismissed":
            return idle && off && stored != "allowed" && SPUUpdater.dismissed == 1 && SPUUpdater.manual == 1
        case "cancelled":
            return idle && off && SPUUpdater.manual == 2 && SPUUpdater.cancelled == 1
        case "opted":
            return idle && on && SPUUpdater.starts == 1
        case "schedule":
            guard silent, on, let client, client.begin(.updatesInBackground) else { return false }
            client.deliver(.updatesInBackground)
            return true
        case "passive":
            guard case .available("20") = updates.phase else { return false }
            return silent && on && SPUUpdater.scheduled == 1 && SPUUpdater.dismissed == 1
                && SPUUpdater.manual == 0 && client?.sessionInProgress == false
        case "disabled":
            guard idle, off, stored == "off", let client else { return false }
            return !client.begin(.updatesInBackground) && SPUUpdater.scheduled == 1
        case "manualAfterOff":
            return idle && off && stored == "off" && SPUUpdater.dismissed == 1
                && SPUUpdater.scheduled == 0 && client?.begin(.updatesInBackground) == false
        default: return false
        }
    }
}
