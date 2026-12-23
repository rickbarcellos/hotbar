import AppKit
import IOKit
import Synchronization

/// Every event this process posts carries this value in eventSourceUserData.
nonisolated let ownTag: Int64 = 0x4842_4452_4956_4521

nonisolated struct GuardState: Sendable {
    var running = false
    var tripped: String?
    var ownSeen = 0
    var foreignSeen = 0
    var unavailable: String?
}

nonisolated let guardState = Mutex(GuardState())
nonisolated(unsafe) private var guardTap: CFMachPort?

nonisolated private func guardCallback(_ proxy: CGEventTapProxy, _ type: CGEventType, _ event: CGEvent, _ refcon: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    // The window server derives some events (null events, for one) from ours and stamps them with our pid, not our tag.
    let ours = event.getIntegerValueField(.eventSourceUserData) == ownTag || event.getIntegerValueField(.eventSourceUnixProcessID) == Int64(getpid())
    if type == .null { return Unmanaged.passUnretained(event) }
    let disabled = type == .tapDisabledByTimeout || type == .tapDisabledByUserInput
    let detail = disabled ? "" : "type=\(type.rawValue) sourcePid=\(event.getIntegerValueField(.eventSourceUnixProcessID)) at=(\(Int(event.location.x)),\(Int(event.location.y))) keycode=\(event.getIntegerValueField(.keyboardEventKeycode))"
    guardState.withLock { s in
        if disabled {
            s.tripped = s.tripped ?? "the guard's event tap was disabled by the system (type \(type.rawValue))"
        } else if ours {
            s.ownSeen += 1
        } else {
            s.foreignSeen += 1
            s.tripped = s.tripped ?? detail
        }
    }
    return Unmanaged.passUnretained(event)
}

/// Listen-only session event tap on its own thread. Any event without ownTag trips it, and every
/// post and pause checks it, so a person touching the Mac stops the run within one 10 ms slice.
enum Guard {
    static func start() throws {
        if guardState.withLock({ $0.running }) { return }
        let ready = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            if let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
                                           eventsOfInterest: CGEventMask.max, callback: guardCallback, userInfo: nil) {
                let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
                CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
                CGEvent.tapEnable(tap: tap, enable: true)
                guardTap = tap
                guardState.withLock { $0.running = true }
                ready.signal()
                CFRunLoopRun()
            } else {
                ready.signal()
            }
        }
        ready.wait()
        guard guardState.withLock({ $0.running }) else {
            guard hostedCI else { throw DriveError.setup("could not create the listen-only event tap (Input Monitoring not granted?)") }
            let why = "no listen-only event tap on this GitHub-hosted runner (Input Monitoring is not granted); no person is at its keyboard"
            guardState.withLock { $0.unavailable = why }
            print(json(["guard": "off", "reason": why]))
            return
        }
    }

    /// Clears a trip and re-enables the tap, for resuming after the person has left the Mac alone again.
    static func reset() {
        if let tap = guardTap { CGEvent.tapEnable(tap: tap, enable: true) }
        guardState.withLock { $0.tripped = nil }
    }

    static func check() throws {
        if let tripped = guardState.withLock({ $0.tripped }) { throw DriveError.human(tripped) }
    }

    static var stats: [String: Any] {
        guardState.withLock { ["running": $0.running, "own_events_seen": $0.ownSeen, "foreign_events_seen": $0.foreignSeen, "tripped": $0.tripped ?? NSNull(), "unavailable": $0.unavailable ?? NSNull()] }
    }
}

/// Seconds since the last hardware input, from IOHIDSystem's HIDIdleTime.
func hidIdleSeconds() -> Double {
    let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOHIDSystem"))
    defer { IOObjectRelease(service) }
    guard service != 0,
          let value = IORegistryEntryCreateCFProperty(service, "HIDIdleTime" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? NSNumber
    else { return -1 }
    return value.doubleValue / 1e9
}

/// Blocks until HIDIdleTime reaches seconds, ignoring the person's input meanwhile, then clears the guard.
/// Returns false on timeout.
func waitIdle(_ seconds: Double, timeout: Double) -> Bool {
    let end = Date(timeIntervalSinceNow: timeout)
    while hidIdleSeconds() < seconds {
        if Date() >= end { return false }
        idle(0.25)
    }
    Guard.reset()
    return true
}

let keyCodes: [String: CGKeyCode] = [
    "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12, "w": 13, "e": 14,
    "r": 15, "y": 16, "t": 17, "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "=": 24, "9": 25, "7": 26, "-": 27,
    "8": 28, "0": 29, "]": 30, "o": 31, "u": 32, "[": 33, "i": 34, "p": 35, "return": 36, "l": 37, "j": 38, "'": 39,
    "k": 40, ";": 41, "\\": 42, ",": 43, "/": 44, "n": 45, "m": 46, ".": 47, "tab": 48, "space": 49, " ": 49, "`": 50,
    "delete": 51, "esc": 53, "pageup": 116, "pagedown": 121, "left": 123, "right": 124, "down": 125, "up": 126,
]

let modifierKeys: [String: (code: CGKeyCode, flag: CGEventFlags)] = [
    "ctrl": (59, .maskControl), "opt": (58, .maskAlternate), "alt": (58, .maskAlternate),
    "cmd": (55, .maskCommand), "shift": (56, .maskShift),
]

/// Posts tagged keyboard and mouse events at the HID tap, like hardware would.
final class Input {
    let dryRun: Bool
    let trace: (String, [String: Any]) -> Void
    private let source = CGEventSource(stateID: .hidSystemState)
    private var heldKeys: [(CGKeyCode, CGEventFlags)] = []
    /// The modifiers holding() keeps down, which every mouse event carries as hardware's would.
    private var heldFlags: CGEventFlags = []
    private var heldMouse: CGPoint?
    private var heldOther: (point: CGPoint, button: CGMouseButton)?
    private var swiping = false

    init(dryRun: Bool, trace: @escaping (String, [String: Any]) -> Void) {
        self.dryRun = dryRun
        self.trace = trace
    }

    var isDragging: Bool { heldMouse != nil }

    static func pointer() -> CGPoint { CGEvent(source: nil)?.location ?? .zero }

    private func post(_ event: CGEvent, checked: Bool = true) throws {
        if checked { try Guard.check() }
        event.setIntegerValueField(.eventSourceUserData, value: ownTag)
        if !dryRun { event.post(tap: .cghidEventTap) }
    }

    private func key(_ code: CGKeyCode, down: Bool, flags: CGEventFlags, modifier: Bool = false) -> CGEvent {
        let e = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down)!
        if modifier { e.type = .flagsChanged }
        e.flags = flags
        return e
    }

    /// "ctrl+opt+cmd+h", "esc", "ctrl+right": modifiers go down first and up last, as fingers do.
    func press(_ combo: String) throws {
        var parts = combo.lowercased().split(separator: "+").map(String.init)
        guard let last = parts.popLast(), let code = keyCodes[last] else { throw DriveError.usage("unknown key in \(combo)") }
        let mods = try parts.map { name -> (code: CGKeyCode, flag: CGEventFlags) in
            guard let m = modifierKeys[name] else { throw DriveError.usage("unknown modifier \(name) in \(combo)") }
            return m
        }
        trace("key", ["combo": combo])
        do {
            var flags: CGEventFlags = []
            for m in mods {
                flags.insert(m.flag)
                try post(key(m.code, down: true, flags: flags, modifier: true))
                heldKeys.append((m.code, flags))
                try pause(0.012)
            }
            var keyFlags = flags
            if (123...126).contains(code) { keyFlags.formUnion([.maskSecondaryFn, .maskNumericPad]) }
            try post(key(code, down: true, flags: keyFlags))
            heldKeys.append((code, keyFlags))
            try pause(0.04)
            try post(key(code, down: false, flags: keyFlags))
            heldKeys.removeLast()
            for m in mods.reversed() {
                try pause(0.012)
                flags.remove(m.flag)
                try post(key(m.code, down: false, flags: flags, modifier: true))
                heldKeys.removeLast()
            }
        } catch {
            releaseAll()
            throw error
        }
    }

    /// Modifiers down and up with no key between, as fingers starting a shortcut whose key another app takes.
    func tapModifiers(_ names: [String]) throws {
        let mods = try names.map { name -> (code: CGKeyCode, flag: CGEventFlags) in
            guard let m = modifierKeys[name] else { throw DriveError.usage("unknown modifier \(name)") }
            return m
        }
        trace("modifiers", ["names": names])
        do {
            var flags: CGEventFlags = []
            for m in mods {
                flags.insert(m.flag)
                try post(key(m.code, down: true, flags: flags, modifier: true))
                heldKeys.append((m.code, flags))
                try pause(0.012)
            }
            try pause(0.05)
            for m in mods.reversed() {
                flags.remove(m.flag)
                try post(key(m.code, down: false, flags: flags, modifier: true))
                heldKeys.removeLast()
                try pause(0.012)
            }
        } catch {
            releaseAll()
            throw error
        }
    }

    /// Keeps modifiers down through body, as fingers do during a drag.
    func holding(_ names: [String], _ body: () throws -> Void) throws {
        let mods = try names.map { name -> (code: CGKeyCode, flag: CGEventFlags) in
            guard let m = modifierKeys[name] else { throw DriveError.usage("unknown modifier \(name)") }
            return m
        }
        trace("holding", ["names": names])
        do {
            for m in mods {
                heldFlags.insert(m.flag)
                try post(key(m.code, down: true, flags: heldFlags, modifier: true))
                heldKeys.append((m.code, heldFlags))
                try pause(0.012)
            }
            try body()
            for m in mods.reversed() {
                heldFlags.remove(m.flag)
                try post(key(m.code, down: false, flags: heldFlags, modifier: true))
                heldKeys.removeLast()
                try pause(0.012)
            }
        } catch {
            releaseAll()
            throw error
        }
    }

    func type(_ text: String) throws {
        trace("type", ["text": text])
        do {
            for ch in text {
                let s = String(ch)
                let code = keyCodes[s.lowercased()] ?? 0
                var units = Array(s.utf16)
                let flags: CGEventFlags = ch.isUppercase ? .maskShift : []
                for down in [true, false] {
                    let e = key(code, down: down, flags: flags)
                    e.keyboardSetUnicodeString(stringLength: units.count, unicodeString: &units)
                    try post(e)
                    if down { heldKeys.append((code, flags)) } else { heldKeys.removeLast() }
                    try pause(0.03)
                }
                try pause(0.03)
            }
        } catch {
            releaseAll()
            throw error
        }
    }

    /// Holds one unmodified key down, typed as type() types it, for checks between key-down and key-up; keyUp lets go.
    func keyDown(_ key: String) throws {
        guard let code = keyCodes[key.lowercased()] else { throw DriveError.usage("unknown key \(key)") }
        trace("key-down", ["key": key])
        do {
            var units = Array(key.utf16)
            let e = self.key(code, down: true, flags: [])
            e.keyboardSetUnicodeString(stringLength: units.count, unicodeString: &units)
            try post(e)
            heldKeys.append((code, []))
        } catch {
            releaseAll()
            throw error
        }
    }

    /// Lets go of the key keyDown holds.
    func keyUp() throws {
        guard let (code, flags) = heldKeys.last else { return }
        trace("key-up", ["code": Int(code)])
        do {
            try post(key(code, down: false, flags: flags))
            heldKeys.removeLast()
        } catch {
            releaseAll()
            throw error
        }
    }

    private func mouse(_ type: CGEventType, _ p: CGPoint) -> CGEvent {
        let e = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: p, mouseButton: .left)!
        if !heldFlags.isEmpty { e.flags = heldFlags }
        return e
    }

    /// Glides the pointer in 10 ms steps, so hover-driven UI (Dock reveal, magnification) sees real motion.
    func move(to p: CGPoint, duration: Double = 0.15) throws {
        let start = Self.pointer()
        let steps = max(1, Int(duration / 0.01))
        for i in 1...steps {
            let t = Double(i) / Double(steps)
            try post(mouse(.mouseMoved, CGPoint(x: start.x + (p.x - start.x) * t, y: start.y + (p.y - start.y) * t)))
            try pause(0.01)
        }
    }

    /// Pushes against a screen edge: moves at the current point carrying a delta, which reveals or moves the Dock.
    func push(dx: Int64, dy: Int64, times: Int = 8) throws {
        let p = Self.pointer()
        for _ in 0..<times {
            let e = mouse(.mouseMoved, p)
            e.setIntegerValueField(.mouseEventDeltaX, value: dx)
            e.setIntegerValueField(.mouseEventDeltaY, value: dy)
            try post(e)
            try pause(0.03)
        }
    }

    func click(at p: CGPoint, count: Int = 1, glide: Bool = true) throws {
        let start = nowNs()
        if glide { try move(to: p) }
        trace("click", ["at": point(p), "count": count, "glide_ms": Double(nowNs() - start) / 1e6])
        do {
            for n in 1...count {
                let down = mouse(.leftMouseDown, p)
                down.setIntegerValueField(.mouseEventClickState, value: Int64(n))
                try post(down)
                heldMouse = p
                try pause(0.06)
                let up = mouse(.leftMouseUp, p)
                up.setIntegerValueField(.mouseEventClickState, value: Int64(n))
                try post(up)
                heldMouse = nil
                try pause(count > 1 ? 0.07 : 0.02)
            }
        } catch {
            releaseAll()
            throw error
        }
    }

    /// A click of the right or middle button at p.
    func otherClick(at p: CGPoint, button: CGMouseButton, glide: Bool = true) throws {
        if glide { try move(to: p) }
        trace("other-click", ["at": point(p), "button": button == .right ? "right" : "middle"])
        let (downType, upType): (CGEventType, CGEventType) = button == .right ? (.rightMouseDown, .rightMouseUp) : (.otherMouseDown, .otherMouseUp)
        do {
            let down = CGEvent(mouseEventSource: source, mouseType: downType, mouseCursorPosition: p, mouseButton: button)!
            down.setIntegerValueField(.mouseEventClickState, value: 1)
            try post(down)
            heldOther = (p, button)
            try pause(0.06)
            let up = CGEvent(mouseEventSource: source, mouseType: upType, mouseCursorPosition: p, mouseButton: button)!
            up.setIntegerValueField(.mouseEventClickState, value: 1)
            try post(up)
            heldOther = nil
            try pause(0.02)
        } catch {
            releaseAll()
            throw error
        }
    }

    /// Presses the button at p and holds it, for checks that run between mouse-down and mouse-up.
    func mouseDown(at p: CGPoint) throws {
        trace("mouse-down", ["at": point(p)])
        do {
            let down = mouse(.leftMouseDown, p)
            down.setIntegerValueField(.mouseEventClickState, value: 1)
            try post(down)
            heldMouse = p
        } catch {
            releaseAll()
            throw error
        }
    }

    /// Moves the held button to p in 10 ms steps of drag events, so mouseUp lets go at p.
    func drag(to p: CGPoint, duration: Double = 0.1) throws {
        guard let start = heldMouse else { return }
        trace("drag", ["from": point(start), "to": point(p)])
        do {
            let steps = max(1, Int(duration / 0.01))
            for i in 1...steps {
                let t = Double(i) / Double(steps)
                let q = CGPoint(x: start.x + (p.x - start.x) * t, y: start.y + (p.y - start.y) * t)
                try post(mouse(.leftMouseDragged, q))
                heldMouse = q
                try pause(0.01)
            }
        } catch {
            releaseAll()
            throw error
        }
    }

    /// Keeps the held button still where drag left it, as a hand resting mid-drag does: no events, so the app sees only
    /// its drag session's periodic updates or its own timers.
    func hold(_ seconds: Double) throws {
        trace("hold", ["at": heldMouse.map { point($0) as Any } ?? NSNull(), "s": seconds])
        do {
            try pause(seconds)
        } catch {
            releaseAll()
            throw error
        }
    }

    /// Releases the button mouseDown holds, where it went down or where drag left it.
    func mouseUp() throws {
        guard let p = heldMouse else { return }
        trace("mouse-up", ["at": point(p)])
        do {
            let up = mouse(.leftMouseUp, p)
            up.setIntegerValueField(.mouseEventClickState, value: 1)
            try post(up)
            heldMouse = nil
        } catch {
            releaseAll()
            throw error
        }
    }

    private func scroll(_ units: CGScrollEventUnit, dy: Int32, dx: Int32, phase: CGScrollPhase?) -> CGEvent {
        let e = CGEvent(scrollWheelEvent2Source: source, units: units, wheelCount: 2, wheel1: dy, wheel2: dx, wheel3: 0)!
        e.location = Self.pointer()
        if let phase {
            e.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            e.setIntegerValueField(.scrollWheelEventScrollPhase, value: Int64(phase.rawValue))
            e.setIntegerValueField(.scrollWheelEventMomentumPhase, value: 0)
        }
        return e
    }

    /// A trackpad swipe at the pointer: a began event, `steps` changed events of (dx, dy) points each, then ended, with no
    /// momentum. Negative dy moves content up, toward later pages.
    func swipe(dy: Int32, dx: Int32 = 0, steps: Int, interval: Double) throws {
        trace("swipe", ["at": point(Self.pointer()), "dy": dy, "dx": dx, "steps": steps, "interval_s": interval])
        do {
            try post(scroll(.pixel, dy: 0, dx: 0, phase: .began))
            swiping = true
            for _ in 0..<steps {
                try pause(interval)
                try post(scroll(.pixel, dy: dy, dx: dx, phase: .changed))
            }
            try pause(interval)
            try post(scroll(.pixel, dy: 0, dx: 0, phase: .ended))
            swiping = false
        } catch {
            releaseAll()
            throw error
        }
    }

    /// Mouse-wheel notches at the pointer, one line each and no phase. Negative notches move content up, toward later pages.
    func wheel(_ notches: Int, interval: Double) throws {
        trace("wheel", ["at": point(Self.pointer()), "notches": notches, "interval_s": interval])
        for i in 0..<abs(notches) {
            if i > 0 { try pause(interval) }
            try post(scroll(.line, dy: notches > 0 ? 1 : -1, dx: 0, phase: nil))
        }
    }

    /// Lets go of anything still held after an abort. Unchecked on purpose: a stuck key is worse.
    func releaseAll() {
        heldFlags = []
        if swiping { try? post(scroll(.pixel, dy: 0, dx: 0, phase: .cancelled), checked: false) }
        swiping = false
        if let p = heldMouse { try? post(mouse(.leftMouseUp, p), checked: false) }
        heldMouse = nil
        if let (p, button) = heldOther {
            try? post(CGEvent(mouseEventSource: source, mouseType: button == .right ? .rightMouseUp : .otherMouseUp, mouseCursorPosition: p, mouseButton: button)!, checked: false)
        }
        heldOther = nil
        for (code, flags) in heldKeys.reversed() {
            let modifier = modifierKeys.values.contains { $0.code == code }
            try? post(key(code, down: false, flags: modifier ? [] : flags, modifier: modifier), checked: false)
        }
        heldKeys.removeAll()
    }
}
