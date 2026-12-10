import AppKit
import HotbarCore
import SwiftUI
import Synchronization
import UniformTypeIdentifiers

/// One step per board (Paper PaA): a 44 pt title bar, the step, and an 80 pt footer with the dots and the buttons.
struct OnboardingView: View {
    let model: OnboardingModel

    var body: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: 44)
            content
                .padding(.top, model.step == .welcome ? 48 : 20)
                .padding(.horizontal, 48)
                .padding(.bottom, model.step == .welcome ? 40 : 24)
            footer
        }
        .frame(width: 600)
        .fixedSize(horizontal: false, vertical: true)
        .ignoresSafeArea()
        .background {
            ZStack {
                OnboardingStyle.window
                if let colorway = wash { Wash(colorway: colorway) }
            }
            .ignoresSafeArea()
        }
        .font(.system(size: 13))
        .foregroundStyle(OnboardingStyle.label)
    }

    private var wash: Colorway? {
        switch model.step {
        case .welcome: .original
        case .icon, .done: model.iconColorway
        default: nil
        }
    }

    @ViewBuilder private var content: some View {
        switch model.step {
        case .welcome: WelcomeStep(model: model)
        case .shortcut: ShortcutStep(model: model)
        case .firstPage: FirstPageStep(model: model)
        case .icon: IconStep(model: model)
        case .look: LookStep(model: model)
        case .placement: PlacementStep(model: model)
        case .login: LoginStep(model: model)
        case .done: DoneStep(model: model)
        }
    }

    private var footer: some View {
        HStack {
            StepDots(step: model.step)
            Spacer()
            HStack(spacing: 8) {
                if model.step.skippable {
                    Button("Skip") { model.skip() }
                        .buttonStyle(PillButtonStyle(kind: .plain))
                        .accessibilityIdentifier("onboarding.skip")
                }
                if model.step.hasBack {
                    Button("Back") { model.goBack() }
                        .buttonStyle(PillButtonStyle(kind: .secondary))
                        .accessibilityIdentifier("onboarding.back")
                }
                Button(primaryTitle) { model.proceed() }
                    .buttonStyle(PillButtonStyle(kind: .primary))
                    .keyboardShortcut(.defaultAction)
                    .disabled(!model.canContinue)
                    .accessibilityIdentifier("onboarding.primary")
            }
        }
        .padding(.leading, 28)
        .padding(.trailing, 24)
        .frame(height: 80)
    }

    private var primaryTitle: String {
        switch model.step {
        case .welcome: "Get started"
        case .done: "Done"
        default: "Continue"
        }
    }
}

/// The 30 pt title and its one line (Paper's step header).
struct StepHeader: View {
    let title: String
    var detail: String?

    var body: some View {
        VStack(spacing: 6) {
            Text(title)
                .font(.system(size: 30, weight: .semibold))
                .tracking(-0.9)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("onboarding.title")
            if let detail {
                Text(detail).font(.system(size: 13)).foregroundStyle(OnboardingStyle.grey300)
            }
        }
    }
}

// MARK: 1 Welcome

struct WelcomeStep: View {
    let model: OnboardingModel
    @State private var settle = false

    var body: some View {
        VStack(spacing: 0) {
            FanIcon(size: 168, animates: model.playsFan, settle: Binding(get: { model.settleFan }, set: { model.settleFan = $0 }))
                .frame(width: 168, height: 168)
            Wordmark()
                .fill(Color(red: 0xF5 / 255, green: 0xF5 / 255, blue: 0xF7 / 255))
                .frame(width: Wordmark.size.width, height: Wordmark.size.height)
                .padding(.top, 32)
                .accessibilityElement()
                .accessibilityLabel("hotbar")
                .accessibilityIdentifier("onboarding.title")
            Text("Every app, one flip away.")
                .font(.system(size: 16))
                .foregroundStyle(OnboardingStyle.secondary)
                .padding(.top, 8)
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: 2 Shortcuts

struct ShortcutStep: View {
    let model: OnboardingModel

    private var recorder: ShortcutRecorder { model.recorder }
    private var recording: Bool { recorder.target == .toggle }

    var body: some View {
        VStack(spacing: 0) {
            StepHeader(title: "Shortcuts", detail: "Opens the shelf from anywhere.")
            VStack(spacing: 12) {
                field
                line
                if model.offersRecommended, recording || model.toggleShortcut == nil { recommended }
            }
            .padding(.top, 28)
            .background(RecorderArea(recorder: recorder, target: .toggle))
            OffOnCard(title: "Number keys open apps", value: model.draft.numberKeys, recommended: Onboarding.recommendedNumberKeys,
                      id: "numberKeys", pick: model.pickNumberKeys)
                .padding(.top, 32)
        }
    }

    private var ring: Color? {
        if recording { return recorder.attempt == nil ? .accentColor : OnboardingStyle.warning }
        switch model.trial {
        case .works: return OnboardingStyle.success
        case .failed: return OnboardingStyle.warning
        default: return nil
        }
    }

    private var field: some View {
        Button {
            if !recording { model.record() }
        } label: {
            HStack(spacing: 8) {
                if recording, let attempt = recorder.attempt {
                    KeyCaps(shortcut: attempt)
                } else if recording || model.toggleShortcut == nil {
                    if recording { Circle().fill(OnboardingStyle.recording).frame(width: 8, height: 8) }
                    Text("Press a shortcut").font(.system(size: 15)).foregroundStyle(OnboardingStyle.tertiary)
                } else if let shortcut = model.toggleShortcut {
                    KeyCaps(shortcut: shortcut)
                }
            }
            .frame(width: 420, height: 56)
            .background(RoundedRectangle(cornerRadius: 14).fill(OnboardingStyle.field))
            .overlay {
                RoundedRectangle(cornerRadius: 14).strokeBorder(ring ?? Color.white.opacity(0.07), lineWidth: 1)
                if let ring { RoundedRectangle(cornerRadius: 14).stroke(ring.opacity(0.25), lineWidth: 3).padding(-2) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Shortcut")
        .accessibilityValue(fieldValue)
        .accessibilityIdentifier("onboarding.recorder")
    }

    private var fieldValue: String {
        if recording { return recorder.attempt.map { "Recording, \($0.display)" } ?? "Recording" }
        return model.toggleShortcut?.display ?? "None"
    }

    @ViewBuilder private var line: some View {
        if recording, let message = recorder.message(recorder.verdict) {
            HStack(spacing: 8) {
                Label(message, systemImage: "exclamationmark.triangle")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(OnboardingStyle.warning)
                if recorder.canReplace {
                    Button("Replace") { recorder.replace() }
                        .controlSize(.small)
                        .accessibilityIdentifier("onboarding.replace")
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("onboarding.line")
        } else if !recording, model.toggleShortcut != nil {
            Group {
                switch model.trial {
                case .waiting, .pressing:
                    HStack(spacing: 6) {
                        Circle().fill(Color.accentColor).frame(width: 6, height: 6)
                        Text("Press it to try.").font(.system(size: 13))
                    }
                case .works:
                    Label("Works.", systemImage: "checkmark.circle.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(OnboardingStyle.success)
                case .failed:
                    Label("Didn't come through. Try another.", systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(OnboardingStyle.warning)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("onboarding.line")
        }
    }

    private var recommended: some View {
        HStack(spacing: 10) {
            KeyCaps(shortcut: Onboarding.recommendedShortcut)
            RecommendedTag()
            Spacer(minLength: 0)
            Button { model.useRecommended() } label: {
                Text("Use").font(.system(size: 12, weight: .semibold))
                    .padding(.horizontal, 10)
                    .frame(height: 24)
                    .background(Capsule().fill(Color.white.opacity(0.12)))
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Use \(Onboarding.recommendedShortcut.display)")
            .accessibilityIdentifier("onboarding.use")
        }
        .padding(.leading, 12)
        .padding(.trailing, 10)
        .frame(width: 420, height: 48)
        .background(RoundedRectangle(cornerRadius: 14).fill(OnboardingStyle.fillHover))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.white.opacity(0.06)))
    }
}

// MARK: 3 First page

struct FirstPageStep: View {
    let model: OnboardingModel
    @FocusState private var naming: Bool
    @State private var targeted = false

    var body: some View {
        VStack(spacing: 0) {
            StepHeader(title: "First page", detail: "Name it, then add apps.")
            VStack(spacing: 14) {
                TextField("", text: Binding(get: { model.draft.title }, set: { model.draft.title = $0 }))
                    .textFieldStyle(.plain)
                    .font(.system(size: 15))
                    .focused($naming)
                    .padding(.horizontal, 12)
                    .frame(width: 464, height: 40)
                    .background(RoundedRectangle(cornerRadius: 10).fill(OnboardingStyle.field))
                    .overlay {
                        RoundedRectangle(cornerRadius: 10).strokeBorder(naming ? Color.accentColor : Color.white.opacity(0.07))
                        if naming { RoundedRectangle(cornerRadius: 10).stroke(Color.accentColor.opacity(0.25), lineWidth: 3).padding(-2) }
                    }
                    .onSubmit { model.proceed() }
                    .accessibilityLabel("Page name")
                    .accessibilityIdentifier("onboarding.name")
                picked
                if !model.dockApps.isEmpty { dock }
            }
            .padding(.top, 28)
        }
        .onAppear { naming = true }
    }

    private var picked: some View {
        FlowLayout(spacing: 14, lineSpacing: 14) {
            ForEach(model.draft.apps, id: \.path) { app in
                AppIcon(path: app.path, size: 52)
                    .accessibilityLabel(AppIcon.name(app.path))
            }
            Button { model.chooseApps() } label: {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(Color.white.opacity(0.24), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                    .frame(width: 52, height: 52)
                    .overlay(Image(systemName: "plus").font(.system(size: 16)).foregroundStyle(OnboardingStyle.grey300))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(model.draft.apps.count >= Page.capacity)
            .accessibilityLabel("Add apps")
            .accessibilityIdentifier("onboarding.add")
            Text("Drop from Finder")
                .font(.system(size: 12))
                .foregroundStyle(OnboardingStyle.grey400)
                .frame(height: 52)
        }
        .padding(16)
        .frame(width: 464, alignment: .leading)
        .frame(minHeight: 84)
        .background(RoundedRectangle(cornerRadius: 16).fill(Color.white.opacity(targeted ? 0.06 : 0.03)))
        .overlay(RoundedRectangle(cornerRadius: 16)
            .strokeBorder(targeted ? Color.accentColor : Color.white.opacity(0.18), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
        .onDrop(of: [.fileURL], isTargeted: $targeted) { providers in
            for provider in providers {
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    guard let url else { return }
                    DispatchQueue.main.async { model.add([url]) }
                }
            }
            return true
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Apps on the page")
        .accessibilityIdentifier("onboarding.picked")
    }

    private var dock: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("From your Dock").font(.system(size: 12, weight: .semibold)).foregroundStyle(OnboardingStyle.grey300)
            FlowLayout(spacing: 9.5, lineSpacing: 12) {
                ForEach(model.dockApps, id: \.path) { app in
                    let added = model.draft.apps.contains { $0.path == app.path }
                    Button { model.toggleDockApp(app) } label: {
                        AppIcon(path: app.path, size: 38)
                            .opacity(added ? 0.4 : 1)
                            .overlay(alignment: .bottomTrailing) {
                                Circle()
                                    .fill(added ? Color.accentColor : Color(red: 0x3A / 255, green: 0x3A / 255, blue: 0x3C / 255))
                                    .frame(width: 16, height: 16)
                                    .overlay(Image(systemName: added ? "checkmark" : "plus").font(.system(size: 8, weight: .bold)))
                                    .overlay(Circle().strokeBorder(OnboardingStyle.window, lineWidth: 2))
                                    .offset(x: 3, y: 3)
                            }
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!added && model.draft.apps.count >= Page.capacity)
                    .accessibilityLabel(AppIcon.name(app.path))
                    .accessibilityAddTraits(added ? .isSelected : [])
                    .accessibilityIdentifier("onboarding.dock.\(app.bundleID)")
                }
            }
        }
        .padding(.top, 6)
        .frame(width: 464, alignment: .leading)
    }
}

/// An app's icon from its bundle, as Finder draws it, read and rasterized off the main actor once per path and size,
/// so First page's Dock apps never hold up the window.
struct AppIcon: View {
    let path: String
    let size: CGFloat
    @State private var loaded: CGImage?
    @Environment(\.displayScale) private var scale

    private var key: String { "\(Int((size * scale).rounded())) \(path)" }

    var body: some View {
        Group {
            if let image = loaded ?? Self.cache.withLock({ $0[key] }) {
                Image(decorative: image, scale: scale).resizable()
            } else {
                RoundedRectangle(cornerRadius: size * 0.22).fill(Color.white.opacity(0.06))
            }
        }
        .frame(width: size, height: size)
        .task(id: key) { loaded = await Self.load(path, pixels: Int((size * scale).rounded()), key: key) }
    }

    nonisolated private static let cache = Mutex<[String: CGImage]>([:])

    @concurrent
    nonisolated private static func load(_ path: String, pixels: Int, key: String) async -> CGImage? {
        if let hit = cache.withLock({ $0[key] }) { return hit }
        var rect = NSRect(x: 0, y: 0, width: pixels, height: pixels)
        guard let image = NSWorkspace.shared.icon(forFile: path).cgImage(forProposedRect: &rect, context: nil, hints: nil) else { return nil }
        cache.withLock { $0[key] = image }
        return image
    }

    static func name(_ path: String) -> String {
        FileManager.default.displayName(atPath: path).replacingOccurrences(of: ".app", with: "")
    }
}

/// Rows left to right that wrap when the next item doesn't fit.
struct FlowLayout: Layout {
    var spacing: CGFloat
    var lineSpacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        return arrange(subviews, width: width).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (subview, origin) in zip(subviews, arrange(subviews, width: bounds.width).origins) {
            subview.place(at: CGPoint(x: bounds.minX + origin.x, y: bounds.minY + origin.y), proposal: .unspecified)
        }
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> (origins: [CGPoint], size: CGSize) {
        var origins: [CGPoint] = []
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                x = 0
                y += line + lineSpacing
                line = 0
            }
            origins.append(CGPoint(x: x, y: y))
            x += size.width + spacing
            line = max(line, size.height)
            widest = max(widest, x - spacing)
        }
        return (origins, CGSize(width: widest, height: y + line))
    }
}

// MARK: 4 Icon

struct IconStep: View {
    let model: OnboardingModel

    private let rows: [[Colorway]] = [[.original, .ivory, .ink, .graphite], [.frost, .tide, .fern, .ember]]

    var body: some View {
        VStack(spacing: 0) {
            ColorwayIcon(colorway: model.iconColorway, size: 120).padding(.bottom, 24)
            StepHeader(title: "Icon", detail: "Pick colours for the Dock icon.")
            VStack(spacing: 18) {
                ForEach(rows, id: \.self) { row in
                    HStack(spacing: 6) {
                        ForEach(row, id: \.self) { colorway in tile(colorway) }
                    }
                }
            }
            .padding(.top, 28)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Icon")
        }
    }

    private func tile(_ colorway: Colorway) -> some View {
        let selected = model.draft.icon == colorway
        return Button { model.pickIcon(colorway) } label: {
            VStack(spacing: 6) {
                ColorwayIcon(colorway: colorway, size: 52)
                    .frame(width: 64, height: 64)
                    .overlay(RoundedRectangle(cornerRadius: 17).strokeBorder(selected ? Color.white : .clear, lineWidth: 2))
                Text(IconColorway.name(colorway))
                    .font(.system(size: 12, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? OnboardingStyle.label : OnboardingStyle.secondary)
                Group {
                    if colorway == Onboarding.recommendedIcon { RecommendedTag() } else { Color.clear }
                }
                .frame(height: 18)
            }
            .frame(width: 96)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(IconColorway.name(colorway) + (colorway == Onboarding.recommendedIcon ? ", recommended" : ""))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("onboarding.icon.\(colorway.rawValue)")
    }
}

// MARK: 5 Look

struct LookStep: View {
    let model: OnboardingModel

    private static let width: CGFloat = 420
    private var range: ClosedRange<Double> { HotbarCore.Settings.opacityRange }

    private func x(_ value: Double) -> CGFloat {
        Self.width * (value - range.lowerBound) / (range.upperBound - range.lowerBound)
    }

    var body: some View {
        VStack(spacing: 0) {
            StepHeader(title: "Look", detail: "How much wallpaper shows through.")
            VStack(spacing: 10) {
                Text("\(Int((model.sliderOpacity * 100).rounded()))%")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 40)
                    .position(x: min(max(x(model.sliderOpacity), 20), Self.width - 20), y: 8)
                    .frame(width: Self.width, height: 16)
                    .accessibilityHidden(true)
                ZStack(alignment: .leading) {
                    Rectangle()
                        .fill(OnboardingStyle.accentText)
                        .frame(width: 2, height: 12)
                        .offset(x: x(Onboarding.recommendedOpacity) - 1)
                    Slider(value: Binding(get: { model.sliderOpacity }, set: { model.slide(to: $0) }), in: range) {
                        Text("Opacity")
                    } onEditingChanged: { editing in
                        if editing { model.slide(to: model.sliderOpacity) }
                    }
                    .labelsHidden()
                    .frame(width: Self.width)
                    .accessibilityValue("\(Int((model.sliderOpacity * 100).rounded())) percent")
                    .accessibilityIdentifier("onboarding.opacity")
                }
                .frame(width: Self.width, height: 24)
                ZStack {
                    Text("40%").frame(maxWidth: .infinity, alignment: .leading)
                    Text("100%").frame(maxWidth: .infinity, alignment: .trailing)
                    RecommendedTag().position(x: x(Onboarding.recommendedOpacity), y: 9)
                }
                .font(.system(size: 12))
                .foregroundStyle(OnboardingStyle.grey400)
                .frame(width: Self.width, height: 18)
            }
            .padding(.top, 28)
        }
    }
}

// MARK: 6 Placement

struct PlacementStep: View {
    let model: OnboardingModel

    private var alignments: [(DockAlignment, String)] {
        model.dockEdge == .bottom
            ? [(.start, "Left"), (.centre, "Centre"), (.end, "Right")]
            : [(.start, "Top"), (.centre, "Centre"), (.end, "Bottom")]
    }

    var body: some View {
        VStack(spacing: 0) {
            StepHeader(title: "Placement")
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Rectangle().fill(Color.white.opacity(0.12)).frame(height: 1)
                    Text("Dock icon").font(.system(size: 12)).foregroundStyle(OnboardingStyle.grey400)
                    Rectangle().fill(Color.white.opacity(0.12)).frame(height: 1)
                }
                .frame(width: 292, height: 16)
                .accessibilityHidden(true)
                HStack(alignment: .top, spacing: 20) {
                    HStack(spacing: 8) {
                        ForEach(alignments, id: \.1) { alignment, label in tile(.dock(alignment), label) }
                    }
                    HStack(spacing: 8) {
                        tile(.screenCentre, "Screen centre")
                        tile(.free, "Free")
                    }
                }
            }
            .frame(width: 504)
            .padding(.top, 28)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Placement")
            OffOnCard(title: "Pin open", value: model.draft.pinned, recommended: Onboarding.recommendedPinned, id: "pinned", pick: model.pickPinned)
                .padding(.top, 32)
        }
    }

    private func tile(_ placement: Placement, _ label: String) -> some View {
        let selected = model.draft.placement == placement
        let recommended = placement == Onboarding.recommendedPlacement
        let spoken = { () -> String in
            if case .dock = placement { return "Dock icon, \(label)" }
            return label
        }()
        return Button { model.pickPlacement(placement) } label: {
            VStack(spacing: 6) {
                PlacementPicture(placement: placement, edge: model.dockEdge)
                    .padding(2)
                    .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(selected ? Color.accentColor : .clear, lineWidth: 2))
                Text(label)
                    .font(.system(size: 12, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? OnboardingStyle.label : OnboardingStyle.secondary)
                Group {
                    if recommended { RecommendedTag() } else { Color.clear }
                }
                .frame(height: 18)
            }
            .frame(width: 92)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(spoken + (recommended ? ", recommended" : ""))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("onboarding.placement.\(placement.logName)")
    }
}

// MARK: 7 Open at login

struct LoginStep: View {
    let model: OnboardingModel

    var body: some View {
        VStack(spacing: 0) {
            StepHeader(title: "Open at login", detail: "Starts hidden, ready for the first click.")
            HStack(spacing: 12) {
                ColorwayIcon(colorway: model.iconColorway, size: 34)
                Text("Hotbar").font(.system(size: 13, weight: .medium))
                RecommendedTag()
                Spacer(minLength: 0)
                LoginSwitch(status: model.login, set: model.setLogin)
                    .accessibilityIdentifier("onboarding.login")
            }
            .padding(.horizontal, 14)
            .frame(width: model.login == .requiresApproval ? 504 : 420, height: 60)
            .background(RoundedRectangle(cornerRadius: 14).fill(OnboardingStyle.field))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.white.opacity(0.07)))
            .padding(.top, 28)
        }
    }
}

// MARK: 9 Done

struct DoneStep: View {
    let model: OnboardingModel

    var body: some View {
        VStack(spacing: 0) {
            ColorwayIcon(colorway: model.iconColorway, size: 72).padding(.bottom, 20)
            StepHeader(title: "All set")
            HStack(spacing: 6) {
                if let shortcut = model.toggleShortcut {
                    Text("Click Hotbar in the Dock, or press")
                    KeyCaps(shortcut: shortcut, spacing: 3)
                } else {
                    Text("Click Hotbar in the Dock.")
                }
            }
            .font(.system(size: 14))
            .foregroundStyle(OnboardingStyle.secondary)
            .padding(.top, 10)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("onboarding.line")
        }
    }
}
