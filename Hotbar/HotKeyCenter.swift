import Carbon.HIToolbox
import HotbarCore
import os

extension Shortcut {
    var carbonModifiers: UInt32 {
        var flags = 0
        if modifiers.contains(.command) { flags |= cmdKey }
        if modifiers.contains(.shift) { flags |= shiftKey }
        if modifiers.contains(.option) { flags |= optionKey }
        if modifiers.contains(.control) { flags |= controlKey }
        return UInt32(flags)
    }
}

/// Registers the toggle and page shortcuts with Carbon, which needs no permission. `reconcile` keeps the registrations in
/// step with the library, touching only the combinations that changed; each registration's id maps to its target, so a
/// press finds its page by id even after the pages move. Carbon sends a combination to every app that registered it, so
/// Hotbar never shares one: a combination another app holds is skipped when registering, and given up on a press when the
/// other app took it later.
final class HotKeyCenter {
    fileprivate static weak var current: HotKeyCenter?
    private static let log = Logger(subsystem: "app.hotbar.Hotbar", category: "hotkey")

    private struct Registration {
        let ref: EventHotKeyRef
        let id: UInt32
        var target: ShortcutTarget
    }

    var onPress: ((ShortcutTarget) -> Void)?
    /// While the shortcut recorder listens, nothing is registered, so a press reaches the recorder.
    var suspended = false {
        didSet {
            guard suspended != oldValue, let library else { return }
            reconcile(library)
        }
    }

    private let stateLog: StateLog?
    private var handler: EventHandlerRef?
    private var registrations: [Shortcut: Registration] = [:]
    private var failed: [Shortcut] = []
    private var nextID: UInt32 = 1
    private var library: Library?
    private var logged = false

    init(stateLog: StateLog?) {
        self.stateLog = stateLog
        HotKeyCenter.current = self
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let installed = InstallEventHandler(GetApplicationEventTarget(), hotKeyPressed, 1, &spec, nil, &handler)
        if installed != noErr { Self.log.error("InstallEventHandler failed: \(installed)") }
    }

    /// The toggle and every page's shortcut while Global shortcuts is on, none while it's off or the recorder listens.
    /// A combination another app holds is logged and skipped, and tried again on the next reconcile.
    func reconcile(_ library: Library) {
        self.library = library
        var wanted: [Shortcut: ShortcutTarget] = [:]
        if library.settings.globalShortcuts, !suspended {
            for (page, shortcut) in zip(library.pages, library.pageShortcuts) {
                if let shortcut { wanted[shortcut] = .page(page.id) }
            }
            if let toggle = library.toggleShortcut { wanted[toggle] = .toggle }
        }
        var changed = !logged
        for (shortcut, registration) in registrations where wanted[shortcut] == nil {
            UnregisterEventHotKey(registration.ref)
            registrations[shortcut] = nil
            changed = true
        }
        var failed: [Shortcut] = []
        for (shortcut, target) in wanted.sorted(by: { $0.key.display < $1.key.display }) {
            if registrations[shortcut] != nil {
                registrations[shortcut]?.target = target
                continue
            }
            if isTaken(shortcut) {
                Self.log.info("\(shortcut.display, privacy: .public) belongs to another app; not registered")
                failed.append(shortcut)
                continue
            }
            let id = nextID
            nextID += 1
            if register(shortcut, id: id, target: target) {
                changed = true
            } else {
                failed.append(shortcut)
            }
        }
        if failed != self.failed { changed = true }
        self.failed = failed
        guard changed else { return }
        logged = true
        stateLog?.record(.hotkeys, reason: failed.isEmpty ? nil : failed.map(\.display).joined(separator: ","),
                         index: registrations.count)
    }

    /// Whether another app holds the combination: a test registration, released at once. Hotbar's own registrations
    /// are off while the recorder listens, so they never count.
    func isTaken(_ shortcut: Shortcut) -> Bool {
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(UInt32(shortcut.keyCode), shortcut.carbonModifiers,
                                         EventHotKeyID(signature: hotKeySignature, id: 0), GetApplicationEventTarget(),
                                         OptionBits(kEventHotKeyExclusive), &ref)
        if let ref { UnregisterEventHotKey(ref) }
        return status == eventHotKeyExistsErr
    }

    private func register(_ shortcut: Shortcut, id: UInt32, target: ShortcutTarget) -> Bool {
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(UInt32(shortcut.keyCode), shortcut.carbonModifiers,
                                         EventHotKeyID(signature: hotKeySignature, id: id), GetApplicationEventTarget(), 0, &ref)
        guard status == noErr, let ref else {
            Self.log.error("RegisterEventHotKey \(shortcut.display, privacy: .public) failed: \(status)")
            return false
        }
        registrations[shortcut] = Registration(ref: ref, id: id, target: target)
        return true
    }

    fileprivate func pressed(_ id: UInt32) {
        guard let (shortcut, registration) = registrations.first(where: { $0.value.id == id }) else { return }
        guard ownsAlone(shortcut, registration) else { return }
        onPress?(registration.target)
    }

    /// Whether Hotbar is the only app holding the combination. Another app may have registered it after Hotbar did, and
    /// then the press is that app's too (CleanShot's capture on ⌥⌘1): Hotbar lets the combination go, ignores the press
    /// and logs the combination as failed until the next reconcile.
    private func ownsAlone(_ shortcut: Shortcut, _ registration: Registration) -> Bool {
        UnregisterEventHotKey(registration.ref)
        registrations[shortcut] = nil
        if !isTaken(shortcut), register(shortcut, id: registration.id, target: registration.target) { return true }
        Self.log.info("\(shortcut.display, privacy: .public) is another app's too; let go")
        if !failed.contains(shortcut) { failed.append(shortcut) }
        stateLog?.record(.hotkeys, reason: failed.map(\.display).joined(separator: ","), index: registrations.count)
        return false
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
