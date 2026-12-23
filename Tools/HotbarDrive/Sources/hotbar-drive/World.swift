import AppKit
import ApplicationServices

nonisolated enum AX {
    static func get<T>(_ e: AXUIElement, _ name: String) -> T? {
        var value: AnyObject?
        guard AXUIElementCopyAttributeValue(e, name as CFString, &value) == .success else { return nil }
        return value as? T
    }

    static func children(_ e: AXUIElement) -> [AXUIElement] { get(e, kAXChildrenAttribute) ?? [] }
    static func role(_ e: AXUIElement) -> String { get(e, kAXRoleAttribute) ?? "" }

    static func frame(_ e: AXUIElement) -> CGRect? {
        guard let p: AXValue = get(e, kAXPositionAttribute), let s: AXValue = get(e, kAXSizeAttribute) else { return nil }
        var origin = CGPoint.zero, size = CGSize.zero
        AXValueGetValue(p, .cgPoint, &origin)
        AXValueGetValue(s, .cgSize, &size)
        return CGRect(origin: origin, size: size)
    }

    static func find(_ e: AXUIElement, depth: Int = 10, _ match: (AXUIElement) -> Bool) -> AXUIElement? {
        if match(e) { return e }
        guard depth > 0 else { return nil }
        for c in children(e) { if let hit = find(c, depth: depth - 1, match) { return hit } }
        return nil
    }

    /// Every element under e, e included, that matches, in tree order.
    static func all(_ e: AXUIElement, depth: Int = 10, _ match: (AXUIElement) -> Bool) -> [AXUIElement] {
        (match(e) ? [e] : []) + (depth > 0 ? children(e).flatMap { all($0, depth: depth - 1, match) } : [])
    }

    static func label(_ e: AXUIElement) -> String {
        [kAXTitleAttribute, kAXDescriptionAttribute, kAXIdentifierAttribute].lazy.compactMap { get(e, $0) as String? }.first { !$0.isEmpty } ?? ""
    }

    static func actions(_ e: AXUIElement) -> [String] {
        var names: CFArray?
        guard AXUIElementCopyActionNames(e, &names) == .success else { return [] }
        return names as? [String] ?? []
    }

    @discardableResult
    static func perform(_ e: AXUIElement, _ action: String) -> Bool { AXUIElementPerformAction(e, action as CFString) == .success }

    /// A compact tree for the evidence when an expected control isn't there.
    static func dump(_ e: AXUIElement, depth: Int = 6) -> [String: Any] {
        var node: [String: Any] = ["role": role(e)]
        for (key, attr) in [("subrole", kAXSubroleAttribute), ("title", kAXTitleAttribute), ("desc", kAXDescriptionAttribute), ("id", kAXIdentifierAttribute)] {
            if let v: String = get(e, attr), !v.isEmpty { node[key] = v }
        }
        if let v: AnyObject = get(e, kAXValueAttribute) { node["value"] = "\(v)".prefix(40) }
        let acts = actions(e)
        if !acts.isEmpty { node["actions"] = acts }
        let kids = children(e)
        if depth > 0, !kids.isEmpty { node["children"] = kids.prefix(40).map { dump($0, depth: depth - 1) } }
        return node
    }

    @discardableResult
    static func set(_ e: AXUIElement, _ name: String, _ value: CFTypeRef) -> Bool {
        AXUIElementSetAttributeValue(e, name as CFString, value) == .success
    }

    @discardableResult
    static func press(_ e: AXUIElement) -> Bool { AXUIElementPerformAction(e, kAXPressAction as CFString) == .success }

    /// The element a click at p (CG points) would hit, from the system-wide hit test.
    static func element(at p: CGPoint) -> AXUIElement? {
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(p.x), Float(p.y), &hit) == .success else { return nil }
        return hit
    }

    static func pid(_ e: AXUIElement) -> pid_t {
        var pid: pid_t = 0
        AXUIElementGetPid(e, &pid)
        return pid
    }
}

struct Display {
    let id: CGDirectDisplayID
    let name: String
    let bounds: CGRect
    let hz: Double
    let maxFPS: Int
    let builtin: Bool
    let uuid: String

    var json: [String: Any] {
        ["id": id, "name": name, "bounds": rect(bounds), "mode_hz": hz, "max_fps": maxFPS, "builtin": builtin, "uuid": uuid]
    }
}

struct Win {
    let id: Int
    let pid: Int32
    let owner: String
    let layer: Int
    let bounds: CGRect
    let alpha: Double

    var json: [String: Any] { ["id": id, "pid": pid, "owner": owner, "layer": layer, "bounds": rect(bounds), "alpha": alpha] }
}

nonisolated enum DockEdge: String, Sendable { case bottom, left, right }

struct DockItem {
    let title: String
    let url: URL?
    let frame: CGRect
}

struct DockInfo {
    let edge: DockEdge
    let list: CGRect
    let host: Display?
    let revealed: Bool
    let items: [DockItem]

    var json: [String: Any] {
        ["edge": edge.rawValue, "list": rect(list), "host_display": host.map { Int($0.id) } ?? NSNull(), "revealed": revealed]
    }
}

enum World {
    /// CG global coordinates (top-left origin of the primary display) of a Cocoa frame.
    static func cg(_ cocoa: [Double]) -> CGRect {
        guard cocoa.count == 4 else { return .null }
        let h = CGDisplayBounds(CGMainDisplayID()).height
        return CGRect(x: cocoa[0], y: h - cocoa[1] - cocoa[3], width: cocoa[2], height: cocoa[3])
    }

    static func displays() -> [Display] {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        CGGetActiveDisplayList(16, &ids, &count)
        let screens = Dictionary(NSScreen.screens.compactMap { s -> (CGDirectDisplayID, NSScreen)? in
            guard let n = s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
            return (n.uint32Value, s)
        }, uniquingKeysWith: { a, _ in a })
        return ids.prefix(Int(count)).map { id in
            let uuid = CGDisplayCreateUUIDFromDisplayID(id).map { CFUUIDCreateString(nil, $0.takeRetainedValue()) as String } ?? ""
            return Display(id: id, name: screens[id]?.localizedName ?? "?", bounds: CGDisplayBounds(id),
                           hz: CGDisplayCopyDisplayMode(id)?.refreshRate ?? 0, maxFPS: screens[id]?.maximumFramesPerSecond ?? 0,
                           builtin: CGDisplayIsBuiltin(id) != 0, uuid: uuid)
        }
    }

    static func display(containing p: CGPoint) -> Display? { displays().first { $0.bounds.contains(p) } }

    /// The menu-bar app, straight from LaunchServices (NSWorkspace goes stale without an app run loop).
    static func frontmost() -> (pid: Int32, bundle: String)? {
        let asn = shell("/usr/bin/lsappinfo", ["front"]).out.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !asn.isEmpty else { return nil }
        let info = shell("/usr/bin/lsappinfo", ["info", asn]).out
        let bundle = info.firstMatch(of: /(?:bundleID|"CFBundleIdentifier")\s*=\s*"([^"]*)"/).map { String($0.1) } ?? ""
        let pid = info.firstMatch(of: /"?pid"?\s*=\s*(\d+)/).flatMap { Int32($0.1) } ?? 0
        return (pid, bundle)
    }

    /// The app and element holding keyboard focus, from the Accessibility tree.
    /// Some apps don't answer the system-wide query; then this falls back to the menu-bar app's focused element.
    static func focused() -> [String: Any] {
        let system = AXUIElementCreateSystemWide()
        var out: [String: Any] = ["source": "system-wide"]
        var app: AXUIElement? = AX.get(system, kAXFocusedApplicationAttribute)
        if app == nil, let front = frontmost() {
            app = AXUIElementCreateApplication(front.pid)
            out["source"] = "frontmost app"
        }
        guard let app else { return out }
        var pid: pid_t = 0
        AXUIElementGetPid(app, &pid)
        out["pid"] = pid
        out["bundle"] = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? ""
        if let el: AXUIElement = AX.get(app, kAXFocusedUIElementAttribute) {
            out["role"] = AX.role(el)
            out["subrole"] = (AX.get(el, kAXSubroleAttribute) as String?) ?? ""
        }
        return out
    }

    static func focusedPID() -> Int32? { focused()["pid"] as? Int32 }

    /// On-screen windows, front to back.
    static func windows(pid: Int32? = nil) -> [Win] {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return list.compactMap { w in
            guard let owner = w[kCGWindowOwnerPID as String] as? Int32, pid == nil || owner == pid,
                  let b = w[kCGWindowBounds as String] as? NSDictionary, let bounds = CGRect(dictionaryRepresentation: b) else { return nil }
            return Win(id: w[kCGWindowNumber as String] as? Int ?? 0, pid: owner, owner: w[kCGWindowOwnerName as String] as? String ?? "",
                       layer: w[kCGWindowLayer as String] as? Int ?? 0, bounds: bounds, alpha: w[kCGWindowAlpha as String] as? Double ?? 1)
        }
    }

    /// The Dock and MenuBarAgent keep click-through windows the size of each display at layer 20 and above.
    static func isOverlay(_ w: Win, _ displays: [Display]) -> Bool {
        w.layer >= 20 && displays.contains { $0.bounds == w.bounds }
    }

    /// The window a click at p would reach, skipping the system's click-through overlays.
    static func topWindow(at p: CGPoint) -> Win? {
        let ds = displays()
        return windows().first { $0.bounds.contains(p) && $0.alpha > 0.01 && !isOverlay($0, ds) }
    }

    static var dockPID: Int32? { NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first?.processIdentifier }

    static func dock() -> DockInfo? {
        guard let pid = dockPID else { return nil }
        let app = AXUIElementCreateApplication(pid)
        guard let list = AX.children(app).first(where: { AX.role($0) == "AXList" }), let frame = AX.frame(list) else { return nil }
        let items = AX.children(list).compactMap { el -> DockItem? in
            guard let f = AX.frame(el) else { return nil }
            return DockItem(title: AX.get(el, kAXTitleAttribute) ?? "", url: AX.get(el, kAXURLAttribute), frame: f)
        }
        let edge = Settings.read().edge
        let host = displays().first { d in
            let b = d.bounds
            switch edge {
            case .bottom: return (b.minX...b.maxX).contains(frame.midX) && frame.minY > b.minY && frame.minY <= b.maxY + 1
            case .left: return (b.minY...b.maxY).contains(frame.midY) && frame.maxX >= b.minX - 1 && frame.maxX < b.maxX
            case .right: return (b.minY...b.maxY).contains(frame.midY) && frame.minX > b.minX && frame.minX <= b.maxX + 1
            }
        }
        let revealed = host.map { d -> Bool in
            switch edge {
            case .bottom: frame.maxY <= d.bounds.maxY + 1
            case .left: frame.minX >= d.bounds.minX - 1
            case .right: frame.maxX <= d.bounds.maxX + 1
            }
        } ?? false
        return DockInfo(edge: edge, list: frame, host: host, revealed: revealed, items: items)
    }

    static func dockItem(_ app: URL) -> DockItem? {
        dock()?.items.first { $0.url?.standardizedFileURL.path == app.standardizedFileURL.path }
    }

    static func textArea(pid: Int32) -> AXUIElement? {
        let app = AXUIElementCreateApplication(pid)
        let windows: [AXUIElement] = AX.get(app, kAXWindowsAttribute) ?? []
        for w in windows { if let t = AX.find(w, { AX.role($0) == "AXTextArea" }) { return t } }
        return nil
    }

    static func text(pid: Int32) -> String? { textArea(pid: pid).flatMap { AX.get($0, kAXValueAttribute) } }

    static func mainWindow(pid: Int32) -> AXUIElement? {
        let app = AXUIElementCreateApplication(pid)
        return (AX.get(app, kAXMainWindowAttribute) as AXUIElement?) ?? (AX.get(app, kAXWindowsAttribute) as [AXUIElement]?)?.first
    }

    /// Environment of a process this user owns, from KERN_PROCARGS2.
    static func environment(pid: Int32) -> [String: String] {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 4 else { return [:] }
        var buf = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buf, &size, nil, 0) == 0 else { return [:] }
        let argc = buf.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) }
        var i = 4
        while i < size, buf[i] != 0 { i += 1 }
        while i < size, buf[i] == 0 { i += 1 }
        for _ in 0..<argc {
            while i < size, buf[i] != 0 { i += 1 }
            i += 1
        }
        var env: [String: String] = [:]
        while i < size, buf[i] != 0 {
            let start = i
            while i < size, buf[i] != 0 { i += 1 }
            let s = String(decoding: buf[start..<i], as: UTF8.self)
            if let eq = s.firstIndex(of: "=") { env[String(s[..<eq])] = String(s[s.index(after: eq)...]) }
            i += 1
        }
        return env
    }

    static func alive(_ pid: Int32) -> Bool { pid > 0 && (kill(pid, 0) == 0 || errno == EPERM) }
}

/// Spaces through SkyLight's read-only calls (no permission, no prompt).
enum Spaces {
    private typealias MainConnection = @convention(c) () -> Int32
    private typealias CopySpaces = @convention(c) (Int32) -> Unmanaged<CFArray>?
    private static let sky = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW)

    private static func managed() -> [[String: Any]] {
        guard let mc = dlsym(sky, "SLSMainConnectionID"), let cs = dlsym(sky, "SLSCopyManagedDisplaySpaces") else { return [] }
        let cid = unsafeBitCast(mc, to: MainConnection.self)()
        return unsafeBitCast(cs, to: CopySpaces.self)(cid)?.takeRetainedValue() as? [[String: Any]] ?? []
    }

    /// Display UUID to its current Space id.
    static func current() -> [String: Int] {
        var out: [String: Int] = [:]
        for d in managed() {
            guard let uuid = d["Display Identifier"] as? String, let cur = d["Current Space"] as? [String: Any] else { continue }
            out[uuid] = cur["ManagedSpaceID"] as? Int ?? 0
        }
        return out
    }

    /// Display UUID to its Spaces in Mission Control order, with type (0 desktop, 4 full screen).
    static func list() -> [String: [(id: Int, type: Int)]] {
        var out: [String: [(id: Int, type: Int)]] = [:]
        for d in managed() {
            guard let uuid = d["Display Identifier"] as? String else { continue }
            out[uuid] = (d["Spaces"] as? [[String: Any]] ?? []).map { ($0["ManagedSpaceID"] as? Int ?? 0, $0["type"] as? Int ?? 0) }
        }
        return out
    }
}

/// Adds and removes desktops as a user does in Mission Control's Spaces bar, through the Dock's AX elements.
enum MissionControl {
    private static let app = "/System/Applications/Mission Control.app/Contents/MacOS/Mission Control"

    private static func isAddButton(_ el: AXUIElement) -> Bool {
        AX.role(el) == kAXButtonRole
            && ((AX.get(el, kAXDescriptionAttribute) as String?) == "add desktop" || (AX.get(el, kAXIdentifierAttribute) as String?) == "mc.spaces.add")
    }

    /// Display d's Spaces bar ("mc.spaces"), reached by hit-testing the top of the display and walking up: on macOS 27
    /// the Dock's "mc" group lists no children while Mission Control is open, but the elements under the bar answer.
    private static func spacesBar(on d: Display) -> AXUIElement? {
        let system = AXUIElementCreateSystemWide()
        for x in stride(from: d.bounds.midX, to: d.bounds.maxX, by: 64) {
            var hit: AXUIElement?
            guard AXUIElementCopyElementAtPosition(system, Float(x), Float(d.bounds.minY + 20), &hit) == .success else { continue }
            var el = hit
            for _ in 0..<4 {
                guard let cur = el else { break }
                if (AX.get(cur, kAXIdentifierAttribute) as String?) == "mc.spaces" { return cur }
                el = AX.get(cur, kAXParentAttribute)
            }
        }
        return nil
    }

    private static func addButton(on d: Display) -> AXUIElement? { spacesBar(on: d).flatMap { AX.children($0).first(where: isAddButton) } }

    private static func poll(_ timeout: Double, _ cond: () -> Bool) -> Bool {
        let end = Date(timeIntervalSinceNow: timeout)
        while !cond() {
            if Date() >= end { return false }
            idle(0.05)
        }
        return true
    }

    /// Runs body with Mission Control open on display d, then closes it. Its app toggles it. A failure leaves a screenshot at shot.
    private static func withMissionControl<T>(on d: Display, shot: URL?, _ body: () throws -> T) throws -> T {
        _ = shell(app, [])
        defer {
            _ = shell(app, [])
            _ = poll(3) { addButton(on: d) == nil }
            idle(0.8)
        }
        guard poll(4, { addButton(on: d) != nil }) else {
            let files = shot.map { Shots.take($0, wait: true) } ?? []
            let bar = spacesBar(on: d).map { AX.dump($0, depth: 3) } ?? [:]
            throw DriveError.setup("Mission Control showed no \"add desktop\" button in the Spaces bar of \(d.name)\(files.isEmpty ? "" : " (screenshot \(files[0]))"); Spaces bar: \(json(bar).prefix(2500))")
        }
        return try body()
    }

    /// Presses "add desktop" and returns the new desktop's Space id.
    static func addDesktop(on d: Display, shot: URL? = nil) throws -> Int {
        let before = Set((Spaces.list()[d.uuid] ?? []).map(\.id))
        return try withMissionControl(on: d, shot: shot) {
            guard let add = addButton(on: d), AX.press(add) else { throw DriveError.setup("pressing Mission Control's \"add desktop\" failed") }
            var added: Int?
            guard poll(3, { added = Spaces.list()[d.uuid]?.first { !before.contains($0.id) && $0.type == 0 }?.id; return added != nil }), let added else {
                throw DriveError.setup("\"add desktop\" added no Space on \(d.name)")
            }
            return added
        }
    }

    /// Removes the desktop with Space id with its Spaces bar button's AXRemoveDesktop action.
    static func removeDesktop(_ id: Int) -> [String: Any] {
        guard let (uuid, spaces) = Spaces.list().first(where: { $0.value.contains { $0.id == id } }),
              let i = spaces.firstIndex(where: { $0.id == id }), let d = World.displays().first(where: { $0.uuid == uuid }) else {
            return ["space": id, "removed": true, "detail": "already gone"]
        }
        do {
            return try withMissionControl(on: d, shot: nil) {
                let buttons = spacesBar(on: d).flatMap { AX.children($0).first { AX.role($0) == kAXListRole } }.map(AX.children) ?? []
                guard spaces[i].type == 0, i < buttons.count, AX.label(buttons[i]).hasPrefix("Desktop") else {
                    return ["space": id, "removed": false, "detail": "Spaces bar button \(i) of \(buttons.map(AX.label)) is not a desktop"]
                }
                let name = AX.label(buttons[i])
                AX.perform(buttons[i], "AXRemoveDesktop")
                let gone = poll(3) { !(Spaces.list()[uuid]?.contains { $0.id == id } ?? false) }
                return ["space": id, "button": name, "removed": gone]
            }
        } catch {
            return ["space": id, "removed": false, "detail": "\(error)"]
        }
    }
}
