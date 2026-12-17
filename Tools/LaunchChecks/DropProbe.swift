import AppKit
import ApplicationServices
import SwiftUI
import UniformTypeIdentifiers
import WebKit

struct DropResult: Encodable {
    let target: String
    var prepared = false
    var surface: String?
    var launched = false
    var parked = false
    var released = false
    var copied = false
    var identical = false
    var seen = false
    var survived = false
    var tray = "unknown"
    var details: [String] = []
    var stage = ""
    var error: String?
}

final class Notes: @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [String] = []

    func add(_ line: String) {
        lock.lock()
        defer { lock.unlock() }
        if lines.count < 400 { lines.append(String(line.prefix(600))) }
        Swift.print("DETAIL", line.prefix(600))
    }

    var all: [String] {
        lock.lock()
        defer { lock.unlock() }
        return lines
    }
}

struct Foreign {
    let app: NSRunningApplication
    let root: AXUIElement

    init(_ app: NSRunningApplication) {
        self.app = app
        root = AXUIElementCreateApplication(app.processIdentifier)
    }

    func get<T>(_ element: AXUIElement, _ key: String) -> T? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success else { return nil }
        return value as? T
    }

    func role(_ element: AXUIElement) -> String { get(element, kAXRoleAttribute) ?? "" }

    func children(_ element: AXUIElement) -> [AXUIElement] { get(element, kAXChildrenAttribute) ?? [] }

    func windows() -> [AXUIElement] { get(root, kAXWindowsAttribute) ?? [] }

    func all(_ element: AXUIElement, depth: Int = 40, budget: Int = 5000) -> [AXUIElement] {
        var found: [AXUIElement] = []
        var queue: [(AXUIElement, Int)] = [(element, 0)]
        while !queue.isEmpty, found.count < budget {
            let (node, level) = queue.removeFirst()
            found.append(node)
            if level < depth { queue += children(node).map { ($0, level + 1) } }
        }
        return found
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

    func strings(_ node: AXUIElement) -> [String] {
        [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute, kAXHelpAttribute, kAXRoleDescriptionAttribute]
            .compactMap { get(node, $0) as String? }
    }

    func describe(_ node: AXUIElement) -> String {
        let box = frame(node).map { "\(Int($0.minX)),\(Int($0.minY)) \(Int($0.width))x\(Int($0.height))" } ?? "-"
        let subrole: String = get(node, kAXSubroleAttribute) ?? ""
        let enabled = (get(node, kAXEnabledAttribute) as Bool?).map { $0 ? "on" : "off" } ?? "?"
        let labels = strings(node).map { String($0.prefix(60)).replacingOccurrences(of: "\n", with: " ") }
        return "\(role(node))/\(subrole) \(enabled) [\(labels.joined(separator: "|"))] \(box)"
    }

    func dump(_ tag: String, _ notes: Notes) {
        let list = windows()
        notes.add("\(tag) \(app.bundleIdentifier ?? "?") windows=\(list.count) active=\(app.isActive)")
        for window in list {
            for node in all(window, budget: 160) {
                notes.add("\(tag) \(describe(node))")
            }
        }
    }

    func press(_ element: AXUIElement) -> Bool {
        AXUIElementPerformAction(element, kAXPressAction as CFString) == .success
    }

    func menuItem(_ menu: String, _ item: String) -> AXUIElement? {
        guard let bar: AXUIElement = get(root, kAXMenuBarAttribute) else { return nil }
        for top in children(bar) where role(top) == kAXMenuBarItemRole && (get(top, kAXTitleAttribute) as String?) == menu {
            for list in children(top) where role(list) == kAXMenuRole {
                for entry in children(list) where (get(entry, kAXTitleAttribute) as String?) == item {
                    return entry
                }
            }
        }
        return nil
    }

    func button(_ titles: [String]) -> AXUIElement? {
        for window in windows() {
            for node in all(window, budget: 600) where role(node) == kAXButtonRole {
                if let title: String = get(node, kAXTitleAttribute), titles.contains(title),
                   (get(node, kAXEnabledAttribute) as Bool?) == true {
                    return node
                }
            }
        }
        return nil
    }

    func surface(_ roles: [String]) -> (AXUIElement, CGRect, String)? {
        var best: (AXUIElement, CGRect, Int)?
        for window in windows() {
            for node in all(window) {
                guard let rank = roles.firstIndex(of: role(node)), let box = frame(node),
                      box.width >= 120, box.height >= 20 else { continue }
                if let current = best {
                    let area = box.width * box.height
                    let bestArea = current.1.width * current.1.height
                    if rank > current.2 || (rank == current.2 && area <= bestArea) { continue }
                }
                best = (node, box, rank)
            }
        }
        guard let best else { return nil }
        return (best.0, best.1, describe(best.0))
    }

    func seen(_ markers: [String]) -> String? {
        for window in windows() {
            for node in all(window) {
                for text in strings(node) {
                    if let marker = markers.first(where: { text.contains($0) }) {
                        return "\(marker) in \(describe(node))"
                    }
                }
            }
        }
        return nil
    }

    func place(_ window: AXUIElement, at origin: CGPoint) {
        var point = origin
        if let value = AXValueCreate(.cgPoint, &point) {
            _ = AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, value)
        }
    }

    func resize(_ window: AXUIElement, to size: CGSize) {
        var target = size
        if let value = AXValueCreate(.cgSize, &target) {
            _ = AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, value)
        }
    }
}

@MainActor
final class AppTarget {
    let foreign: Foreign
    let roles: [String]
    let notes: Notes

    init(_ app: NSRunningApplication, roles: [String], notes: Notes) {
        foreign = Foreign(app)
        self.roles = roles
        self.notes = notes
    }

    var screen: CGRect { NSScreen.screens.first?.frame ?? .zero }

    func arrange() async {
        guard let found = foreign.surface(roles) else { return }
        let node = found.0
        guard let window: AXUIElement = foreign.get(node, kAXWindowAttribute) else { return }
        foreign.place(window, at: CGPoint(x: 20, y: screen.height / 2 + 10))
        try? await Task.sleep(for: .milliseconds(500))
        if let box = foreign.frame(node), box.maxY > screen.height - 30, let frame = foreign.frame(window) {
            foreign.place(window, at: CGPoint(x: frame.minX, y: max(40, frame.minY - (box.maxY - screen.height + 60))))
            try? await Task.sleep(for: .milliseconds(500))
        }
        _ = AXUIElementPerformAction(window, kAXRaiseAction as CFString)
        try? await Task.sleep(for: .milliseconds(300))
        if let frame = foreign.frame(window) {
            notes.add("arranged window \(Int(frame.minX)),\(Int(frame.minY)) \(Int(frame.width))x\(Int(frame.height))")
        }
    }

    func point() -> CGPoint? {
        guard let found = foreign.surface(roles) else { return nil }
        let box = found.1
        notes.add("surface \(found.2)")
        let visible = box.intersection(CGRect(x: 0, y: 30, width: screen.width, height: screen.height - 40))
        guard !visible.isNull, visible.width > 40, visible.height > 16 else { return nil }
        return CGPoint(x: visible.midX, y: visible.midY)
    }
}

final class ProviderModel: @unchecked Sendable {
    let folder: URL
    let notes: Notes
    private let lock = NSLock()
    private var landed: URL?
    private(set) var drops = 0

    init(folder: URL, notes: Notes) {
        self.folder = folder
        self.notes = notes
    }

    var copied: URL? {
        lock.lock()
        defer { lock.unlock() }
        return landed
    }

    func receive(_ providers: [NSItemProvider]) -> Bool {
        lock.lock()
        drops += 1
        lock.unlock()
        notes.add("provider drop count=\(providers.count)")
        guard let provider = providers.first else { return false }
        let types = provider.registeredTypeIdentifiers
        notes.add("provider types \(types.joined(separator: ",")) name=\(provider.suggestedName ?? "-")")
        let preferred = types.first { UTType($0)?.conforms(to: .data) == true && UTType($0) != .fileURL } ?? types.first
        guard let type = preferred else { return false }
        let folder = self.folder
        let notes = self.notes
        let suggested = provider.suggestedName
        _ = provider.loadFileRepresentation(forTypeIdentifier: type) { [weak self] url, error in
            notes.add("provider load \(type) thread-main=\(Thread.isMainThread) url=\(url?.lastPathComponent ?? "-") error=\(error.map { String(describing: $0) } ?? "-")")
            guard let url else { return }
            let name = suggested.map { $0.hasSuffix(".txt") ? $0 : $0 + ".txt" } ?? url.lastPathComponent
            let target = folder.appending(path: name)
            do {
                try FileManager.default.copyItem(at: url, to: target)
                self?.record(target)
            } catch {
                notes.add("provider copy failed \(error)")
            }
        }
        return true
    }

    private func record(_ url: URL) {
        lock.lock()
        defer { lock.unlock() }
        if landed == nil { landed = url }
    }
}

struct ProviderView: View {
    let model: ProviderModel

    var body: some View {
        Rectangle()
            .fill(Color(white: 0.35))
            .onDrop(of: [UTType.item], isTargeted: nil) { providers in model.receive(providers) }
    }
}

@MainActor
final class WebDrop: NSObject, WKScriptMessageHandler {
    let view: WKWebView
    let folder: URL
    let notes: Notes
    let attachments: Bool
    private(set) var ready = false
    private(set) var copied: URL?
    private(set) var seen = false

    static let zone = """
    <!doctype html><html><head><meta charset="utf-8"><style>html,body{margin:0;height:100%;background:#595959;color:#fff}
    #zone{position:absolute;inset:0;font:13px -apple-system}</style></head><body><div id="zone"></div><script>
    const post = (o) => webkit.messageHandlers.drop.postMessage(o);
    const zone = document.getElementById('zone');
    let entered = false;
    for (const name of ['dragenter', 'dragover']) zone.addEventListener(name, (e) => {
      e.preventDefault(); e.dataTransfer.dropEffect = 'copy';
      if (!entered) { entered = true; post({event: 'enter', types: [...e.dataTransfer.types]}); }
    });
    zone.addEventListener('drop', async (e) => {
      e.preventDefault();
      const files = [];
      for (const file of e.dataTransfer.files) files.push({name: file.name, size: file.size, text: await file.text()});
      post({event: 'drop', types: [...e.dataTransfer.types], files});
    });
    post({event: 'ready'});
    </script></body></html>
    """

    static let compose = """
    <!doctype html><html><head><meta charset="utf-8"><style>html,body{margin:0;height:100%;background:#595959;color:#fff}
    #body{position:absolute;inset:0;font:13px -apple-system;outline:none}</style></head><body>
    <div id="body" contenteditable="true">Compose</div><script>
    const post = (o) => webkit.messageHandlers.drop.postMessage(o);
    const area = document.getElementById('body');
    area.addEventListener('dragenter', (e) => post({event: 'enter', types: [...e.dataTransfer.types]}), {once: true});
    area.addEventListener('drop', (e) => post({event: 'dropped', types: [...e.dataTransfer.types], files: e.dataTransfer.files.length}));
    new MutationObserver(() => {
      const found = [...document.querySelectorAll('attachment, img, a')].map((n) => ({tag: n.tagName, title: n.getAttribute('title') || n.getAttribute('src') || n.getAttribute('href') || '', type: n.getAttribute('type') || ''}));
      post({event: 'mutation', found, text: area.innerText.slice(0, 200)});
    }).observe(area, {childList: true, subtree: true, characterData: true});
    post({event: 'ready'});
    </script></body></html>
    """

    init(frame: NSRect, folder: URL, notes: Notes, attachments: Bool) {
        let configuration = WKWebViewConfiguration()
        let controller = WKUserContentController()
        configuration.userContentController = controller
        if attachments {
            let preferences = configuration.preferences
            let setter = NSSelectorFromString("_setAttachmentElementEnabled:")
            if preferences.responds(to: setter) {
                preferences.setValue(true, forKey: "attachmentElementEnabled")
                notes.add("webkit attachment element enabled=\(String(describing: preferences.value(forKey: "attachmentElementEnabled")))")
            } else {
                notes.add("webkit attachment element setting unavailable")
            }
        }
        view = WKWebView(frame: frame, configuration: configuration)
        self.folder = folder
        self.notes = notes
        self.attachments = attachments
        super.init()
        controller.add(self, name: "drop")
        view.loadHTMLString(attachments ? Self.compose : Self.zone, baseURL: nil)
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let event = body["event"] as? String else { return }
        if event == "ready" {
            ready = true
            notes.add("webkit ready")
            return
        }
        if let files = body["files"] as? [[String: Any]] {
            for file in files {
                let name = file["name"] as? String ?? "-"
                let text = file["text"] as? String ?? ""
                notes.add("webkit \(event) file \(name) size=\(String(describing: file["size"]))")
                if copied == nil, name == Fixture.file {
                    let target = folder.appending(path: name)
                    if (try? Data(text.utf8).write(to: target, options: .withoutOverwriting)) != nil { copied = target }
                }
            }
        }
        if let found = body["found"] as? [[String: Any]], !found.isEmpty {
            seen = seen || found.contains { ($0["title"] as? String ?? "").contains("Quarterly") }
        }
        let summary = body.filter { $0.key != "files" }.map { "\($0.key)=\(String(describing: $0.value).prefix(300))" }
        notes.add("webkit \(event) \(summary.sorted().joined(separator: " "))")
    }

}

@MainActor
final class Rig {
    let panel: NSPanel
    let notes: Notes
    var receiver: TargetView?
    var provider: ProviderModel?
    var web: WebDrop?

    init(kind: String, folder: URL, notes: Notes) throws {
        guard let screen = NSScreen.screens.first?.frame, screen.width > 900, screen.height > 600 else {
            throw ReleaseControls.Stop.unsupported
        }
        self.notes = notes
        let size = NSSize(width: 260, height: 180)
        let bounds = NSRect(origin: .zero, size: size)
        let out = folder.appending(path: "out", directoryHint: .isDirectory)
        let view: NSView
        switch kind {
        case "receiver":
            let target = TargetView(frame: bounds, folder: out)
            receiver = target
            view = target
        case "provider":
            let model = ProviderModel(folder: out, notes: notes)
            provider = model
            view = NSHostingView(rootView: ProviderView(model: model))
            view.frame = bounds
        case "webkit", "webkit-attach":
            let drop = WebDrop(frame: bounds, folder: out, notes: notes, attachments: kind == "webkit-attach")
            web = drop
            view = drop.view
        default:
            throw ReleaseControls.Stop.unsupported
        }
        panel = NSPanel(contentRect: NSRect(origin: NSPoint(x: screen.minX + 40, y: screen.midY - 40 - size.height), size: size),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.isOpaque = true
        panel.backgroundColor = .darkGray
        panel.contentView = view
    }

    var point: CGPoint {
        let height = NSScreen.screens.first?.frame.height ?? 0
        return CGPoint(x: panel.frame.midX, y: height - panel.frame.midY)
    }

    var copied: URL? {
        if let receiver { return receiver.received.copied }
        if let provider { return provider.copied }
        return web?.copied
    }
}

extension ReleaseControls {
    func finderWindow(_ folder: URL) async throws -> AXUIElement {
        guard NSWorkspace.shared.open(folder) else { throw Stop.launch }
        let deadline = ContinuousClock.now.advanced(by: .seconds(10))
        while ContinuousClock.now < deadline {
            if let finder = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first {
                let element = AXUIElementCreateApplication(finder.processIdentifier)
                let windows: [AXUIElement] = get(element, kAXWindowsAttribute) ?? []
                let named = windows.filter { (get($0, kAXTitleAttribute) as String?) == folder.lastPathComponent }
                if named.count == 1 { return named[0] }
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw Stop.missing
    }

    func placeFinder(_ window: AXUIElement) async throws -> CGRect {
        var origin = CGPoint(x: 0, y: 530)
        var size = CGSize(width: 1024, height: 175)
        if let value = AXValueCreate(.cgPoint, &origin) {
            _ = AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, value)
        }
        if let value = AXValueCreate(.cgSize, &size) {
            _ = AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, value)
        }
        try await Task.sleep(for: .milliseconds(500))
        guard let box = frame(window) else { throw Stop.missing }
        return box
    }

    func dragOut(to end: CGPoint, _ input: Input) async throws {
        try await input.press(Fixture.toggle)
        _ = try await until { shelfFrame }
        let row = try await until { rowFrame }
        _ = try await until { try trayHolds(Fixture.file) ? () : nil }
        let label = try await until { try trayLabel() }
        let start = CGPoint(x: label.minX - 15, y: label.midY)
        guard row.insetBy(dx: 4, dy: 4).contains(start) else { throw Stop.unsupported }
        try await input.glide(to: start, dragging: false)
        try input.mouse(.leftMouseDown, at: start)
        var holding = true
        defer {
            if holding { try? input.mouse(.leftMouseUp, at: input.pointer) }
        }
        try await Task.sleep(for: .milliseconds(150))
        try await input.glide(to: CGPoint(x: start.x + 30, y: start.y), dragging: true, seconds: 0.1)
        try await input.glide(to: end, dragging: true, seconds: 0.5)
        try await input.glide(to: CGPoint(x: end.x + 6, y: end.y + 4), dragging: true, seconds: 0.3)
        try await input.glide(to: end, dragging: true, seconds: 0.2)
        try await Task.sleep(for: .milliseconds(400))
        try input.mouse(.leftMouseUp, at: end)
        holding = false
    }

    func trayState(_ input: Input) async -> String {
        do {
            if shelfFrame == nil { try await input.press(Fixture.toggle) }
            _ = try await until(4) { shelfFrame }
            let held = try await holds(2) { try trayHolds(Fixture.file) }
            try await closeShelf(input)
            return held ? "held" : "empty"
        } catch {
            return "unknown \(error)"
        }
    }
}

@main @MainActor
enum DropProbe {
    static let markers = [Fixture.file, "Quarterly notes", "Hotbar tray control 000"]

    static func main() {
        _ = NSApplication.shared.setActivationPolicy(.accessory)
        Task { @MainActor in
            exit(await run())
        }
        NSApplication.shared.run()
    }

    static func same(_ copy: URL?, _ source: URL) -> Bool {
        guard let copy, let left = try? Data(contentsOf: copy), let right = try? Data(contentsOf: source) else { return false }
        return !left.isEmpty && left == right
    }

    static func landed(_ rig: Rig?, _ kind: String, _ folder: URL) -> URL? {
        if let rig { return rig.copied }
        guard kind == "finder" else { return nil }
        let file = folder.appending(path: "drop-" + folder.lastPathComponent).appending(path: Fixture.file)
        return FileManager.default.fileExists(atPath: file.path) ? file : nil
    }

    static func shoot(_ evidence: URL, _ name: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        process.arguments = ["-x", evidence.appending(path: name + ".png").path]
        try? process.run()
        process.waitUntilExit()
    }

    static func running(_ identifier: String, within seconds: Int) async -> NSRunningApplication? {
        let deadline = ContinuousClock.now.advanced(by: .seconds(seconds))
        while ContinuousClock.now < deadline {
            if let app = NSRunningApplication.runningApplications(withBundleIdentifier: identifier).first,
               app.isFinishedLaunching {
                return app
            }
            try? await Task.sleep(for: .milliseconds(200))
        }
        return nil
    }

    static func windows(_ foreign: Foreign, within seconds: Int) async {
        let deadline = ContinuousClock.now.advanced(by: .seconds(seconds))
        while ContinuousClock.now < deadline, foreign.windows().isEmpty {
            try? await Task.sleep(for: .milliseconds(200))
        }
    }

    static func prepareTextEdit(_ folder: URL, _ notes: Notes) async throws -> AppTarget? {
        let document = folder.appending(path: "Drop target.rtfd", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: document, withIntermediateDirectories: true)
        try Data("{\\rtf1\\ansi\\deff0 {\\fonttbl {\\f0 Helvetica;}}\\f0\\fs24 Drop target\\par}".utf8)
            .write(to: document.appending(path: "TXT.rtf"))
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        let editor = URL(fileURLWithPath: "/System/Applications/TextEdit.app")
        let app = try await NSWorkspace.shared.open([document], withApplicationAt: editor, configuration: configuration)
        let foreign = Foreign(app)
        await windows(foreign, within: 15)
        try await Task.sleep(for: .seconds(2))
        foreign.dump("textedit-open", notes)
        let target = AppTarget(app, roles: [kAXTextAreaRole], notes: notes)
        return foreign.surface(target.roles) == nil ? nil : target
    }

    static func prepareMail(_ evidence: URL, _ label: String, _ notes: Notes) async -> AppTarget? {
        let link = URL(string: "mailto:drop-check@example.invalid?subject=Hotbar%20drop%20check")!
        notes.add("mail mailto opened=\(NSWorkspace.shared.open(link))")
        guard let app = await running("com.apple.mail", within: 25) else {
            notes.add("mail not running")
            return nil
        }
        let foreign = Foreign(app)
        await windows(foreign, within: 20)
        try? await Task.sleep(for: .seconds(4))
        foreign.dump("mail-open", notes)
        shoot(evidence, label + "-mail-open")
        let roles = ["AXWebArea", kAXTextAreaRole]
        if foreign.surface(roles) == nil, let item = foreign.menuItem("File", "New Message") {
            let enabled = (foreign.get(item, kAXEnabledAttribute) as Bool?) == true
            notes.add("mail New Message enabled=\(enabled) pressed=\(enabled && foreign.press(item))")
            try? await Task.sleep(for: .seconds(4))
            foreign.dump("mail-new", notes)
            shoot(evidence, label + "-mail-new")
        }
        let target = AppTarget(app, roles: roles, notes: notes)
        return foreign.surface(roles) == nil ? nil : target
    }

    static func prepareMessages(_ evidence: URL, _ label: String, _ notes: Notes) async -> AppTarget? {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        let location = URL(fileURLWithPath: "/System/Applications/Messages.app")
        guard let app = try? await NSWorkspace.shared.openApplication(at: location, configuration: configuration) else {
            notes.add("messages launch failed")
            return nil
        }
        let foreign = Foreign(app)
        await windows(foreign, within: 20)
        try? await Task.sleep(for: .seconds(5))
        foreign.dump("messages-open", notes)
        shoot(evidence, label + "-messages-open")
        let roles = [kAXTextAreaRole, "AXWebArea"]
        if foreign.surface(roles) == nil {
            if let dismiss = foreign.button(["Not Now", "Cancel", "Later", "Skip"]) {
                notes.add("messages dismiss \(foreign.describe(dismiss)) pressed=\(foreign.press(dismiss))")
                try? await Task.sleep(for: .seconds(3))
                foreign.dump("messages-dismissed", notes)
            }
            if foreign.surface(roles) == nil, let item = foreign.menuItem("File", "New Message") {
                let enabled = (foreign.get(item, kAXEnabledAttribute) as Bool?) == true
                notes.add("messages New Message enabled=\(enabled) pressed=\(enabled && foreign.press(item))")
                try? await Task.sleep(for: .seconds(4))
                foreign.dump("messages-new", notes)
            }
            shoot(evidence, label + "-messages-new")
        }
        let target = AppTarget(app, roles: roles, notes: notes)
        return foreign.surface(roles) == nil ? nil : target
    }

    static func run() async -> Int32 {
        let arguments = CommandLine.arguments
        let targets = ["finder", "receiver", "provider", "webkit", "webkit-attach", "textedit", "mail", "messages"]
        guard arguments.count == 5, targets.contains(arguments[3]) else { return 64 }
        let location = URL(fileURLWithPath: arguments[1], isDirectory: true)
        let folder = URL(fileURLWithPath: arguments[2], isDirectory: true)
        let kind = arguments[3]
        let evidence = URL(fileURLWithPath: arguments[4], isDirectory: true)
        let label = folder.lastPathComponent
        let source = folder.appending(path: "source").appending(path: Fixture.file)
        let notes = Notes()
        var result = DropResult(target: kind)
        var hotbar: NSRunningApplication?
        var controls: ReleaseControls?
        var finder: AXUIElement?
        var rig: Rig?
        var external: AppTarget?
        do {
            switch kind {
            case "textedit": external = try await prepareTextEdit(folder, notes)
            case "mail": external = await prepareMail(evidence, label, notes)
            case "messages": external = await prepareMessages(evidence, label, notes)
            default: break
            }
            if ["textedit", "mail", "messages"].contains(kind) {
                guard let external else { throw ReleaseControls.Stop.missing }
                await external.arrange()
                guard external.point() != nil else { throw ReleaseControls.Stop.missing }
            }
            if ["receiver", "provider", "webkit", "webkit-attach"].contains(kind) {
                let made = try Rig(kind: kind, folder: folder, notes: notes)
                rig = made
                if let web = made.web {
                    made.panel.orderFrontRegardless()
                    let deadline = ContinuousClock.now.advanced(by: .seconds(15))
                    while !web.ready, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(100)) }
                    made.panel.orderOut(nil)
                    guard web.ready else { throw ReleaseControls.Stop.launch }
                }
            }
            result.prepared = true
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            let app = try await NSWorkspace.shared.openApplication(at: location, configuration: configuration)
            hotbar = app
            let deadline = ContinuousClock.now.advanced(by: .seconds(15))
            while !app.isFinishedLaunching || !app.isActive {
                guard !app.isTerminated, ContinuousClock.now < deadline else { throw ReleaseControls.Stop.launch }
                try await Task.sleep(for: .milliseconds(60))
            }
            try await Task.sleep(for: .milliseconds(800))
            result.launched = true
            let ui = try ReleaseControls(app: app, location: location, portuguese: false) {}
            controls = ui
            let input = try Input()
            let tray = try TrayRig(folder: folder)
            try await ui.park(tray, input)
            result.parked = true
            let end: CGPoint
            if let rig {
                rig.panel.orderFrontRegardless()
                try await Task.sleep(for: .milliseconds(500))
                end = rig.point
            } else if let external {
                guard let point = external.point() else { throw ReleaseControls.Stop.missing }
                result.surface = external.foreign.surface(external.roles)?.2
                end = point
            } else {
                let destination = folder.appending(path: "drop-" + label, directoryHint: .isDirectory)
                let window = try await ui.finderWindow(destination)
                let box = try await ui.placeFinder(window)
                finder = window
                end = CGPoint(x: box.midX, y: min(box.maxY, 700) - 30)
            }
            notes.add("drop point \(Int(end.x)),\(Int(end.y))")
            shoot(evidence, label + "-prepared")
            try await ui.dragOut(to: end, input)
            result.released = true
            let waited = ContinuousClock.now.advanced(by: .seconds(12))
            while ContinuousClock.now < waited, !app.isTerminated {
                if same(landed(rig, kind, folder), source) { break }
                if let external, external.foreign.seen(markers) != nil { break }
                try await Task.sleep(for: .milliseconds(150))
            }
            try await Task.sleep(for: .seconds(3))
            result.copied = landed(rig, kind, folder) != nil
            result.identical = same(landed(rig, kind, folder), source)
            if let external {
                if let found = external.foreign.seen(markers) {
                    result.seen = true
                    notes.add("seen \(found)")
                }
                if let area = external.foreign.surface([kAXTextAreaRole])?.0,
                   let text: String = external.foreign.get(area, kAXValueAttribute) {
                    notes.add("text area length=\(text.count) attachment=\(text.contains("\u{FFFC}"))")
                    result.seen = result.seen || text.contains("\u{FFFC}")
                }
                external.foreign.dump("after", notes)
            }
            if let web = rig?.web { result.seen = web.seen }
            shoot(evidence, label + "-dropped")
            if !app.isTerminated { result.tray = await ui.trayState(input) }
        } catch {
            result.error = String(describing: error)
        }
        result.stage = controls?.stage ?? (result.prepared ? "launch" : "prepare")
        if let app = hotbar {
            result.survived = !app.isTerminated && NSRunningApplication(processIdentifier: app.processIdentifier) != nil
        }
        result.details = notes.all
        if let data = try? JSONEncoder().encode(result) {
            Swift.print("RESULT", String(decoding: data, as: UTF8.self))
        }
        if let window = finder {
            _ = AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanTrue)
        }
        rig?.panel.orderOut(nil)
        if let app = hotbar, !app.isTerminated { _ = app.terminate() }
        if let app = hotbar {
            let deadline = ContinuousClock.now.advanced(by: .seconds(5))
            while !app.isTerminated, ContinuousClock.now < deadline {
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
        return 0
    }
}
