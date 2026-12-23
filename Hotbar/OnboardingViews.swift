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
                .padding(.top, model.step == .welcome ? 48 : showsPages ? 8 : 20)
                .padding(.horizontal, 48)
                .padding(.bottom, model.step == .welcome ? 40 : showsPages ? 4 : 24)
                .zIndex(1)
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

    /// The pages made fill the window, so that screen sits tighter than the rest.
    private var showsPages: Bool { model.step == .firstPage && model.draft.firstPageScreen == .pages }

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
        case .firstPage:
            switch model.draft.firstPageScreen {
            case .offer: OfferStep(model: model)
            case .pages: OrganizedStep(model: model)
            case .own: FirstPageStep(model: model)
            }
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
                if model.canSkip {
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
                    .keyboardShortcut(model.isNaming ? nil : .defaultAction)
                    .disabled(!model.canContinue)
                    .accessibilityIdentifier("onboarding.primary")
            }
        }
        .padding(.leading, 28)
        .padding(.trailing, 24)
        .frame(height: showsPages ? 68 : 80)
    }

    private var primaryTitle: String {
        switch model.step {
        case .welcome: hotbarText("Get started")
        case .done: hotbarText("Done")
        default: hotbarText("Continue")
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
                Text(detail)
                    .font(.system(size: 13))
                    .foregroundStyle(OnboardingStyle.grey300)
                    .accessibilityIdentifier("onboarding.detail")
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
            StepHeader(title: hotbarText("Shortcuts"), detail: hotbarText("Opens the shelf from anywhere."))
            VStack(spacing: 12) {
                field
                line
                if model.offersRecommended, recording || model.toggleShortcut == nil { recommended }
            }
            .padding(.top, 28)
            .background(RecorderArea(recorder: recorder, target: .toggle))
            OffOnCard(title: hotbarText("Number keys open apps"), value: model.draft.numberKeys, recommended: Onboarding.recommendedNumberKeys,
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
        if recording { return recorder.attempt.map { hotbarText("Recording, %@", $0.localizedDisplay) } ?? hotbarText("Recording") }
        return model.toggleShortcut?.localizedDisplay ?? hotbarText("None")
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
            .accessibilityLabel(hotbarText("Use %@", Onboarding.recommendedShortcut.localizedDisplay))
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

/// Three ways to get pages.
struct OfferStep: View {
    let model: OnboardingModel

    var body: some View {
        VStack(spacing: 0) {
            StepHeader(title: hotbarText("Pages"), detail: hotbarText("Hotbar can set them up for you."))
            PagesOffer(pick: model.draft.pick, choose: model.choose)
                .padding(.top, 28)
        }
    }
}

/// The pages Organize made, to fix before accepting.
struct OrganizedStep: View {
    let model: OnboardingModel

    var body: some View {
        if let organized = model.draft.organized {
            VStack(spacing: 16) {
                StepHeader(title: hotbarText("Your pages"), detail: detail(organized))
                ArrangementEditor(
                    arrangement: Binding(get: { model.draft.organized?.arrangement ?? organized.arrangement },
                                         set: { model.draft.organized?.arrangement = $0 }),
                    apps: model.apps)
            }
        }
    }

    private func detail(_ organized: Onboarding.Draft.Organized) -> String {
        let pages = organized.arrangement.pages
        let apps = pages.map(\.items.count).reduce(0, +)
        if organized.basis == .dock, apps > 0 { return hotbarText("Not much history yet, so this starts from your Dock.") }
        return hotbarText("%@ on %@.", appCount(apps), pages.count == 1 ? hotbarText("1 page") : hotbarText("%@ pages", String(pages.count)))
    }
}

/// Their own first page, named and filled by hand.
struct FirstPageStep: View {
    let model: OnboardingModel
    @FocusState private var naming: Bool
    @State private var targeted = false

    @State private var lift: Lift?
    @State private var wellSize: CGSize = .zero
    @State private var escape: Any?

    private var unnamed: Bool { model.draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// An app picked up in the well (Paper 3c): where its centre is, and the cell under it, nil once it's outside.
    private struct Lift {
        let app: AppRef
        let grab: CGSize
        var centre: CGPoint
        var cell: Int?
        var cancelled = false
    }

    private static let inset: CGFloat = 16
    private static let pitch: CGFloat = 66
    private static let columns = 6

    /// The well's cells as drawn: during a lift the gap (nil) opens where the app would land, as on the shelf.
    private var cells: [AppRef?] {
        guard let lift, !lift.cancelled else { return model.draft.apps }
        guard let cell = lift.cell else { return model.draft.apps.filter { $0 != lift.app } }
        return model.draft.preview(moving: lift.app, over: cell)
    }

    private static func origin(of cell: Int) -> CGPoint {
        CGPoint(x: inset + CGFloat(cell % columns) * pitch, y: inset + CGFloat(cell / columns) * pitch)
    }

    private static func cell(at point: CGPoint) -> Int {
        let column = min(max(Int(((point.x - inset + 7) / pitch).rounded(.down)), 0), columns - 1)
        let row = max(Int(((point.y - inset + 7) / pitch).rounded(.down)), 0)
        return row * columns + column
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 3, coordinateSpace: .named("well"))
            .onChanged { value in
                if lift == nil {
                    let cell = Self.cell(at: value.startLocation)
                    guard cell < model.draft.apps.count else { return }
                    let origin = Self.origin(of: cell)
                    let grab = CGSize(width: value.startLocation.x - origin.x - 26, height: value.startLocation.y - origin.y - 26)
                    lift = Lift(app: model.draft.apps[cell], grab: grab, centre: value.startLocation, cell: cell)
                    watchEscape()
                }
                guard var next = lift, !next.cancelled else { return }
                next.centre = CGPoint(x: value.location.x - next.grab.width, y: value.location.y - next.grab.height)
                let inside = CGRect(origin: .zero, size: wellSize).contains(value.location)
                let cell = inside ? Self.cell(at: value.location) : nil
                if cell != next.cell {
                    next.cell = cell
                    withAnimation(.easeOut(duration: 0.2)) { lift = next }
                } else {
                    lift = next
                }
            }
            .onEnded { _ in
                defer { endLift() }
                guard let lift, !lift.cancelled else { return }
                if let cell = lift.cell { model.moveApp(lift.app, to: cell) } else { model.removeApp(lift.app) }
            }
    }

    /// Esc puts the app back where it was.
    private func watchEscape() {
        escape = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard event.keyCode == 53 else { return event }
            withAnimation(.easeOut(duration: 0.2)) { lift?.cancelled = true }
            return nil
        }
    }

    private func endLift() {
        if let escape { NSEvent.removeMonitor(escape) }
        escape = nil
        lift = nil
    }

    var body: some View {
        VStack(spacing: 0) {
            StepHeader(title: hotbarText("First page"), detail: hotbarText("Name it, then add apps."))
            VStack(spacing: 14) {
                TextField("", text: Binding(get: { model.draft.title }, set: { model.draft.title = $0 }),
                          prompt: Text("Page name").foregroundStyle(OnboardingStyle.grey400))
                    .textFieldStyle(.plain)
                    .font(.system(size: 15))
                    .focused($naming)
                    .padding(.horizontal, 12)
                    .frame(width: 464, height: 40)
                    .background(RoundedRectangle(cornerRadius: 10).fill(OnboardingStyle.field))
                    .overlay {
                        // On macOS 26 the border takes the field's clicks.
                        Group {
                            RoundedRectangle(cornerRadius: 10).strokeBorder(naming || unnamed ? Color.accentColor : Color.white.opacity(0.07))
                            if naming { RoundedRectangle(cornerRadius: 10).stroke(Color.accentColor.opacity(0.25), lineWidth: 3).padding(-2) }
                        }
                        .allowsHitTesting(false)
                    }
                    .onSubmit { model.proceed() }
                    .accessibilityLabel("Page name")
                    .accessibilityIdentifier("onboarding.name")
                picked
                if !model.dockApps.isEmpty { dock }
            }
            .padding(.top, 28)
        }
        .onAppear { DispatchQueue.main.async { naming = true } }
    }

    private var picked: some View {
        FlowLayout(spacing: 14, lineSpacing: 14) {
            ForEach(Array(cells.enumerated()), id: \.element?.path) { _, app in
                if let app {
                    AppIcon(path: app.path, size: 52)
                        .accessibilityLabel(AppIcon.name(app.path))
                } else {
                    RoundedRectangle(cornerRadius: 12)
                        .fill(Color.accentColor.opacity(0.08))
                        .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                        .frame(width: 52, height: 52)
                        .accessibilityHidden(true)
                }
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
        .coordinateSpace(.named("well"))
        .onGeometryChange(for: CGSize.self) { $0.size } action: { wellSize = $0 }
        .gesture(drag)
        .overlay(alignment: .topLeading) {
            if let lift, !lift.cancelled {
                AppIcon(path: lift.app.path, size: 52)
                    .scaleEffect(1.1)
                    .shadow(color: .black.opacity(0.45), radius: 12, y: 6)
                    .position(lift.centre)
                    .allowsHitTesting(false)
            }
        }
        .zIndex(1)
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

    nonisolated static func name(_ path: String) -> String {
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
            StepHeader(title: hotbarText("Icon"), detail: hotbarText("Pick colors for the Dock icon."))
            VStack(spacing: 18) {
                ForEach(rows, id: \.self) { row in
                    HStack(spacing: 6) {
                        ForEach(row, id: \.self) { colorway in tile(colorway) }
                    }
                }
            }
            .waiting(model.draft.icon == nil, radius: 18, padding: EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12))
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
        .accessibilityLabel(IconColorway.name(colorway) + (colorway == Onboarding.recommendedIcon ? hotbarText(", recommended") : ""))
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

    /// Paper 5b: until the first click the track has no thumb and the value above it is blank.
    private var untouched: Bool { model.draft.opacity == nil }

    private var slider: some View {
        Slider(value: Binding(get: { model.sliderOpacity }, set: { model.slide(to: $0) }), in: range) {
            Text("Opacity")
        } onEditingChanged: { editing in
            if editing { model.slide(to: model.sliderOpacity) }
        }
        .labelsHidden()
        .frame(width: Self.width)
        .accessibilityValue(hotbarText("%@ percent", String(Int((model.sliderOpacity * 100).rounded()))))
        .accessibilityIdentifier("onboarding.opacity")
    }

    /// A click on the bare track sets the value where it lands, and the slider takes over from there.
    private var bareTrack: some View {
        Color.clear
            .frame(width: Self.width, height: 24)
            .background(alignment: .leading) {
                RoundedRectangle(cornerRadius: 2).fill(Color.white.opacity(0.14)).frame(width: Self.width, height: 4)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onEnded { drag in
                let fraction = min(max(drag.location.x / Self.width, 0), 1)
                model.slide(to: range.lowerBound + fraction * (range.upperBound - range.lowerBound))
            })
            .accessibilityElement()
            .accessibilityLabel("Opacity")
            .accessibilityValue("Not set")
            .accessibilityAdjustableAction { direction in
                model.slide(to: direction == .increment ? min(model.sliderOpacity + 0.05, range.upperBound)
                    : max(model.sliderOpacity - 0.05, range.lowerBound))
            }
            .accessibilityIdentifier("onboarding.opacity")
    }

    var body: some View {
        VStack(spacing: 0) {
            StepHeader(title: hotbarText("Look"), detail: hotbarText("How much wallpaper shows through."))
            VStack(spacing: 10) {
                Text(untouched ? " " : "\(Int((model.sliderOpacity * 100).rounded()))%")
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
                    if untouched { bareTrack } else { slider }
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
            .waiting(untouched, radius: 14, padding: EdgeInsets(top: 12, leading: 16, bottom: 10, trailing: 16))
            .padding(.top, 28)
        }
    }
}

// MARK: 6 Placement

struct PlacementStep: View {
    let model: OnboardingModel

    private var alignments: [(DockAlignment, String)] {
        model.dockEdge == .bottom
            ? [(.start, hotbarText("Left")), (.centre, hotbarText("Center")), (.end, hotbarText("Right"))]
            : [(.start, hotbarText("Top")), (.centre, hotbarText("Center")), (.end, hotbarText("Bottom"))]
    }

    var body: some View {
        VStack(spacing: 0) {
            StepHeader(title: hotbarText("Placement"))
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
                        tile(.screenCentre, hotbarText("Screen center"))
                        tile(.free, hotbarText("Free"))
                    }
                }
            }
            .frame(width: 504)
            .waiting(model.draft.placement == nil, radius: 18, padding: EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12))
            .padding(.top, 28)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Placement")
            ClosesOnCard(value: model.draft.stayOpen, pick: model.pickStayOpen)
                .padding(.top, 32)
        }
    }

    private func tile(_ placement: Placement, _ label: String) -> some View {
        let selected = model.draft.placement == placement
        let recommended = placement == Onboarding.recommendedPlacement
        let spoken = { () -> String in
            if case .dock = placement { return hotbarText("Dock icon, %@", label) }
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
        .accessibilityLabel(spoken + (recommended ? hotbarText(", recommended") : ""))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("onboarding.placement.\(placement.logName)")
    }
}

// MARK: 7 Open at login

struct LoginStep: View {
    let model: OnboardingModel

    var body: some View {
        VStack(spacing: 0) {
            StepHeader(title: hotbarText("Open at login"), detail: hotbarText("Starts hidden, ready for the first click."))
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
            StepHeader(title: hotbarText("All set"))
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
