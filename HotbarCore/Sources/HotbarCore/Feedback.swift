import Foundation

/// Hotbar's version, the macOS version and the Mac's model, shown in full beside "Include version info" (Paper 13).
public struct VersionInfo: Hashable, Codable, Sendable {
    public let app: String
    public let macos: String
    public let model: String

    public init(app: String, macos: String, model: String) {
        self.app = app
        self.macos = macos
        self.model = model
    }

    /// "Hotbar 1.0 · macOS 26.2 · MacBook Pro".
    public var line: String { "Hotbar \(app) · macOS \(macos) · \(model)" }
}

/// The Feedback window's form (Paper 13). Its JSON is what the site's /api/feedback accepts: the kind, the message, the
/// email when given and the version when included, nothing else.
public struct FeedbackForm: Hashable, Sendable {
    public enum Kind: String, Hashable, Codable, Sendable {
        case idea, bug
    }

    /// The endpoint's own limit, in UTF-16 code units as JavaScript counts a string's length.
    public static let maxMessage = 5000

    public var kind: Kind
    public var message: String
    public var email: String
    public var includeVersion: Bool

    public init(kind: Kind = .idea, message: String = "", email: String = "", includeVersion: Bool = true) {
        self.kind = kind
        self.message = message
        self.email = email
        self.includeVersion = includeVersion
    }

    private var trimmedMessage: String { message.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var trimmedEmail: String { email.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Empty, or something@domain.tld with no spaces, as the endpoint checks it.
    public var emailIsValid: Bool {
        let email = trimmedEmail
        guard !email.isEmpty else { return true }
        guard email.utf16.count <= 254, !email.contains(where: \.isWhitespace) else { return false }
        let parts = email.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty else { return false }
        let domain = parts[1].split(separator: ".", omittingEmptySubsequences: false)
        return domain.count >= 2 && domain.allSatisfy { !$0.isEmpty }
    }

    public var canSend: Bool {
        !trimmedMessage.isEmpty && trimmedMessage.utf16.count <= Self.maxMessage && emailIsValid
    }

    /// The request body, or nil when the form can't be sent.
    public func body(version: VersionInfo) -> Data? {
        guard canSend else { return nil }
        let payload = Payload(kind: kind, message: trimmedMessage, email: trimmedEmail.isEmpty ? nil : trimmedEmail,
                              version: includeVersion ? version : nil)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return try? encoder.encode(payload)
    }

    private struct Payload: Encodable {
        let kind: Kind
        let message: String
        let email: String?
        let version: VersionInfo?
    }
}

/// Where the Feedback window is: the form, waiting on the one request, the thanks, or the failure with Try Again
/// (Paper 13b). Only Send moves editing to sending, and nothing retries by itself.
public enum FeedbackPhase: Hashable, Sendable {
    case editing, sending, sent, failed

    /// A response of 2xx is sent; anything else, or no response, is failed.
    public static func after(status: Int?) -> FeedbackPhase {
        guard let status, (200..<300).contains(status) else { return .failed }
        return .sent
    }
}
