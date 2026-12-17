import AppKit
import HotbarCore
import IOKit
import Observation
import SwiftUI

extension VersionInfo {
    /// Hotbar's version, the macOS version and the Mac's family name, never an empty field.
    static func current() -> VersionInfo {
        let app = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? ""
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let macos = os.patchVersion > 0 ? "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)"
            : "\(os.majorVersion).\(os.minorVersion)"
        return VersionInfo(app: app.isEmpty ? "?" : app, macos: macos, model: modelFamily())
    }

    private static let families = [("MacBook Pro", "MacBookPro"), ("MacBook Air", "MacBookAir"), ("Mac mini", "Macmini"),
                                   ("Mac Studio", "MacStudio"), ("iMac", "iMac"), ("Mac Pro", "MacPro")]

    /// The family only, never the model identifier. Apple silicon reports `hw.model` as "Mac17,10" for every family, so
    /// the device tree's product name ("MacBook Pro (16-inch, …)") comes first and `hw.model` covers older Macs.
    private static func modelFamily() -> String {
        let product = productName()
        if let family = families.first(where: { product.hasPrefix($0.0) }) { return family.0 }
        let model = hardwareModel()
        if let family = families.first(where: { model.hasPrefix($0.1) }) { return family.0 }
        return "Mac"
    }

    private static func productName() -> String {
        let entry = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/product")
        guard entry != 0 else { return "" }
        defer { IOObjectRelease(entry) }
        guard let data = IORegistryEntryCreateCFProperty(entry, "product-name" as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? Data else { return "" }
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .controlCharacters)
    }

    private static func hardwareModel() -> String {
        var size = 0
        guard sysctlbyname("hw.model", nil, &size, nil, 0) == 0, size > 0 else { return "" }
        var bytes = [CChar](repeating: 0, count: size)
        guard sysctlbyname("hw.model", &bytes, &size, nil, 0) == 0 else { return "" }
        return String(decoding: bytes.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }
}

/// The form and the one request. Nothing goes online until Send or Try Again, and nothing retries by itself.
@Observable
final class FeedbackModel {
    static let address = "hello@gethotbar.app"

    var form = FeedbackForm()
    /// Set once the email field has been left with something in it; from then on a malformed address shows its ring.
    var emailChecked = false
    private(set) var phase = FeedbackPhase.editing
    let version = VersionInfo.current()
    @ObservationIgnored var onDone: (() -> Void)?
    @ObservationIgnored private let stateLog: StateLog?
    @ObservationIgnored private var request: Task<Void, Never>?

    init(stateLog: StateLog?) {
        self.stateLog = stateLog
    }

    private static var endpoint: URL {
        #if DEBUG
        if let override = ProcessInfo.processInfo.environment["HOTBAR_FEEDBACK_URL"], let url = URL(string: override) {
            return url
        }
        #endif
        return URL(string: "https://gethotbar.app/api/feedback")!
    }

    func send() {
        guard phase != .sending, let body = form.body(version: version) else { return }
        phase = .sending
        var request = URLRequest(url: Self.endpoint, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        self.request = Task { [weak self] in
            let session = URLSession(configuration: .ephemeral)
            let status = (try? await session.data(for: request))?.1 as? HTTPURLResponse
            session.finishTasksAndInvalidate()
            guard let self, !Task.isCancelled else { return }
            phase = FeedbackPhase.after(status: status?.statusCode)
            stateLog?.record(.feedbackSent, reason: phase == .sent ? "sent" : "failed")
        }
    }

    func done() {
        onDone?()
    }

    /// A closed window forgets the form and any answer still on its way.
    func reset() {
        request?.cancel()
        request = nil
        form = FeedbackForm()
        emailChecked = false
        phase = .editing
    }
}

/// The Feedback window (Paper 13, 13b, Note aJUX): built on first use, normal level, closable only. Like Settings it
/// moves to the active Space whenever Hotbar activates.
final class FeedbackWindow: NSObject, NSWindowDelegate {
    var onClose: (() -> Void)?
    private let model: FeedbackModel
    private let window: NSWindow

    init(stateLog: StateLog?) {
        model = FeedbackModel(stateLog: stateLog)
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 340), styleMask: [.titled, .closable],
                          backing: .buffered, defer: true)
        super.init()
        window.title = hotbarText("Feedback")
        window.appearance = NSAppearance(named: .darkAqua)
        window.collectionBehavior = .moveToActiveSpace
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: FeedbackView(model: model))
        window.delegate = self
        window.center()
        model.onDone = { [weak window] in window?.performClose(nil) }
    }

    func show() {
        NSApp.unhide(nil)
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        model.reset()
        onClose?()
    }
}

struct FeedbackView: View {
    @Bindable var model: FeedbackModel
    @FocusState private var emailFocused: Bool

    private var emailWrong: Bool { model.emailChecked && !model.form.emailIsValid }

    var body: some View {
        Group {
            if model.phase == .sent {
                ZStack {
                    form.hidden().accessibilityHidden(true)
                    sent
                }
            } else {
                form
            }
        }
        .font(.system(size: 13))
        .padding(.top, 20)
        .padding(.horizontal, 24)
        .padding(.bottom, 24)
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var form: some View {
        let sending = model.phase == .sending
        return VStack(spacing: 16) {
            VStack(spacing: 16) {
                Picker("Kind", selection: $model.form.kind) {
                    Text("Idea").tag(FeedbackForm.Kind.idea)
                    Text("Bug").tag(FeedbackForm.Kind.bug)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 172)
                ZStack(alignment: .topLeading) {
                    TextEditor(text: $model.form.message)
                        .scrollContentBackground(.hidden)
                        .font(.system(size: 13))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 8)
                        .accessibilityLabel("Message")
                        .accessibilityHint(model.form.message.isEmpty ? (model.form.kind == .bug ? hotbarText("What happened?") : hotbarText("What’s on your mind?")) : "")
                    if model.form.message.isEmpty {
                        Text(model.form.kind == .bug ? hotbarText("What happened?") : hotbarText("What’s on your mind?"))
                            .foregroundStyle(Color.white.opacity(0.35))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                .frame(height: 140)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.05)))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.white.opacity(0.12)))
                TextField("Email", text: $model.form.email,
                          prompt: Text("Email (optional, for a reply)").foregroundStyle(Color.white.opacity(0.35)))
                    .textFieldStyle(.plain)
                    .textContentType(.emailAddress)
                    .focused($emailFocused)
                    .padding(.horizontal, 10)
                    .frame(height: 26)
                    .background(RoundedRectangle(cornerRadius: 7).fill(Color.white.opacity(0.05)))
                    .overlay {
                        RoundedRectangle(cornerRadius: 7)
                            .strokeBorder(emailWrong ? FeedbackView.danger : Color.white.opacity(0.12), lineWidth: 1)
                        if emailWrong {
                            RoundedRectangle(cornerRadius: 10).strokeBorder(FeedbackView.danger.opacity(0.25), lineWidth: 3)
                                .padding(-3)
                        }
                    }
                    .accessibilityLabel("Email")
                    .onChange(of: emailFocused) { _, focused in
                        if !focused, !model.form.email.isEmpty { model.emailChecked = true }
                    }
                HStack(spacing: 8) {
                    Toggle("Include version info", isOn: $model.form.includeVersion)
                        .toggleStyle(.checkbox)
                    Text(model.version.line)
                        .foregroundStyle(SettingsStyle.grey400)
                    Spacer(minLength: 0)
                }
            }
            .disabled(sending)
            HStack(alignment: .top) {
                if model.phase != .failed, emailWrong {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.circle.fill")
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(Color(white: 0x1E / 255), SettingsStyle.warning)
                        Text("Check the email.")
                    }
                    .accessibilityElement(children: .combine)
                    .frame(height: 22)
                }
                if model.phase == .failed {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Image(systemName: "exclamationmark.circle.fill")
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(Color(white: 0x1E / 255), SettingsStyle.warning)
                            Text("Couldn’t send.")
                        }
                        .accessibilityElement(children: .combine)
                        Link(hotbarText("Email %@ instead", FeedbackModel.address), destination: URL(string: "mailto:\(FeedbackModel.address)")!)
                            .font(.system(size: 11))
                            .padding(.leading, 20)
                    }
                }
                Spacer()
                Button("Cancel") { model.done() }
                    .keyboardShortcut(.cancelAction)
                    .frame(minWidth: 72)
                Button {
                    model.send()
                } label: {
                    if sending {
                        ProgressView().controlSize(.small).frame(minWidth: 44)
                    } else {
                        Text(model.phase == .failed ? hotbarText("Try Again") : hotbarText("Send")).frame(minWidth: 44)
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!model.form.canSend || sending)
                .accessibilityLabel(sending ? hotbarText("Sending") : model.phase == .failed ? hotbarText("Try Again") : hotbarText("Send"))
            }
            .padding(.top, 4)
        }
    }

    static let danger = Color(red: 1, green: 0x45 / 255, blue: 0x3A / 255)

    private var sent: some View {
        VStack {
            Spacer()
            VStack(spacing: 14) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 36))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, Color(red: 0x30 / 255, green: 0xD1 / 255, blue: 0x58 / 255))
                    .accessibilityHidden(true)
                Text("Thanks. Sent.").fontWeight(.semibold)
            }
            Spacer()
            HStack {
                Spacer()
                Button("Done") { model.done() }
                    .keyboardShortcut(.defaultAction)
                    .frame(minWidth: 72)
            }
        }
    }
}
