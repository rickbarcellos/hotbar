#if HOTBAR_UPDATE_REHEARSAL
import Foundation
import HotbarCore
import Observation
import Sparkle

@MainActor @Observable
final class HotbarUpdates: NSObject, SPUUpdaterDelegate, SPUUserDriver {
    static let shared = HotbarUpdates()
    private static let feed = "http://127.0.0.1:41738/appcast.xml"

    enum Phase {
        case idle, current, failed
        case queued, checking
        case available(String)
        case offer(String, (SPUUserUpdateChoice) -> Void)
        case installing
    }

    private(set) var phase = Phase.idle
    var trayInUse = false
    var isInstalling: Bool {
        if case .installing = phase { true } else { false }
    }

    private var policy = UpdatePolicy(defaults: .standard)
    @ObservationIgnored private var engine: SPUUpdater?
    @ObservationIgnored private var cancel: (() -> Void)?

    var automatic: Bool { policy.automatic }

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

    private func start() {
        guard engine == nil else { return }
        let info = Bundle.main.infoDictionary ?? [:]
        guard info["HotbarUpdateRehearsal"] as? Bool == true,
            info["SUFeedURL"] as? String == Self.feed,
            info["SURequireSignedFeed"] as? Bool == true,
            info["SURequireFeedBundleIdentifier"] as? Bool == true,
            info["SUVerifyUpdateBeforeExtraction"] as? Bool == true,
            info["SUAllowsAutomaticUpdates"] as? Bool == false,
            info["SUAllowsPackageUpdates"] as? Bool == false,
            info["SUAllowsKeyRotationBeforeExtraction"] as? Bool == false,
            let installed = info["CFBundleVersion"] as? String,
            let build = UInt(installed), build > 4
        else {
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
        case .checking, .offer, .installing: return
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
            !item.isInformationOnlyUpdate, !item.isDeltaUpdate, item.installationType == "application",
            item.releaseNotesURL == nil, item.fullReleaseNotesURL == nil, item.infoURL == nil
        else { return false }
        return UpdatePolicy.accepts(
            installed: installed, offered: item.versionString,
            signedFeed: item.signingValidationStatus == .succeeded, archive: item.fileURL,
            expected: feed.deletingLastPathComponent().appendingPathComponent("Hotbar.zip"))
    }

    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor check: SPUUpdateCheck, error: (any Error)?) {
        cancel = nil
        switch phase {
        case .checking, .installing: phase = error == nil ? .idle : .failed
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
            phase = .offer(item.versionString, reply)
        } else {
            if case .queued = phase { return reply(.dismiss) }
            if automatic { phase = .available(item.versionString) }
            reply(.dismiss)
        }
    }

    func showUpdateNotFoundWithError(_ error: any Error, acknowledgement: @escaping () -> Void) {
        if case .checking = phase { phase = .current }
        acknowledgement()
    }

    func showUpdaterError(_ error: any Error, acknowledgement: @escaping () -> Void) {
        switch phase {
        case .checking, .installing: phase = .failed
        default: break
        }
        acknowledgement()
    }

    func showUpdateReleaseNotes(with downloadData: SPUDownloadData) {}
    func showUpdateReleaseNotesFailedToDownloadWithError(_ error: any Error) {}
    func showDownloadInitiated(cancellation: @escaping () -> Void) {}
    func showDownloadDidReceiveExpectedContentLength(_ expectedContentLength: UInt64) {}
    func showDownloadDidReceiveData(ofLength length: UInt64) {}
    func showDownloadDidStartExtractingUpdate() {}
    func showExtractionReceivedProgress(_ progress: Double) {}

    func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) {
        guard isInstalling else { return reply(.skip) }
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
        if isInstalling { phase = .failed }
    }
}
#endif
