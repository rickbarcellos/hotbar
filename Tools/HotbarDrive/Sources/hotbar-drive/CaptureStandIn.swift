import AppKit
import Carbon.HIToolbox

/// A screenshot tool's stand-in, run as its own process by the capture cases (`hotbar-drive capture-stand-in`). It holds
/// a global shortcut the way CleanShot does (a non-exclusive Carbon registration) and, on its press or at once with
/// --overlay-now, does what CleanShot's frozen-screen capture does: a borderless window over the whole screen, above
/// everything and on every Space, takes the keyboard and activates its app; after --hold seconds it goes away and, with
/// --quit, the process ends. Every step is a line in --marker, which the case reads.
enum CaptureStandIn {
    private static var marker: FileHandle?
    private static var overlay: NSWindow?
    private static var hold = 1.0
    private static var quits = false

    static func run(_ o: Options) throws -> Never {
        guard let path = o.flags["marker"] else { throw DriveError.usage("capture-stand-in --marker PATH [--hotkey COMBO] [--overlay-now] [--hold S] [--quit] [--time-checks N]") }
        FileManager.default.createFile(atPath: path, contents: nil)
        marker = FileHandle(forWritingAtPath: path)
        hold = o.double("hold", 1.0)
        quits = o.has("quit")
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        if let combo = o.flags["hotkey"] {
            let (code, modifiers) = try carbon(combo)
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
                MainActor.assumeIsolated { CaptureStandIn.pressed() }
                return noErr
            }, 1, &spec, nil, nil)
            var ref: EventHotKeyRef?
            let status = RegisterEventHotKey(code, modifiers, EventHotKeyID(signature: 0x4844_5349, id: 1), GetApplicationEventTarget(), 0, &ref)
            write("registered", ["combo": combo, "status": Int(status)])
            if let n = o.flags["time-checks"].flatMap(Int.init) { timeChecks(n) }
        }
        if o.has("overlay-now") {
            DispatchQueue.main.async { show(reason: "launch") }
        }
        write("ready", ["pid": Int(getpid())])
        app.run()
        exit(0)
    }

    private static func pressed() {
        write("pressed", [:])
        show(reason: "hotkey")
    }

    private static func show(reason: String) {
        guard overlay == nil, let screen = NSScreen.screens.first else { return }
        let w = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        w.level = .screenSaver
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        w.backgroundColor = NSColor.black.withAlphaComponent(0.25)
        w.isOpaque = false
        w.hasShadow = false
        w.isReleasedWhenClosed = false
        overlay = w
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
        write("overlay_up", ["reason": reason, "frame": [screen.frame.minX, screen.frame.minY, screen.frame.width, screen.frame.height]])
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            write("overlay_state", ["app_active": NSApp.isActive, "key": w.isKeyWindow,
                                    "frontmost": NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""])
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + hold) {
            w.orderOut(nil)
            overlay = nil
            NSApp.hide(nil)
            write("overlay_down", [:])
            if quits {
                write("quit", [:])
                exit(0)
            }
        }
    }

    /// What Hotbar's press-time check costs: give a combination up, test it with an exclusive registration and take it
    /// back, n times, on a combination this process holds alone.
    private static func timeChecks(_ n: Int) {
        let code = UInt32(kVK_ANSI_0), modifiers = UInt32(cmdKey | optionKey | controlKey | shiftKey)
        var ref: EventHotKeyRef?
        guard RegisterEventHotKey(code, modifiers, EventHotKeyID(signature: 0x4844_5349, id: 2), GetApplicationEventTarget(), 0, &ref) == noErr else {
            return write("time_checks", ["error": "could not register the timing combination"])
        }
        var ns: [UInt64] = []
        for _ in 0..<n {
            let t0 = nowNs()
            if let ref { UnregisterEventHotKey(ref) }
            var test: EventHotKeyRef?
            let status = RegisterEventHotKey(code, modifiers, EventHotKeyID(signature: 0x4844_5349, id: 0), GetApplicationEventTarget(),
                                             OptionBits(kEventHotKeyExclusive), &test)
            if let test { UnregisterEventHotKey(test) }
            ref = nil
            _ = RegisterEventHotKey(code, modifiers, EventHotKeyID(signature: 0x4844_5349, id: 2), GetApplicationEventTarget(), 0, &ref)
            ns.append(nowNs() - t0)
            if status != noErr { return write("time_checks", ["error": "the test registration came back \(status)"]) }
        }
        if let ref { UnregisterEventHotKey(ref) }
        let sorted = ns.sorted()
        write("time_checks", ["n": n, "median_us": Double(sorted[n / 2]) / 1000, "p95_us": Double(sorted[n * 95 / 100]) / 1000,
                              "max_us": Double(sorted[n - 1]) / 1000])
    }

    private static func carbon(_ combo: String) throws -> (UInt32, UInt32) {
        var parts = combo.lowercased().split(separator: "+").map(String.init)
        guard let last = parts.popLast(), let code = keyCodes[last] else { throw DriveError.usage("unknown key in \(combo)") }
        let flags: [String: Int] = ["cmd": cmdKey, "shift": shiftKey, "opt": optionKey, "alt": optionKey, "ctrl": controlKey]
        var modifiers = 0
        for p in parts {
            guard let f = flags[p] else { throw DriveError.usage("unknown modifier \(p) in \(combo)") }
            modifiers |= f
        }
        return (UInt32(code), UInt32(modifiers))
    }

    private static func write(_ event: String, _ fields: [String: Any]) {
        var f = fields
        f["event"] = event
        f["t_ns"] = nowNs()
        marker?.write(Data((json(f) + "\n").utf8))
    }
}
