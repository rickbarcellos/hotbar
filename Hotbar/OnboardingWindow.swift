import AppKit
import Carbon.HIToolbox
import HotbarCore
import Observation
import ServiceManagement
import SwiftUI

/// First run (Paper Onboarding PaA). HotbarCore's `Onboarding` decides when it shows, when Continue is on and what each
/// answer writes; this holds the step on screen, writes each answer through `ShelfController.apply`, and saves where the
/// user is under "onboarding" in UserDefaults after every move, so quitting partway resumes there.
@Observable
final class OnboardingModel {
    private(set) var step: OnboardingStep
    private(set) var library: Library
    var draft: Onboarding.Draft {
        didSet { UserDefaults.standard.set(draft.stored, forKey: Self.draftKey) }
    }
    /// What Look's slider shows before the user touches it: the shelf's opacity now.
    var sliderOpacity: Double
    private(set) var trial = ShortcutTrial.waiting
    private(set) var login = SMAppService.Status.notRegistered
    private(set) var dockEdge = DockEdge.bottom
    private(set) var offersRecommended = false
    private(set) var dockApps: [AppRef] = []
    /// The apps + offers beside the pages made, nil until they're read.
    private(set) var apps: [InstalledApp]?
    /// Continue was pressed on a pick that reads this Mac's apps, and the pages aren't made yet.
    private(set) var isOrganizing = false
    @ObservationIgnored private var reading: Task<Void, Never>?
    /// The Welcome fan plays once per launch, the first time Welcome shows.
    private(set) var playsFan = false
    @ObservationIgnored private var fanPlayed = false
    /// A click or a key press on Welcome settles the fan.
    var settleFan = false
    let recorder: ShortcutRecorder

    @ObservationIgnored let shelf: ShelfController
    @ObservationIgnored private let hotKeys: HotKeyCenter
    @ObservationIgnored var onFinish: (() -> Void)?
    /// Shows a colourway on the Dock icon while Icon is up; nil puts the library's back.
    @ObservationIgnored var previewIcon: ((Colorway?) -> Void)?
    @ObservationIgnored private var flagsMonitor: Any?
    @ObservationIgnored private(set) var finished = false

    static let recordKey = "onboarding"
    static let draftKey = "onboardingDraft"

    static var record: OnboardingRecord? {
        OnboardingRecord(stored: UserDefaults.standard.string(forKey: recordKey))
    }

    init(step: OnboardingStep, shelf: ShelfController, hotKeys: HotKeyCenter) {
        self.step = step
        self.shelf = shelf
        self.hotKeys = hotKeys
        library = shelf.library
        sliderOpacity = shelf.library.settings.opacity
        if case .at = Self.record {
            draft = Onboarding.Draft(stored: UserDefaults.standard.data(forKey: Self.draftKey))
        } else {
            draft = Onboarding.Draft()
            UserDefaults.standard.removeObject(forKey: Self.draftKey)
        }
        recorder = ShortcutRecorder(shelf: shelf, hotKeys: hotKeys)
    }

    /// The recorder writes and then stops, so Try it starts once it has.
    func libraryChanged(_ library: Library) {
        self.library = library
        DispatchQueue.main.async { [weak self] in
            guard let self, step == .shortcut, recorder.target == nil, self.library.toggleShortcut != nil, flagsMonitor == nil else { return }
            startTrial()
        }
    }

    var canContinue: Bool {
        !isOrganizing && Onboarding.canContinue(step, library: library, draft: draft)
    }

    var canSkip: Bool { Onboarding.canSkip(step, draft: draft) }

    /// A page's name is being typed, so Return keeps it instead of continuing.
    var isNaming: Bool {
        step == .firstPage && draft.firstPageScreen == .pages && draft.organized?.arrangement.typedName != nil
    }

    // MARK: Moving between steps

    /// Shows the step and saves it as where the user is.
    func enter(_ next: OnboardingStep) {
        leave()
        step = next
        UserDefaults.standard.set(OnboardingRecord.at(next).stored, forKey: Self.recordKey)
        shelf.stateLog?.record(.onboardingStep, reason: next.rawValue)
        switch next {
        case .welcome:
            playsFan = !fanPlayed
            fanPlayed = true
            settleFan = false
        case .shortcut:
            let system = SystemShortcuts.parse(UserDefaults(suiteName: "com.apple.symbolichotkeys")?
                .dictionary(forKey: "AppleSymbolicHotKeys") ?? [:])
            let taken = library.toggleShortcut == Onboarding.recommendedShortcut ? false : hotKeys.isTaken(Onboarding.recommendedShortcut)
            offersRecommended = Onboarding.offersRecommendedShortcut(in: library, system: system, carbonTaken: taken)
            if library.toggleShortcut == nil { recorder.start(.toggle) } else { startTrial() }
        case .firstPage:
            show(draft.firstPageScreen)
        case .icon:
            if let icon = draft.icon { previewIcon?(icon) }
        case .look:
            sliderOpacity = draft.opacity ?? library.settings.opacity
            if let opacity = draft.opacity { shelf.view.setOpacity(opacity) }
            shelf.showBesideOnboarding()
        case .placement:
            dockEdge = DockPreferences.read().edge
        case .login:
            login = LoginItem.status
        case .done:
            shelf.showBesideOnboarding()
        }
    }

    /// Undoes what a step only previewed and stops what it listens to.
    private func leave() {
        recorder.stop()
        stopTrial()
        stopReading()
        switch step {
        case .icon: previewIcon?(nil)
        case .look:
            shelf.view.setOpacity(library.settings.opacity)
            shelf.closeForOnboarding()
        case .done where !finished: shelf.closeForOnboarding()
        default: break
        }
    }

    func goBack() {
        guard step.hasBack else { return }
        if step == .firstPage, draft.firstPageScreen != .offer {
            draft.organized?.arrangement.finishNaming()
            show(.offer)
        } else {
            enter(step.previous)
        }
    }

    func skip() {
        guard canSkip else { return }
        switch step {
        case .shortcut:
            draft.numberKeys = nil
            answer(.skipShortcuts, log: "shortcut=none")
        case .firstPage:
            draft.pick = nil
            answer(.skipFirstPage, log: "first_page=skipped")
        default: break
        }
        advance()
    }

    func proceed() {
        guard canContinue else { return }
        switch step {
        case .shortcut:
            shelf.stateLog?.record(.onboardingAnswer, reason: "shortcut=\(library.toggleShortcut?.display ?? "none")")
            if let on = draft.numberKeys { answer(.numberKeys(on), log: "number_keys=\(on ? "on" : "off")") }
        case .firstPage:
            guard answerFirstPage() else { return }
        case .icon:
            if let icon = draft.icon { answer(.icon(icon), log: "icon=\(icon.rawValue)") }
        case .look:
            if let opacity = draft.opacity { answer(.opacity(opacity), log: "opacity=\((opacity * 100).rounded() / 100)") }
        case .placement:
            if let placement = draft.placement { answer(.placement(placement), log: "placement=\(placement.logName)") }
            if let stayOpen = draft.stayOpen { answer(.stayOpen(stayOpen), log: "stay_open=\(stayOpen.rawValue)") }
        case .login:
            shelf.stateLog?.record(.onboardingAnswer, reason: "login=\(login == .enabled || login == .requiresApproval ? "on" : "off")")
        case .welcome, .done:
            break
        }
        advance()
    }

    private func advance() {
        guard let next = step.next else { return finish() }
        enter(next)
    }

    private func answer(_ answer: Onboarding.Answer, log: String) {
        let edits = Onboarding.edits(for: answer, in: library, written: draft.written)
        if step == .firstPage { draft.written = Onboarding.written(by: edits, in: library, before: draft.written) }
        shelf.apply(edits, reason: nil)
        library = shelf.library
        shelf.stateLog?.record(.onboardingAnswer, reason: log)
    }

    /// Done: saved as finished, the library written even when no answer changed it, and the shelf left open for the
    /// app delegate to hand focus to.
    private func finish() {
        finished = true
        recorder.stop()
        stopTrial()
        UserDefaults.standard.set(OnboardingRecord.finished.stored, forKey: Self.recordKey)
        UserDefaults.standard.removeObject(forKey: Self.draftKey)
        shelf.apply([], reason: nil)
        shelf.stateLog?.record(.onboardingClosed, reason: "done")
        onFinish?()
    }

    /// The red button: nothing more is written, and the next launch resumes at this step.
    func closed() {
        guard !finished else { return }
        leave()
        shelf.stateLog?.record(.onboardingClosed, reason: "closed:\(step.rawValue)")
    }

    // MARK: Shortcut

    func useRecommended() {
        recorder.stop()
        answer(.shortcut(Onboarding.recommendedShortcut), log: "shortcut_use=\(Onboarding.recommendedShortcut.display)")
        startTrial()
    }

    func record() {
        stopTrial()
        recorder.start(.toggle)
    }

    /// The toggle's hotkey fired. On Try it it proves the shortcut works and opens nothing.
    func consumeToggle() -> Bool {
        guard step == .shortcut, recorder.target == nil, library.toggleShortcut != nil else { return false }
        trial = trial.pressed()
        shelf.stateLog?.record(.onboardingTrial, reason: "works")
        return true
    }

    private func startTrial() {
        stopTrial()
        trial = .waiting
        guard let shortcut = library.toggleShortcut else { return }
        let wanted = shortcut.eventModifiers
        flagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            guard let self else { return event }
            let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
            if !wanted.isEmpty, flags.isSuperset(of: wanted) { self.modifiersDown() }
            return event
        }
    }

    private func stopTrial() {
        if let flagsMonitor { NSEvent.removeMonitor(flagsMonitor) }
        flagsMonitor = nil
    }

    private func modifiersDown() {
        let before = trial
        trial = trial.modifiersDown(at: ProcessInfo.processInfo.systemUptime)
        guard trial != before else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + Onboarding.trialTimeout + 0.05) { [weak self] in
            guard let self, step == .shortcut else { return }
            let ticked = trial.tick(at: ProcessInfo.processInfo.systemUptime)
            if ticked == .failed, trial != .failed { shelf.stateLog?.record(.onboardingTrial, reason: "failed") }
            trial = ticked
        }
    }

    // MARK: First page

    /// Picking reads nothing. Another pick drops the pages being made for the last one.
    func choose(_ pick: PagesPick) {
        guard pick != draft.pick else { return }
        stopReading()
        draft.pick = pick
    }

    /// Continue on First page: writes what's on screen, or leads from the offer to the pick's screen. Returns whether the
    /// step is answered.
    private func answerFirstPage() -> Bool {
        switch draft.firstPageScreen {
        case .offer:
            guard let pick = draft.pick else { return false }
            let screen = Onboarding.screen(for: pick)
            if screen == .pages, let version = pick.version { organize(version) } else { show(screen) }
            return false
        case .pages:
            draft.organized?.arrangement.finishNaming()
            guard let pages = draft.organized?.arrangement.pages else { return false }
            answer(.pages(pages), log: "pages=\(pages.count)")
            return true
        case .own:
            answer(.firstPage(title: draft.title, apps: draft.apps), log: "first_page=\(draft.apps.count)")
            return true
        }
    }

    /// Shows one of First page's screens. Making their own page starts from the library's first until First page has written
    /// any, and offers the Dock's apps as they are now. The pages made need the app list again after a quit.
    private func show(_ screen: FirstPageScreen) {
        stopReading()
        draft.screen = screen
        switch screen {
        case .offer: break
        case .pages:
            if apps == nil { read { _ in } }
        case .own:
            dockApps = LibraryFile.dockApps().filter { !AppUsageReader.isHotbar($0.bundleID) }
            if draft.written == nil, draft.title.isEmpty, draft.apps.isEmpty {
                let page = Onboarding.Draft.firstPage(of: library)
                draft.title = page.title
                draft.apps = page.apps
            }
        }
    }

    /// Makes the version's pages and shows them. The version already made keeps its edits.
    private func organize(_ version: Organize.Version) {
        guard draft.organized?.version != version else { return show(.pages) }
        read { [weak self] usage in
            guard let self else { return }
            let result = Organize.pages(version, from: usage, besides: Onboarding.otherPages(in: library, written: draft.written))
            guard let arrangement = try? PageArrangement(pages: result.pages) else { return }
            draft.organized = Onboarding.Draft.Organized(version: version, basis: result.basis, arrangement: arrangement)
            shelf.stateLog?.record(.onboardingOrganize, reason: "made:\(version.rawValue):\(result.basis.rawValue)", index: result.pages.count)
            show(.pages)
        }
        isOrganizing = true
    }

    /// Reads this Mac's apps off the main actor. Leaving the screen or changing the pick first drops what it finds.
    private func read(then use: @escaping (AppUsage) -> Void) {
        stopReading()
        shelf.stateLog?.record(.onboardingOrganize, reason: "read")
        reading = Task { [weak self] in
            let usage = await AppUsageReader.read()
            guard let self, !Task.isCancelled else { return }
            isOrganizing = false
            let elsewhere = Set(Onboarding.otherPages(in: library, written: draft.written).flatMap(\.items).map(\.path))
            apps = usage.installed.filter { !elsewhere.contains($0.app.path) }
            use(usage)
        }
    }

    private func stopReading() {
        reading?.cancel()
        reading = nil
        isOrganizing = false
    }

    func toggleDockApp(_ app: AppRef) {
        draft.toggle(app)
    }

    /// An app dragged within the well lands at `cell` by the shelf's drop rule (Paper 3c).
    func moveApp(_ app: AppRef, to cell: Int) {
        guard draft.move(app, to: cell), let index = draft.apps.firstIndex(of: app) else { return }
        shelf.stateLog?.record(.onboardingWell, reason: "moved", app: app.bundleID, index: index)
    }

    /// An app dragged out of the well comes off the page.
    func removeApp(_ app: AppRef) {
        guard let index = draft.apps.firstIndex(of: app) else { return }
        draft.apps.remove(at: index)
        shelf.stateLog?.record(.onboardingWell, reason: "removed", app: app.bundleID, index: index)
    }

    /// App bundles dropped from Finder or chosen with +; anything else, a repeat or a 25th is refused.
    func add(_ urls: [URL]) {
        for url in urls where url.pathExtension == "app" {
            let path = url.standardizedFileURL.path
            guard let bundleID = Bundle(url: url)?.bundleIdentifier else { continue }
            draft.add(AppRef(bundleID: bundleID, path: path))
        }
    }

    func chooseApps() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.prompt = hotbarText("Add")
        panel.collectionBehavior = .moveToActiveSpace
        guard panel.runModal() == .OK else { return }
        add(panel.urls)
    }

    // MARK: Icon, Look, Placement, Open at login

    func pickIcon(_ colorway: Colorway) {
        draft.icon = colorway
        previewIcon?(colorway)
    }

    /// The slider moved or was touched: the shelf beside the window shows it at once.
    func slide(to value: Double) {
        sliderOpacity = value
        draft.opacity = value
        shelf.view.setOpacity(value)
    }

    func pickPlacement(_ placement: Placement) {
        draft.placement = placement
    }

    func pickStayOpen(_ stayOpen: StayOpen) {
        draft.stayOpen = stayOpen
    }

    func pickNumberKeys(_ on: Bool) {
        draft.numberKeys = on
    }

    func setLogin(_ on: Bool) {
        login = LoginItem.set(on, stateLog: shelf.stateLog)
    }

    func refreshLogin() {
        login = LoginItem.status
    }

    /// What Done tells the user to press, if they kept a shortcut.
    var toggleShortcut: Shortcut? { library.toggleShortcut }

    /// The icon Login and Done show: the colourway picked, or the library's.
    var iconColorway: Colorway { draft.icon ?? library.settings.icon }
}

extension Shortcut {
    var eventModifiers: NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if modifiers.contains(.command) { flags.insert(.command) }
        if modifiers.contains(.option) { flags.insert(.option) }
        if modifiers.contains(.control) { flags.insert(.control) }
        if modifiers.contains(.shift) { flags.insert(.shift) }
        return flags
    }
}

/// The onboarding window: 600 pt wide, dark like Settings, built on first run only and never on the open path. It sits
/// high on the screen so the shelf it shows on Look and Done has room below it, and moves to the active Space whenever
/// Hotbar activates.
final class OnboardingWindow: NSObject, NSWindowDelegate {
    let model: OnboardingModel
    var onClose: (() -> Void)?
    private let window: NSWindow
    private var settleMonitor: Any?
    /// Where the window's top-left corner stays when a step changes its height.
    private var topLeft: NSPoint?

    init(model: OnboardingModel) {
        self.model = model
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 400),
                          styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: true)
        super.init()
        window.appearance = NSAppearance(named: .darkAqua)
        window.collectionBehavior = .moveToActiveSpace
        window.isReleasedWhenClosed = false
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.title = hotbarText("Welcome to Hotbar")
        // On macOS 26 this also takes drags that start on an app, so there only the title bar moves the window.
        if #available(macOS 27, *) { window.isMovableByWindowBackground = true }
        window.backgroundColor = NSColor(srgbRed: 0x1E / 255, green: 0x1E / 255, blue: 0x1E / 255, alpha: 1)
        window.standardWindowButton(.miniaturizeButton)?.isEnabled = false
        window.standardWindowButton(.zoomButton)?.isEnabled = false
        let hosting = NSHostingView(rootView: OnboardingView(model: model))
        hosting.safeAreaRegions = []
        window.contentView = hosting
        window.delegate = self
        model.onFinish = { [weak self] in self?.finish() }
    }

    var isVisible: Bool { window.isVisible }

    /// Back in front without re-entering the step, as a Dock click before setup is done.
    func raise() {
        NSApp.unhide(nil)
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    func show() {
        model.enter(model.step)
        place()
        settleMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown]) { [weak self] event in
            if let self, event.window === window, model.step == .welcome, !model.settleFan { model.settleFan = true }
            return event
        }
        NSApp.unhide(nil)
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    /// Centred across, its top a sixth of the way down the screen under the pointer.
    private func place() {
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }) ?? NSScreen.main
        else { return window.center() }
        if let content = window.contentView { window.setContentSize(content.fittingSize) }
        let visible = screen.visibleFrame
        let size = window.frame.size
        let corner = onScreen(NSPoint(x: visible.midX - size.width / 2, y: visible.maxY - visible.height / 6), in: visible)
        window.setFrameTopLeftPoint(corner)
        topLeft = corner
    }

    /// The corner raised just enough that a taller step doesn't run under the Dock or off the screen.
    private func onScreen(_ corner: NSPoint, in visible: NSRect? = nil) -> NSPoint {
        guard let visible = visible ?? (window.screen ?? NSScreen.main)?.visibleFrame else { return corner }
        let top = min(visible.maxY, max(corner.y, visible.minY + window.frame.height))
        return NSPoint(x: corner.x, y: top)
    }

    func windowDidResize(_ notification: Notification) {
        guard let topLeft else { return }
        let corner = onScreen(topLeft)
        guard window.frame.origin.x != corner.x || window.frame.maxY != corner.y else { return }
        window.setFrameTopLeftPoint(corner)
    }

    func windowDidMove(_ notification: Notification) {
        guard topLeft != nil else { return }
        topLeft = NSPoint(x: window.frame.minX, y: window.frame.maxY)
    }

    /// Done: the app delegate hands focus on while the window is still key, so AppKit never picks the next key window
    /// itself, then the window closes.
    private func finish() {
        window.delegate = nil
        onClose?()
        window.close()
        removeMonitor()
    }

    func windowWillClose(_ notification: Notification) {
        model.closed()
        removeMonitor()
        onClose?()
    }

    private func removeMonitor() {
        if let settleMonitor { NSEvent.removeMonitor(settleMonitor) }
        settleMonitor = nil
    }

    func windowDidBecomeKey(_ notification: Notification) {
        if model.step == .login { model.refreshLogin() }
    }

    func windowDidResignKey(_ notification: Notification) {
        model.recorder.stop()
    }
}
