import AppKit
import HotbarCore
import SwiftUI

/// Paper 9a–f's measurements: 12 pt groups on a faint fill with a hairline edge, 44 pt rows, 13 pt labels.
enum SettingsStyle {
    static let groupFill = Color.white.opacity(0.043)
    static let groupEdge = Color.white.opacity(0.07)
    static let divider = Color.white.opacity(0.06)
    static let control = Color.white.opacity(0.08)
    static let controlOpen = Color.white.opacity(0.18)
    static let grey300 = Color(red: 0xA1 / 255, green: 0xA1 / 255, blue: 0xA6 / 255)
    static let grey400 = Color(red: 0x8E / 255, green: 0x8E / 255, blue: 0x93 / 255)
    static let grey500 = Color(red: 0x6E / 255, green: 0x6E / 255, blue: 0x73 / 255)
    static let warning = Color(red: 1, green: 0x9F / 255, blue: 0x0A / 255)
    static let recordingFill = Color.white.opacity(0.06)
}

struct SettingsView: View {
    let model: SettingsModel

    var body: some View {
        Group {
            switch model.tab {
            case .general: GeneralTab(model: model)
            case .pages: PagesTab(model: model)
            case .shortcuts: ShortcutsTab(model: model)
            }
        }
        .font(.system(size: 13))
        .padding(.top, 24)
        .padding(.horizontal, 28)
        .padding(.bottom, 28)
        .frame(width: 620)
        .fixedSize(horizontal: false, vertical: true)
    }
}

struct SettingsGroup<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) { content }
            .background(RoundedRectangle(cornerRadius: 12).fill(SettingsStyle.groupFill))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(SettingsStyle.groupEdge))
            .clipShape(RoundedRectangle(cornerRadius: 12))
    }
}

struct SettingsRow<Control: View>: View {
    let title: String
    var height: CGFloat = 44
    var dimmed = false
    @ViewBuilder let control: Control

    var body: some View {
        HStack {
            Text(title).opacity(dimmed ? 0.4 : 1).accessibilityHidden(true)
            Spacer(minLength: 12)
            control
        }
        .padding(.horizontal, 14)
        .frame(height: height)
    }
}

struct RowDivider: View {
    var body: some View {
        Rectangle().fill(SettingsStyle.divider).frame(height: 1)
    }
}

/// Paper's segmented control: the chosen segment filled with the accent colour. VoiceOver sees a group named for the
/// setting holding a button per segment, the chosen one selected, each where it's drawn.
struct Segmented<Value: Hashable>: View {
    let title: String
    let options: [(value: Value, label: String)]
    @Binding var selection: Value

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(options.enumerated()), id: \.offset) { _, option in
                let selected = option.value == selection
                Button { selection = option.value } label: {
                    Text(option.label)
                        .fontWeight(selected ? .medium : .regular)
                        .foregroundStyle(selected ? Color.white : Color.primary)
                        .frame(width: 100, height: 20)
                        .background(RoundedRectangle(cornerRadius: 5).fill(selected ? Color.accentColor : .clear)
                            .shadow(color: .black.opacity(selected ? 0.25 : 0), radius: 0.5, y: 0.5))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 7).fill(SettingsStyle.control))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }
}

/// A colourway tile with a 2 pt pad, ringed in the accent colour when chosen (Paper 9d, 9e).
struct Swatch: View {
    let colorway: Colorway
    let size: CGFloat
    let selected: Bool

    var body: some View {
        Image(nsImage: IconColorway.image(colorway, size: size))
            .padding(2)
            .overlay {
                if selected {
                    RoundedRectangle(cornerRadius: 11).strokeBorder(Color.accentColor, lineWidth: 2).padding(-2)
                }
            }
            .contentShape(Rectangle())
    }
}

// MARK: General

struct GeneralTab: View {
    private enum PlacementKind: Hashable {
        case dock, screenCentre, free
    }

    let model: SettingsModel
    @State private var opacity = HotbarCore.Settings().opacity
    @State private var dragging = false

    private var settings: HotbarCore.Settings { model.library.settings }

    var body: some View {
        VStack(spacing: 20) {
            SettingsGroup {
                SettingsRow(title: hotbarText("Open at login")) { LoginSwitch(status: model.login, set: model.setLogin) }
            }
            SettingsGroup {
                SettingsRow(title: hotbarText("Closes on")) {
                    Segmented(title: hotbarText("Closes on"), options: StayOpen.allCases.map { ($0, $0.label) }, selection: stayOpen)
                }
                RowDivider()
                SettingsRow(title: hotbarText("Opacity")) {
                    HStack(spacing: 10) {
                        Image(systemName: "square.dashed").foregroundStyle(SettingsStyle.grey500).accessibilityHidden(true)
                        Slider(value: $opacity, in: HotbarCore.Settings.opacityRange) { Text("Opacity") } onEditingChanged: { editing in
                            dragging = editing
                            if !editing { commitOpacity() }
                        }
                        .labelsHidden()
                        .frame(width: 200)
                        Image(systemName: "square.fill").foregroundStyle(SettingsStyle.grey300).accessibilityHidden(true)
                    }
                }
                RowDivider()
                SettingsRow(title: hotbarText("Placement")) {
                    Segmented(title: hotbarText("Placement"),
                              options: [(.dock, hotbarText("Dock icon")), (.screenCentre, hotbarText("Screen center")), (.free, hotbarText("Free"))],
                              selection: placement)
                }
                if case .dock = settings.placement {
                    RowDivider()
                    SettingsRow(title: hotbarText("Alignment")) {
                        Segmented(title: hotbarText("Alignment"), options: alignments, selection: alignment)
                    }
                }
            }
            SettingsGroup {
                SettingsRow(title: hotbarText("Icon"), height: 56) {
                    HStack(spacing: 8) {
                        ForEach(Colorway.allCases, id: \.self) { colorway in
                            Button {
                                var next = settings
                                next.icon = colorway
                                model.change(next, log: "icon=\(colorway.rawValue)")
                            } label: {
                                Swatch(colorway: colorway, size: 24, selected: settings.icon == colorway)
                            }
                            .buttonStyle(.plain)
                            .help(IconColorway.name(colorway))
                            .accessibilityLabel(IconColorway.name(colorway))
                            .accessibilityAddTraits(settings.icon == colorway ? .isSelected : [])
                        }
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel("Icon")
                }
            }
            #if HOTBAR_UPDATE_REHEARSAL || HOTBAR_UPDATE_RELEASE
            UpdateSettings()
            #endif
            SettingsGroup {
                SettingsRow(title: hotbarText("Feedback")) {
                    Button("Send…") { model.openFeedback() }
                        .accessibilityLabel("Send feedback")
                }
            }
        }
        .onAppear { opacity = settings.opacity }
        .onChange(of: settings.opacity) { _, value in
            if !dragging { opacity = value }
        }
        .onChange(of: opacity) {
            if !dragging { commitOpacity() }
        }
    }

    private func commitOpacity() {
        let value = (opacity * 100).rounded() / 100
        guard value != settings.opacity else { return }
        var next = settings
        next.opacity = value
        model.change(next, log: "opacity=\(value)")
    }

    private var stayOpen: Binding<StayOpen> {
        Binding {
            settings.stayOpen
        } set: { stayOpen in
            var next = settings
            next.stayOpen = stayOpen
            guard next != settings else { return }
            model.change(next, log: "stay_open=\(stayOpen.rawValue)")
        }
    }

    private var placement: Binding<PlacementKind> {
        Binding {
            switch settings.placement {
            case .dock: .dock
            case .screenCentre: .screenCentre
            case .free: .free
            }
        } set: { kind in
            var next = settings
            switch kind {
            case .dock:
                guard case .dock = next.placement else { next.placement = .dock(.centre); break }
                return
            case .screenCentre: next.placement = .screenCentre
            case .free: next.placement = .free
            }
            guard next.placement != settings.placement else { return }
            model.change(next, log: "placement=\(next.placement.logName)")
        }
    }

    /// Left, Centre, Right on a bottom Dock; Top, Centre, Bottom on a side Dock (DESIGN.md, Placement).
    private var alignments: [(value: DockAlignment, label: String)] {
        model.dockEdge == .bottom
            ? [(.start, hotbarText("Left")), (.centre, hotbarText("Center")), (.end, hotbarText("Right"))]
            : [(.start, hotbarText("Top")), (.centre, hotbarText("Center")), (.end, hotbarText("Bottom"))]
    }

    private var alignment: Binding<DockAlignment> {
        Binding {
            if case let .dock(alignment) = settings.placement { alignment } else { .centre }
        } set: { alignment in
            var next = settings
            next.placement = .dock(alignment)
            guard next.placement != settings.placement else { return }
            model.change(next, log: "placement=\(next.placement.logName)")
        }
    }
}

extension Placement {
    /// The state log's word: dock:start, dock:centre, dock:end, screen_centre or free.
    var logName: String {
        switch self {
        case let .dock(alignment): "dock:\(alignment.rawValue)"
        case .screenCentre: "screen_centre"
        case .free: "free"
        }
    }
}

// MARK: Pages

struct PagesTab: View {
    let model: SettingsModel
    @State private var selection: PageID?
    @State private var editing: PageID?
    @State private var deleting: Page?
    @State private var draft = ""
    @State private var pairing = false
    @FocusState private var titleFocused: Bool

    var body: some View {
        VStack(spacing: 20) {
            pageList
            if model.library.pages.count > 1 {
                CompanionPages(model: model) {
                    commitTitle()
                    pairing = true
                }
            }
        }
        .sheet(isPresented: $pairing) {
            CompanionChooser(model: model, page: selection)
        }
    }

    private var pageList: some View {
        let pages = model.library.pages
        let rows = Array(zip(pages, model.library.pageShortcuts))
        return VStack(spacing: 0) {
            List(selection: $selection) {
                ForEach(rows, id: \.0.id) { page, shortcut in
                    row(page, shortcut: shortcut)
                        .tag(page.id)
                        .listRowInsets(EdgeInsets(top: 0, leading: 14, bottom: 0, trailing: 14))
                        .listRowSeparatorTint(SettingsStyle.divider)
                }
                .onMove(perform: move)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .environment(\.defaultMinListRowHeight, 42)
            .frame(height: CGFloat(min(pages.count, 8)) * 43)
            .accessibilityLabel("Pages")
            RowDivider()
            HStack(spacing: 0) {
                Button(action: add) {
                    Image(systemName: "plus").frame(width: 28, height: 24).contentShape(Rectangle())
                }
                .accessibilityLabel("Add page")
                Rectangle().fill(Color.white.opacity(0.1)).frame(width: 1, height: 14)
                Button(action: remove) {
                    Image(systemName: "minus").frame(width: 28, height: 24).contentShape(Rectangle())
                }
                .disabled(removable == nil)
                .accessibilityLabel("Remove page")
                Spacer()
            }
            .buttonStyle(.plain)
            .foregroundStyle(SettingsStyle.grey300)
            .padding(.horizontal, 6)
            .frame(height: 30)
        }
        .background(RoundedRectangle(cornerRadius: 12).fill(SettingsStyle.groupFill))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(SettingsStyle.groupEdge))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .onChange(of: titleFocused) { _, focused in
            if !focused { commitTitle() }
        }
        .alert(Text(hotbarText("Delete “%@”?", deleting?.title ?? "")),
               isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
               presenting: deleting) { page in
            Button("Delete", role: .destructive) { delete(page.id) }
                .keyboardShortcut(.defaultAction)
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Its apps stay on your Mac.")
        }
    }

    private func row(_ page: Page, shortcut: Shortcut?) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 12))
                .foregroundStyle(SettingsStyle.grey400)
                .frame(width: 16)
                .accessibilityHidden(true)
            if editing == page.id {
                TextField("Title", text: $draft)
                    .textFieldStyle(.plain)
                    .focused($titleFocused)
                    .padding(.horizontal, 8)
                    .frame(width: 180, height: 24)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.06)))
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.accentColor, lineWidth: 1.5))
                    .onSubmit { titleFocused = false }
                    .onExitCommand { editing = nil }
            } else {
                Text(page.title)
                    .padding(.horizontal, 9)
                    .onTapGesture(count: 2) { beginEditing(page) }
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction(named: "Rename") { beginEditing(page) }
            }
            Spacer(minLength: 8)
            ColorwayButton(model: model, page: page)
            RecorderPill(model: model, target: .page(page.id), label: hotbarText("%@ shortcut", page.title), current: shortcut)
        }
        .frame(height: 42)
    }

    /// The selected page, unless it's the last one.
    private var removable: Page? {
        guard let selection, model.library.pages.count > 1 else { return nil }
        return model.library.page(selection)
    }

    private func add() {
        let id = model.addPage()
        selection = id
        if let page = model.library.page(id) { beginEditing(page) }
    }

    /// An empty page goes at once; a page with apps asks first (Paper 20b).
    private func remove() {
        guard let page = removable else { return }
        if page.items.isEmpty { delete(page.id) } else { deleting = page }
    }

    private func delete(_ id: PageID) {
        guard model.library.pages.count > 1, model.library.page(id) != nil else { return }
        model.change([.removePage(id)], log: "page_removed", page: id)
        selection = nil
    }

    private func move(_ source: IndexSet, _ destination: Int) {
        guard let from = source.first, source.count == 1 else { return }
        let to = destination > from ? destination - 1 : destination
        guard to != from else { return }
        let id = model.library.pages[from].id
        model.change([.movePage(id, to: to)], log: "page_moved", page: id)
    }

    private func beginEditing(_ page: Page) {
        draft = page.title
        editing = page.id
        DispatchQueue.main.async { titleFocused = true }
    }

    private func commitTitle() {
        guard let id = editing, let page = model.library.page(id) else { return }
        editing = nil
        let title = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, title != page.title else { return }
        model.change([.renamePage(id, title: title)], log: "page_title=\(id.rawValue)", page: id)
    }
}

/// The page's colourway pop-up: its tile and a chevron, opening the eight tiles with the hovered or chosen name under
/// them (Paper 9e).
struct ColorwayButton: View {
    let model: SettingsModel
    let page: Page
    @State private var open = false
    @State private var hovered: Colorway?

    var body: some View {
        let current = model.library.iconColorway(on: page)
        Button { open = true } label: {
            HStack(spacing: 5) {
                Image(nsImage: IconColorway.image(current, size: 18))
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(SettingsStyle.grey300)
            }
            .padding(.leading, 3)
            .padding(.trailing, 6)
            .frame(height: 24)
            .background(RoundedRectangle(cornerRadius: 7).fill(open ? SettingsStyle.controlOpen : SettingsStyle.control))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(hotbarText("%@ colorway", page.title))
        .accessibilityValue(IconColorway.name(current))
        .popover(isPresented: $open, arrowEdge: .bottom) {
            VStack(spacing: 10) {
                ForEach([Array(Colorway.allCases.prefix(4)), Array(Colorway.allCases.suffix(4))], id: \.self) { line in
                    HStack(spacing: 10) {
                        ForEach(line, id: \.self) { colorway in tile(colorway, current: current) }
                    }
                }
                Text(IconColorway.name(hovered ?? current))
                    .font(.system(size: 11))
                    .foregroundStyle(SettingsStyle.grey300)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 12)
            .padding(.top, 12)
            .padding(.bottom, 10)
        }
    }

    private func tile(_ colorway: Colorway, current: Colorway) -> some View {
        Button {
            open = false
            guard colorway != page.colorway else { return }
            model.change([.setColorway(page.id, colorway)], log: "page_colorway=\(page.id.rawValue):\(colorway.rawValue)",
                         page: page.id)
        } label: {
            Swatch(colorway: colorway, size: 28, selected: colorway == current)
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if inside { hovered = colorway } else if hovered == colorway { hovered = nil }
        }
        .accessibilityLabel(IconColorway.name(colorway))
        .accessibilityAddTraits(colorway == current ? .isSelected : [])
    }
}

// MARK: Shortcuts

struct ShortcutsTab: View {
    let model: SettingsModel

    private var settings: HotbarCore.Settings { model.library.settings }

    var body: some View {
        VStack(spacing: 20) {
            SettingsGroup {
                SettingsRow(title: hotbarText("Global shortcuts")) {
                    Toggle("Global shortcuts", isOn: model.toggle(\.globalShortcuts, log: "global_shortcuts"))
                        .toggleStyle(.switch)
                        .labelsHidden()
                }
                RowDivider()
                SettingsRow(title: hotbarText("Show shelf"), dimmed: !settings.globalShortcuts) {
                    RecorderPill(model: model, target: .toggle, label: hotbarText("Show shelf"), current: model.library.toggleShortcut)
                }
            }
            SettingsGroup {
                SettingsRow(title: hotbarText("Number keys open apps")) {
                    Toggle("Number keys open apps", isOn: model.toggle(\.numberKeys, log: "number_keys"))
                        .toggleStyle(.switch)
                        .labelsHidden()
                }
                .help("Press 1–9 to launch the first nine apps on the open shelf.")
            }
        }
    }
}

// MARK: Recorder

/// The key-cap pill on Paper 9b and 9c, with 20c–e's states: the shortcut, or Record when there's none; a click
/// listens ("Type shortcut" in an accent ring); a refused combination stays in the pill in an orange ring with its
/// verdict line beside it, and Replace when another of Hotbar's shortcuts has it. Global shortcuts off dims it.
struct RecorderPill: View {
    let model: SettingsModel
    let target: ShortcutTarget
    let label: String
    let current: Shortcut?

    var body: some View {
        let recorder = model.recorder
        let recording = recorder.target == target
        let line = recording ? recorder.message(recorder.verdict) : nil
        let off = !model.library.settings.globalShortcuts
        HStack(spacing: 10) {
            if let line {
                HStack(spacing: 5) {
                    Image(systemName: "exclamationmark.triangle").font(.system(size: 11))
                    Text(line)
                }
                .font(.system(size: 12))
                .foregroundStyle(SettingsStyle.warning)
                .lineLimit(1)
                .accessibilityHidden(true)
            }
            if recording, recorder.canReplace {
                Button("Replace") { recorder.replace() }
                    .accessibilityLabel("Replace")
            }
            Button {
                if recording { recorder.stop() } else { recorder.start(target) }
            } label: {
                HStack(spacing: 6) {
                    if recording, let attempt = recorder.attempt {
                        Text(attempt.localizedDisplay)
                    } else if recording {
                        Text("Type shortcut").tracking(0).foregroundStyle(SettingsStyle.grey400)
                    } else if let current {
                        Text(current.localizedDisplay)
                    } else {
                        Text("Record").foregroundStyle(SettingsStyle.grey400)
                    }
                }
                .tracking(0.52)
                .lineLimit(1)
                .padding(.horizontal, 10)
                .frame(minWidth: 92)
                .frame(height: 24)
                .background(RoundedRectangle(cornerRadius: 7)
                    .fill(recording && recorder.attempt == nil ? SettingsStyle.recordingFill : SettingsStyle.control))
                .overlay {
                    if recording {
                        RoundedRectangle(cornerRadius: 7)
                            .strokeBorder(recorder.attempt == nil ? Color.accentColor : SettingsStyle.warning, lineWidth: 1.5)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
            .accessibilityValue(value(recording: recording, line: line))
            .opacity(off ? 0.4 : 1)
            .disabled(off)
        }
        .background(RecorderArea(recorder: recorder, target: target))
    }

    private func value(recording: Bool, line: String?) -> String {
        guard recording else { return current?.localizedDisplay ?? hotbarText("Record") }
        guard let attempt = model.recorder.attempt, let line else { return hotbarText("Recording") }
        return hotbarText("Recording, %@, %@", attempt.localizedDisplay, line)
    }
}

/// An empty view sized to a recorder's controls, so a click is tested against them in the window's own geometry. It
/// never takes a click itself.
struct RecorderArea: NSViewRepresentable {
    let recorder: ShortcutRecorder
    let target: ShortcutTarget

    final class Area: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    func makeNSView(context: Context) -> Area {
        let area = Area()
        recorder.areas[target] = area
        return area
    }

    func updateNSView(_ area: Area, context: Context) {
        recorder.areas[target] = area
    }
}
