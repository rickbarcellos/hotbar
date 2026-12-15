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
    static var missingSignals: Set<String> = []
    static var verifiedSignals: Set<String> = []

    func record(_ name: String, passed: Bool) {
        if passed {
            if Self.verifiedSignals.insert(name).inserted { print("PASS signal\(name)") }
        } else if Self.missingSignals.insert(name).inserted {
            print("FAIL signal\(name)")
        }
    }

    let app: URL
    let folder: URL
    let language: String
    var portuguese: Bool { language.hasSuffix("pt-BR") }
    var transfer: Bool { language.hasPrefix("copy") || language.hasPrefix("clear") }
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
        guard args.count == 4, ["model", "en", "pt-BR", "copyen", "copypt-BR", "clearen", "clearpt-BR"].contains(args[3]),
              ProcessInfo.processInfo.environment["RUNNER_ENVIRONMENT"] == "github-hosted",
              AXIsProcessTrusted() else { print("FAIL preflight"); exit(1) }
        do {
            try await Exercise(app: URL(fileURLWithPath: args[1]), folder: URL(fileURLWithPath: args[2]),
                               language: args[3]).run()
            if !missingSignals.isEmpty { exit(1) }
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

    func focusFailure(_ id: pid_t, editor: Bool = false) -> String? {
        guard AXIsProcessTrusted() else { return "AccessLost" }
        guard let front = World.frontmost() else { return "ForegroundUnavailable" }
        guard front.pid == id else { return "ForegroundMismatch" }
        let role = editor ? "Editor" : "Settings"
        record(role + "Foreground", passed: true)
        let owner = AXUIElementCreateApplication(id)
        let active: AXUIElement? = AX.get(AXUIElementCreateSystemWide(), kAXFocusedApplicationAttribute)
        if let active {
            guard AX.pid(active) == id else { return "AXMismatch" }
            if editor {
                guard let text: AXUIElement = AX.get(active, kAXFocusedUIElementAttribute),
                      AX.pid(text) == id, AX.role(text) == "AXTextArea" else { return "TextAreaFocus" }
            }
            record(role + "SystemFocus", passed: true)
        } else {
            record(role + "SystemAXUnavailable", passed: false)
        }
        let window: AXUIElement? = AX.get(owner, kAXFocusedWindowAttribute)
        if let window, AX.pid(window) != id { return "ScopedWindowMismatch" }
        if editor {
            guard let owned = World.mainWindow(pid: id), AX.pid(owned) == id,
                  let area = World.textArea(pid: id), AX.pid(area) == id else { return "EditorOwnership" }
            if window == nil { record("EditorWindowUnavailable", passed: false) }
            guard let text: AXUIElement = AX.get(owner, kAXFocusedUIElementAttribute) else {
                record("EditorElementUnavailable", passed: false)
                return nil
            }
            guard AX.pid(text) == id else { return "ScopedElementMismatch" }
            record("EditorElementOwner", passed: true)
            guard AX.role(text) == "AXTextArea" else {
                record("EditorNotTextArea", passed: false)
                return nil
            }
            record("EditorTextArea", passed: true)
            if window == nil { return nil }
        } else {
            guard let window, matches(window, general) else { return "WindowTitle" }
            if let element: AXUIElement = AX.get(owner, kAXFocusedUIElementAttribute) {
                guard AX.pid(element) == id else { return "ScopedElementMismatch" }
                record("SettingsElementOwner", passed: true)
            } else {
                record("SettingsElementUnavailable", passed: false)
            }
        }
        record(role + "ScopedFocus", passed: true)
        return nil
    }

    func waitForFocus(_ id: pid_t, editor: Bool = false) async throws {
        let deadline = Date(timeIntervalSinceNow: 8)
        while let reason = focusFailure(id, editor: editor) {
            guard Date() < deadline else { throw Failure((editor ? "editor" : "app") + reason) }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
    }

    func prepareEditor(_ editor: NSRunningApplication) async throws {
        let id = editor.processIdentifier
        try await until("editorDocument") { World.textArea(pid: id) != nil }
        guard !editor.isTerminated, let window = World.mainWindow(pid: id), AX.pid(window) == id
        else { throw Failure("editorWindow") }
        if World.frontmost()?.pid != id {
            AX.set(AXUIElementCreateApplication(id), kAXFrontmostAttribute, kCFBooleanTrue)
            AX.perform(window, kAXRaiseAction)
            let deadline = Date(timeIntervalSinceNow: 1.5)
            while Date() < deadline && World.frontmost()?.pid != id {
                try await Task.sleep(nanoseconds: 100_000_000)
            }
            if World.frontmost()?.pid != id {
                guard !editor.isTerminated, shell("/usr/bin/open", ["-a", "/System/Applications/TextEdit.app"]).status == 0
                else { throw Failure("editorActivation") }
            }
        }
        let deadline = Date(timeIntervalSinceNow: 8)
        while World.frontmost()?.pid != id {
            guard Date() < deadline else {
                throw Failure(World.frontmost() == nil ? "editorForegroundUnavailable" : "editorForegroundMismatch")
            }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        guard let area = World.textArea(pid: id), AX.pid(area) == id else { throw Failure("editorArea") }
        AX.set(area, kAXFocusedAttribute, kCFBooleanTrue)
        try await waitForFocus(id, editor: true)
    }

    func matches(_ node: AXUIElement, _ name: String) -> Bool {
        [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute, kAXHelpAttribute].contains { key in
            let text: String? = AX.get(node, key)
            return text == name
        }
    }

    func controls(_ id: pid_t) -> [AXUIElement] {
        guard focusFailure(id) == nil, let window: AXUIElement = AX.get(AXUIElementCreateApplication(id), kAXFocusedWindowAttribute),
              AX.pid(window) == id, matches(window, general) else { return [] }
        return AX.all(window, depth: 20) { AX.pid($0) == id }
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
        try await waitForFocus(id)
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
              AX.pid(element) == id, focusFailure(id) == nil, AX.press(element) else { throw Failure(label) }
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
        if language == "model" {
            for step in ["modelFresh", "modelDeclined", "modelAllowed", "modelRevoked"] {
                try await model(step)
                guard try Data(contentsOf: library) == original else { throw Failure("library") }
                print("PASS \(step)")
            }
            print("PASS library")
            return
        }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false
        config.addsToRecentItems = false
        config.arguments = ["-NSShowAppCentricOpenPanelInsteadOfUntitledFile", "NO", "-ApplePersistenceIgnoreState", "YES"]
        let editorPath = URL(fileURLWithPath: "/System/Applications/TextEdit.app")
        let editor = try await NSWorkspace.shared.openApplication(at: editorPath, configuration: config)
        do {
            for visit in transfer ? ["interlock"] : ["fresh", "declined", "allowed", "revoked"] {
                try await prepareEditor(editor)
                if transfer {
                    try await traySession(editor.processIdentifier)
                } else {
                    try await session(visit, editor.processIdentifier)
                }
                guard try Data(contentsOf: library) == original else { throw Failure("library") }
                print("PASS \(visit)")
            }
        } catch {
            if !editor.isTerminated { editor.terminate() }
            try? await until("editorExit") { editor.isTerminated }
            throw error
        }
        editor.terminate()
        try await until("editorExit") { editor.isTerminated }
        print("PASS library")
    }

    func launch() async throws -> NSRunningApplication {
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false
        config.addsToRecentItems = false
        config.createsNewApplicationInstance = true
        let locale = portuguese ? "pt-BR" : "en"
        config.arguments = ["-AppleLanguages", "(\"\(locale)\")", "-ApplePersistenceIgnoreState", "YES"]
        config.environment = ["HOTBAR_LIBRARY": library.path, "HOTBAR_TEST_HOST": "local",
                              "HOTBAR_STATE_LOG": folder.appendingPathComponent("state.jsonl").path]
        return try await NSWorkspace.shared.openApplication(at: app, configuration: config)
    }

    func model(_ step: String) async throws {
        let target = try await launch()
        defer { if !target.isTerminated { target.terminate() } }
        try await command(step)
        guard target.terminate() else { throw Failure("terminate") }
        try await until("exit") { target.isTerminated }
    }

    func trayOffer(_ id: pid_t, blocked: Bool) async throws {
        let instruction = portuguese
            ? "A bandeja está em uso. Conclua a transferência ou clique em Limpar no painel e tente de novo."
            : "File Tray is in use. Finish the transfer or choose Clear on the shelf, then try again."
        try await waitForFocus(id)
        try await until(blocked ? "installDisabled" : "installEnabled") {
            let nodes = controls(id)
            guard let install = button(nodes, accept), let enabled: NSNumber = AX.get(install, kAXEnabledAttribute),
                  let later = button(nodes, decline), let canDecline: NSNumber = AX.get(later, kAXEnabledAttribute),
                  canDecline.boolValue, enabled.boolValue == !blocked,
                  nodes.contains(where: { matches($0, availability) }) else { return false }
            return true
        }
        let nodes = controls(id)
        let copy = nodes.first { AX.role($0) == kAXStaticTextRole && matches($0, instruction) }
        if blocked {
            guard let copy, let frame = AX.frame(copy), frame.width > 0, frame.height > 0,
                  let window: AXUIElement = AX.get(AXUIElementCreateApplication(id), kAXFocusedWindowAttribute),
                  let rect = AX.frame(window), rect.insetBy(dx: -1, dy: -1).contains(frame)
            else { throw Failure("explanation") }
        } else if copy != nil {
            throw Failure("staleExplanation")
        }
    }

    func traySession(_ editor: pid_t) async throws {
        let target = try await launch()
        defer { if !target.isTerminated { target.terminate() } }
        let id = target.processIdentifier
        let copying = language.hasPrefix("copy")
        try await Task.sleep(nanoseconds: 800_000_000)
        try await command("fresh")
        if let reason = focusFailure(editor, editor: true) { throw Failure("startup" + reason) }
        record("StartupOwnership", passed: true)
        AX.set(AXUIElementCreateApplication(id), kAXFrontmostAttribute, kCFBooleanTrue)
        try await command("settings")
        try await verify(id, false)
        try press(id, check, "trayManual")
        try await offer(id)
        try await command("trayOpen")
        try await command("trayPark")
        record("BlockedValidation", passed: true)
        try await command("trayHeld")
        try await command("settings")
        try await trayOffer(id, blocked: true)
        record("ParkedExplanation", passed: true)
        try await command("trayHide")
        try await trayOffer(id, blocked: true)
        record("HiddenExplanation", passed: true)
        try press(id, decline, "trayDecline")
        try await verify(id, false)
        try await command("trayKept")
        try press(id, check, "trayRecheck")
        try await trayOffer(id, blocked: true)
        try await command("trayRestore")
        try await command("trayCancelDrag")
        try await command("settings")
        try await trayOffer(id, blocked: true)
        record("CanceledDragRetained", passed: true)
        if copying {
            try await command("trayCopy")
            record("AcceptedCopyBlocked", passed: true)
            try await command("trayWritten")
            try await trayOffer(id, blocked: true)
            record("PendingReceiptBlocked", passed: true)
            try await command("trayReceipt")
            try await command("trayCopied")
        } else {
            try await command("trayRestore")
            try await command("trayClear")
            try await command("settings")
        }
        try await trayOffer(id, blocked: false)
        try await command("trayArm")
        record(copying ? "CopyOnlyEnabled" : "ClearOnlyEnabled", passed: true)
        try press(id, accept, "explicitRetry")
        try await command("trayLocked")
        record("ExplicitInstallLocked", passed: true)
        try await command("trayRecovered")
        try await command("settings")
        let status = copying ? (portuguese ? "Falha na atualização. Tente de novo." : "Update failed. Try again.") : idle
        try await until("trayRecoveryState") {
            let nodes = controls(id)
            return nodes.contains { matches($0, status) } && button(nodes, check) != nil && button(nodes, accept) == nil
        }
        record(copying ? "RecoveredError" : "RecoveredCancel", passed: true)
        try await command("close")
        guard target.terminate() else { throw Failure("trayTerminate") }
        try await until("trayExit") { target.isTerminated }
    }

    func session(_ visit: String, _ editor: pid_t) async throws {
        let target = try await launch()
        defer { if !target.isTerminated { target.terminate() } }
        let id = target.processIdentifier
        try await Task.sleep(nanoseconds: 800_000_000)
        try await command(visit)
        if let reason = focusFailure(editor, editor: true) { throw Failure("startup" + reason) }
        record("StartupOwnership", passed: true)
        if visit == "allowed" {
            try await command("schedule")
            for _ in 0..<10 {
                try await Task.sleep(nanoseconds: 80_000_000)
                if let reason = focusFailure(editor, editor: true) { throw Failure("passive" + reason) }
            }
            try await command("passive")
            record("PassiveOwnership", passed: true)
            print("PASS passive")
        }
        AX.set(AXUIElementCreateApplication(id), kAXFrontmostAttribute, kCFBooleanTrue)
        try await command("settings")
        try await verify(id, visit == "allowed", available: visit == "allowed")
        record("LocalizedGeneral", passed: true)
        switch visit {
        case "fresh":
            try await command("close")
            try await command("menu")
            try await offer(id)
            record("LocalizedOffer", passed: true)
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
            record("ClosedPending", passed: true)
            try await command("settings")
            try await verify(id, false)
        case "declined":
            try press(id, automatic, "enable")
            try await verify(id, true)
            try await command("opted")
            record("EnabledSwitch", passed: true)
        case "allowed":
            try press(id, automatic, "disable")
            try await verify(id, false)
            try await command("disabled")
            record("DisabledSwitch", passed: true)
        default:
            try press(id, check, "manualAfterRevocation")
            try await offer(id)
            try await command("close")
            try await command("manualAfterOff")
            record("ManualStillOff", passed: true)
            try await command("settings")
            try await verify(id, false)
        }
        try await command("close")
        guard target.terminate() else { throw Failure("terminate") }
        try await until("exit") { target.isTerminated }
    }
}
