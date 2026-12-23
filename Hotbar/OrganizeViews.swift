import AppKit
import HotbarCore
import SwiftUI

/// "24 apps", or "1 app".
func appCount(_ count: Int) -> String {
    count == 1 ? hotbarText("1 app") : hotbarText("%@ apps", String(count))
}

// MARK: The offer

/// The ways to get pages, one picture tile each, and what making them reads.
struct PagesOffer: View {
    var options = PagesPick.allCases
    let pick: PagesPick?
    let choose: (PagesPick) -> Void

    var body: some View {
        VStack(spacing: 22) {
            HStack(alignment: .top, spacing: 6) {
                ForEach(options, id: \.self, content: tile)
            }
            .padding(EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12))
            .waiting(pick == nil, radius: 18)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Pages")
            Text("Hotbar looks at your apps and how often you open them. That stays on your Mac. No tracking.")
                .foregroundStyle(OnboardingStyle.grey300)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: 360)
                .accessibilityIdentifier("onboarding.privacy")
        }
    }

    private func tile(_ option: PagesPick) -> some View {
        let selected = pick == option
        let recommended = option == Onboarding.recommendedPick
        return Button { choose(option) } label: {
            VStack(spacing: 6) {
                PagesPicture(pick: option)
                    .padding(4)
                    .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(selected ? Color.accentColor : .clear, lineWidth: 2))
                Text(option.label)
                    .fontWeight(selected ? .semibold : .regular)
                    .foregroundStyle(selected ? OnboardingStyle.label : OnboardingStyle.secondary)
                Group {
                    if recommended { RecommendedTag() } else { Color.clear }
                }
                .frame(height: 18)
            }
            .frame(width: 156)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(option.label + (recommended ? hotbarText(", recommended") : ""))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("onboarding.pick.\(option.rawValue)")
    }
}

extension PagesPick {
    var label: String {
        switch self {
        case .mostUsed: hotbarText("Most used")
        case .allApps: hotbarText("All apps")
        case .own: hotbarText("Make my own")
        }
    }
}

/// A tile's picture: one part-filled page, a stack of full ones, or an empty page with its first gap.
private struct PagesPicture: View {
    let pick: PagesPick

    var body: some View {
        Canvas { context, _ in
            switch pick {
            case .mostUsed:
                shelf(CGRect(x: 23, y: 24, width: 102, height: 48), edge: 0.24, in: context)
                apps(11, top: 36, in: context)
                dots(3, top: 38, in: context)
            case .allApps:
                shelf(CGRect(x: 35, y: 12, width: 78, height: 20), edge: 0.12, in: context)
                shelf(CGRect(x: 29, y: 17, width: 90, height: 20), edge: 0.16, in: context)
                shelf(CGRect(x: 23, y: 22, width: 102, height: 62), edge: 0.24, in: context)
                apps(23, top: 31, in: context)
                dots(5, top: 36, in: context)
            case .own:
                shelf(CGRect(x: 23, y: 24, width: 102, height: 48), edge: 0.24, in: context)
                let gap = Path(roundedRect: CGRect(x: 33, y: 36, width: 9, height: 9), cornerRadius: 2.4)
                context.stroke(gap, with: .color(.white.opacity(0.7)), style: StrokeStyle(lineWidth: 1, dash: [2.4, 1.7]))
            }
        }
        .frame(width: 148, height: 96)
        .background(PictureWallpaper())
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.white.opacity(0.08)))
    }

    private func shelf(_ frame: CGRect, edge: Double, in context: GraphicsContext) {
        let path = Path(roundedRect: frame, cornerRadius: 7)
        context.fill(path, with: .color(Color(red: 0x14 / 255, green: 0x14 / 255, blue: 0x14 / 255)))
        context.stroke(path, with: .color(.white.opacity(edge)))
    }

    private func apps(_ count: Int, top: CGFloat, in context: GraphicsContext) {
        for index in 0..<count {
            let frame = CGRect(x: 33 + CGFloat(index % 6) * 13, y: top + CGFloat(index / 6) * 13, width: 9, height: 9)
            context.fill(Path(roundedRect: frame, cornerRadius: 2.4), with: .color(.white.opacity(0.62)))
        }
    }

    private func dots(_ count: Int, top: CGFloat, in context: GraphicsContext) {
        for index in 0..<count {
            let frame = CGRect(x: 116, y: top + (index == 0 ? 0 : 7 + CGFloat(index) * 5), width: 3, height: index == 0 ? 8 : 3)
            context.fill(Path(roundedRect: frame, cornerRadius: 1.5), with: .color(.white.opacity(index == 0 ? 0.85 : 0.35)))
        }
    }
}

// MARK: The editor

/// The pages beside a small copy of the shelf, and a line that says what changed last with Undo. An app drags within its
/// page, onto another page in the list, or out to come off; a click on it offers the same in a menu.
struct ArrangementEditor: View {
    @Binding var arrangement: PageArrangement
    /// What + offers once they're on no page; nil while they're being read.
    let apps: [InstalledApp]?

    @State private var lift: Lift?
    /// Each page's row in the editor's space, where a held app can land.
    @State private var rows: [PageID: CGRect] = [:]
    @State private var hovered: AppRef?
    /// The app whose name shows, after a short hover.
    @State private var named: AppRef?
    @State private var isAdding = false
    /// The cell the list of apps opened from. It stays there as apps go in.
    @State private var addCell = 0
    @State private var anchor = EditorAnchor()
    @FocusState private var titleFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// An app picked up: where its center is, and what letting go would do.
    private struct Lift {
        let app: AppRef
        let home: Int
        let grab: CGSize
        var center: CGPoint
        var target: Target
        var cancelled = false
    }

    private enum Target: Equatable {
        case cell(Int)
        case page(PageID)
        case out
    }

    private nonisolated static let space = "arrangement"
    private static let columns = 6
    private static let pitch: CGFloat = 52
    private static let icon: CGFloat = 36
    private static let list = CGRect(x: 0, y: 0, width: 152, height: 272)
    private static let shelf = CGRect(x: 164, y: 0, width: 340, height: 272)
    private static let header: CGFloat = 42
    private static let grid = CGRect(x: 178, y: 51, width: 312, height: 208)

    private var page: Page { arrangement.page }

    /// The lift, until Esc cancels it.
    private var held: Lift? { lift.flatMap { $0.cancelled ? nil : $0 } }

    /// The page's cells as drawn: during a lift the gap (nil) opens where the app would land.
    private var cells: [AppRef?] {
        guard let held else { return page.items }
        if case let .cell(cell) = held.target { return arrangement.preview(moving: held.app, over: cell) }
        return arrangement.preview(moving: held.app, over: nil)
    }

    var body: some View {
        VStack(spacing: 9) {
            HStack(alignment: .top, spacing: Self.shelf.minX - Self.list.maxX) {
                pageList
                shelf
            }
            changeLine
        }
        .frame(width: Self.shelf.maxX)
        .coordinateSpace(.named(Self.space))
        .background(EditorArea(anchor: anchor, handle: handle))
        .background(WindowHold())
        .overlay(alignment: .topLeading) {
            if let held {
                AppIcon(path: held.app.path, size: Self.icon)
                    .scaleEffect(1.1)
                    .shadow(color: .black.opacity(0.65), radius: 5, y: 6)
                    .opacity(held.target == .out ? 0.5 : 1)
                    .position(held.center)
                    .allowsHitTesting(false)
            }
        }
        .task(id: hovered) {
            named = nil
            guard let hovered, (try? await Task.sleep(for: .milliseconds(350))) != nil else { return }
            named = hovered
        }
    }

    /// Esc puts a held app back, and Command-Z takes back a change unless text is being typed.
    private func handle(_ event: NSEvent) -> Bool {
        if event.keyCode == 53, held != nil {
            lift?.cancelled = true
            return true
        }
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        guard lift == nil, modifiers == .command, event.charactersIgnoringModifiers?.lowercased() == "z",
              !(event.window?.firstResponder is NSText) else { return false }
        return arrangement.undo()
    }

    // MARK: Pages

    private var pageList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(Array(arrangement.pages.enumerated()), id: \.element.id) { index, page in row(page, at: index) }
                    Button { arrangement.addPage() } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "plus").font(.system(size: 11, weight: .semibold))
                            Text("New page")
                            Spacer(minLength: 0)
                        }
                        .foregroundStyle(OnboardingStyle.grey300)
                        .padding(.horizontal, 10)
                        .frame(height: 32)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("New page")
                    .accessibilityIdentifier("onboarding.pages.new")
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .onChange(of: arrangement.selected) { _, selected in proxy.scrollTo(selected) }
        }
        .frame(width: Self.list.width, height: Self.list.height)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Pages")
    }

    private func row(_ page: Page, at index: Int) -> some View {
        let shown = page.id == arrangement.selected
        let isTarget = held?.target == .page(page.id)
        let isShut = held != nil && !shown && page.items.count >= Page.capacity
        return Button { arrangement.select(page.id) } label: {
            HStack(spacing: 8) {
                Text(page.title)
                    .fontWeight(shown ? .medium : .regular)
                    .foregroundStyle(shown ? OnboardingStyle.label : OnboardingStyle.secondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Text(String(page.items.count))
                    .font(.system(size: 12))
                    .monospacedDigit()
                    .foregroundStyle(OnboardingStyle.grey400)
            }
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background(RoundedRectangle(cornerRadius: 8)
                .fill(isTarget ? Color.accentColor.opacity(0.28) : shown ? Color.white.opacity(0.1) : .clear))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(isTarget ? Color.accentColor : .clear))
            .opacity(isShut ? 0.4 : 1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { rows[page.id] = $0 }
        .accessibilityLabel(page.title)
        .accessibilityValue(appCount(page.items.count))
        .accessibilityAddTraits(shown ? .isSelected : [])
        .accessibilityIdentifier("onboarding.pages.row.\(index)")
    }

    // MARK: The shelf's copy

    private var shelf: some View {
        VStack(spacing: 0) {
            shelfHeader
                .frame(height: Self.header)
                .overlay(alignment: .bottom) { Rectangle().fill(Color.white.opacity(0.07)).frame(height: 1) }
            grid.padding(.top, Self.grid.minY - Self.header)
            Spacer(minLength: 0)
        }
        .frame(width: Self.shelf.width, height: Self.shelf.height)
        .background(RoundedRectangle(cornerRadius: 16).fill(Color(red: 0x0E / 255, green: 0x0E / 255, blue: 0x10 / 255)))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Color.white.opacity(0.14)).allowsHitTesting(false))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(page.title)
    }

    private var shelfHeader: some View {
        HStack(spacing: 0) {
            title
            tool("pencil", hotbarText("Rename page"), action: startNaming)
            Spacer(minLength: 8)
            tool("trash", hotbarText("Remove page")) { arrangement.removePage() }
                .disabled(arrangement.pages.count < 2)
                .accessibilityIdentifier("onboarding.pages.remove")
        }
        .padding(.leading, 14)
        .padding(.trailing, 12)
    }

    private func tool(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13))
                .foregroundStyle(OnboardingStyle.secondary)
                .frame(width: 26, height: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    /// The title, or the field that renames it in place: Return keeps what's typed and Esc doesn't.
    @ViewBuilder private var title: some View {
        if let typed = arrangement.typedName {
            Text(typed.isEmpty ? " " : typed)
                .lineLimit(1)
                .padding(.trailing, 4)
                .frame(minWidth: 24, alignment: .leading)
                .hidden()
                .overlay {
                    TextField("", text: Binding(get: { arrangement.typedName ?? "" }, set: { text in
                        if arrangement.typedName != nil { arrangement.typedName = text }
                    }))
                    .textFieldStyle(.plain)
                    .focused($titleFocused)
                    .onSubmit { arrangement.finishNaming() }
                    .onExitCommand { arrangement.typedName = nil }
                    .accessibilityLabel("Page name")
                    .accessibilityIdentifier("onboarding.pages.name")
                }
                .modifier(TitleBox(isTyping: true))
                .onAppear { DispatchQueue.main.async { titleFocused = true } }
                .onChange(of: titleFocused) { _, focused in
                    if !focused { arrangement.finishNaming() }
                }
                .onChange(of: arrangement.selected) { DispatchQueue.main.async { anchor.selectText() } }
        } else {
            Button(action: startNaming) { Text(page.title).lineLimit(1).modifier(TitleBox(isTyping: false)) }
                .buttonStyle(.plain)
                .accessibilityLabel("Page name")
                .accessibilityValue(page.title)
                .accessibilityIdentifier("onboarding.pages.name")
        }
    }

    private struct TitleBox: ViewModifier {
        let isTyping: Bool

        func body(content: Content) -> some View {
            content
                .font(.system(size: 14, weight: .semibold))
                .padding(.horizontal, 6)
                .frame(height: 24)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(isTyping ? 0.06 : 0)))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(isTyping ? Color.accentColor : .clear, lineWidth: 1.5))
                .contentShape(Rectangle())
        }
    }

    private func startNaming() {
        if arrangement.typedName == nil { arrangement.startNaming() }
    }

    private var grid: some View {
        ZStack(alignment: .topLeading) {
            ForEach(Array(cells.enumerated()), id: \.element?.path) { index, app in
                Group {
                    if let app { tile(app, at: index) } else { gap }
                }
                .offset(Self.offset(of: index))
                .transition(.identity)
            }
            if held == nil, page.items.count < Page.capacity {
                addButton
                    .offset(Self.offset(of: page.items.count))
                    .transition(.identity)
            }
        }
        .frame(width: Self.grid.width, height: Self.grid.height, alignment: .topLeading)
        .contentShape(Rectangle())
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: cells)
        .id(arrangement.selected)
        .highPriorityGesture(drag)
        .overlay(alignment: .topLeading) { addAnchor }
        .overlay(alignment: .topLeading) { nameLabel }
    }

    private func tile(_ app: AppRef, at index: Int) -> some View {
        Button { openMenu(app, at: index) } label: {
            AppIcon(path: app.path, size: Self.icon).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if inside { hovered = app } else if hovered == app { hovered = nil }
        }
        .accessibilityLabel(AppIcon.name(app.path))
        .accessibilityIdentifier("onboarding.pages.app.\(app.bundleID)")
    }

    private var gap: some View {
        RoundedRectangle(cornerRadius: 8)
            .fill(Color.accentColor.opacity(0.08))
            .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
            .frame(width: Self.icon, height: Self.icon)
            .accessibilityHidden(true)
    }

    private var addButton: some View {
        Button {
            arrangement.finishNaming()
            addCell = page.items.count
            isAdding = true
        } label: {
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(Color.white.opacity(0.3), style: StrokeStyle(lineWidth: 1.3, dash: [4, 3]))
                .frame(width: Self.icon, height: Self.icon)
                .overlay(Image(systemName: "plus").font(.system(size: 12)).foregroundStyle(OnboardingStyle.grey300))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Add apps")
        .accessibilityIdentifier("onboarding.pages.add")
    }

    private var addAnchor: some View {
        Color.clear
            .frame(width: Self.icon, height: Self.icon)
            .allowsHitTesting(false)
            .popover(isPresented: $isAdding, arrowEdge: .bottom) {
                let placed = Set(arrangement.pages.flatMap(\.items).map(\.path))
                AppFinder(apps: apps?.filter { !placed.contains($0.app.path) }, isFull: page.items.count >= Page.capacity) { arrangement.add($0) }
            }
            .offset(Self.offset(of: addCell))
    }

    /// The Dock-style name under the app the pointer rests on.
    @ViewBuilder private var nameLabel: some View {
        if held == nil, let named, let index = page.items.firstIndex(of: named) {
            let offset = Self.offset(of: index)
            Text(AppIcon.name(named.path))
                .font(.system(size: 12, weight: .medium))
                .lineLimit(1)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(RoundedRectangle(cornerRadius: 7).fill(Color(white: 43 / 255).opacity(0.96))
                    .shadow(color: .black.opacity(0.4), radius: 6, y: 4))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.white.opacity(0.12)))
                .fixedSize()
                .position(x: offset.width + Self.icon / 2, y: offset.height + Self.icon + 14)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    /// From the grid's corner to the icon in a cell.
    private static func offset(of cell: Int) -> CGSize {
        let inset = (pitch - icon) / 2
        return CGSize(width: CGFloat(cell % columns) * pitch + inset, height: CGFloat(cell / columns) * pitch + inset)
    }

    private func openMenu(_ app: AppRef, at index: Int) {
        arrangement.finishNaming()
        hovered = nil
        let others = arrangement.pages.filter { $0.id != arrangement.selected }
        var items = others.map { page in
            EditorAnchor.Item(title: page.title, isEnabled: page.items.count < Page.capacity) { arrangement.move(app, to: page.id) }
        }
        if items.isEmpty { items = [EditorAnchor.Item(title: hotbarText("No other pages"), isEnabled: false) {}] }
        let remove = EditorAnchor.Item(title: hotbarText("Remove"), isEnabled: true) { arrangement.remove(app) }
        let offset = Self.offset(of: index)
        let below = CGPoint(x: Self.grid.minX + offset.width, y: Self.grid.minY + offset.height + Self.icon + 6)
        anchor.popUp(header: hotbarText("Move to"), items, last: remove, at: below)
    }

    // MARK: Dragging

    private var drag: some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named(Self.space))
            .onChanged { value in
                if lift == nil { pickUp(at: value.startLocation) }
                guard var next = held else { return }
                next.center = CGPoint(x: value.location.x - next.grab.width, y: value.location.y - next.grab.height)
                next.target = target(at: value.location, home: next.home)
                lift = next
            }
            .onEnded { _ in
                defer { lift = nil }
                guard let held else { return }
                switch held.target {
                case let .cell(cell): arrangement.drop(held.app, at: cell)
                case let .page(id): arrangement.move(held.app, to: id)
                case .out: arrangement.remove(held.app)
                }
            }
    }

    private func pickUp(at point: CGPoint) {
        let cell = Self.cell(at: point)
        guard page.items.indices.contains(cell) else { return }
        arrangement.finishNaming()
        hovered = nil
        let offset = Self.offset(of: cell)
        let center = CGPoint(x: Self.grid.minX + offset.width + Self.icon / 2, y: Self.grid.minY + offset.height + Self.icon / 2)
        lift = Lift(app: page.items[cell], home: cell, grab: CGSize(width: point.x - center.x, height: point.y - center.y), center: center,
                    target: .cell(cell))
    }

    /// Anywhere on the shelf's copy is a cell, and a row is its page. The page shown and a full one put the app back, and
    /// anywhere else takes it off.
    private func target(at point: CGPoint, home: Int) -> Target {
        if Self.shelf.contains(point) { return .cell(Self.cell(at: point)) }
        guard Self.list.contains(point), let page = arrangement.pages.first(where: { rows[$0.id]?.contains(point) == true }) else { return .out }
        return page.id == arrangement.selected || page.items.count >= Page.capacity ? .cell(home) : .page(page.id)
    }

    private static func cell(at point: CGPoint) -> Int {
        let column = min(max(Int(((point.x - grid.minX) / pitch).rounded(.down)), 0), columns - 1)
        let row = max(Int(((point.y - grid.minY) / pitch).rounded(.down)), 0)
        return row * columns + column
    }

    // MARK: What changed

    private var changeLine: some View {
        HStack(spacing: 10) {
            Spacer(minLength: 0)
            if let change = arrangement.lastChange {
                Text(change.text).foregroundStyle(OnboardingStyle.grey300).lineLimit(1)
                Button { arrangement.undo() } label: {
                    Text("Undo").fontWeight(.semibold).foregroundStyle(OnboardingStyle.accentText).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("onboarding.pages.undo")
            }
        }
        .font(.system(size: 12))
        .frame(height: 20)
    }
}

extension PageArrangement.Change {
    var text: String {
        switch self {
        case let .reordered(app): hotbarText("Moved %@", AppIcon.name(app.path))
        case let .moved(app, title): hotbarText("Moved %@ to %@", AppIcon.name(app.path), title)
        case let .removed(app): hotbarText("Removed %@", AppIcon.name(app.path))
        case let .added(app): hotbarText("Added %@", AppIcon.name(app.path))
        case let .renamed(title): hotbarText("Renamed %@", title)
        case .addedPage: hotbarText("Added a page")
        case let .removedPage(title): hotbarText("Removed %@", title)
        }
    }
}

/// The apps on no page, found by name. It stays open so several can go in.
private struct AppFinder: View {
    let apps: [InstalledApp]?
    let isFull: Bool
    let add: (AppRef) -> Void
    @State private var query = ""
    @FocusState private var searching: Bool

    var body: some View {
        let name = query.trimmingCharacters(in: .whitespaces)
        let found = (apps ?? [])
            .filter { name.isEmpty || $0.name.localizedStandardContains(name) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        VStack(spacing: 5) {
            TextField("", text: $query, prompt: Text("Search").foregroundStyle(OnboardingStyle.grey400))
                .textFieldStyle(.plain)
                .focused($searching)
                .padding(.horizontal, 9)
                .frame(height: 28)
                .background(RoundedRectangle(cornerRadius: 7).fill(Color.white.opacity(0.08)))
                .accessibilityLabel("Search apps")
                .accessibilityIdentifier("onboarding.pages.find")
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(found, id: \.app.path, content: row)
                }
            }
            .frame(height: 212)
            .overlay {
                if apps == nil {
                    ProgressView().controlSize(.small)
                } else if found.isEmpty {
                    Text(name.isEmpty ? hotbarText("Every app is on a page") : hotbarText("No results")).foregroundStyle(OnboardingStyle.grey400)
                }
            }
        }
        .padding(5)
        .frame(width: 236)
        .font(.system(size: 13))
        .foregroundStyle(OnboardingStyle.label)
        .onAppear { searching = true }
    }

    private func row(_ app: InstalledApp) -> some View {
        Button { add(app.app) } label: {
            HStack(spacing: 9) {
                AppIcon(path: app.app.path, size: 24)
                Text(app.name).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 7)
            .frame(height: 32)
            .contentShape(Rectangle())
        }
        .buttonStyle(FinderRowStyle())
        .disabled(isFull)
        .accessibilityLabel(app.name)
        .accessibilityIdentifier("onboarding.pages.offer.\(app.app.bundleID)")
    }
}

private struct FinderRowStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(RoundedRectangle(cornerRadius: 7).fill(Color.white.opacity(hovered && enabled ? 0.1 : 0)))
            .opacity(enabled ? 1 : 0.4)
            .onHover { hovered = $0 }
    }
}

/// The editor's place in its window: what an app's menu opens from, and whose keys it hears.
private struct EditorArea: NSViewRepresentable {
    let anchor: EditorAnchor
    let handle: (NSEvent) -> Bool

    func makeNSView(context: Context) -> EditorAnchor.Area {
        let area = EditorAnchor.Area()
        area.handle = handle
        anchor.area = area
        return area
    }

    func updateNSView(_ area: EditorAnchor.Area, context: Context) {
        area.handle = handle
        anchor.area = area
    }
}

private final class EditorAnchor {
    struct Item {
        let title: String
        let isEnabled: Bool
        let run: () -> Void
    }

    weak var area: Area?

    /// Opens on the next turn of the run loop, since a menu holds the loop until it closes.
    func popUp(header: String, _ items: [Item], last: Item, at point: CGPoint) {
        DispatchQueue.main.async { [weak area] in
            guard let area, area.window != nil else { return }
            let menu = NSMenu()
            menu.appearance = area.effectiveAppearance
            menu.autoenablesItems = false
            menu.addItem(.sectionHeader(title: header))
            for item in items { menu.addItem(area.menuItem(item)) }
            menu.addItem(.separator())
            menu.addItem(area.menuItem(last))
            menu.popUp(positioning: nil, at: point, in: area)
        }
    }

    /// Selects what's in the field being typed in.
    func selectText() {
        (area?.window?.firstResponder as? NSText)?.selectAll(nil)
    }

    final class Area: NSView {
        var handle: ((NSEvent) -> Bool)?
        private var monitor: Any?

        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = window == nil ? nil : NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, let window, event.window === window, handle?(event) == true else { return event }
                return nil
            }
        }

        func menuItem(_ item: Item) -> NSMenuItem {
            let menuItem = NSMenuItem(title: item.title, action: #selector(fire), keyEquivalent: "")
            menuItem.target = self
            menuItem.representedObject = item.run
            menuItem.isEnabled = item.isEnabled
            return menuItem
        }

        @objc private func fire(_ item: NSMenuItem) {
            (item.representedObject as? () -> Void)?()
        }
    }
}
