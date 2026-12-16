import Foundation
import HotbarCore
import Testing

struct UpdatePolicyTests {
    @Test func rehearsalConsentCannotEnablePublicRequests() throws {
        let name = "channels-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        var trial = UpdatePolicy(defaults: defaults)
        trial.setAutomatic(true, defaults: defaults)
        defaults.set(true, forKey: "SUEnableAutomaticChecks")
        var release = UpdatePolicy(defaults: defaults, channel: .release)
        #expect(!release.automatic)
        release.setAutomatic(true, defaults: defaults)
        trial.setAutomatic(false, defaults: defaults)
        #expect(UpdatePolicy(defaults: defaults, channel: .release).automatic)
        #expect(!UpdatePolicy(defaults: defaults).automatic)
        release.setAutomatic(false, defaults: defaults)
        #expect(!UpdatePolicy(defaults: defaults, channel: .release).automatic)
    }

    @Test func onlyAnExplicitChoiceSurvivesRelaunch() throws {
        let name = "updates-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(true, forKey: "SUEnableAutomaticChecks")
        defaults.set("saved", forKey: "otherPreference")
        var policy = UpdatePolicy(defaults: defaults)
        #expect(!policy.automatic)
        policy.setAutomatic(true, defaults: defaults)
        #expect(UpdatePolicy(defaults: defaults).automatic)
        policy.setAutomatic(false, defaults: defaults)
        #expect(!UpdatePolicy(defaults: defaults).automatic)
        #expect(defaults.string(forKey: "otherPreference") == "saved")
    }

    @Test func onlyANewerSignedBuildAtTheExpectedURLIsEligible() throws {
        let archive = try #require(URL(string: "https://example.invalid/Hotbar.zip"))
        func accepts(_ build: String, signed: Bool = true, url: URL? = nil) -> Bool {
            UpdatePolicy.accepts(
                installed: "9", offered: build, signedFeed: signed, archive: url ?? archive, expected: archive)
        }
        #expect(accepts("10"))
        #expect(!accepts("10", signed: false))
        for version in ["", "9", "8", "10.1", "+10", "010", "10 ", String(UInt.max) + "0"] {
            #expect(!accepts(version))
        }
        for address in [
            "https://other.invalid/Hotbar.zip", "https://example.invalid/other.zip",
            "https://example.invalid/Hotbar.zip?extra", "https://example.invalid:443/Hotbar.zip",
        ] {
            #expect(!accepts("10", url: try #require(URL(string: address))))
        }
    }
}
