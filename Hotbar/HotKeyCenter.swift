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

/// Registers the toggle shortcut with Carbon, which needs no permission.
final class HotKeyCenter {
    fileprivate static weak var current: HotKeyCenter?
    private static let log = Logger(subsystem: "app.hotbar.Hotbar", category: "hotkey")

    fileprivate let onPress: () -> Void
    private var handler: EventHandlerRef?
    private var registration: EventHotKeyRef?

    init(shortcut: Shortcut, onPress: @escaping () -> Void) {
        self.onPress = onPress
        HotKeyCenter.current = self
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let installed = InstallEventHandler(GetApplicationEventTarget(), hotKeyPressed, 1, &spec, nil, &handler)
        if installed != noErr { Self.log.error("InstallEventHandler failed: \(installed)") }
        let registered = RegisterEventHotKey(UInt32(shortcut.keyCode), shortcut.carbonModifiers,
                                             EventHotKeyID(signature: 0x4854_4252, id: 1), GetApplicationEventTarget(), 0, &registration)
        if registered != noErr { Self.log.error("RegisterEventHotKey failed: \(registered)") }
    }
}

nonisolated private func hotKeyPressed(_ next: EventHandlerCallRef?, _ event: EventRef?, _ user: UnsafeMutableRawPointer?) -> OSStatus {
    MainActor.assumeIsolated { HotKeyCenter.current?.onPress() }
    return noErr
}
