import Foundation

public struct UpdatePolicy {
    public enum Channel: String {
        case rehearsal = "HotbarAutomaticUpdateChecks"
        case release = "HotbarReleaseAutomaticUpdateChecks"
    }

    private let channel: Channel
    public private(set) var automatic: Bool

    public init(defaults: UserDefaults, channel: Channel = .rehearsal) {
        self.channel = channel
        automatic = defaults.string(forKey: channel.rawValue) == "allowed"
    }

    public mutating func setAutomatic(_ enabled: Bool, defaults: UserDefaults) {
        automatic = enabled
        defaults.set(enabled ? "allowed" : "off", forKey: channel.rawValue)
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
