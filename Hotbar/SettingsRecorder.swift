import AppKit
import Carbon.HIToolbox
import HotbarCore
import Observation

/// One recorder listens at a time, for the toggle or a page. While it listens Hotbar's own hotkeys are off and every key
/// goes to it: Esc cancels, Delete clears, and any other combination is judged by `ShortcutVerdict`. An available one is
/// assigned and recording ends; anything else shows its verdict line and keeps listening (Paper 2b).
@Observable
final class ShortcutRecorder {
    /// Rick's open pick: on a clash with another of Hotbar's shortcuts, take it and clear it from the other instead of
    /// asking for another combination.
    static let replacesClashes = false

    private(set) var target: ShortcutTarget?
    /// The last combination refused, shown in the pill with the verdict line beside it.
    private(set) var attempt: Shortcut?
    private(set) var verdict: ShortcutVerdict?

    @ObservationIgnored private let shelf: ShelfController
    @ObservationIgnored private let hotKeys: HotKeyCenter
    @ObservationIgnored private var system: [Shortcut: String] = [:]
    @ObservationIgnored private var monitors: [Any] = []

    init(shelf: ShelfController, hotKeys: HotKeyCenter) {
        self.shelf = shelf
        self.hotKeys = hotKeys
    }

    func start(_ target: ShortcutTarget) {
        if self.target != nil { stop() }
        self.target = target
        attempt = nil
        verdict = nil
        hotKeys.suspended = true
        let hotKeysDefaults = UserDefaults(suiteName: "com.apple.symbolichotkeys")?.dictionary(forKey: "AppleSymbolicHotKeys")
        system = SystemShortcuts.parse(hotKeysDefaults ?? [:])
        let keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.target != nil else { return event }
            self.received(event)
            return nil
        }
        let clicks = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            self?.stop()
            return event
        }
        monitors = [keys, clicks].compactMap { $0 }
        AccessibilityNotification.Announcement("Recording").post()
    }

    /// Ends recording without a change: Esc, a click elsewhere, the window closing or losing focus.
    func stop() {
        guard target != nil else { return }
        for monitor in monitors { NSEvent.removeMonitor(monitor) }
        monitors = []
        target = nil
        attempt = nil
        verdict = nil
        hotKeys.suspended = false
    }

    private func received(_ event: NSEvent) {
        guard let target, !event.isARepeat else { return }
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if flags.isEmpty, event.keyCode == UInt16(kVK_Escape) {
            stop()
            return
        }
        if flags.isEmpty, event.keyCode == UInt16(kVK_Delete) || event.keyCode == UInt16(kVK_ForwardDelete) {
            finish([Library.assign(nil, to: target)])
            return
        }
        var modifiers: Shortcut.Modifiers = []
        if flags.contains(.command) { modifiers.insert(.command) }
        if flags.contains(.option) { modifiers.insert(.option) }
        if flags.contains(.control) { modifiers.insert(.control) }
        if flags.contains(.shift) { modifiers.insert(.shift) }
        let shortcut = Shortcut(keyCode: event.keyCode, modifiers: modifiers)
        let library = shelf.library
        var verdict = ShortcutVerdict.of(shortcut, for: target, in: library, system: system, carbonTaken: false)
        if verdict == .available, library.owner(of: shortcut) != target {
            verdict = ShortcutVerdict.of(shortcut, for: target, in: library, system: system,
                                         carbonTaken: hotKeys.isTaken(shortcut))
        }
        shelf.stateLog?.record(.shortcutRecorded, reason: verdict.logName, page: target.page, path: shortcut.display)
        switch verdict {
        case .available:
            finish([Library.assign(shortcut, to: target)])
        case let .hotbar(owner) where Self.replacesClashes:
            finish(replacing(shortcut, from: owner, in: library) + [Library.assign(shortcut, to: target)])
        default:
            attempt = shortcut
            self.verdict = verdict
            if let message = message(verdict) { AccessibilityNotification.Announcement(message).post() }
        }
    }

    /// The verdict line, worded by HotbarCore.
    func message(_ verdict: ShortcutVerdict?) -> String? {
        verdict?.message { [shelf] id in shelf.library.page(id)?.title }
    }

    /// Clears the combination from its owner. A page holding it only as its positional default needs no edit: the
    /// target taking it explicitly removes the default.
    private func replacing(_ shortcut: Shortcut, from owner: ShortcutTarget, in library: Library) -> [Edit] {
        switch owner {
        case .toggle: [.setToggleShortcut(nil)]
        case let .page(id): library.page(id)?.shortcut == shortcut ? [.setPageShortcut(id, nil)] : []
        }
    }

    /// Applies while Hotbar's hotkeys are still off, so they come back once, already reconciled.
    private func finish(_ edits: [Edit]) {
        shelf.apply(edits, reason: nil)
        stop()
    }
}

extension ShortcutTarget {
    var page: PageID? {
        if case let .page(id) = self { id } else { nil }
    }
}

extension ShortcutVerdict {
    /// The state log's word for the verdict.
    var logName: String {
        switch self {
        case .available: "available"
        case .invalid: "invalid"
        case .hotbar: "hotbar"
        case .system: "system"
        case .otherApp: "other_app"
        }
    }
}
