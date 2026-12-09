import AppKit

/// The user settings a run may change. Every run records one before it starts and puts it back on exit.
nonisolated struct Snapshot: Codable, Equatable, Sendable {
    var orientation: Int32
    var pinning: Int32
    var autohide: Bool
    var magnification: Bool
    var stageManager: Bool
    /// "Click wallpaper to reveal desktop" (WindowManager's EnableStandardClickToShowDesktop). Nil is unset, which reveals.
    var clickRevealsDesktop: Bool?

    var edge: DockEdge {
        switch orientation {
        case 3: .left
        case 4: .right
        default: .bottom
        }
    }

    static func orientation(_ edge: DockEdge) -> Int32 {
        switch edge {
        case .bottom: 2
        case .left: 3
        case .right: 4
        }
    }

    var json: [String: Any] {
        ["dock_orientation": edge.rawValue, "dock_pinning": pinning, "dock_autohide": autohide,
         "dock_magnification": magnification, "stage_manager": stageManager, "click_reveals_desktop": clickRevealsDesktop.map { $0 as Any } ?? "unset"]
    }
}

/// Dock settings through HIServices' CoreDock calls, which System Settings uses: they apply live without
/// restarting the Dock. Stage Manager through its Control Center toggle, read back from WindowManager's preference.
nonisolated enum Settings {
    private typealias GetBool = @convention(c) () -> DarwinBoolean
    private typealias SetBool = @convention(c) (DarwinBoolean) -> Void
    private typealias GetOrientation = @convention(c) (UnsafeMutablePointer<Int32>, UnsafeMutablePointer<Int32>) -> Void
    private typealias SetOrientation = @convention(c) (Int32, Int32) -> Void
    nonisolated(unsafe) private static let hi = dlopen("/System/Library/Frameworks/ApplicationServices.framework/Frameworks/HIServices.framework/HIServices", RTLD_NOW)

    private static func fn<T>(_ name: String, _ type: T.Type) -> T {
        guard let p = dlsym(hi, name) else { fatalError("HIServices is missing \(name)") }
        return unsafeBitCast(p, to: type)
    }

    private static var revealKey: CFString { "EnableStandardClickToShowDesktop" as CFString }

    static func read() -> Snapshot {
        var o: Int32 = 0, p: Int32 = 0
        fn("CoreDockGetOrientationAndPinning", GetOrientation.self)(&o, &p)
        CFPreferencesAppSynchronize("com.apple.WindowManager" as CFString)
        let sm = CFPreferencesCopyAppValue("GloballyEnabled" as CFString, "com.apple.WindowManager" as CFString) as? Bool ?? false
        return Snapshot(orientation: o, pinning: p,
                        autohide: fn("CoreDockGetAutoHideEnabled", GetBool.self)().boolValue,
                        magnification: fn("CoreDockIsMagnificationEnabled", GetBool.self)().boolValue,
                        stageManager: sm,
                        clickRevealsDesktop: CFPreferencesCopyAppValue(revealKey, "com.apple.WindowManager" as CFString) as? Bool)
    }

    /// Converges the live settings to target, touching only what differs. Returns the names it changed.
    @discardableResult
    static func apply(_ target: Snapshot) -> [String] {
        let now = read()
        var changed: [String] = []
        if now.orientation != target.orientation || now.pinning != target.pinning {
            fn("CoreDockSetOrientationAndPinning", SetOrientation.self)(target.orientation, target.pinning)
            changed.append("dock_orientation")
        }
        if now.autohide != target.autohide {
            fn("CoreDockSetAutoHideEnabled", SetBool.self)(DarwinBoolean(target.autohide))
            changed.append("dock_autohide")
        }
        if now.magnification != target.magnification {
            fn("CoreDockSetMagnificationEnabled", SetBool.self)(DarwinBoolean(target.magnification))
            changed.append("dock_magnification")
        }
        if now.stageManager != target.stageManager, StageManager.set(target.stageManager)["ok"] as? Bool == true {
            changed.append("stage_manager")
        }
        if now.clickRevealsDesktop != target.clickRevealsDesktop {
            CFPreferencesSetAppValue(revealKey, target.clickRevealsDesktop.map { $0 as CFBoolean }, "com.apple.WindowManager" as CFString)
            CFPreferencesAppSynchronize("com.apple.WindowManager" as CFString)
            changed.append("click_reveals_desktop")
        }
        return changed
    }
}

/// Stage Manager flipped the way a user does, with its Control Center toggle. WindowManager ignores a bare write
/// of GloballyEnabled, but records the toggle there, so the preference stays the readout.
nonisolated enum StageManager {
    private static func poll(_ timeout: Double, _ cond: () -> Bool) -> Bool {
        let end = Date(timeIntervalSinceNow: timeout)
        while !cond() {
            if Date() >= end { return false }
            usleep(50_000)
        }
        return true
    }

    /// Processes that may host the Control Center menu bar item and its window on macOS 26 and later.
    private static let hosts = ["com.apple.controlcenter", "com.apple.MenuBarAgent", "com.apple.systemuiserver"]

    /// The window macOS shows the first time Stage Manager turns on; it stays off until the window is confirmed.
    private static func onboardingWindow() -> AXUIElement? {
        guard let pid = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.windowmanager.StageManagerOnboarding").first?.processIdentifier else { return nil }
        return (AX.get(AXUIElementCreateApplication(pid), kAXWindowsAttribute) as [AXUIElement]?)?.first
    }

    /// Opens Control Center from its menu bar item, presses Stage Manager when it isn't already `on`, confirms the
    /// onboarding window if macOS shows it, closes Control Center, and waits for the preference to agree.
    /// The result is evidence: "ok", the toggle's values, or an AX dump.
    static func set(_ on: Bool) -> [String: Any] {
        let apps = hosts.compactMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0).first.map { AXUIElementCreateApplication($0.processIdentifier) } }
        let roots = apps.flatMap { app in [app] + ["AXExtrasMenuBar", kAXMenuBarAttribute].compactMap { AX.get(app, $0) as AXUIElement? } }
        let item = roots.lazy.compactMap { root in
            AX.find(root, depth: 3) { el in
                AX.role(el) == kAXMenuBarItemRole
                    && ((AX.get(el, kAXIdentifierAttribute) as String?) == "com.apple.menuextra.controlcenter" || AX.label(el).contains("Control Center"))
            }
        }.first
        guard let item else {
            return ["ok": false, "error": "no Control Center menu bar item in \(hosts.joined(separator: ", "))", "ax": apps.map { AX.dump($0, depth: 3) }]
        }
        let windows = { apps.flatMap { (AX.get($0, kAXWindowsAttribute) as [AXUIElement]?) ?? [] } }
        AX.press(item)
        defer {
            AX.press(item)
            _ = poll(2) { windows().isEmpty }
        }
        var toggle: AXUIElement?
        _ = poll(3) {
            toggle = windows().lazy.compactMap { w in
                AX.find(w, depth: 8) { el in
                    ((AX.get(el, kAXIdentifierAttribute) as String?) ?? "").contains("windowmanager.stagemanager") || AX.label(el) == "Stage Manager"
                }
            }.first
            return toggle != nil
        }
        guard let toggle else {
            return ["ok": false, "error": "Control Center shows no Stage Manager toggle", "item": AX.dump(item, depth: 0), "ax": windows().map { AX.dump($0, depth: 8) }, "apps": apps.map { AX.dump($0, depth: 4) }]
        }
        let value = { (AX.get(toggle, kAXValueAttribute) as NSNumber?)?.boolValue }
        let before = value()
        var out: [String: Any] = ["toggle": AX.dump(toggle, depth: 0), "value_before": before ?? NSNull(), "pref_before": Settings.read().stageManager]
        if (before ?? Settings.read().stageManager) != on {
            out["pressed"] = AX.press(toggle)
        }
        out["ok"] = poll(8) {
            if Settings.read().stageManager == on { return true }
            if on, out["onboarding"] == nil, let window = onboardingWindow() {
                let button = (AX.get(window, kAXDefaultButtonAttribute) as AXUIElement?)
                    ?? AX.find(window, depth: 6) { el in AX.role(el) == kAXButtonRole && ["Turn On", "Continue", "Get Started"].contains { AX.label(el).contains($0) } }
                let label: Any = button.map(AX.label) ?? NSNull()
                let pressed = button.map(AX.press) ?? false
                out["onboarding"] = ["ax": AX.dump(window, depth: 6), "button": label, "pressed": pressed]
            }
            return false
        }
        out["value_after"] = value() ?? NSNull()
        out["pref_after"] = Settings.read().stageManager
        return out
    }
}

/// The target app's own preferences domain (its bundle ID): the ask card's state, the filter scope, the free origins.
/// A run starts the app on an empty domain, as on a fresh Mac, and puts the domain back at cleanup.
nonisolated enum AppDefaults {
    private static func keys(_ id: String) -> [String] {
        (CFPreferencesCopyKeyList(id as CFString, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? [String]) ?? []
    }

    /// Every key of the domain as a binary plist dictionary, empty when the domain is.
    static func take(_ id: String) -> Data? {
        CFPreferencesAppSynchronize(id as CFString)
        let k = keys(id)
        let values = k.isEmpty ? [:] : (CFPreferencesCopyMultiple(k as CFArray, id as CFString, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? [String: Any]) ?? [:]
        return try? PropertyListSerialization.data(fromPropertyList: values, format: .binary, options: 0)
    }

    /// Removes every key of the domain.
    static func clear(_ id: String) {
        let k = keys(id)
        guard !k.isEmpty else { return }
        CFPreferencesSetMultiple(nil, k as CFArray, id as CFString, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        CFPreferencesSynchronize(id as CFString, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
    }

    /// Replaces the domain with what take returned. Returns the keys it holds afterwards.
    @discardableResult
    static func restore(_ id: String, _ data: Data) -> [String] {
        clear(id)
        if let values = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any], !values.isEmpty {
            CFPreferencesSetMultiple(values as CFDictionary, nil, id as CFString, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
            CFPreferencesSynchronize(id as CFString, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        }
        return keys(id).sorted()
    }
}
