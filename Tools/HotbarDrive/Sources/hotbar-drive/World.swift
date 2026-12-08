import AppKit
import ApplicationServices

enum AX {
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

    @discardableResult
    static func set(_ e: AXUIElement, _ name: String, _ value: CFTypeRef) -> Bool {
        AXUIElementSetAttributeValue(e, name as CFString, value) == .success
    }

    @discardableResult
    static func press(_ e: AXUIElement) -> Bool { AXUIElementPerformAction(e, kAXPressAction as CFString) == .success }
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
        let info = shell("/usr/bin/lsappinfo", ["info", "-only", "bundleid", "-only", "pid", asn]).out
        let bundle = info.firstMatch(of: /bundleID="([^"]*)"/).map { String($0.1) } ?? ""
        let pid = info.firstMatch(of: /pid = (\d+)/).flatMap { Int32($0.1) } ?? 0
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
