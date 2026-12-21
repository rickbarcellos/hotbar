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

    @Test func anUnansweredCopyIsOffAndAsksOnceNoSetupStepIsLeft() throws {
        let name = "ask-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let policy = UpdatePolicy(defaults: defaults)
        #expect(!policy.automatic)
        #expect(policy.asks(onboarding: nil))
        for step in [OnboardingStep.welcome, .icon, .done] {
            #expect(!policy.asks(onboarding: step))
        }
    }

    @Test func turnOnAndNotNowEachAnswerForGood() throws {
        for (on, stored) in [(true, "allowed"), (false, "off")] {
            let name = "answer-\(UUID().uuidString)"
            let defaults = try #require(UserDefaults(suiteName: name))
            defer { defaults.removePersistentDomain(forName: name) }
            var policy = UpdatePolicy(defaults: defaults)
            policy.setAutomatic(on, defaults: defaults)
            #expect(!policy.asks(onboarding: nil))
            let relaunched = UpdatePolicy(defaults: defaults)
            #expect(!relaunched.asks(onboarding: nil))
            #expect(relaunched.automatic == on)
            #expect(defaults.string(forKey: "HotbarAutomaticUpdateChecks") == stored)
        }
    }

    @Test func aCopySetUpBeforeTheQuestionAsksAtItsNextLaunch() throws {
        let name = "upgrade-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set("finished", forKey: "onboarding")
        let record = OnboardingRecord(stored: defaults.string(forKey: "onboarding"))
        #expect(record == .finished)
        let launch = Onboarding.launchStep(record: record, freshLibrary: false, writable: true)
        #expect(UpdatePolicy(defaults: defaults).asks(onboarding: launch))
        let again = Onboarding.launchStep(record: record, freshLibrary: true, writable: true)
        #expect(!UpdatePolicy(defaults: defaults).asks(onboarding: again))
        for stored in ["allowed", "off"] {
            defaults.set(stored, forKey: "HotbarAutomaticUpdateChecks")
            #expect(!UpdatePolicy(defaults: defaults).asks(onboarding: launch))
        }
    }

    @Test func anUnknownStoredAnswerReadsUnansweredAndOff() throws {
        let name = "unknown-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set("maybe", forKey: "HotbarAutomaticUpdateChecks")
        let policy = UpdatePolicy(defaults: defaults)
        #expect(policy.choice == nil)
        #expect(!policy.automatic)
        #expect(policy.asks(onboarding: nil))
    }

    @Test func eachChannelHasItsOwnAnswer() throws {
        for (answered, other) in [(UpdatePolicy.Channel.rehearsal, UpdatePolicy.Channel.release), (.release, .rehearsal)] {
            let name = "channel-answer-\(UUID().uuidString)"
            let defaults = try #require(UserDefaults(suiteName: name))
            defer { defaults.removePersistentDomain(forName: name) }
            var policy = UpdatePolicy(defaults: defaults, channel: answered)
            policy.setAutomatic(false, defaults: defaults)
            #expect(!UpdatePolicy(defaults: defaults, channel: answered).asks(onboarding: nil))
            #expect(UpdatePolicy(defaults: defaults, channel: other).asks(onboarding: nil))
        }
    }

    /// One launch as the app runs it: what onboarding shows, then whether an update brought this build, then the window.
    private func launch(
        _ version: String, build: String, record: OnboardingRecord? = .finished, freshLibrary: Bool = false,
        writable: Bool = true, defaults: UserDefaults
    ) -> UpdatePolicy.Notice? {
        let step = Onboarding.launchStep(record: record, freshLibrary: freshLibrary, writable: writable)
        let updated = UpdatePolicy.recordLaunch(
            build: build, onboarding: step, freshLibrary: freshLibrary, defaults: defaults)
        return UpdatePolicy(defaults: defaults, channel: .release)
            .notice(onboarding: step, updatedTo: updated ? version : nil)
    }

    private func withDefaults(_ body: (UserDefaults) throws -> Void) throws {
        let name = "launch-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        try body(defaults)
    }

    private func answer(_ on: Bool, _ defaults: UserDefaults) {
        var policy = UpdatePolicy(defaults: defaults, channel: .release)
        policy.setAutomatic(on, defaults: defaults)
    }

    @Test func aFreshInstallIsNeverToldItWasUpdated() throws {
        try withDefaults { defaults in
            #expect(launch("1.0.2", build: "23", record: nil, freshLibrary: true, defaults: defaults) == nil)
            #expect(launch("1.0.2", build: "23", record: .at(.icon), freshLibrary: true, defaults: defaults) == nil)
            #expect(launch("1.0.2", build: "23", defaults: defaults) == .question)
            answer(true, defaults)
            #expect(launch("1.0.2", build: "23", defaults: defaults) == nil)
        }
        try withDefaults { defaults in
            answer(false, defaults)
            #expect(launch("1.0.2", build: "23", record: nil, freshLibrary: true, writable: false, defaults: defaults) == nil)
        }
    }

    @Test func updatingFrom1_0TellsAndAsksInOneWindow() throws {
        try withDefaults { defaults in
            #expect(launch("1.0.2", build: "23", defaults: defaults) == .updatedQuestion(to: "1.0.2"))
            #expect(launch("1.0.2", build: "23", defaults: defaults) == .question)
            answer(false, defaults)
            #expect(launch("1.0.2", build: "23", defaults: defaults) == nil)
        }
    }

    @Test func updatingFrom1_0_1OnceAnsweredOnlyTells() throws {
        for on in [true, false] {
            try withDefaults { defaults in
                answer(on, defaults)
                #expect(launch("1.0.2", build: "23", defaults: defaults) == .updated(to: "1.0.2"))
                #expect(launch("1.0.2", build: "23", defaults: defaults) == nil)
                #expect(UpdatePolicy(defaults: defaults, channel: .release).automatic == on)
            }
        }
    }

    @Test func eachLaterUpdateTellsOnceAndAnOlderBuildNever() throws {
        try withDefaults { defaults in
            answer(true, defaults)
            defaults.set("23", forKey: UpdatePolicy.lastBuildKey)
            #expect(launch("1.0.2", build: "23", defaults: defaults) == nil)
            #expect(launch("1.1", build: "100", defaults: defaults) == .updated(to: "1.1"))
            #expect(launch("1.1", build: "100", defaults: defaults) == nil)
            #expect(launch("1.0.2", build: "23", defaults: defaults) == nil)
        }
    }

    @Test func anUpdateDuringSetupLeavesSetupAlone() throws {
        try withDefaults { defaults in
            #expect(launch("1.0.2", build: "23", record: .at(.look), defaults: defaults) == nil)
            answer(true, defaults)
            #expect(launch("1.0.2", build: "23", defaults: defaults) == nil)
        }
    }

    @Test func onlyAReleaseVersionIsShown() {
        for version in ["1.0", "1.0.2", "10.12.103"] {
            #expect(UpdatePolicy.displayVersion(version) == version)
        }
        for version in [nil, "", "23", "1.", "1.0.2.3", "1.0.2 ", "v1.0.2", "1.0-beta", "1.0.2\n", "%@.1", "1.0.2222"] {
            #expect(UpdatePolicy.displayVersion(version) == nil)
        }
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
