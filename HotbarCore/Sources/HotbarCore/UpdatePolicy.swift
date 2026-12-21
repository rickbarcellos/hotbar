import Foundation

public struct UpdatePolicy {
    public enum Channel: String {
        case rehearsal = "HotbarAutomaticUpdateChecks"
        case release = "HotbarReleaseAutomaticUpdateChecks"
    }

    public enum Choice: String, Sendable {
        case allowed, off
    }

    private let channel: Channel
    /// The user's answer, nil until they give one. A stored value this build doesn't know reads as unanswered.
    public private(set) var choice: Choice?
    public var automatic: Bool { choice == .allowed }

    public init(defaults: UserDefaults, channel: Channel = .rehearsal) {
        self.channel = channel
        choice = defaults.string(forKey: channel.rawValue).flatMap(Choice.init(rawValue:))
    }

    public mutating func setAutomatic(_ enabled: Bool, defaults: UserDefaults) {
        let choice = enabled ? Choice.allowed : .off
        self.choice = choice
        defaults.set(choice.rawValue, forKey: channel.rawValue)
    }

    /// Whether to ask "Check for updates automatically?": once no setup step is left to show, until the user answers
    /// here or in Settings. `onboarding` is the step onboarding shows now: `Onboarding.launchStep` at launch, nil right
    /// after Done.
    public func asks(onboarding: OnboardingStep?) -> Bool {
        onboarding == nil && choice == nil
    }

    /// What one window tells or asks. Whatever is due at a launch shares it, so two windows never stack.
    public enum Notice: Equatable, Sendable {
        case question
        case updated(to: String)
        case updatedQuestion(to: String)
    }

    /// The window to open, or nil. `version` is the one Hotbar was just updated to, if this launch follows an update.
    public func notice(onboarding: OnboardingStep?, updatedTo version: String? = nil) -> Notice? {
        let asks = asks(onboarding: onboarding)
        guard let version else { return asks ? .question : nil }
        return asks ? .updatedQuestion(to: version) : .updated(to: version)
    }

    /// The build that opened last. 1.0 (21) and 1.0.1 (22) never wrote it.
    public static let lastBuildKey = "HotbarLastBuild"

    /// Records `build` as the last one opened and returns whether this launch follows an update. Call it once per
    /// launch, whatever it returns: recording first is what keeps the news from showing twice. With no build on record,
    /// a library that was already there means an older Hotbar made it. A fresh library, or setup still to finish, is
    /// never an update.
    public static func recordLaunch(
        build: String, onboarding: OnboardingStep?, freshLibrary: Bool, defaults: UserDefaults
    ) -> Bool {
        let last = defaults.string(forKey: lastBuildKey).flatMap(UInt.init)
        defaults.set(build, forKey: lastBuildKey)
        guard onboarding == nil, !freshLibrary, let current = UInt(build) else { return false }
        return last.map { $0 < current } ?? true
    }

    /// A release version fit to show, such as 1.0 or 1.0.2, or nil. Sparkle fills in the build number when a feed item
    /// has no short version, and a bare number is refused here. For display only: `accepts` compares builds.
    public static func displayVersion(_ version: String?) -> String? {
        guard let version, version.wholeMatch(of: /[0-9]{1,3}(\.[0-9]{1,3}){1,2}/) != nil else { return nil }
        return version
    }

    public static func accepts(
        installed: String, offered: String, signedFeed: Bool, archive: URL?, expected: URL
    ) -> Bool {
        guard signedFeed, archive?.absoluteString == expected.absoluteString,
            let current = UInt(installed), String(current) == installed,
            let next = UInt(offered), String(next) == offered
        else { return false }
        return next > current
    }
}
