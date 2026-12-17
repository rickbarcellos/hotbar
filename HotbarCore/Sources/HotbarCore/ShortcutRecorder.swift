import Foundation

extension Shortcut {
    /// Key names by `kVK_*` code, as macOS menus print them. Keys missing here can't be recorded.
    static let keyNames: [UInt16: String] = [
        0x00: "A", 0x0B: "B", 0x08: "C", 0x02: "D", 0x0E: "E", 0x03: "F", 0x05: "G", 0x04: "H", 0x22: "I", 0x26: "J",
        0x28: "K", 0x25: "L", 0x2E: "M", 0x2D: "N", 0x1F: "O", 0x23: "P", 0x0C: "Q", 0x0F: "R", 0x01: "S", 0x11: "T",
        0x20: "U", 0x09: "V", 0x0D: "W", 0x07: "X", 0x10: "Y", 0x06: "Z",
        0x1D: "0", 0x12: "1", 0x13: "2", 0x14: "3", 0x15: "4", 0x17: "5", 0x16: "6", 0x1A: "7", 0x1C: "8", 0x19: "9",
        0x18: "=", 0x1B: "-", 0x1E: "]", 0x21: "[", 0x27: "'", 0x29: ";", 0x2A: "\\", 0x2B: ",", 0x2C: "/", 0x2F: ".",
        0x32: "`", 0x31: "Space", 0x24: "Return", 0x30: "Tab", 0x33: "Delete", 0x75: "⌦",
        0x7B: "←", 0x7C: "→", 0x7D: "↓", 0x7E: "↑", 0x73: "Home", 0x77: "End", 0x74: "Page Up", 0x79: "Page Down",
        0x7A: "F1", 0x78: "F2", 0x63: "F3", 0x76: "F4", 0x60: "F5", 0x61: "F6", 0x62: "F7", 0x64: "F8", 0x65: "F9",
        0x6D: "F10", 0x67: "F11", 0x6F: "F12", 0x69: "F13", 0x6B: "F14", 0x71: "F15", 0x6A: "F16", 0x40: "F17",
        0x4F: "F18", 0x50: "F19", 0x5A: "F20",
    ]

    static let functionKeys: Set<UInt16> = [0x7A, 0x78, 0x63, 0x76, 0x60, 0x61, 0x62, 0x64, 0x65, 0x6D, 0x67, 0x6F, 0x69,
                                            0x6B, 0x71, 0x6A, 0x40, 0x4F, 0x50, 0x5A]

    /// The key's name, or nil for a key the recorder doesn't take.
    public var keyName: String? { Self.keyNames[keyCode] }

    var localizedKeyName: String? {
        guard let keyName, keyName.count > 1, !Self.functionKeys.contains(keyCode) else { return keyName }
        return hotbarText(keyName)
    }

    public var localizedDisplay: String { display(key: localizedKeyName ?? "?") }

    /// "⌥⌘1", "⌃⌥⌘H", "⌥ Space": modifiers in the system's order, and a space before a key named in words.
    public var display: String { display(key: keyName ?? "?") }

    private func display(key: String) -> String {
        var text = ""
        if modifiers.contains(.control) { text += "⌃" }
        if modifiers.contains(.option) { text += "⌥" }
        if modifiers.contains(.shift) { text += "⇧" }
        if modifiers.contains(.command) { text += "⌘" }
        return key.count > 1 && !text.isEmpty ? text + " " + key : text + key
    }
}

/// What a shortcut is for: the toggle, or one page.
public enum ShortcutTarget: Hashable, Sendable {
    case toggle
    case page(PageID)
}

/// Whether the recorder can take a combination, and if not, why (Paper 2b's line under the field).
public enum ShortcutVerdict: Hashable, Sendable {
    case available
    /// A key the recorder doesn't take, or one with no ⌘, ⌥ or ⌃ (function keys may go bare).
    case invalid
    /// Another of Hotbar's own shortcuts has it.
    case hotbar(ShortcutTarget)
    /// A macOS shortcut that is turned on, by its feature's name.
    case system(String)
    /// Carbon refused a test registration. Carbon never says which app, so the copy can't name it.
    case otherApp

    /// One line, as few words as possible. Nil when the combination is available.
    public func message(pageTitle: (PageID) -> String?) -> String? {
        switch self {
        case .available: nil
        case .invalid: hotbarText("Add ⌘, ⌥ or ⌃")
        case .hotbar(.toggle): hotbarText("Used by Show shelf")
        case let .hotbar(.page(id)): hotbarText("Used by %@", pageTitle(id) ?? hotbarText("another page"))
        case let .system(name): hotbarText("Used by %@", hotbarText(name))
        case .otherApp: hotbarText("Used by another app")
        }
    }

    /// Decides in order: a key or modifiers the recorder can't take, Hotbar's own shortcuts, macOS's own, then
    /// Carbon's verdict. Re-recording a target's own combination is available. `carbonTaken` is the test registration's
    /// result, which callers ask for only when the earlier rules pass, because Hotbar's own registrations also come back
    /// taken.
    public static func of(_ shortcut: Shortcut, for target: ShortcutTarget, in library: Library,
                          system: [Shortcut: String], carbonTaken: Bool) -> ShortcutVerdict {
        guard shortcut.keyName != nil else { return .invalid }
        let bare = shortcut.modifiers.isDisjoint(with: [.command, .option, .control])
        if bare, !Shortcut.functionKeys.contains(shortcut.keyCode) { return .invalid }
        if let owner = library.owner(of: shortcut), owner != target { return .hotbar(owner) }
        if let name = system[shortcut] { return .system(name) }
        if library.owner(of: shortcut) == target { return .available }
        return carbonTaken ? .otherApp : .available
    }
}

extension Library {
    /// Which of Hotbar's shortcuts uses the combination: the toggle, a page's own, or a page's positional default.
    public func owner(of shortcut: Shortcut) -> ShortcutTarget? {
        if toggleShortcut == shortcut { return .toggle }
        return zip(pages, pageShortcuts).first { $0.1 == shortcut }.map { .page($0.0.id) }
    }

    /// The edit that gives the target the combination, or none when nil.
    public static func assign(_ shortcut: Shortcut?, to target: ShortcutTarget) -> Edit {
        switch target {
        case .toggle: .setToggleShortcut(shortcut)
        case let .page(id): .setPageShortcut(id, shortcut)
        }
    }
}

/// macOS's own keyboard shortcuts, from the `com.apple.symbolichotkeys` preferences' `AppleSymbolicHotKeys`. Each entry
/// is an id with `enabled` and `value.parameters` of (character, key code, modifier flags). Only turned-on entries with a
/// key code count; the name is the feature's, from a short table, or "macOS".
public enum SystemShortcuts {
    static let names: [Int: String] = [
        64: "Spotlight", 65: "Spotlight", 60: "Input Sources", 61: "Input Sources",
        32: "Mission Control", 34: "Mission Control", 33: "App Exposé", 35: "App Exposé", 36: "Show Desktop", 37: "Show Desktop",
        79: "Mission Control", 80: "Mission Control", 81: "Mission Control", 82: "Mission Control",
        118: "Mission Control", 119: "Mission Control", 120: "Mission Control", 121: "Mission Control", 122: "Mission Control",
        123: "Mission Control", 124: "Mission Control", 125: "Mission Control", 126: "Mission Control",
        28: "Screenshots", 29: "Screenshots", 30: "Screenshots", 31: "Screenshots", 184: "Screenshots",
        52: "Dock", 27: "Keyboard", 7: "Keyboard", 8: "Keyboard", 9: "Keyboard", 10: "Keyboard", 11: "Keyboard",
        12: "Keyboard", 13: "Keyboard", 57: "Keyboard", 98: "Help", 162: "Accessibility", 15: "Accessibility",
        17: "Accessibility", 19: "Accessibility", 21: "Accessibility", 23: "Accessibility", 25: "Accessibility",
        26: "Accessibility", 163: "Notification Center", 175: "Do Not Disturb", 190: "Quick Note", 222: "Stage Manager",
    ]

    public static func parse(_ hotKeys: [String: Any]) -> [Shortcut: String] {
        var shortcuts: [Shortcut: String] = [:]
        for (key, entry) in hotKeys.sorted(by: { (Int($0.key) ?? 0) < (Int($1.key) ?? 0) }) {
            guard let id = Int(key), let entry = entry as? [String: Any], (entry["enabled"] as? Bool) ?? false,
                  let value = entry["value"] as? [String: Any], let parameters = value["parameters"] as? [Int],
                  parameters.count >= 3, parameters[1] >= 0, parameters[1] < 0xFFFF
            else { continue }
            let flags = parameters[2]
            var modifiers: Shortcut.Modifiers = []
            if flags & 0x20000 != 0 { modifiers.insert(.shift) }
            if flags & 0x40000 != 0 { modifiers.insert(.control) }
            if flags & 0x80000 != 0 { modifiers.insert(.option) }
            if flags & 0x100000 != 0 { modifiers.insert(.command) }
            let shortcut = Shortcut(keyCode: UInt16(parameters[1]), modifiers: modifiers)
            if shortcuts[shortcut] == nil || shortcuts[shortcut] == "macOS" { shortcuts[shortcut] = names[id] ?? "macOS" }
        }
        return shortcuts
    }
}
