import AppKit
import ApplicationServices

func print(_ items: Any..., separator: String = " ", terminator: String = "\n") {
    let text = items.map { "\($0)" }.joined(separator: separator) + terminator
    try? FileHandle.standardError.write(contentsOf: Data(text.utf8))
}

enum IdentityCheck: String, Error {
    case instances = "instances"
    case running = "running"
    case launched = "launched"
    case bundleID = "bundle-id"
    case bundleURL = "bundle-url"
    case executableURL = "executable-url"
    case axRoot = "ax-root"
    case processStart = "process-start"
    case code = "code"
    case elsewhere = "elsewhere"
}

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
        case installEnabled
    }

    let identifier = "app.hotbar.Hotbar"
    let app: NSRunningApplication
    let pid: pid_t
    let root: AXUIElement
    let portuguese: Bool
    private let location: URL
    private let confirm: () throws -> Void
    private(set) var stage = "bind" {
        didSet { print("STAGE", stage) }
    }
    private var previousHeading: String?
    private(set) static var failedIdentity: IdentityCheck?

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

    static func stopped(_ mode: String, _ reason: String) {
        print("STOP", mode, reason, NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "no-front")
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

    func present() throws {
        guard AXIsProcessTrusted() else { throw Stop.trust }
        let matches = NSRunningApplication.runningApplications(withBundleIdentifier: identifier)
        let executable = location.appending(path: "Contents/MacOS/Hotbar").path
        let checks: [(IdentityCheck, Bool)] = [
            (.instances, matches.count == 1 && matches.first?.processIdentifier == pid),
            (.running, !app.isTerminated),
            (.launched, app.isFinishedLaunching),
            (.bundleID, app.bundleIdentifier == identifier),
            (.bundleURL, app.bundleURL?.resolvingSymlinksInPath().path == location.path),
            (.executableURL, app.executableURL?.resolvingSymlinksInPath().path == executable),
            (.axRoot, mine(root)),
        ]
        if let failed = checks.first(where: { !$0.1 }) {
            Self.failedIdentity = failed.0
            throw Stop.identity
        }
        do {
            try confirm()
        } catch let check as IdentityCheck {
            Self.failedIdentity = check
            throw Stop.identity
        }
    }

    func owned() throws {
        try present()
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
        dump()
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

enum Modifier {
    case command, shift, option, control

    var code: CGKeyCode {
        switch self {
        case .command: 0x37
        case .shift: 0x38
        case .option: 0x3A
        case .control: 0x3B
        }
    }

    var flag: CGEventFlags {
        switch self {
        case .command: .maskCommand
        case .shift: .maskShift
        case .option: .maskAlternate
        case .control: .maskControl
        }
    }
}

struct Chord {
    let key: CGKeyCode
    let modifiers: [Modifier]
}

struct FixturePage {
    let chord: Chord
    let title: String
    let app: String
}

enum Fixture {
    static let file = "Quarterly notes.txt"
    static let toggle = Chord(key: 0x31, modifiers: [.shift, .option])
    static let unassigned = Chord(key: 0x15, modifiers: [.option, .command])
    static let numbers = FixturePage(chord: Chord(key: 0x14, modifiers: [.option, .command]), title: "Numbers", app: "Calculator")
    static let writing = FixturePage(chord: Chord(key: 0x13, modifiers: [.option, .command]), title: "Writing", app: "TextEdit")
    static let daily = FixturePage(chord: Chord(key: 0x12, modifiers: [.option, .command]), title: "Daily", app: "Notes")
    static let assigned = [toggle, daily.chord, writing.chord, numbers.chord]
    static let editor = URL(fileURLWithPath: "/System/Applications/TextEdit.app")
}

@MainActor
final class Input {
    private let source = CGEventSource(stateID: .hidSystemState)
    private(set) var pointer = CGEvent(source: nil)?.location ?? .zero

    init() throws {
        guard CGPreflightPostEventAccess() else { throw ReleaseControls.Stop.trust }
    }

    private func post(_ event: CGEvent?) throws {
        guard let event else { throw ReleaseControls.Stop.delivery }
        event.post(tap: .cghidEventTap)
    }

    private func modifier(_ modifier: Modifier, flags: CGEventFlags, down: Bool) throws {
        let event = CGEvent(keyboardEventSource: source, virtualKey: modifier.code, keyDown: down)
        event?.type = .flagsChanged
        event?.flags = flags
        try post(event)
    }

    func press(_ chord: Chord) async throws {
        var flags: CGEventFlags = []
        for item in chord.modifiers {
            flags.insert(item.flag)
            try modifier(item, flags: flags, down: true)
            try await Task.sleep(for: .milliseconds(20))
        }
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: chord.key, keyDown: down)
            event?.flags = flags
            try post(event)
            try await Task.sleep(for: .milliseconds(30))
        }
        for item in chord.modifiers.reversed() {
            flags.remove(item.flag)
            try modifier(item, flags: flags, down: false)
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    func mouse(_ type: CGEventType, at point: CGPoint) throws {
        try post(CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: .left))
        pointer = point
    }

    func click(_ point: CGPoint) async throws {
        try await glide(to: point, dragging: false)
        try mouse(.leftMouseDown, at: point)
        try await Task.sleep(for: .milliseconds(80))
        try mouse(.leftMouseUp, at: point)
    }

    func glide(to point: CGPoint, dragging: Bool, seconds: Double = 0.2) async throws {
        let start = pointer
        let steps = max(6, Int(seconds * 60))
        for step in 1...steps {
            let t = CGFloat(step) / CGFloat(steps)
            try mouse(dragging ? .leftMouseDragged : .mouseMoved,
                      at: CGPoint(x: start.x + (point.x - start.x) * t, y: start.y + (point.y - start.y) * t))
            try await Task.sleep(for: .milliseconds(16))
        }
    }
}

final class Received: @unchecked Sendable {
    private let lock = NSLock()
    private var url: URL?
    private var failures = 0

    func record(_ url: URL, _ error: (any Error)?) {
        lock.lock()
        defer { lock.unlock() }
        if error == nil && self.url == nil && failures == 0 { self.url = url } else { failures += 1 }
    }

    var copied: URL? {
        lock.lock()
        defer { lock.unlock() }
        return failures == 0 ? url : nil
    }

    var failed: Bool {
        lock.lock()
        defer { lock.unlock() }
        return failures > 0
    }
}

final class SourceView: NSView, NSDraggingSource {
    let file: URL
    private(set) var session: NSDraggingSession?
    private(set) var ended: NSDragOperation?
    private var armed = false

    init(frame: NSRect, file: URL) {
        self.file = file
        super.init(frame: frame)
    }

    required init?(coder: NSCoder) { nil }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        armed = session == nil && ended == nil
    }

    override func mouseDragged(with event: NSEvent) {
        guard armed else { return }
        armed = false
        let item = NSDraggingItem(pasteboardWriter: file as NSURL)
        item.setDraggingFrame(bounds.insetBy(dx: 50, dy: 40),
                              contents: NSImage(systemSymbolName: "doc", accessibilityDescription: nil))
        session = beginDraggingSession(with: [item], event: event, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? .copy : []
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        ended = operation
        self.session = nil
    }
}

final class TargetView: NSView {
    let folder: URL
    let received = Received()
    private let queue = OperationQueue()
    private(set) var drops = 0

    init(frame: NSRect, folder: URL) {
        self.folder = folder
        super.init(frame: frame)
        registerForDraggedTypes(NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) })
    }

    required init?(coder: NSCoder) { nil }

    private func promised(_ info: any NSDraggingInfo) -> Bool {
        drops == 0 && info.draggingSourceOperationMask.contains(.copy)
            && info.draggingPasteboard.canReadObject(forClasses: [NSFilePromiseReceiver.self], options: nil)
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        promised(sender) ? .copy : []
    }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        promised(sender) ? .copy : []
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        guard promised(sender),
              let items = sender.draggingPasteboard.readObjects(forClasses: [NSFilePromiseReceiver.self], options: nil)
                as? [NSFilePromiseReceiver], items.count == 1 else { return false }
        drops += 1
        let box = self.received
        items[0].receivePromisedFiles(atDestination: folder, options: [:], operationQueue: queue) { @Sendable url, error in
            box.record(url, error)
        }
        return true
    }
}

@MainActor
final class TrayRig {
    let source: NSPanel
    let target: NSPanel
    let sourceView: SourceView
    let targetView: TargetView

    init(folder: URL) throws {
        guard let screen = NSScreen.screens.first?.frame, screen.width > 900, screen.height > 600 else {
            throw ReleaseControls.Stop.unsupported
        }
        let size = NSSize(width: 180, height: 140)
        let bounds = NSRect(origin: .zero, size: size)
        sourceView = SourceView(frame: bounds, file: folder.appending(path: "source").appending(path: Fixture.file))
        targetView = TargetView(frame: bounds, folder: folder.appending(path: "out", directoryHint: .isDirectory))
        source = Self.panel(NSRect(origin: NSPoint(x: screen.minX + 40, y: screen.midY + 40), size: size), sourceView)
        target = Self.panel(NSRect(origin: NSPoint(x: screen.minX + 40, y: screen.midY - 40 - size.height), size: size),
                            targetView)
    }

    private static func panel(_ frame: NSRect, _ view: NSView) -> NSPanel {
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.isOpaque = true
        panel.backgroundColor = .darkGray
        panel.contentView = view
        return panel
    }

    func point(_ panel: NSPanel) -> CGPoint {
        let height = NSScreen.screens.first?.frame.height ?? 0
        return CGPoint(x: panel.frame.midX, y: height - panel.frame.midY)
    }
}

extension ReleaseControls {
    func until<T>(_ seconds: Int = 6, _ read: () throws -> T?) async throws -> T {
        let deadline = ContinuousClock.now.advanced(by: .seconds(seconds))
        var last: any Error = Stop.missing
        while ContinuousClock.now < deadline {
            try present()
            do {
                if let value = try read() { return value }
            } catch let reason as Pending {
                last = reason
            }
            try await Task.sleep(for: .milliseconds(60))
        }
        dump()
        throw last
    }

    func dump() {
        print("DUMP", stage, NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "none", app.isActive)
        for rect in panels() {
            print("DUMP panel", Int(rect.minX), Int(rect.minY), Int(rect.width), Int(rect.height))
        }
        guard let windows = try? windowNodes() else { return print("DUMP windows unavailable") }
        for nodes in windows {
            for node in nodes.prefix(60) {
                let fields = [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute].compactMap { key in
                    (get(node, key) as String?).map { String($0.prefix(48)) }
                }
                let box = frame(node).map { "\(Int($0.minX)),\(Int($0.minY)) \(Int($0.width))x\(Int($0.height))" } ?? "-"
                print("DUMP", role(node), enabled(node), fields.joined(separator: "|"), box)
            }
        }
    }

    func holds(_ seconds: Int, _ check: () throws -> Bool) async throws -> Bool {
        let deadline = ContinuousClock.now.advanced(by: .seconds(seconds))
        while ContinuousClock.now < deadline {
            try present()
            if try check() { return true }
            try await Task.sleep(for: .milliseconds(60))
        }
        return false
    }

    private func panels() -> [CGRect] { onScreen(pid) { $0 > 0 } }

    private func onScreen(_ owner: pid_t, _ layered: (Int) -> Bool) -> [CGRect] {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        return list.compactMap { info in
            guard (info[kCGWindowOwnerPID as String] as? Int32) == owner,
                  let layer = info[kCGWindowLayer as String] as? Int, layered(layer),
                  ((info[kCGWindowAlpha as String] as? Double) ?? 0) > 0.01,
                  let bounds = info[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: bounds as CFDictionary) else { return nil }
            return rect
        }
    }

    var shelfFrame: CGRect? { panels().first { $0.width >= 544 && $0.height > 80 } }
    var rowFrame: CGRect? { panels().first { $0.width == 544 && $0.height == 52 } }

    private func windowNodes() throws -> [[AXUIElement]] {
        try children(root).filter { role($0) == kAXWindowRole }.map { try [$0] + descendants($0, depth: 10) }
    }

    func shelfShows(_ page: FixturePage) throws -> Bool {
        for nodes in try windowNodes() {
            let titles = nodes.filter {
                role($0) == kAXPopUpButtonRole && (get($0, kAXDescriptionAttribute) as String?) == page.title
            }
            let tiles = nodes.filter {
                role($0) == kAXButtonRole && (get($0, kAXDescriptionAttribute) as String?) == page.app
            }
            if titles.count == 1 && !tiles.isEmpty { return true }
        }
        return false
    }

    func trayLabel() throws -> CGRect? {
        let labels = try windowNodes().flatMap { $0 }.filter {
            role($0) == kAXStaticTextRole && (get($0, kAXValueAttribute) as String?) == Fixture.file
        }
        return labels.count == 1 ? frame(labels[0]) : nil
    }

    func trayHolds(_ name: String) throws -> Bool {
        try windowNodes().contains { nodes in
            nodes.contains { role($0) == kAXStaticTextRole && (get($0, kAXValueAttribute) as String?) == name }
        }
    }

    func established() async throws {
        stage = "established"
        try await Task.sleep(for: .milliseconds(800))
        try owned()
        guard let windows: [AXUIElement] = get(root, kAXWindowsAttribute) else { throw Stop.missing }
        guard windows.allSatisfy({ mine($0) }) else { throw Stop.identity }
        guard !windows.contains(where: { named($0, text("Welcome to Hotbar", "Boas-vindas ao Hotbar")) }),
              preference("onboarding") as? String == "finished", shelfFrame == nil else { throw Stop.context }
    }

    private func inFocus(_ title: String) -> Bool {
        app.isActive && (try? focused(title)) != nil
    }

    func refocus(_ input: Input) async throws {
        let title = text("General", "Geral")
        let settled = try await holds(2) { inFocus(title) }
        if settled { return }
        let windows = try children(root).filter {
            role($0) == kAXWindowRole && (get($0, kAXTitleAttribute) as String?) == title
        }
        let window = try one(windows)
        let fronted = AXUIElementSetAttributeValue(root, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        let raised = AXUIElementPerformAction(window, kAXRaiseAction as CFString)
        print("DETAIL", stage, "raised", fronted.rawValue, raised.rawValue)
        let lifted = try await holds(2) { inFocus(title) }
        if lifted { return }
        guard let box = frame(window) else { throw Stop.focus }
        try await input.click(CGPoint(x: box.midX, y: box.minY + 6))
        print("DETAIL", stage, "clicked")
        let clicked = try await holds(3) { inFocus(title) }
        guard clicked else { throw Stop.focus }
    }

    private func fronts(_ other: NSRunningApplication) -> Bool {
        NSWorkspace.shared.frontmostApplication?.processIdentifier == other.processIdentifier && !app.isActive
    }

    func bringForward(_ other: NSRunningApplication, _ input: Input) async throws {
        let launched = try await holds(4) { fronts(other) }
        if launched { return }
        let element = AXUIElementCreateApplication(other.processIdentifier)
        let fronted = AXUIElementSetAttributeValue(element, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        print("DETAIL", stage, "raised", fronted.rawValue)
        let raised = try await holds(3) { fronts(other) }
        if raised { return }
        let windows = onScreen(other.processIdentifier) { $0 == 0 }.filter { $0.width > 120 && $0.height > 80 }
        guard let box = windows.first else { throw Stop.focus }
        try await input.click(CGPoint(x: box.midX, y: box.minY + 6))
        print("DETAIL", stage, "clicked")
        let clicked = try await holds(4) { fronts(other) }
        guard clicked else { throw Stop.focus }
    }

    func openPage(_ page: FixturePage, with chord: Chord, input: Input) async throws {
        stage = "page-" + page.title
        try present()
        guard shelfFrame == nil else { throw Stop.context }
        try await input.press(chord)
        _ = try await until { try shelfShows(page) ? () : nil }
        try await closeShelf(input)
        print("PASS", stage)
    }

    func closeShelf(_ input: Input) async throws {
        if shelfFrame != nil { try await input.press(Fixture.toggle) }
        _ = try await until { shelfFrame == nil && rowFrame == nil ? () : nil }
    }

    func ignores(_ chord: Chord, input: Input) async throws {
        stage = "ignored"
        try present()
        guard shelfFrame == nil else { throw Stop.context }
        try await input.press(chord)
        try await Task.sleep(for: .milliseconds(1200))
        try present()
        guard shelfFrame == nil else { throw Stop.saved }
        print("PASS", stage)
    }

    func park(_ rig: TrayRig, _ input: Input) async throws {
        stage = "park"
        try present()
        guard shelfFrame == nil, rowFrame == nil, try !trayHolds(Fixture.file) else { throw Stop.context }
        rig.source.orderFrontRegardless()
        try await Task.sleep(for: .milliseconds(400))
        let start = rig.point(rig.source)
        try await input.glide(to: start, dragging: false)
        try input.mouse(.leftMouseDown, at: start)
        var holding = true
        defer {
            if holding { try? input.mouse(.leftMouseUp, at: input.pointer) }
        }
        try await Task.sleep(for: .milliseconds(200))
        try await input.glide(to: CGPoint(x: start.x + 40, y: start.y), dragging: true)
        try await Task.sleep(for: .milliseconds(200))
        stage = "park-session"
        _ = try await until(2) { rig.sourceView.session != nil ? () : nil }
        stage = "park-shelf"
        try await input.press(Fixture.toggle)
        let shelf = try await until { shelfFrame }
        try await input.glide(to: CGPoint(x: shelf.midX, y: shelf.midY), dragging: true, seconds: 0.3)
        stage = "park-row"
        let row = try await until { rowFrame }
        try await input.glide(to: CGPoint(x: row.minX + row.width * 0.3, y: row.midY), dragging: true, seconds: 0.2)
        try await Task.sleep(for: .milliseconds(300))
        try input.mouse(.leftMouseUp, at: input.pointer)
        holding = false
        stage = "park-held"
        _ = try await until { try trayHolds(Fixture.file) ? () : nil }
        _ = try await until { rig.sourceView.ended == .copy ? () : nil }
        stage = "park-hide"
        try await closeShelf(input)
        rig.source.orderOut(nil)
        print("PASS", stage)
    }

    func copyOut(_ rig: TrayRig, _ input: Input) async throws {
        stage = "copy"
        try present()
        guard shelfFrame == nil, rowFrame == nil, rig.targetView.drops == 0 else { throw Stop.context }
        rig.target.orderFrontRegardless()
        try await Task.sleep(for: .milliseconds(400))
        try await input.press(Fixture.toggle)
        _ = try await until { shelfFrame }
        let row = try await until { rowFrame }
        stage = "copy-held"
        _ = try await until { try trayHolds(Fixture.file) ? () : nil }
        let label = try await until { try trayLabel() }
        let start = CGPoint(x: label.minX - 15, y: label.midY)
        guard row.insetBy(dx: 4, dy: 4).contains(start) else { throw Stop.unsupported }
        let end = rig.point(rig.target)
        try await input.glide(to: start, dragging: false)
        try input.mouse(.leftMouseDown, at: start)
        var holding = true
        defer {
            if holding { try? input.mouse(.leftMouseUp, at: input.pointer) }
        }
        try await Task.sleep(for: .milliseconds(150))
        try await input.glide(to: CGPoint(x: start.x + 30, y: start.y), dragging: true, seconds: 0.1)
        try await input.glide(to: end, dragging: true, seconds: 0.4)
        try await Task.sleep(for: .milliseconds(300))
        try input.mouse(.leftMouseUp, at: end)
        holding = false
        stage = "copy-written"
        let copied = try await until(10) { rig.targetView.received.failed ? nil : rig.targetView.received.copied }
        guard rig.targetView.drops == 1, copied.lastPathComponent == Fixture.file else { throw Stop.saved }
        stage = "copy-cleared"
        _ = try await until { try rowFrame == nil && !trayHolds(Fixture.file) ? () : nil }
        try await closeShelf(input)
        rig.target.orderOut(nil)
        print("PASS", stage)
    }

    func companion(_ input: Input) async throws -> NSRunningApplication {
        stage = "companion"
        try present()
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        let editor = try await NSWorkspace.shared.openApplication(at: Fixture.editor, configuration: configuration)
        try await bringForward(editor, input)
        try await ignores(Fixture.unassigned, input: input)
        try await openPage(Fixture.writing, with: Fixture.toggle, input: input)
        guard fronts(editor) else { throw Stop.focus }
        return editor
    }
}
