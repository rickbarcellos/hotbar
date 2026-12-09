import Carbon.HIToolbox
import HotbarCore
import os

extension Shortcut {
    /// ⌃⌥⌘H, until the shortcut recorder exists.
    static let defaultToggle = Shortcut(keyCode: UInt16(kVK_ANSI_H), modifiers: [.control, .option, .command])

    var carbonModifiers: UInt32 {
        var flags = 0
        if modifiers.contains(.command) { flags |= cmdKey }
        if modifiers.contains(.shift) { flags |= shiftKey }
        if modifiers.contains(.option) { flags |= optionKey }
        if modifiers.contains(.control) { flags |= controlKey }
        return UInt32(flags)
    }
}

/// Registers the toggle and page shortcuts with Carbon, which needs no permission. Each registration's id is its
/// binding's position plus one, so the handler knows which shortcut fired.
final class HotKeyCenter {
    fileprivate static weak var current: HotKeyCenter?
    private static let log = Logger(subsystem: "app.hotbar.Hotbar", category: "hotkey")

    private let actions: [() -> Void]
    private var handler: EventHandlerRef?
    private var registrations: [EventHotKeyRef] = []

    /// A shortcut another app holds, or a repeat, is logged and skipped.
    init(_ bindings: [(shortcut: Shortcut, action: () -> Void)]) {
        actions = bindings.map(\.action)
        HotKeyCenter.current = self
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let installed = InstallEventHandler(GetApplicationEventTarget(), hotKeyPressed, 1, &spec, nil, &handler)
        if installed != noErr { Self.log.error("InstallEventHandler failed: \(installed)") }
        for (index, binding) in bindings.enumerated() {
            let shortcut = binding.shortcut
            var registration: EventHotKeyRef?
            let registered = RegisterEventHotKey(UInt32(shortcut.keyCode), shortcut.carbonModifiers,
                                                 EventHotKeyID(signature: hotKeySignature, id: UInt32(index + 1)),
                                                 GetApplicationEventTarget(), 0, &registration)
            if registered == noErr, let registration {
                registrations.append(registration)
            } else {
                Self.log.error("RegisterEventHotKey \(shortcut.keyCode) with modifiers \(shortcut.modifiers.rawValue) failed: \(registered)")
            }
        }
    }

    fileprivate func pressed(_ id: UInt32) {
        guard id >= 1, id <= actions.count else { return }
        actions[Int(id) - 1]()
    }
}

nonisolated private let hotKeySignature: OSType = 0x4854_4252

nonisolated private func hotKeyPressed(_ next: EventHandlerCallRef?, _ event: EventRef?, _ user: UnsafeMutableRawPointer?) -> OSStatus {
    var id = EventHotKeyID()
    let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                                   MemoryLayout<EventHotKeyID>.size, nil, &id)
    guard status == noErr, id.signature == hotKeySignature else { return status == noErr ? OSStatus(eventNotHandledErr) : status }
    MainActor.assumeIsolated { HotKeyCenter.current?.pressed(id.id) }
    return noErr
}
