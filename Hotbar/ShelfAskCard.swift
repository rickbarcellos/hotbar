import AppKit
import HotbarCore

/// The one-time ask's state in UserDefaults under "askCard" (Paper 18a–b, Note aO00). HotbarCore's `AskCard` decides;
/// this reads, writes and dates it. Debug builds shift today by `HOTBAR_TODAY_OFFSET` days for the E2E driver.
enum AskCardStore {
    private static let key = "askCard"

    static func load() -> AskCard {
        guard let data = UserDefaults.standard.data(forKey: key), let card = try? JSONDecoder().decode(AskCard.self, from: data) else {
            return .pending(firstDay: nil)
        }
        return card
    }

    static func save(_ card: AskCard) {
        guard let data = try? JSONEncoder().encode(card) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }

    static var today: UseDay {
        UseDay(Date().addingTimeInterval(Double(dayOffset) * 86400))
    }

    private static let dayOffset: Int = {
        #if DEBUG
        Int(ProcessInfo.processInfo.environment["HOTBAR_TODAY_OFFSET"] ?? "") ?? 0
        #else
        0
        #endif
    }()
}

/// The ask's strip above the header (Paper aNZ8): the Hotbar mark, "Enjoying Hotbar?", Send feedback, Star on GitHub
/// and ×. VoiceOver reads it as one group with three buttons. None of its buttons takes keyboard focus.
final class AskCardStrip: NSView {
    enum Action: String {
        case feedback, star, close
    }

    var onAction: ((Action) -> Void)?

    init(width: CGFloat) {
        let height = ShelfView.noticeHeight
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: height))
        let inset = ShelfLayout.gridLeft + (ShelfLayout.cell - ShelfLayout.icon) / 2
        let mark = NSImageView(image: ShelfGlyph.mark)
        mark.frame = NSRect(x: inset, y: (height - 20) / 2, width: 20, height: 20)
        mark.setAccessibilityElement(false)
        addSubview(mark)
        let title = NSTextField(labelWithString: hotbarText("Enjoying Hotbar?"))
        title.font = .systemFont(ofSize: 13, weight: .semibold)
        title.textColor = NSColor(white: 1, alpha: 0.95)
        title.sizeToFit()
        title.frame.origin = NSPoint(x: mark.frame.maxX + 10, y: ((height - title.frame.height) / 2).rounded())
        title.setAccessibilityElement(false)
        addSubview(title)

        let close = ShelfButton(frame: NSRect(x: width - inset - 16, y: (height - 24) / 2, width: 16, height: 24))
        close.isBordered = false
        close.image = ShelfGlyph.cross(side: 12, viewBox: 12, inset: 2.5, width: 1.5)
        close.imagePosition = .imageOnly
        close.contentTintColor = NSColor(white: 1, alpha: 0.76)
        close.setAccessibilityLabel(hotbarText("Close"))
        let star = Self.starButton()
        star.frame.origin = NSPoint(x: close.frame.minX - 16 - star.frame.width, y: (height - 24) / 2)
        let feedback = ShelfView.pillButton(hotbarText("Send feedback"))
        feedback.layer?.backgroundColor = NSColor(white: 1, alpha: 0.10).cgColor
        feedback.frame.origin = NSPoint(x: star.frame.minX - 8 - feedback.frame.width, y: (height - 24) / 2)
        feedback.setAccessibilityLabel(hotbarText("Send feedback"))
        star.setAccessibilityLabel(hotbarText("Star on GitHub"))
        for (button, action) in [(feedback, Action.feedback), (star, .star), (close, .close)] {
            button.refusesFirstResponder = true
            button.target = self
            button.action = #selector(pick(_:))
            button.identifier = NSUserInterfaceItemIdentifier(action.rawValue)
            addSubview(button)
        }
        let separator = NSView(frame: NSRect(x: inset, y: 0, width: width - 2 * inset, height: 1))
        separator.wantsLayer = true
        separator.layer?.backgroundColor = NSColor(white: 1, alpha: 0.07).cgColor
        addSubview(separator)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(hotbarText("Enjoying Hotbar?"))
    }

    required init?(coder: NSCoder) { nil }

    /// The primary pill with its star: 10 pt before the star, 6 pt to the title, 12 pt after it.
    private static func starButton() -> ShelfButton {
        let title = hotbarText("Star on GitHub")
        let button = ShelfView.pillButton(title, primary: true)
        let font = NSFont.systemFont(ofSize: 13, weight: .medium)
        let attachment = NSTextAttachment()
        attachment.image = ShelfGlyph.star.tinted(.white)
        attachment.bounds = CGRect(x: 0, y: -1, width: 12, height: 12)
        let gap = NSTextAttachment()
        gap.image = NSImage(size: NSSize(width: 6, height: 1))
        gap.bounds = CGRect(x: 0, y: 0, width: 6, height: 1)
        let text = NSMutableAttributedString(attachment: attachment)
        text.append(NSAttributedString(attachment: gap))
        text.append(NSAttributedString(string: title, attributes: [.font: font, .foregroundColor: NSColor.white]))
        button.attributedTitle = text
        let width = ceil((title as NSString).size(withAttributes: [.font: font]).width) + 12 + 6 + 22
        button.frame.size = NSSize(width: width, height: 24)
        return button
    }

    @objc private func pick(_ sender: NSButton) {
        guard let raw = sender.identifier?.rawValue, let action = Action(rawValue: raw) else { return }
        onAction?(action)
    }
}

extension NSImage {
    /// A template image drawn in one colour, for places that don't tint, like a text attachment.
    func tinted(_ color: NSColor) -> NSImage {
        NSImage(size: size, flipped: false) { [self] rect in
            draw(in: rect)
            color.set()
            rect.fill(using: .sourceAtop)
            return true
        }
    }
}
