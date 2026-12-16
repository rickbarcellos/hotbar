import AppKit
import ApplicationServices

#if !os(macOS) || !arch(arm64)
#error("Requires an Apple silicon Mac")
#endif

@main @MainActor
struct Preflight {
    typealias Stop = ReleaseControls.Stop
    static let identifier = "app.hotbar.Hotbar"
    static let files = FileManager.default
    static let library = files.homeDirectoryForCurrentUser.appending(path: "Library/Application Support/Hotbar")

    static func verify(_ path: URL) throws {
        guard let data = try? Data(contentsOf: path.appending(path: "Contents/Info.plist")),
              let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              info["CFBundleIdentifier"] as? String == identifier, info["CFBundleExecutable"] as? String == "Hotbar",
              info["CFBundleVersion"] as? String == "4", info["CFBundleShortVersionString"] as? String == "0.1.0"
        else { throw Stop.identity }
    }

    static func context() throws -> URL {
        let env = ProcessInfo.processInfo.environment
        guard env["GITHUB_ACTIONS"] == "true", env["RUNNER_ENVIRONMENT"] == "github-hosted",
              env["GITHUB_REPOSITORY"] == "rickbarcellos/hotbar", env["GITHUB_EVENT_NAME"] == "workflow_dispatch",
              env["GITHUB_REF"] == "refs/heads/native-shortcuts-preflight", env["GITHUB_RUN_ATTEMPT"] == "1",
              env.keys.allSatisfy({ !$0.hasPrefix("HOTBAR_") }), geteuid() != 0,
              let temp = env["RUNNER_TEMP"], temp.hasPrefix("/"), CommandLine.arguments.count == 2
        else { throw Stop.context }
        guard AXIsProcessTrusted() else { throw Stop.trust }
        let root = URL(fileURLWithPath: temp).resolvingSymlinksInPath()
        let work = URL(fileURLWithPath: CommandLine.arguments[1]).resolvingSymlinksInPath()
        let path = work.appending(path: "Derived/Build/Products/Release/Hotbar.app")
        guard work.deletingLastPathComponent().path == root.path, work.lastPathComponent.hasPrefix("hotbar-preflight."),
              path.resolvingSymlinksInPath().path == path.path,
              NSRunningApplication.runningApplications(withBundleIdentifier: identifier).isEmpty,
              !files.fileExists(atPath: library.path), library.resolvingSymlinksInPath().path == library.path,
              (CFPreferencesCopyKeyList(identifier as CFString, kCFPreferencesCurrentUser,
                                        kCFPreferencesAnyHost) as? [String] ?? []).isEmpty else { throw Stop.context }
        try verify(path)
        return path
    }

    static func checkSaved() throws {
        let file = library.appending(path: "library.json")
        guard file.resolvingSymlinksInPath().path == file.path, let data = try? Data(contentsOf: file),
              let record = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              record["schema"] as? Int == 2, record["toggleShortcut"] == nil,
              let pages = record["pages"] as? [[String: Any]], pages.count == 1,
              (pages[0]["items"] as? [Any])?.isEmpty == true, pages[0]["shortcut"] == nil,
              let settings = record["settings"] as? [String: Any],
              settings["icon"] as? String == "tide", settings["opacity"] as? Double == 0.65,
              (settings["placement"] as? [String: String])?["kind"] == "screenCentre",
              settings["stayOpen"] as? String == "standard", settings["numberKeys"] as? Bool == false,
              CFPreferencesCopyValue("onboarding" as CFString, identifier as CFString,
                                     kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? String == "finished"
        else { throw Stop.saved }
    }

    static func main() async {
        var stage = "preflight"
        var controls: ReleaseControls?
        do {
            let path = try context()
            stage = "launch"
            let app = try await NSWorkspace.shared.openApplication(at: path, configuration: NSWorkspace.OpenConfiguration())
            let deadline = ContinuousClock.now.advanced(by: .seconds(10))
            while !app.isFinishedLaunching || !app.isActive {
                guard !app.isTerminated, ContinuousClock.now < deadline else { throw Stop.launch }
                try await Task.sleep(for: .milliseconds(80))
            }
            let ui = try ReleaseControls(app: app, location: path, portuguese: false) { try verify(path) }
            controls = ui
            try await ui.setup()
            print("PASS setup-login-off")
            try await ui.openSettings()
            print("PASS menu-general-login-off")
            controls = nil
            stage = "quit"
            try ui.owned()
            guard app.terminate() else { throw Stop.quit }
            let until = ContinuousClock.now.advanced(by: .seconds(8))
            while !app.isTerminated {
                guard ContinuousClock.now < until else { throw Stop.quit }
                try await Task.sleep(for: .milliseconds(80))
            }
            guard NSRunningApplication.runningApplications(withBundleIdentifier: identifier).isEmpty
            else { throw Stop.quit }
            try checkSaved()
            print("PASS quit-and-saved-settings")
        } catch {
            if error is ReleaseControls.Pending { controls?.reportStepRecord() }
            let reason = (error as? ReleaseControls.Pending)?.rawValue ?? (error as? Stop)?.rawValue ?? "unavailable"
            print("FAIL", controls?.stage ?? stage, reason)
            exit(1)
        }
    }
}
