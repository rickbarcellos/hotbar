#if HOTBAR_UPDATE_RELEASE && (HOTBAR_UPDATE_REHEARSAL || DEBUG)
#error("Release updates require a separate, non-rehearsal Release build.")
#endif
#if HOTBAR_UPDATE_REHEARSAL || HOTBAR_UPDATE_RELEASE
#if HOTBAR_UPDATE_RELEASE
import CryptoKit
#endif
import Foundation
import HotbarCore
import Observation
import Sparkle

@MainActor @Observable
final class HotbarUpdates: NSObject, SPUUpdaterDelegate, SPUUserDriver {
    static let shared = HotbarUpdates()
    #if HOTBAR_UPDATE_RELEASE
    private static let feed = "https://updates.gethotbar.app/appcast.xml"
    static let disclosure = "Checks for updates daily. No tracking. You choose when to install."
    static let question = "Once a day, Hotbar checks gethotbar.app for a new version. No tracking. You choose when to install."
    private static let channel = UpdatePolicy.Channel.release
    #else
    private static let feed = "http://127.0.0.1:41738/appcast.xml"
    private static let channel = UpdatePolicy.Channel.rehearsal
    #endif

    enum Phase {
        case idle, current, failed
        case queued, checking
        /// The offered release version, nil when the feed's isn't one to show.
        case available(String?)
        case offer(String?, (SPUUserUpdateChoice) -> Void)
        case downloading(() -> Void)
        case cancelling
        case installing
    }

    private(set) var phase = Phase.idle
    var trayInUse = false
    var isInstalling: Bool {
        switch phase {
        case .downloading, .cancelling, .installing: true
        default: false
        }
    }

    private var policy = UpdatePolicy(defaults: .standard, channel: HotbarUpdates.channel)
    @ObservationIgnored private var engine: SPUUpdater?
    @ObservationIgnored private var cancel: (() -> Void)?

    var automatic: Bool { policy.automatic }

    /// The installed release version, as Settings and the news of an update show it.
    static let version = UpdatePolicy.displayVersion(
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)

    /// Once per launch: records this build as opened and returns the window to open, if any.
    func launchNotice(onboarding: OnboardingStep?, freshLibrary: Bool) -> UpdatePolicy.Notice? {
        guard let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String else { return nil }
        let updated = UpdatePolicy.recordLaunch(
            build: build, onboarding: onboarding, freshLibrary: freshLibrary, defaults: .standard)
        return policy.notice(onboarding: onboarding, updatedTo: updated ? Self.version : nil)
    }

    /// The question after Done, if it's still unanswered.
    func setupNotice() -> UpdatePolicy.Notice? { policy.notice(onboarding: nil) }

    func resume() {
        if automatic { start() }
    }

    func setAutomatic(_ enabled: Bool) {
        policy.setAutomatic(enabled, defaults: .standard)
        if let engine {
            engine.automaticallyChecksForUpdates = enabled
        } else {
            resume()
        }
        if !enabled, case .available = phase { phase = .idle }
    }

    private static func configured() -> Bool {
        let info = Bundle.main.infoDictionary ?? [:]
        #if HOTBAR_UPDATE_RELEASE
        guard info["CFBundleIdentifier"] as? String == "app.hotbar.Hotbar",
            info["NSAppTransportSecurity"] == nil,
            info.keys.filter({ $0.hasPrefix("HotbarUpdate") }) == ["HotbarUpdateKeySHA256"],
            info["SUSignedFeedFailureExpirationInterval"] as? Int == 0,
            info["SUEnableAutomaticChecks"] as? Bool == false,
            info["SUAutomaticallyUpdate"] as? Bool == false,
            info["SUEnableSystemProfiling"] as? Bool == false,
            info["SUSendProfileInfo"] as? Bool == false,
            info["SUEnableJavaScript"] as? Bool == false,
            let encoded = info["SUPublicEDKey"] as? String, let key = Data(base64Encoded: encoded),
            key.count == 32, key.contains(where: { $0 != 0 }), key.base64EncodedString() == encoded,
            let digest = info["HotbarUpdateKeySHA256"] as? String,
            SHA256.hash(data: key).map({ String(format: "%02x", $0) }).joined() == digest
        else { return false }
        #else
        guard info["HotbarUpdateRehearsal"] as? Bool == true else { return false }
        #endif
        guard info["SUFeedURL"] as? String == feed,
            info["SURequireSignedFeed"] as? Bool == true,
            info["SURequireFeedBundleIdentifier"] as? Bool == true,
            info["SUVerifyUpdateBeforeExtraction"] as? Bool == true,
            info["SUAllowsAutomaticUpdates"] as? Bool == false,
            info["SUAllowsPackageUpdates"] as? Bool == false,
            info["SUAllowsKeyRotationBeforeExtraction"] as? Bool == false,
            let installed = info["CFBundleVersion"] as? String,
            let build = UInt(installed), String(build) == installed, (5...9999).contains(build)
        else { return false }
        return true
    }

    private func start() {
        guard engine == nil else { return }
        guard Self.configured() else {
            phase = .failed
            return
        }
        let updater = SPUUpdater(hostBundle: .main, applicationBundle: .main, userDriver: self, delegate: self)
        updater.userAgentString = "Hotbar"
        updater.sendsSystemProfile = false
        updater.automaticallyChecksForUpdates = automatic
        do {
            try updater.start()
            engine = updater
        } catch {
            phase = .failed
        }
    }

    func check() {
        switch phase {
        case .checking, .offer, .installing, .downloading, .cancelling: return
        default: break
        }
        start()
        guard let engine else { return }
        guard !engine.sessionInProgress, engine.canCheckForUpdates else {
            phase = .queued
            return
        }
        phase = .checking
        engine.checkForUpdates()
    }

    private func retryQueuedCheck() {
        guard case .queued = phase else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, case .queued = self.phase else { return }
            self.check()
        }
    }

    func closeSettings() {
        switch phase {
        case .offer: respond(install: false)
        case .queued, .checking:
            phase = .idle
            cancel?()
            cancel = nil
        default: break
        }
    }

    func respond(install: Bool) {
        guard case .offer(_, let reply) = phase, !install || !trayInUse else { return }
        phase = install ? .installing : .idle
        reply(install ? .install : .dismiss)
    }

    func cancelDownload() {
        guard case .downloading(let stop) = phase else { return }
        phase = .cancelling
        stop()
    }

    func feedURLString(for updater: SPUUpdater) -> String? { Self.feed }
    func allowedSystemProfileKeys(for updater: SPUUpdater) -> [String]? { [] }
    func updaterShouldPromptForPermissionToCheck(forUpdates updater: SPUUpdater) -> Bool { false }
    func updater(_ updater: SPUUpdater, shouldDownloadReleaseNotesForUpdate item: SUAppcastItem) -> Bool { false }

    func updater(_ updater: SPUUpdater, mayPerform check: SPUUpdateCheck) throws {
        guard !updater.sendsSystemProfile, !updater.automaticallyDownloadsUpdates else { throw CancellationError() }
        switch check {
        case .updates:
            guard case .checking = phase else { throw CancellationError() }
        case .updatesInBackground:
            guard automatic else { throw CancellationError() }
        default:
            throw CancellationError()
        }
    }

    private func accepts(_ item: SUAppcastItem) -> Bool {
        guard let installed = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String,
            let feed = URL(string: Self.feed),
            item.versionString.utf8.count <= 4,
            !item.isInformationOnlyUpdate, !item.isDeltaUpdate, item.installationType == "application",
            item.releaseNotesURL == nil, item.fullReleaseNotesURL == nil, item.infoURL == nil
        else { return false }
        #if HOTBAR_UPDATE_RELEASE
        let archive = "Hotbar-\(item.versionString).zip"
        #else
        let archive = "Hotbar.zip"
        #endif
        return UpdatePolicy.accepts(
            installed: installed, offered: item.versionString,
            signedFeed: item.signingValidationStatus == .succeeded, archive: item.fileURL,
            expected: feed.deletingLastPathComponent().appendingPathComponent(archive))
    }

    func updater(
        _ updater: SPUUpdater, shouldProceedWithUpdate item: SUAppcastItem, updateCheck: SPUUpdateCheck
    ) throws {
        try self.updater(updater, mayPerform: updateCheck)
        guard accepts(item) else { throw CancellationError() }
    }

    func updaterShouldRelaunchApplication(_ updater: SPUUpdater) -> Bool {
        guard case .installing = phase else { return false }
        return !trayInUse
    }

    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor check: SPUUpdateCheck, error: (any Error)?) {
        cancel = nil
        switch phase {
        case .checking, .downloading, .installing: phase = error == nil ? .idle : .failed
        case .cancelling: phase = .idle
        case .queued: retryQueuedCheck()
        default: break
        }
    }

    func updater(_ updater: SPUUpdater, willScheduleUpdateCheckAfterDelay delay: TimeInterval) {
        retryQueuedCheck()
    }

    func updaterDidNotFindUpdate(_ updater: SPUUpdater, error: any Error) {
        if case .available = phase { phase = .idle }
    }

    func show(_ request: SPUUpdatePermissionRequest, reply: @escaping (SUUpdatePermissionResponse) -> Void) {
        reply(SUUpdatePermissionResponse(automaticUpdateChecks: false, sendSystemProfile: false))
    }

    func showUserInitiatedUpdateCheck(cancellation: @escaping () -> Void) {
        cancel = cancellation
    }

    func showUpdateFound(
        with item: SUAppcastItem, state: SPUUserUpdateState, reply: @escaping (SPUUserUpdateChoice) -> Void
    ) {
        cancel = nil
        guard state.stage == .notDownloaded, accepts(item) else {
            if state.userInitiated, case .checking = phase { phase = .failed }
            return reply(state.stage == .notDownloaded ? .dismiss : .skip)
        }
        if state.userInitiated {
            guard case .checking = phase else { return reply(.dismiss) }
            phase = .offer(UpdatePolicy.displayVersion(item.displayVersionString), reply)
        } else {
            if case .queued = phase { return reply(.dismiss) }
            if automatic { phase = .available(UpdatePolicy.displayVersion(item.displayVersionString)) }
            reply(.dismiss)
        }
    }

    func showUpdateNotFoundWithError(_ error: any Error, acknowledgement: @escaping () -> Void) {
        if case .checking = phase { phase = .current }
        acknowledgement()
    }

    func showUpdaterError(_ error: any Error, acknowledgement: @escaping () -> Void) {
        switch phase {
        case .checking, .downloading, .installing: phase = .failed
        default: break
        }
        acknowledgement()
    }

    func showUpdateReleaseNotes(with downloadData: SPUDownloadData) {}
    func showUpdateReleaseNotesFailedToDownloadWithError(_ error: any Error) {}
    func showDownloadInitiated(cancellation: @escaping () -> Void) {
        guard case .installing = phase, !trayInUse else { return cancellation() }
        phase = .downloading(cancellation)
    }
    func showDownloadDidReceiveExpectedContentLength(_ expectedContentLength: UInt64) {}
    func showDownloadDidReceiveData(ofLength length: UInt64) {}
    func showDownloadDidStartExtractingUpdate() {
        if case .downloading = phase { phase = .installing }
    }
    func showExtractionReceivedProgress(_ progress: Double) {}

    func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) {
        guard case .installing = phase else { return reply(.skip) }
        guard !trayInUse else {
            phase = .failed
            return reply(.skip)
        }
        reply(.install)
    }

    func showInstallingUpdate(
        withApplicationTerminated applicationTerminated: Bool, retryTerminatingApplication: @escaping () -> Void
    ) {}

    func showUpdateInstalledAndRelaunched(_ relaunched: Bool, acknowledgement: @escaping () -> Void) {
        acknowledgement()
    }

    func dismissUpdateInstallation() {
        cancel = nil
        if case .cancelling = phase { phase = .idle }
        if isInstalling { phase = .failed }
    }
}
#endif
