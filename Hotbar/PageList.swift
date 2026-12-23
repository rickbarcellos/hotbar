import AppKit
import HotbarCore
import SwiftUI

/// Settings › Pages' rows in motion. `motion` changes on every frame of a drag and only `PageRowMotion` reads it, so a
/// frame moves the rows without laying them out again.
@Observable
final class PageListDrag {
    private(set) var motion: PageListMotion
    /// The rows drawn over the list: the one in the hand, and any still landing.
    private(set) var raised: [PageID] = []
    /// The list has the keyboard.
    fileprivate(set) var focused = false
    @ObservationIgnored fileprivate weak var area: PagePressArea.Area?

    init(_ pages: [Page]) {
        motion = PageListMotion(pages.map(\.id))
    }

    func show(_ pages: [Page]) {
        update { $0.show(pages.map(\.id)) }
    }

    func reveal(_ index: Int) {
        area?.window?.contentView?.layoutSubtreeIfNeeded()
        area?.scrollToVisible(NSRect(x: 0, y: Double(index) * PageListMotion.rowHeight, width: 1, height: PageListMotion.rowHeight))
    }

    @discardableResult
    fileprivate func update<Result>(_ change: (inout PageListMotion) -> Result) -> Result {
        let result = change(&motion)
        if raised != motion.raised { raised = motion.raised }
        area?.run()
        return result
    }
}

/// The page list's mouse, keyboard and clock, behind the rows: a press reaches it everywhere but on a row's controls.
/// While a page is in the hand the view has the keyboard, so Esc comes here.
struct PagePressArea: NSViewRepresentable {
    let list: PageListDrag
    let select: (PageID) -> Void
    let rename: (PageID) -> Void
    let drop: (Edit, PageID) -> Void
    /// ↑ and ↓ choose the next page, and with ⌥ the first or last.
    let step: (Int) -> Void
    /// ⌃⌘↑ and ⌃⌘↓ move the chosen page.
    let move: (Int) -> Void
    /// Letters typed one after another choose the page they start.
    let find: (String) -> Void

    final class Area: NSView {
        fileprivate var actions: PagePressArea
        private var link: CADisplayLink?
        private var lastFrame: CFTimeInterval?
        private var typed = (text: "", at: 0.0)

        fileprivate init(_ actions: PagePressArea) {
            self.actions = actions
            super.init(frame: .zero)
            focusRingType = .none
            setAccessibilityElement(false)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        private var list: PageListDrag { actions.list }

        override var isFlipped: Bool { true }
        override var acceptsFirstResponder: Bool { true }

        override func becomeFirstResponder() -> Bool {
            list.focused = true
            return true
        }

        override func resignFirstResponder() -> Bool {
            list.focused = false
            return true
        }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            super.viewWillMove(toWindow: newWindow)
            NotificationCenter.default.removeObserver(self)
            guard let newWindow else { return stop() }
            NotificationCenter.default.addObserver(self, selector: #selector(windowResignedKey), name: NSWindow.didResignKeyNotification,
                                                   object: newWindow)
        }

        @objc private func windowResignedKey() {
            list.update { $0.cancel() }
        }

        /// The Mac's setting. GitHub's Macs have it on, so Debug builds let the E2E driver choose with `HOTBAR_REDUCE_MOTION`.
        private static var reducesMotion: Bool {
            #if DEBUG
            if let choice = ProcessInfo.processInfo.environment["HOTBAR_REDUCE_MOTION"] { return choice == "1" }
            #endif
            return NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        }

        // MARK: Mouse

        override func mouseDown(with event: NSEvent) {
            window?.makeFirstResponder(self)
            list.update { motion in
                motion.reduceMotion = Self.reducesMotion
                motion.scrolled(to: scrollOffset)
                motion.press(at: point(event))
            }
        }

        override func mouseDragged(with event: NSEvent) {
            list.update { $0.drag(to: point(event), at: event.timestamp) }
        }

        override func mouseUp(with event: NSEvent) {
            let hand = list.motion.hand
            let edit = list.update { $0.release(at: event.timestamp) }
            switch hand {
            case let .pressing(page):
                actions.select(page)
                if event.clickCount == 2 { actions.rename(page) }
            case let .dragging(page): if let edit { actions.drop(edit, page) }
            case .empty: break
            }
        }

        /// In the visible list, before scrolling.
        private func point(_ event: NSEvent) -> CGPoint {
            let point = convert(event.locationInWindow, from: nil)
            return CGPoint(x: point.x, y: point.y - scrollOffset)
        }

        private var scrollOffset: Double { Double(enclosingScrollView?.contentView.bounds.minY ?? 0) }

        // MARK: Keyboard

        override func keyDown(with event: NSEvent) {
            if list.motion.hand != .empty {
                if event.charactersIgnoringModifiers == "\u{1B}" { list.update { $0.cancel() } }
                return
            }
            switch event.specialKey {
            case .upArrow, .downArrow:
                let step = event.specialKey == .upArrow ? -1 : 1
                actions.step(event.modifierFlags.contains(.option) ? step * list.motion.order.count : step)
            case .pageUp: enclosingScrollView?.pageUp(nil)
            case .pageDown: enclosingScrollView?.pageDown(nil)
            case .home: list.reveal(0)
            case .end: list.reveal(list.motion.order.count - 1)
            case .tab: window?.selectNextKeyView(self)
            case .backTab: window?.selectPreviousKeyView(self)
            case nil where event.modifierFlags.isDisjoint(with: [.command, .option, .control]):
                guard let text = event.characters, !text.isEmpty, text.rangeOfCharacter(from: .controlCharacters) == nil else { return super.keyDown(with: event) }
                typed = (event.timestamp - typed.at < 1 ? typed.text + text : text, event.timestamp)
                actions.find(typed.text)
            default: super.keyDown(with: event)
            }
        }

        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
            guard modifiers == [.control, .command], event.specialKey == .upArrow || event.specialKey == .downArrow else {
                return super.performKeyEquivalent(with: event)
            }
            if list.motion.hand == .empty { actions.move(event.specialKey == .upArrow ? -1 : 1) }
            return true
        }

        // MARK: Clock

        /// Frames come only while something moves.
        fileprivate func run() {
            guard link == nil, window != nil, !list.motion.isAtRest else { return }
            let link = displayLink(target: self, selector: #selector(tick(_:)))
            let fps = Float(window?.screen?.maximumFramesPerSecond ?? 120)
            link.preferredFrameRateRange = CAFrameRateRange(minimum: min(80, fps), maximum: fps, preferred: fps)
            link.add(to: .main, forMode: .common)
            self.link = link
        }

        private func stop() {
            link?.invalidate()
            link = nil
            lastFrame = nil
        }

        @objc private func tick(_ link: CADisplayLink) {
            let elapsed = link.targetTimestamp - (lastFrame ?? link.timestamp)
            lastFrame = link.targetTimestamp
            let offset = scrollOffset
            list.update { motion in
                if abs(motion.scroll - offset) > 1 { motion.scrolled(to: offset) }
                motion.step(min(0.04, elapsed))
            }
            if case .dragging = list.motion.hand, list.motion.scroll != offset { scroll(NSPoint(x: 0, y: list.motion.scroll)) }
            if list.motion.isAtRest { stop() }
        }
    }

    func makeNSView(context: Context) -> Area {
        let area = Area(self)
        list.area = area
        return area
    }

    func updateNSView(_ area: Area, context: Context) {
        area.actions = self
    }
}

/// Puts a row where the drag has it, on its selection and hairline in the list, or on a card while it's raised over it.
struct PageRowMotion: ViewModifier {
    let list: PageListDrag
    let page: PageID
    let raised: Bool
    let selected: Bool
    /// The list has the keyboard in the key window, so the selection shows in the accent color.
    let emphasized: Bool
    let hairline: Bool

    private static let radius = 12.0
    private static let card = Color(red: 0x35 / 255, green: 0x35 / 255, blue: 0x36 / 255)

    func body(content: Content) -> some View {
        let pose = list.motion.pose(of: page)
        content
            .background {
                ZStack(alignment: .top) {
                    if raised { card(pose) }
                    if selected {
                        shape(pose)
                            .fill(Color(nsColor: emphasized ? .selectedContentBackgroundColor : .unemphasizedSelectedContentBackgroundColor))
                            .opacity(1 - pose.lift)
                    }
                    if hairline {
                        RowDivider()
                            .padding(.horizontal, 14)
                            .opacity(min(1, max(0, pose.y / 21)) * (1 - pose.lift))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .allowsHitTesting(false)
            }
            .scaleEffect(pose.scale)
            .rotationEffect(.degrees(pose.degrees), anchor: UnitPoint(x: pose.pivot, y: 0.5))
            .offset(x: pose.x, y: pose.y - (raised ? list.motion.scroll : 0))
    }

    /// Solid while the row could cover another, so two titles never show through each other.
    private func card(_ pose: PageListMotion.Pose) -> some View {
        let shape = shape(pose)
        return ZStack {
            shape.fill(Color(nsColor: .windowBackgroundColor)).overlay(shape.fill(SettingsStyle.groupFill)).opacity(pose.cover)
            shape.fill(Self.card)
                .shadow(color: .black.opacity(0.28), radius: 2.5, y: 2)
                .shadow(color: .black.opacity(0.42), radius: 13, y: 12)
                .overlay(shape.strokeBorder(Color.white.opacity(0.12)))
                .overlay(shape.inset(by: -0.5).strokeBorder(Color.black.opacity(0.5), lineWidth: 0.5))
                .opacity(pose.lift)
        }
        .padding(.horizontal, 1)
    }

    /// Square in the list and rounded in the hand. The first row keeps the group's top corners.
    private func shape(_ pose: PageListMotion.Pose) -> UnevenRoundedRectangle {
        let hand = raised ? Self.radius * pose.lift : 0
        let top = max(hand, Self.radius * (1 - min(1, max(0, (pose.y - (raised ? list.motion.scroll : 0)) / Self.radius))))
        return UnevenRoundedRectangle(topLeadingRadius: top, bottomLeadingRadius: hand, bottomTrailingRadius: hand, topTrailingRadius: top)
    }
}
