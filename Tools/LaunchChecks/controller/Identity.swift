import AppKit
import CryptoKit
import Security

struct Expected: Decodable {
    let build: String
    let team: String
    let cdhash: String
    let keyFingerprint: String
    let previousPID: pid_t?
}

struct Sample: Encodable {
    let pid: pid_t
    let launched: Double
    let build: String
    let consent: String
    let librarySHA256: String
}

let identifier = "app.hotbar.Hotbar"

func digest(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
}

func preference(_ key: String) -> Any? {
    CFPreferencesCopyValue(key as CFString, identifier as CFString, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
}

func codeRule(_ expected: Expected) -> String {
    """
    anchor apple generic and identifier "\(identifier)" and certificate leaf[field.1.2.840.113635.100.6.1.13] exists \
    and certificate leaf[subject.OU] = "\(expected.team)" and cdhash H"\(expected.cdhash)"
    """
}

func validCode(_ pid: pid_t, _ expected: Expected) -> Bool {
    guard expected.team.wholeMatch(of: /[A-Z0-9]{10}/) != nil,
          expected.cdhash.wholeMatch(of: /[0-9a-f]{40}/) != nil else { return false }
    let rule = codeRule(expected)
    var requirement: SecRequirement?
    var code: SecCode?
    let attributes = [kSecGuestAttributePid as String: NSNumber(value: pid)] as CFDictionary
    let flags = SecCSFlags(rawValue: 0)
    guard SecRequirementCreateWithString(rule as CFString, flags, &requirement) == errSecSuccess, let requirement,
          SecCodeCopyGuestWithAttributes(nil, attributes, flags, &code) == errSecSuccess, let code else { return false }
    return SecCodeCheckValidity(code, flags, requirement) == errSecSuccess
}

func sample(_ expected: Expected) throws -> Sample? {
    let home = FileManager.default.homeDirectoryForCurrentUser
    let app = home.appending(path: "Applications/Hotbar.app")
    let binary = app.appending(path: "Contents/MacOS/Hotbar")
    let library = home.appending(path: "Library/Application Support/Hotbar/library.json")
    let running = NSRunningApplication.runningApplications(withBundleIdentifier: identifier)
    guard running.count == 1, let process = running.first, process.isFinishedLaunching, !process.isTerminated,
          let launched = process.launchDate, process.processIdentifier > 1,
          process.bundleURL?.path == app.path, app.resolvingSymlinksInPath().path == app.path,
          process.executableURL?.path == binary.path, binary.resolvingSymlinksInPath().path == binary.path,
          library.resolvingSymlinksInPath().path == library.path,
          validCode(process.processIdentifier, expected) else { return nil }
    if let old = expected.previousPID {
        guard expected.build == "20", old > 1, old != process.processIdentifier,
              NSRunningApplication(processIdentifier: old) == nil else { return nil }
    } else if expected.build != "19" {
        return nil
    }
    let data = try Data(contentsOf: app.appending(path: "Contents/Info.plist"))
    guard let info = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
          info["CFBundleIdentifier"] as? String == identifier,
          info["CFBundleVersion"] as? String == expected.build,
          info["CFBundleShortVersionString"] as? String == "0.1.0",
          info["HotbarUpdateRehearsal"] as? Bool == true,
          info["HotbarUpdateKeySHA256"] == nil,
          info["SUVerifyUpdateBeforeExtraction"] as? Bool == true,
          info["SURequireSignedFeed"] as? Bool == true,
          info["SURequireFeedBundleIdentifier"] as? Bool == true,
          info["SUAllowsPackageUpdates"] as? Bool == false,
          info["SUAllowsKeyRotationBeforeExtraction"] as? Bool == false,
          info["SUAllowsAutomaticUpdates"] as? Bool == false,
          info["SUFeedURL"] as? String == "http://127.0.0.1:41738/appcast.xml",
          let encoded = info["SUPublicEDKey"] as? String,
          let key = Data(base64Encoded: encoded), key.count == 32, digest(key) == expected.keyFingerprint,
          preference("onboarding") as? String == "finished", preference("onboardingDraft") == nil,
          preference("HotbarReleaseAutomaticUpdateChecks") == nil,
          preference("SUScheduledCheckInterval") == nil, preference("SUFeedURL") == nil,
          preference("SUEnableAutomaticChecks") as? Bool == false else { return nil }
    for key in ["SUAutomaticallyUpdate", "SUSendProfileInfo"] {
        if let value = preference(key), value as? Bool != false { return nil }
    }
    let consent = preference("HotbarAutomaticUpdateChecks")
    guard consent == nil || consent as? String == "off" else { return nil }
    let hash = digest(try Data(contentsOf: library))
    guard !process.isTerminated else { return nil }
    return Sample(pid: process.processIdentifier, launched: launched.timeIntervalSince1970, build: expected.build,
                  consent: consent == nil ? "unset" : "off", librarySHA256: hash)
}
