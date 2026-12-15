import Foundation

public struct UpdatePolicy {
    private static let preference = "HotbarAutomaticUpdateChecks"

    public private(set) var automatic: Bool

    public init(defaults: UserDefaults) {
        automatic = defaults.string(forKey: Self.preference) == "allowed"
    }

    public mutating func setAutomatic(_ enabled: Bool, defaults: UserDefaults) {
        automatic = enabled
        defaults.set(enabled ? "allowed" : "off", forKey: Self.preference)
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
