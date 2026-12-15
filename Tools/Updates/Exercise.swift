import AppKit
import ApplicationServices
import Foundation

struct Failure: Error {
    let check: String
    init(_ check: String) { self.check = check }
}

@MainActor
@main
struct Exercise {
    let app: URL
    let folder: URL
    let language: String
    var portuguese: Bool { language == "pt-BR" }
    var general: String { portuguese ? "Geral" : "General" }
    var check: String { portuguese ? "Buscar Atualizações…" : "Check for Updates…" }
    var automatic: String { portuguese ? "Buscar atualizações automaticamente" : "Check for updates automatically" }
    var availability: String { portuguese ? "Versão 20 disponível" : "Build 20 available" }
    var decline: String { portuguese ? "Agora não" : "Not Now" }
    var accept: String { portuguese ? "Instalar e Reabrir" : "Install and Relaunch" }
    var idle: String { portuguese ? "Atualizações" : "Updates" }
    var disclosure: String {
        portuguese
            ? "Consulta o servidor de teste local uma vez por dia, sem rastreamento. Você escolhe quando instalar."
            : "Contacts the local test server daily. No tracking. You choose when to install."
    }
    var library: URL { folder.appendingPathComponent("library.json") }

    static func main() async {
        let args = CommandLine.arguments
        guard args.count == 4, ["en", "pt-BR"].contains(args[3]),
              ProcessInfo.processInfo.environment["RUNNER_ENVIRONMENT"] == "github-hosted",
              AXIsProcessTrusted() else { print("FAIL preflight"); exit(1) }
        do {
            try await Exercise(app: URL(fileURLWithPath: args[1]), folder: URL(fileURLWithPath: args[2]),
                               language: args[3]).run()
        } catch let error as Failure {
            print("FAIL \(error.check)")
            exit(1)
        } catch {
            print("FAIL fixture")
            exit(1)
        }
    }

    func until(_ label: String, _ condition: () -> Bool) async throws {
        let deadline = Date(timeIntervalSinceNow: 8)
        while !condition() {
            guard Date() < deadline else { throw Failure(label) }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
    }

    func command(_ name: String) async throws {
        let result = folder.appendingPathComponent("reply")
        let path = folder.appendingPathComponent("request")
        try name.write(to: path, atomically: true, encoding: .utf8)
        try await until(name + "Timeout") { FileManager.default.fileExists(atPath: result.path) }
        guard try String(contentsOf: result, encoding: .utf8) == "ok" else { throw Failure(name) }
        try FileManager.default.removeItem(at: result)
    }

    func focused(_ id: pid_t) -> Bool {
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == id,
              let active: AXUIElement = AX.get(AXUIElementCreateSystemWide(), kAXFocusedApplicationAttribute)
        else { return false }
        return AX.pid(active) == id
    }

    func matches(_ node: AXUIElement, _ name: String) -> Bool {
        [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute, kAXHelpAttribute].contains { key in
            let text: String? = AX.get(node, key)
            return text == name
        }
    }

    func controls(_ id: pid_t) -> [AXUIElement] {
        guard focused(id), let window: AXUIElement = AX.get(AXUIElementCreateApplication(id), kAXFocusedWindowAttribute),
              matches(window, general) else { return [] }
        return AX.all(window, depth: 20) { _ in true }
    }

    func button(_ nodes: [AXUIElement], _ name: String) -> AXUIElement? {
        nodes.first { AX.role($0) == kAXButtonRole && matches($0, name) }
    }

    func toggle(_ nodes: [AXUIElement]) -> AXUIElement? {
        let switches = nodes.filter { [kAXCheckBoxRole, "AXSwitch"].contains(AX.role($0)) }
        if let exact = switches.first(where: { matches($0, automatic) || matches($0, disclosure) }) { return exact }
        guard let label = nodes.first(where: { matches($0, automatic) && AX.role($0) == kAXStaticTextRole }),
              let text = AX.frame(label) else { return nil }
        let near = switches.filter {
            guard let rect = AX.frame($0) else { return false }
            return rect.minX >= text.maxX && abs(rect.midY - text.midY) < 38
        }
        return near.count == 1 ? near.first : nil
    }

    func verify(_ id: pid_t, _ enabled: Bool, available: Bool = false) async throws {
        try await until("appFocus") { focused(id) }
        try await until("general") { !controls(id).isEmpty }
        try await until("checkControl") { button(controls(id), check) != nil }
        let labels = controls(id)
        guard labels.contains(where: { matches($0, automatic) }) else { throw Failure("toggleLabel") }
        guard labels.contains(where: { matches($0, disclosure) }) else { throw Failure("disclosure") }
        try await until("switchValue") {
            guard let control = toggle(controls(id)), let value: NSNumber = AX.get(control, kAXValueAttribute)
            else { return false }
            return value.boolValue == enabled
        }
        let nodes = controls(id)
        guard nodes.contains(where: { matches($0, available ? availability : idle) }),
              button(nodes, accept) == nil, button(nodes, decline) == nil else { throw Failure("inlineStatus") }
    }

    func press(_ id: pid_t, _ title: String, _ label: String) throws {
        let nodes = controls(id)
        guard let element = title == automatic ? toggle(nodes) : button(nodes, title),
              AX.pid(element) == id, AX.press(element) else { throw Failure(label) }
    }

    func offer(_ id: pid_t) async throws {
        try await until("localizedOffer") {
            let nodes = controls(id)
            return nodes.contains { matches($0, availability) } && button(nodes, accept) != nil
                && button(nodes, decline) != nil && button(nodes, check) == nil
        }
        try await command("offer")
    }

    func run() async throws {
        guard let bundle = Bundle(url: app)?.bundleIdentifier, bundle == "app.hotbar.Consent." + language,
              NSRunningApplication.runningApplications(withBundleIdentifier: bundle).isEmpty,
              NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.TextEdit").isEmpty
        else { throw Failure("isolation") }
        let pages = Fixture.pages()
        try Fixture.write([pages[0], pages[2], pages[1]], to: library,
                          settings: ["companionPages": ["com.apple.TextEdit": pages[1].id], "icon": "tide"])
        let original = try Data(contentsOf: library)
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        config.addsToRecentItems = false
        config.arguments = ["-NSShowAppCentricOpenPanelInsteadOfUntitledFile", "NO", "-ApplePersistenceIgnoreState", "YES"]
        let editorPath = URL(fileURLWithPath: "/System/Applications/TextEdit.app")
        let editor = try await NSWorkspace.shared.openApplication(at: editorPath, configuration: config)
        defer { if !editor.isTerminated { editor.terminate() } }
        for visit in ["fresh", "declined", "allowed", "revoked"] {
            if !focused(editor.processIdentifier) {
                _ = try await NSWorkspace.shared.openApplication(at: editorPath, configuration: config)
            }
            try await until("editorFocus") { focused(editor.processIdentifier) }
            try await session(visit, editor.processIdentifier)
            guard try Data(contentsOf: library) == original else { throw Failure("library") }
            print("PASS \(visit)")
        }
        editor.terminate()
        try await until("editorExit") { editor.isTerminated }
        print("PASS library")
    }

    func session(_ visit: String, _ editor: pid_t) async throws {
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false
        config.addsToRecentItems = false
        config.createsNewApplicationInstance = true
        config.arguments = ["-AppleLanguages", "(\"\(language)\")", "-ApplePersistenceIgnoreState", "YES"]
        config.environment = ["HOTBAR_LIBRARY": library.path, "HOTBAR_TEST_HOST": "local",
                              "HOTBAR_STATE_LOG": folder.appendingPathComponent("state.jsonl").path]
        let target = try await NSWorkspace.shared.openApplication(at: app, configuration: config)
        defer { if !target.isTerminated { target.terminate() } }
        let id = target.processIdentifier
        try await Task.sleep(nanoseconds: 800_000_000)
        try await command(visit)
        guard focused(editor) else { throw Failure("startupFocus") }
        if visit == "allowed" {
            try await command("schedule")
            for _ in 0..<10 {
                try await Task.sleep(nanoseconds: 80_000_000)
                guard focused(editor) else { throw Failure("passiveFocus") }
            }
            try await command("passive")
            print("PASS passive")
        }
        AX.set(AXUIElementCreateApplication(id), kAXFrontmostAttribute, kCFBooleanTrue)
        try await command("settings")
        try await verify(id, visit == "allowed", available: visit == "allowed")
        switch visit {
        case "fresh":
            try await command("close")
            try await command("menu")
            try await offer(id)
            try press(id, decline, "decline")
            try await verify(id, false)
            try await command("dismissed")
            print("PASS declinedOffer")
            try await command("hold")
            try press(id, check, "manual")
            try await until("checking") {
                controls(id).contains { matches($0, portuguese ? "Buscando atualizações…" : "Checking for updates…") }
            }
            try await command("close")
            try await command("cancelled")
            try await command("settings")
            try await verify(id, false)
        case "declined":
            try press(id, automatic, "enable")
            try await verify(id, true)
            try await command("opted")
        case "allowed":
            try press(id, automatic, "disable")
            try await verify(id, false)
            try await command("disabled")
        default:
            try press(id, check, "manualAfterRevocation")
            try await offer(id)
            try await command("close")
            try await command("manualAfterOff")
            try await command("settings")
            try await verify(id, false)
        }
        try await command("close")
        guard target.terminate() else { throw Failure("terminate") }
        try await until("exit") { target.isTerminated }
    }
}
