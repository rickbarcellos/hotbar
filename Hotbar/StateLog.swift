import AppKit
import HotbarCore

/// Debug builds only: with `HOTBAR_STATE_LOG=<path>` set, appends one JSON object per line on every shelf and focus event.
/// The app and the E2E driver share this format. Readers ignore unknown fields; never remove one.
final class StateLog {
    enum Event: String, Encodable {
        case trigger, show, hide, press, launch, label, page
        case menuOpened = "menu_opened"
        case menuClosed = "menu_closed"
        case handBack = "hand_back"
        case becameKey = "became_key"
        case resignedKey = "resigned_key"
        case appActivated = "app_activated"
        case spaceChanged = "space_changed"
        case screenChanged = "screen_changed"
        case dragEntered = "drag_entered"
        case dragBegan = "drag_began"
        case dragEnded = "drag_ended"
        /// Adding apps: reason empty_page, plus or drop.
        case addingStarted = "adding_started"
        /// Reason done, launch, page (turned away from an empty page) or close.
        case addingEnded = "adding_ended"
        /// The held file leaving the tray: began has the path it hands over, ended has reason copy or none, from the app it
        /// was let go on.
        case trayDragBegan = "tray_drag_began"
        case trayDragEnded = "tray_drag_ended"
        /// An app never made the file it promised: reason is the error's domain and code.
        case trayPromiseFailed = "tray_promise_failed"
        /// The Dock icon took a color, named in reason.
        case dockIcon = "dock_icon"
        case refused, add, move, remove, relink, saved, missing, notice
        case saveFailed = "save_failed"
        case popoverOpened = "popover_opened"
        case popoverClosed = "popover_closed"
        case noticeClosed = "notice_closed"
        /// Save… wrote the page's picture to path.
        case pictureSaved = "picture_saved"
        case search
        case searchClosed = "search_closed"
        case filter
        case filterCleared = "filter_cleared"
        case focus
        case askCard = "ask_card"
        case settingsOpened = "settings_opened"
        case settingsClosed = "settings_closed"
        case settingChanged = "setting_changed"
        case shortcutRecorded = "shortcut_recorded"
        case hotkeys
        case loginItem = "login_item"
        case feedbackOpened = "feedback_opened"
        case feedbackSent = "feedback_sent"
        case feedbackClosed = "feedback_closed"
        case onboardingOpened = "onboarding_opened"
        case onboardingStep = "onboarding_step"
        case onboardingAnswer = "onboarding_answer"
        case onboardingTrial = "onboarding_trial"
        /// First page's well: reason moved (index is where the app landed) or removed (dragged out).
        case onboardingWell = "onboarding_well"
        /// First page's pages: reason read when it starts reading this Mac's apps, then made:<version>:<basis> with index
        /// the number of pages. Never a name.
        case onboardingOrganize = "onboarding_organize"
        case onboardingClosed = "onboarding_closed"
        /// The update window: reason setup (the question after Done), launch (the question for a copy set up but never
        /// answered), updated (the news of an update) or updated_question (both).
        case updatePromptOpened = "update_prompt_opened"
        /// The update window closed: reason on (Turn On), off (Not Now) or done (the news alone).
        case updatePromptClosed = "update_prompt_closed"
    }

    private struct Line: Encodable {
        let tNs: UInt64
        let event: Event
        let trigger: String?
        let reason: String?
        let panelVisible: Bool
        let panelKey: Bool
        let appActive: Bool
        let frontmost: String
        let onActiveSpace: Bool
        let screen: CGDirectDisplayID
        let frame: [Double]
        let app: String?
        let page: String?
        let index: Int?
        let from: String?
        let path: String?

        enum CodingKeys: String, CodingKey {
            case tNs = "t_ns", event, trigger, reason, app, page, index, from, path
            case panelVisible = "panel_visible", panelKey = "panel_key", appActive = "app_active"
            case frontmost, onActiveSpace = "on_active_space", screen, frame
        }
    }

    private let file: FileHandle
    private let panel: NSPanel
    private let encoder = JSONEncoder()
    private var observers: [any NSObjectProtocol] = []

    static func open(panel: NSPanel) -> StateLog? {
        #if DEBUG
        guard let path = ProcessInfo.processInfo.environment["HOTBAR_STATE_LOG"], !path.isEmpty else { return nil }
        let descriptor = Darwin.open(path, O_WRONLY | O_APPEND | O_CREAT, 0o644)
        guard descriptor >= 0 else { return nil }
        return StateLog(file: FileHandle(fileDescriptor: descriptor, closeOnDealloc: true), panel: panel)
        #else
        return nil
        #endif
    }

    private init(file: FileHandle, panel: NSPanel) {
        self.file = file
        self.panel = panel
        encoder.outputFormatting = .sortedKeys
        let center = NotificationCenter.default
        let workspace = NSWorkspace.shared.notificationCenter
        observe(center, NSWindow.didBecomeKeyNotification, object: panel, as: .becameKey)
        observe(center, NSWindow.didResignKeyNotification, object: panel, as: .resignedKey)
        observe(center, NSApplication.didChangeScreenParametersNotification, as: .screenChanged)
        observe(workspace, NSWorkspace.didActivateApplicationNotification, as: .appActivated)
        observe(workspace, NSWorkspace.activeSpaceDidChangeNotification, as: .spaceChanged)
    }

    /// `page` is the committed page, or a page shortcut's own page on its trigger line, or the page an edit touched.
    func record(_ event: Event, trigger: Trigger? = nil, reason: String? = nil, app: String? = nil, page: PageID? = nil,
                index: Int? = nil, from: PageID? = nil, path: String? = nil) {
        let frame = panel.frame
        let line = Line(
            tNs: MachTime.continuousNs(), event: event, trigger: trigger?.rawValue, reason: reason,
            panelVisible: panel.isVisible, panelKey: panel.isKeyWindow, appActive: NSApp.isActive,
            frontmost: NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "",
            onActiveSpace: panel.isOnActiveSpace, screen: panel.screen?.displayID ?? 0,
            frame: [frame.minX, frame.minY, frame.width, frame.height], app: app, page: page?.rawValue,
            index: index, from: from?.rawValue, path: path)
        guard var data = try? encoder.encode(line) else { return }
        data.append(0x0A)
        try? file.write(contentsOf: data)
    }

    private func observe(_ center: NotificationCenter, _ name: Notification.Name, object: AnyObject? = nil, as event: Event) {
        observers.append(center.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.record(event) }
        })
    }
}
