import AppKit
import ApplicationServices

@MainActor
final class ReleaseControls {
    enum Stop: String, Error {
        case context, identity, trust, focus, missing, ambiguous, unsupported, delivery, launch, saved, quit
    }

    let identifier = "app.hotbar.Hotbar"
    let app: NSRunningApplication
    let pid: pid_t
    let root: AXUIElement
    let portuguese: Bool
    private let location: URL
    private let confirm: () throws -> Void
    private(set) var stage = "bind"

    init(app: NSRunningApplication, location: URL, portuguese: Bool, confirm: @escaping () throws -> Void) throws {
        guard AXIsProcessTrusted() else { throw Stop.trust }
        guard app.processIdentifier > 1 else { throw Stop.identity }
        self.app = app
        self.pid = app.processIdentifier
        self.location = location.resolvingSymlinksInPath()
        self.portuguese = portuguese
        self.confirm = confirm
        self.root = AXUIElementCreateApplication(app.processIdentifier)
        try owned()
    }

    func text(_ english: String, _ brazilian: String) -> String {
        portuguese ? brazilian : english
    }

    func get<T>(_ element: AXUIElement, _ key: String) -> T? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success else { return nil }
        return value as? T
    }

    func mine(_ element: AXUIElement) -> Bool {
        var owner: pid_t = 0
        return AXUIElementGetPid(element, &owner) == .success && owner == pid
    }

    func owned() throws {
        guard AXIsProcessTrusted() else { throw Stop.trust }
        let matches = NSRunningApplication.runningApplications(withBundleIdentifier: identifier)
        guard matches.count == 1, matches.first?.processIdentifier == pid, !app.isTerminated,
              app.isFinishedLaunching, app.bundleIdentifier == identifier,
              app.bundleURL?.resolvingSymlinksInPath().path == location.path,
              app.executableURL?.resolvingSymlinksInPath().path == location.appending(path: "Contents/MacOS/Hotbar").path,
              mine(root) else { throw Stop.identity }
        try confirm()
        guard app.isActive, (get(root, kAXFrontmostAttribute) as Bool?) == true else { throw Stop.focus }
    }

    func role(_ node: AXUIElement) -> String { get(node, kAXRoleAttribute) ?? "" }

    func named(_ node: AXUIElement, _ label: String) -> Bool {
        var attributes = [kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute]
        if role(node) == kAXStaticTextRole { attributes.append(kAXValueAttribute) }
        return attributes.contains { (get(node, $0) as String?) == label }
    }

    func children(_ node: AXUIElement) throws -> [AXUIElement] {
        let result: [AXUIElement] = get(node, kAXChildrenAttribute) ?? []
        guard result.allSatisfy({ mine($0) }) else { throw Stop.identity }
        return result
    }

    func descendants(_ node: AXUIElement, depth: Int = 20) throws -> [AXUIElement] {
        guard depth > 0 else { return [] }
        return try children(node).flatMap { child in
            [child] + (try descendants(child, depth: depth - 1))
        }
    }

    func one(_ matches: [AXUIElement]) throws -> AXUIElement {
        if matches.isEmpty { throw Stop.missing }
        guard matches.count == 1 else { throw Stop.ambiguous }
        return matches[0]
    }

    func frame(_ node: AXUIElement) -> CGRect? {
        guard let p: AXValue = get(node, kAXPositionAttribute), let s: AXValue = get(node, kAXSizeAttribute)
        else { return nil }
        var origin = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(p, .cgPoint, &origin), AXValueGetValue(s, .cgSize, &size),
              size.width > 0, size.height > 0 else { return nil }
        return CGRect(origin: origin, size: size)
    }

    func focused(_ title: String) throws -> AXUIElement {
        guard let window: AXUIElement = get(root, kAXFocusedWindowAttribute), mine(window),
              role(window) == kAXWindowRole, named(window, title) else { throw Stop.missing }
        if let element: AXUIElement = get(root, kAXFocusedUIElementAttribute), !mine(element) { throw Stop.focus }
        if try children(window).contains(where: { role($0) == kAXSheetRole }) { throw Stop.focus }
        return window
    }

    func enabled(_ element: AXUIElement) -> Bool {
        (get(element, kAXEnabledAttribute) as Bool?) == true
    }

    func wait<T>(_ read: () throws -> T) async throws -> T {
        let deadline = ContinuousClock.now.advanced(by: .seconds(4))
        while ContinuousClock.now < deadline {
            try owned()
            do { return try read() } catch Stop.missing {
                try await Task.sleep(for: .milliseconds(60))
            }
        }
        throw Stop.missing
    }

    func act(_ element: AXUIElement, in window: AXUIElement? = nil, action: String = kAXPressAction) throws -> UInt64 {
        try owned()
        guard mine(element), enabled(element), [kAXPressAction, kAXIncrementAction].contains(action)
        else { throw Stop.unsupported }
        if let window {
            guard let active: AXUIElement = get(root, kAXFocusedWindowAttribute), CFEqual(active, window),
                  let bounds = frame(window), let rect = frame(element),
                  bounds.insetBy(dx: -1, dy: -1).contains(rect) else { throw Stop.focus }
        }
        var names: CFArray?
        guard AXUIElementCopyActionNames(element, &names) == .success,
              (names as? [String])?.contains(action) == true else { throw Stop.unsupported }
        guard AXUIElementPerformAction(element, action as CFString) == .success else { throw Stop.delivery }
        return DispatchTime.now().uptimeNanoseconds
    }

    func onboarding(_ heading: String?, _ button: String, increment: Bool = false) async throws {
        let (window, item) = try await wait {
            let window = try focused(text("Welcome to Hotbar", "Boas-vindas ao Hotbar"))
            let nodes = try descendants(window)
            if let heading, !nodes.contains(where: { role($0) == kAXStaticTextRole && named($0, heading) }) {
                throw Stop.missing
            }
            if heading == text("Open at login", "Abrir ao iniciar a sessão") {
                let login = try one(nodes.filter {
                    [kAXCheckBoxRole, "AXSwitch"].contains(role($0)) && named($0, heading ?? "")
                })
                guard (get(login, kAXValueAttribute) as NSNumber?)?.intValue == 0 else { throw Stop.context }
            }
            let match = try one(nodes.filter { element in
                if increment {
                    return (get(element, kAXIdentifierAttribute) as String?) == "onboarding.opacity"
                        && named(element, button)
                }
                return role(element) == kAXButtonRole && named(element, button)
            })
            guard enabled(match) else { throw Stop.missing }
            return (window, match)
        }
        _ = try act(item, in: window, action: increment ? kAXIncrementAction : kAXPressAction)
    }

    func setup() async throws {
        let skip = text("Skip", "Pular")
        let next = text("Continue", "Continuar")
        let icon = text("Icon", "Ícone")
        let look = text("Look", "Aparência")
        let placement = text("Placement", "Posição")
        stage = "welcome"
        try await onboarding(nil, text("Get started", "Começar"))
        stage = "shortcuts"
        try await onboarding(text("Shortcuts", "Atalhos"), skip)
        stage = "page"
        try await onboarding(text("First page", "Primeira página"), skip)
        stage = "icon"
        try await onboarding(icon, text("Tide", "Maré"))
        stage = "icon-next"
        try await onboarding(icon, next)
        stage = "opacity"
        try await onboarding(look, text("Opacity", "Opacidade"), increment: true)
        stage = "opacity-next"
        try await onboarding(look, next)
        stage = "placement"
        try await onboarding(placement, text("Screen center", "Centro da tela"))
        stage = "close-policy"
        try await onboarding(placement, text("Closes on, Click away, recommended", "Fechar ao Clicar fora, sugerido"))
        stage = "placement-next"
        try await onboarding(placement, next)
        stage = "login-off"
        try await onboarding(text("Open at login", "Abrir ao iniciar a sessão"), next)
        stage = "done"
        try await onboarding(text("All set", "Tudo pronto"), text("Done", "Concluído"))
        stage = "setup-saved"
        try await wait {
            guard let windows: [AXUIElement] = get(root, kAXWindowsAttribute),
                  windows.allSatisfy({ mine($0) }),
                  !windows.contains(where: { named($0, text("Welcome to Hotbar", "Boas-vindas ao Hotbar")) }),
                  CFPreferencesCopyValue("onboarding" as CFString, identifier as CFString,
                                         kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? String == "finished"
            else { throw Stop.missing }
        }
    }

    func openSettings() async throws {
        stage = "menu-bar"
        guard let bar: AXUIElement = get(root, kAXMenuBarAttribute), mine(bar) else { throw Stop.missing }
        let menu = try one(children(bar).filter { role($0) == kAXMenuBarItemRole && named($0, "Hotbar") })
        stage = "menu-open"
        _ = try act(menu)
        stage = "menu-settings"
        let settings = try await wait {
            let list = try one(children(menu).filter { role($0) == kAXMenuRole })
            return try one(children(list).filter {
                role($0) == kAXMenuItemRole && named($0, text("Settings…", "Ajustes…"))
            })
        }
        _ = try act(settings)
        stage = "general"
        try await general()
    }

    func general() async throws {
        try await wait {
            let window = try focused(text("General", "Geral"))
            let nodes = try descendants(window)
            let login = try one(nodes.filter {
                [kAXCheckBoxRole, "AXSwitch"].contains(role($0)) && named($0, text("Open at login", "Abrir ao iniciar a sessão"))
            })
            guard (get(login, kAXValueAttribute) as NSNumber?)?.intValue == 0 else { throw Stop.context }
            guard nodes.contains(where: { role($0) == kAXSliderRole && frame($0) != nil }),
                  nodes.contains(where: { role($0) == kAXButtonRole && named($0, text("Tide", "Maré")) })
            else { throw Stop.missing }
        }
        try owned()
    }
}
