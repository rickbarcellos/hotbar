import Foundation
import Testing
import HotbarCore

private let version = VersionInfo(app: "1.0", macos: "26.2", model: "MacBook Pro")

/// site/src/lib/feedback.ts parseFeedback, line for line: what /api/feedback accepts. Lengths are JavaScript's, in UTF-16
/// code units, and trimming is String.prototype.trim.
private enum Endpoint {
    static let jsWhitespace = CharacterSet(charactersIn: "\u{9}\u{A}\u{B}\u{C}\u{D} \u{A0}\u{1680}\u{2028}\u{2029}\u{202F}\u{205F}\u{3000}\u{FEFF}")
        .union(CharacterSet(charactersIn: "\u{2000}"..."\u{200A}"))
    static let email = try! NSRegularExpression(pattern: #"^[^\s@]+@[^\s@]+\.[^\s@]+$"#)

    static func trim(_ text: String) -> String { text.trimmingCharacters(in: jsWhitespace) }

    static func isEmail(_ text: String) -> Bool {
        text.utf16.count <= 254 && email.firstMatch(in: text, range: NSRange(location: 0, length: text.utf16.count)) != nil
    }

    static func shortText(_ value: Any?, _ max: Int) -> Bool {
        guard let text = value as? String else { return false }
        return !trim(text).isEmpty && text.utf16.count <= max
    }

    /// Nil when accepted, else the endpoint's error.
    static func refusal(_ body: Data) -> String? {
        guard let b = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else { return "Expected a JSON object" }
        let kind = (b["kind"] as? String)?.lowercased() ?? ""
        guard kind == "idea" || kind == "bug" else { return "kind must be idea or bug" }
        let message = (b["message"] as? String).map(trim) ?? ""
        guard !message.isEmpty else { return "message is required" }
        guard message.utf16.count <= 5000 else { return "message is longer than 5000 characters" }
        if let email = b["email"], !(email is NSNull), (email as? String) != "" {
            guard let text = email as? String, isEmail(trim(text)) else { return "email is not valid" }
        }
        if let version = b["version"], !(version is NSNull) {
            guard let v = version as? [String: Any], shortText(v["app"], 100), shortText(v["macos"], 100), shortText(v["model"], 100)
            else { return "version must have app, macos and model" }
        }
        return nil
    }
}

struct FeedbackFormTests {
    private func json(_ data: Data?) throws -> [String: Any] {
        let data = try #require(data)
        return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    @Test func startsAsAnIdeaWithVersionInfoAndCannotSendEmpty() {
        let form = FeedbackForm()
        #expect(form.kind == .idea)
        #expect(form.includeVersion)
        #expect(!form.canSend)
        #expect(form.body(version: version) == nil)
    }

    @Test(arguments: ["", " ", "\n\t  \n"])
    func aBlankMessageCannotSend(_ message: String) {
        #expect(!FeedbackForm(message: message).canSend)
    }

    @Test func anyWordsCanSend() {
        #expect(FeedbackForm(message: "Love it").canSend)
        #expect(FeedbackForm(kind: .bug, message: " x ").canSend)
    }

    @Test func theMessageLimitIsTheEndpointsFiveThousand() {
        #expect(FeedbackForm.maxMessage == 5000)
        #expect(FeedbackForm(message: String(repeating: "a", count: 5000)).canSend)
        #expect(!FeedbackForm(message: String(repeating: "a", count: 5001)).canSend)
        #expect(FeedbackForm(message: "  " + String(repeating: "a", count: 5000) + "\n").canSend)
    }

    @Test func theMessageLimitCountsLikeTheEndpoint() {
        #expect(FeedbackForm(message: String(repeating: "😀", count: 2500)).canSend)
        #expect(!FeedbackForm(message: String(repeating: "😀", count: 2501)).canSend)
        #expect(!FeedbackForm(message: String(repeating: "e\u{301}", count: 2600)).canSend)
        #expect(!FeedbackForm(message: String(repeating: "क्षि", count: 1300)).canSend)
    }

    @Test(arguments: ["", "   ", "a@b.co", " rick@example.com ", "first.last+tag@mail.example.co.uk", "ü@exämple.de"])
    func takesAValidOrEmptyEmail(_ email: String) {
        let form = FeedbackForm(message: "Hi", email: email)
        #expect(form.emailIsValid)
        #expect(form.canSend)
    }

    @Test(arguments: ["a", "a@b", "@b.co", "a@.co", "a@b.", "a@@b.co", "a@b.co@c.co", "a b@c.co", "a@b .co", "a@b.co\tx"])
    func refusesAnInvalidEmail(_ email: String) {
        let form = FeedbackForm(message: "Hi", email: email)
        #expect(!form.emailIsValid)
        #expect(!form.canSend)
        #expect(form.body(version: version) == nil)
    }

    @Test func theEmailLimitCountsLikeTheEndpoint() {
        let domain = "@example.com"
        #expect(FeedbackForm(message: "Hi", email: String(repeating: "a", count: 254 - domain.count) + domain).emailIsValid)
        #expect(!FeedbackForm(message: "Hi", email: String(repeating: "a", count: 255 - domain.count) + domain).emailIsValid)
        #expect(!FeedbackForm(message: "Hi", email: String(repeating: "😀", count: 125) + domain).emailIsValid)
    }

    @Test func theBodyIsExactlyWhatTheEndpointReads() throws {
        let form = FeedbackForm(kind: .bug, message: "  Crashes on wake\nevery time  ", email: " rick@example.com ", includeVersion: true)
        let body = try #require(form.body(version: version))
        #expect(String(data: body, encoding: .utf8)
            == #"{"email":"rick@example.com","kind":"bug","message":"Crashes on wake\nevery time","version":{"app":"1.0","macos":"26.2","model":"MacBook Pro"}}"#)
        #expect(Endpoint.refusal(body) == nil)
    }

    @Test func leavesOutAnEmptyEmailAndAnExcludedVersion() throws {
        let body = try json(FeedbackForm(kind: .idea, message: "Add folders", email: "  ", includeVersion: false).body(version: version))
        #expect(Set(body.keys) == ["kind", "message"])
        #expect(body["kind"] as? String == "idea")
        #expect(body["message"] as? String == "Add folders")
    }

    @Test func includesTheVersionAsThreeStrings() throws {
        let body = try json(FeedbackForm(message: "Hi").body(version: version))
        #expect(Set(body.keys) == ["kind", "message", "version"])
        let sent = try #require(body["version"] as? [String: String])
        #expect(sent == ["app": "1.0", "macos": "26.2", "model": "MacBook Pro"])
    }

    @Test func versionLineMatchesTheSite() {
        #expect(version.line == "Hotbar 1.0 · macOS 26.2 · MacBook Pro")
    }

    @Test(arguments: Array(UInt64(1)...60))
    func whatCanSendTheEndpointAccepts(seed: UInt64) {
        var g = SeededGenerator(seed: seed &+ 1500)
        let pieces = ["a", "Z", " ", "\n", "\t", "é", "e\u{301}", "😀", "👨‍👩‍👧", "क्षि", "中", "@", ".", "-", "\"", "\\", "/", "\u{A0}"]
        func text(_ count: Int) -> String {
            (0..<count).map { _ in pieces.randomElement(using: &g)! }.joined()
        }
        for _ in 0..<40 {
            let message = switch Int.random(in: 0..<4, using: &g) {
            case 0: text(Int.random(in: 0...20, using: &g))
            case 1: String(repeating: text(Int.random(in: 1...3, using: &g)), count: Int.random(in: 1200...5200, using: &g))
            default: text(Int.random(in: 1...400, using: &g))
            }
            let email = switch Int.random(in: 0..<4, using: &g) {
            case 0: ""
            case 1: text(Int.random(in: 1...6, using: &g)) + "@" + text(Int.random(in: 1...6, using: &g)) + "." + text(Int.random(in: 1...4, using: &g))
            case 2: String(repeating: text(1), count: Int.random(in: 100...260, using: &g)) + "@x.co"
            default: text(Int.random(in: 0...12, using: &g))
            }
            let form = FeedbackForm(kind: Bool.random(using: &g) ? .idea : .bug, message: message, email: email,
                                    includeVersion: Bool.random(using: &g))
            guard let body = form.body(version: version) else {
                #expect(!form.canSend)
                continue
            }
            #expect(form.canSend)
            let refusal = Endpoint.refusal(body)
            #expect(refusal == nil, "seed \(seed): Send was on but the endpoint says \(refusal ?? "")")
        }
    }
}

struct FeedbackPhaseTests {
    @Test(arguments: [200, 201, 204, 299])
    func aSuccessIsSent(_ status: Int) {
        #expect(FeedbackPhase.after(status: status) == .sent)
    }

    @Test(arguments: [nil, 0, 199, 300, 304, 400, 413, 429, 500, 502] as [Int?])
    func anythingElseIsFailed(_ status: Int?) {
        #expect(FeedbackPhase.after(status: status) == .failed)
    }
}
