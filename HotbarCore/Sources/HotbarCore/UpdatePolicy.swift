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
