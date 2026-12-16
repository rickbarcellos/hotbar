import AppKit
import ApplicationServices

@MainActor
final class ReleaseControls {
    enum Stop: String, Error {
        case context, identity, trust, focus, missing, ambiguous, unsupported, delivery, launch, saved, quit
    }

    enum Pending: String, Error {
        case windowAbsent, windowRole, windowTitle, windowBounds, windowList
        case previousScreen, headingAbsent, headingRole, headingLabel, headingIdentifier, headingBounds
        case buttonAbsent, buttonRole, buttonLabel, buttonIdentifier, buttonDisabled, enabledUnavailable
        case loginMissing, setupStillOpen, setupNotSaved, menuList, menuItem, sliderMissing, swatchMissing
    }

    let identifier = "app.hotbar.Hotbar"
    let app: NSRunningApplication
    let pid: pid_t
    let root: AXUIElement
    let portuguese: Bool
    private let location: URL
    private let confirm: () throws -> Void
    private(set) var stage = "bind"
    private var previousHeading: String?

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
        guard let window: AXUIElement = get(root, kAXFocusedWindowAttribute) else { throw Pending.windowAbsent }
        guard mine(window) else { throw Stop.identity }
        guard role(window) == kAXWindowRole else { throw Pending.windowRole }
        guard (get(window, kAXTitleAttribute) as String?) == title else { throw Pending.windowTitle }
        if let element: AXUIElement = get(root, kAXFocusedUIElementAttribute), !mine(element) { throw Stop.focus }
        if try children(window).contains(where: { role($0) == kAXSheetRole }) { throw Stop.focus }
        return window
    }

    func enabled(_ element: AXUIElement) -> Bool {
        (get(element, kAXEnabledAttribute) as Bool?) == true
    }

    func wait<T>(_ read: () throws -> T) async throws -> T {
        let deadline = ContinuousClock.now.advanced(by: .seconds(4))
        var last: any Error = Stop.missing
        while ContinuousClock.now < deadline {
            try owned()
            do { return try read() }
            catch let reason as Pending { last = reason }
            catch Stop.missing { last = Stop.missing }
            try await Task.sleep(for: .milliseconds(60))
        }
        throw last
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

    private func exactLabel(_ node: AXUIElement, _ label: String) -> Bool {
        (get(node, kAXTitleAttribute) as String?) == label ||
            (get(node, kAXDescriptionAttribute) as String?) == label ||
            (role(node) == kAXStaticTextRole && (get(node, kAXValueAttribute) as String?) == label)
    }

    private func identified(_ nodes: [AXUIElement], _ id: String) throws -> AXUIElement? {
        let matches = nodes.filter { (get($0, kAXIdentifierAttribute) as String?) == id }
        guard matches.count <= 1 else { throw Stop.ambiguous }
        return matches.first
    }

    private func conflicts(_ node: AXUIElement, _ id: String) -> Bool {
        guard let observed: String = get(node, kAXIdentifierAttribute) else { return false }
        return observed.hasPrefix("onboarding.") && observed != id
    }

    private enum TitleRole: String {
        case heading, staticText, group, button, toggle, other, unavailable, absent, duplicate, unread
    }

    private enum TitleField: String { case title, description, value, none }

    private struct HeadingDetail {
        var tagged: TitleRole = .unread
        var field: TitleField = .none
        var elsewhere: TitleRole = .unread
        var otherField: TitleField = .none
    }

    private func titleRole(_ node: AXUIElement) -> TitleRole {
        switch role(node) {
        case NSAccessibility.Role.headingRole.rawValue: .heading
        case kAXStaticTextRole: .staticText
        case kAXGroupRole: .group
        case kAXButtonRole: .button
        case kAXCheckBoxRole, "AXSwitch": .toggle
        case "": .unavailable
        default: .other
        }
    }

    private func titleField(_ node: AXUIElement, _ expected: String) -> TitleField {
        if (get(node, kAXTitleAttribute) as String?) == expected { return .title }
        if (get(node, kAXDescriptionAttribute) as String?) == expected { return .description }
        if (get(node, kAXValueAttribute) as String?) == expected { return .value }
        return .none
    }

    private func checkHeading(_ expected: String, in nodes: [AXUIElement], window: AXUIElement,
                              detail: inout HeadingDetail) throws {
        let title: AXUIElement?
        do { title = try identified(nodes, "onboarding.title") }
        catch { detail.tagged = .duplicate; throw error }
        if let title {
            detail.tagged = titleRole(title)
            detail.field = titleField(title, expected)
        } else {
            detail.tagged = .absent
        }
        var matches = nodes.filter { role($0) == kAXStaticTextRole && exactLabel($0, expected) }
        if let title, detail.tagged == .heading, detail.field != .none {
            guard !nodes.contains(where: {
                !CFEqual($0, title) && titleRole($0) == .heading && titleField($0, expected) != .none
            }) else { throw Stop.ambiguous }
            guard (get(title, kAXIdentifierAttribute) as String?) == "onboarding.title" else {
                throw Pending.headingIdentifier
            }
            matches.append(title)
        }
        if matches.isEmpty { detail.elsewhere = .absent }
        for node in matches.isEmpty ? nodes : matches {
            if let title, CFEqual(title, node) { continue }
            let field = titleField(node, expected)
            if field == .none { continue }
            detail.elsewhere = titleRole(node)
            detail.otherField = field
            break
        }
        if matches.isEmpty || detail.tagged == .heading, let title, let previousHeading,
           previousHeading != expected, titleField(title, previousHeading) != .none {
            throw Pending.previousScreen
        }
        guard !matches.isEmpty else {
            if detail.field != .none || detail.otherField != .none { throw Pending.headingRole }
            if title != nil { throw Pending.headingLabel }
            throw Pending.headingAbsent
        }
        let match = try one(matches)
        if conflicts(match, "onboarding.title") { throw Pending.headingIdentifier }
        if let title, !CFEqual(title, match) { throw Pending.headingIdentifier }
        guard let bounds = frame(window) else { throw Pending.windowBounds }
        guard let rect = frame(match), bounds.insetBy(dx: -1, dy: -1).contains(rect) else { throw Pending.headingBounds }
    }

    func reportStepRecord() {
        let expected: String
        switch stage {
        case "shortcuts": expected = "shortcut"
        case "page": expected = "firstPage"
        case "icon", "icon-next": expected = "icon"
        case "opacity", "opacity-next": expected = "look"
        case "placement", "close-policy", "placement-next": expected = "placement"
        case "login-off": expected = "login"
        case "done": expected = "done"
        case "setup-saved": expected = "finished"
        default: return
        }
        do { try owned() } catch { return }
        guard let step = CFPreferencesCopyValue("onboarding" as CFString, identifier as CFString,
                                                kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? String
        else {
            print("DETAIL step-record-unavailable")
            return
        }
        print(step == expected ? "DETAIL step-record-expected" : "DETAIL step-record-different")
    }

    func onboarding(_ heading: String?, _ button: String, id: String? = "onboarding.primary") async throws {
        let increment = id == "onboarding.opacity"
        var detail = HeadingDetail()
        defer {
            if heading != nil {
                print("DETAIL", stage, "tagged", detail.tagged.rawValue, detail.field.rawValue,
                      "elsewhere", detail.elsewhere.rawValue, detail.otherField.rawValue)
            }
        }
        let (window, item) = try await wait {
            detail = HeadingDetail()
            let window = try focused(text("Welcome to Hotbar", "Boas-vindas ao Hotbar"))
            let nodes = try descendants(window)
            if let heading { try checkHeading(heading, in: nodes, window: window, detail: &detail) }
            if heading == text("Open at login", "Abrir ao iniciar a sessão") {
                let switches = nodes.filter {
                    [kAXCheckBoxRole, "AXSwitch"].contains(role($0)) && named($0, heading ?? "")
                }
                guard !switches.isEmpty else { throw Pending.loginMissing }
                let login = try one(switches)
                guard (get(login, kAXValueAttribute) as NSNumber?)?.intValue == 0 else { throw Stop.context }
            }
            let target = try id.flatMap { try identified(nodes, $0) }
            let matches = nodes.filter { element in
                if increment {
                    return (get(element, kAXIdentifierAttribute) as String?) == "onboarding.opacity"
                        && exactLabel(element, button)
                }
                return role(element) == kAXButtonRole && exactLabel(element, button)
            }
            guard !matches.isEmpty else {
                if let target, !increment, role(target) != kAXButtonRole { throw Pending.buttonRole }
                if target != nil { throw Pending.buttonLabel }
                if !increment, nodes.contains(where: { exactLabel($0, button) }) { throw Pending.buttonRole }
                throw Pending.buttonAbsent
            }
            let match = try one(matches)
            if let id, conflicts(match, id) { throw Pending.buttonIdentifier }
            if let target, !CFEqual(target, match) { throw Pending.buttonIdentifier }
            guard let available: Bool = get(match, kAXEnabledAttribute) else { throw Pending.enabledUnavailable }
            guard available else { throw Pending.buttonDisabled }
            return (window, match)
        }
        _ = try act(item, in: window, action: increment ? kAXIncrementAction : kAXPressAction)
        previousHeading = heading ?? "hotbar"
        print("PASS", stage, "action-delivered")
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
        try await onboarding(text("Shortcuts", "Atalhos"), skip, id: "onboarding.skip")
        stage = "page"
        try await onboarding(text("First page", "Primeira página"), skip, id: "onboarding.skip")
        stage = "icon"
        try await onboarding(icon, text("Tide", "Maré"), id: nil)
        stage = "icon-next"
        try await onboarding(icon, next)
        stage = "opacity"
        try await onboarding(look, text("Opacity", "Opacidade"), id: "onboarding.opacity")
        stage = "opacity-next"
        try await onboarding(look, next)
        stage = "placement"
        try await onboarding(placement, text("Screen center", "Centro da tela"), id: "onboarding.placement.screen_centre")
        stage = "close-policy"
        try await onboarding(placement, text("Closes on, Click away, recommended", "Fechar ao Clicar fora, sugerido"),
                             id: "onboarding.stayOpen.standard")
        stage = "placement-next"
        try await onboarding(placement, next)
        stage = "login-off"
        try await onboarding(text("Open at login", "Abrir ao iniciar a sessão"), next)
        stage = "done"
        try await onboarding(text("All set", "Tudo pronto"), text("Done", "Concluído"))
        stage = "setup-saved"
        try await wait {
            guard let windows: [AXUIElement] = get(root, kAXWindowsAttribute) else { throw Pending.windowList }
            guard windows.allSatisfy({ mine($0) }) else { throw Stop.identity }
            guard !windows.contains(where: { named($0, text("Welcome to Hotbar", "Boas-vindas ao Hotbar")) })
            else { throw Pending.setupStillOpen }
            guard CFPreferencesCopyValue("onboarding" as CFString, identifier as CFString,
                                         kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? String == "finished"
            else { throw Pending.setupNotSaved }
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
            let lists = try children(menu).filter { role($0) == kAXMenuRole }
            guard !lists.isEmpty else { throw Pending.menuList }
            let list = try one(lists)
            let items = try children(list).filter {
                role($0) == kAXMenuItemRole && named($0, text("Settings…", "Ajustes…"))
            }
            guard !items.isEmpty else { throw Pending.menuItem }
            return try one(items)
        }
        _ = try act(settings)
        stage = "general"
        try await general()
    }

    func general() async throws {
        try await wait {
            let window = try focused(text("General", "Geral"))
            let nodes = try descendants(window)
            let switches = nodes.filter {
                [kAXCheckBoxRole, "AXSwitch"].contains(role($0)) && named($0, text("Open at login", "Abrir ao iniciar a sessão"))
            }
            guard !switches.isEmpty else { throw Pending.loginMissing }
            let login = try one(switches)
            guard (get(login, kAXValueAttribute) as NSNumber?)?.intValue == 0 else { throw Stop.context }
            guard nodes.contains(where: { role($0) == kAXSliderRole && frame($0) != nil }) else { throw Pending.sliderMissing }
            guard nodes.contains(where: { role($0) == kAXButtonRole && named($0, text("Tide", "Maré")) })
            else { throw Pending.swatchMissing }
        }
        try owned()
    }
}
