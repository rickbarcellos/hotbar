import AppKit
import HotbarCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var shelf: ShelfController?
    private var hotKeys: HotKeyCenter?
    private var bench: OpenBench?
    private var flipBench: FlipBench?
    private var settings: SettingsWindow?
    private var feedback: FeedbackWindow?
    private var onboarding: OnboardingWindow?
    #if HOTBAR_UPDATE_REHEARSAL || HOTBAR_UPDATE_RELEASE
    private var updatePrompt: UpdatePromptWindow?
    #endif
    private var dockIcon = Colorway.original
    /// The color picked on onboarding's Icon step, until the step is left.
    private var dockIconPreview: Colorway?
    private var dockIconWait: DispatchWorkItem?
    /// How long a page rests before the Dock icon takes its color: the time a swipe takes to land (PageStrip.release). A
    /// quick scroll through several pages then changes the icon once, where it stops.
    private static let dockIconRest = 0.4
    private var writable = false
    /// Files that launched Hotbar: macOS hands them over before the shelf exists.
    private var launchFiles: [URL] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        MainMenu.install(target: self)
        let loaded = LibraryFile.load()
        writable = loaded.writer != nil
        let shelf = ShelfController(loaded: loaded)
        self.shelf = shelf
        let hotKeys = HotKeyCenter(stateLog: shelf.stateLog)
        hotKeys.onPress = { [weak self, weak shelf] target in
            guard let shelf else { return }
            switch target {
            case .toggle:
                if self?.onboarding?.model.consumeToggle() == true { return }
                shelf.trigger(.hotkey)
            case let .page(id):
                guard let page = shelf.library.pages.firstIndex(where: { $0.id == id }) else { return }
                shelf.trigger(.pageShortcut, page: page)
            }
        }
        hotKeys.reconcile(shelf.library)
        self.hotKeys = hotKeys
        shelf.onLibraryChange = { [weak self] library in self?.libraryChanged(library) }
        shelf.onPageChange = { [weak self] in self?.pageChanged() }
        shelf.onOpenSettings = { [weak self] in self?.openSettings(reason: "gear") }
        shelf.onOpenFeedback = { [weak self] reason in self?.openFeedback(reason: reason) }
        DispatchQueue.main.async { [weak self] in self?.updateDockIcon() }
        bench = OpenBench(shelf: shelf)
        flipBench = FlipBench(shelf: shelf)
        let step = Onboarding.launchStep(record: OnboardingModel.record, freshLibrary: loaded.fresh, writable: loaded.writer != nil)
        if let step {
            DispatchQueue.main.async { [weak self] in self?.openOnboarding(at: step) }
        }
        #if HOTBAR_UPDATE_REHEARSAL || HOTBAR_UPDATE_RELEASE
        HotbarUpdates.shared.resume()
        if let notice = HotbarUpdates.shared.launchNotice(onboarding: step, freshLibrary: loaded.fresh) {
            DispatchQueue.main.async { [weak self] in self?.showUpdateNotice(notice, .launch) }
        }
        #endif
        if !launchFiles.isEmpty {
            DispatchQueue.main.async { [weak self] in self.map { $0.application(NSApp, open: $0.launchFiles) } }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        shelf?.flush()
    }

    /// Until setup is done, a Dock click brings the onboarding window back, at the step that was left, instead of
    /// opening the shelf.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !resumeOnboarding() { shelf?.reopen() }
        return false
    }

    /// Files dropped on the Dock icon. Until setup is done they do what a click there does.
    func application(_ application: NSApplication, open urls: [URL]) {
        guard let shelf else {
            launchFiles = urls
            return
        }
        if !resumeOnboarding() { shelf.openFiles(urls) }
    }

    /// None until setup is done, when a drop on the icon does nothing for the tray either.
    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        if case .at = OnboardingModel.record, writable { return nil }
        return onboarding == nil ? shelf?.dockMenu() : nil
    }

    private func resumeOnboarding() -> Bool {
        if let onboarding {
            onboarding.raise()
            shelf?.stateLog?.record(.onboardingOpened, reason: onboarding.model.step.rawValue)
        } else if writable, case let .at(step) = OnboardingModel.record {
            openOnboarding(at: step)
        } else {
            return false
        }
        return true
    }

    @objc func showSettings(_ sender: Any?) {
        openSettings(reason: "menu")
    }

    #if HOTBAR_UPDATE_REHEARSAL || HOTBAR_UPDATE_RELEASE
    @objc func checkForUpdates(_ sender: Any?) {
        openSettings(reason: "menu")
        settings?.select(.general)
        HotbarUpdates.shared.check()
    }
    #endif

    @objc func sendFeedback(_ sender: Any?) {
        openFeedback(reason: "help")
    }

    @objc func openWebsite(_ sender: Any?) {
        NSWorkspace.shared.open(URL(string: "https://gethotbar.app")!)
    }

    private func libraryChanged(_ library: Library) {
        hotKeys?.reconcile(library)
        settings?.model.libraryChanged(library)
        onboarding?.model.libraryChanged(library)
        updateDockIcon()
    }

    /// An open or a flip only starts the wait, and another page starts it over.
    private func pageChanged() {
        dockIconWait?.cancel()
        let wait = DispatchWorkItem { [weak self] in self?.updateDockIcon() }
        dockIconWait = wait
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.dockIconRest, execute: wait)
    }

    /// The Dock icon takes the color of the page a Dock click opens. Off the open and flip paths: after launch, once a page
    /// has rested, and at once for a change in Settings or onboarding.
    private func updateDockIcon() {
        dockIconWait?.cancel()
        dockIconWait = nil
        guard let shelf else { return }
        let colorway = dockIconPreview ?? shelf.iconColorway
        guard colorway != dockIcon else { return }
        dockIcon = colorway
        IconColorway.applyToDock(colorway)
        shelf.stateLog?.record(.dockIcon, reason: colorway.rawValue)
    }

    /// Built on first use, never at launch.
    private func openSettings(reason: String) {
        guard let shelf, let hotKeys else { return }
        let settings = settings ?? {
            let window = SettingsWindow(model: SettingsModel(shelf: shelf, hotKeys: hotKeys) { [weak self] in
                self?.openFeedback(reason: "settings")
            })
            window.onClose = { [weak shelf] in shelf?.stateLog?.record(.settingsClosed) }
            return window
        }()
        self.settings = settings
        settings.show()
        shelf.stateLog?.record(.settingsOpened, reason: reason)
    }

    /// First run only, on the run loop turn after launch, so the shelf is built and warming before it.
    private func openOnboarding(at step: OnboardingStep) {
        guard let shelf, let hotKeys else { return }
        let model = OnboardingModel(step: step, shelf: shelf, hotKeys: hotKeys)
        model.previewIcon = { [weak self] colorway in
            self?.dockIconPreview = colorway
            self?.updateDockIcon()
        }
        let window = OnboardingWindow(model: model)
        window.onClose = { [weak self, weak window] in
            self?.onboarding = nil
            if window?.model.finished == true { self?.setupFinished() }
        }
        onboarding = window
        shelf.stateLog?.record(.onboardingOpened, reason: step.rawValue)
        window.show()
    }

    /// Done hands focus to the shelf left open beside it, after the update question when the build asks it.
    private func setupFinished() {
        #if HOTBAR_UPDATE_REHEARSAL || HOTBAR_UPDATE_RELEASE
        if let notice = HotbarUpdates.shared.setupNotice() { return showUpdateNotice(notice, .setup) }
        #endif
        shelf?.takeKeyIfShown()
    }

    #if HOTBAR_UPDATE_REHEARSAL || HOTBAR_UPDATE_RELEASE
    /// One window at a time; closing it hands focus to the shelf if it's open.
    private func showUpdateNotice(_ notice: UpdatePolicy.Notice, _ moment: UpdatePromptWindow.Moment) {
        guard updatePrompt == nil, let shelf else { return }
        let prompt = UpdatePromptWindow(notice: notice, colorway: shelf.library.settings.icon, stateLog: shelf.stateLog)
        prompt.onClose = { [weak self] in
            self?.updatePrompt = nil
            self?.shelf?.takeKeyIfShown()
        }
        updatePrompt = prompt
        let reason = switch notice {
        case .question: moment.rawValue
        case .updated: "updated"
        case .updatedQuestion: "updated_question"
        }
        shelf.stateLog?.record(.updatePromptOpened, reason: reason)
        prompt.show(moment)
    }
    #endif

    /// Built on first use, never at launch.
    private func openFeedback(reason: String) {
        guard let shelf else { return }
        let feedback = feedback ?? {
            let window = FeedbackWindow(stateLog: shelf.stateLog)
            window.onClose = { [weak shelf] in shelf?.stateLog?.record(.feedbackClosed) }
            return window
        }()
        self.feedback = feedback
        feedback.show()
        shelf.stateLog?.record(.feedbackOpened, reason: reason)
    }
}
