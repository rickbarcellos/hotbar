import AppKit
import HotbarCore

/// The header's controls over the page title row (Paper 1, 4, 14c, 14d): Add apps, Search, Filter and Settings buttons
/// on the right, or Stays open, Done and Settings while adding; with a filter, its title and ×; while searching, the
/// field with its magnifier, the filter's token and the esc key cap. The page title and chevron are the page strip's
/// own layers and hide while either shows.
final class ShelfHeader: NSView, NSTextFieldDelegate {
    enum Action {
        case search, filter, settings, clearFilter, add, done
        case text(String)
    }

    private static let inset: CGFloat = 48
    private static let secondary = NSColor(white: 1, alpha: 0.76)
    private static let primary = NSColor(white: 1, alpha: 0.95)
    private static let grey300 = NSColor(srgbRed: 0.631, green: 0.631, blue: 0.651, alpha: 1)
    private static let grey400 = NSColor(srgbRed: 0.557, green: 0.557, blue: 0.576, alpha: 1)
    private static let selected = NSColor(white: 1, alpha: 0.14)
    static let titleFont = NSFont.systemFont(ofSize: 17, weight: .semibold)

    var onAction: ((Action) -> Void)?
    let searchButton = ShelfHeader.headerButton(ShelfGlyph.search, label: hotbarText("Search"))
    let filterButton = ShelfHeader.headerButton(ShelfGlyph.filter, label: hotbarText("Filter"))
    let settingsButton = ShelfHeader.headerButton(ShelfGlyph.gear, label: hotbarText("Settings"))
    private let addButton = ShelfHeader.headerButton(ShelfGlyph.plus, label: hotbarText("Add apps"))
    private let doneButton = ShelfView.pillButton(hotbarText("Done"), primary: true)
    private let staysOpen = NSTextField(labelWithString: hotbarText("Stays open"))
    let field = NSTextField()
    private let magnifier = NSImageView(image: ShelfGlyph.field)
    private let esc = NSView()
    private let token = NSView()
    private let tokenGlyph = NSImageView(image: ShelfGlyph.filterSmall)
    private let tokenLabel = NSTextField(labelWithString: "")
    private let tokenClear = ShelfHeader.clearButton(side: 16, glyph: 6)
    private let filterTitle = NSTextField(labelWithString: "")
    private let titleClear = ShelfHeader.clearButton(side: 20, glyph: 8)
    private(set) var searching = false
    var adding = false {
        didSet { if adding != oldValue { showControls() } }
    }
    var canAdd = false {
        didSet { if canAdd != oldValue { showControls() } }
    }
    private var filterActive = false
    private var accent = Colorway.original.accent

    override init(frame: NSRect) {
        super.init(frame: frame)
        let right = frame.width - Self.inset
        for (index, button) in [settingsButton, filterButton, searchButton, addButton].enumerated() {
            button.frame = NSRect(x: right - 28 - CGFloat(index) * 34, y: (frame.height - 28) / 2, width: 28, height: 28)
            button.target = self
            addSubview(button)
        }
        searchButton.action = #selector(pickSearch)
        filterButton.action = #selector(pickFilter)
        settingsButton.action = #selector(pickSettings)
        addButton.action = #selector(pickAdd)

        doneButton.frame.origin = NSPoint(x: settingsButton.frame.minX - 8 - doneButton.frame.width, y: (frame.height - doneButton.frame.height) / 2)
        doneButton.target = self
        doneButton.action = #selector(pickDone)
        addSubview(doneButton)
        staysOpen.font = .systemFont(ofSize: 13)
        staysOpen.textColor = Self.secondary
        staysOpen.sizeToFit()
        staysOpen.frame.origin = NSPoint(x: doneButton.frame.minX - 12 - staysOpen.frame.width, y: ((frame.height - staysOpen.frame.height) / 2).rounded())
        addSubview(staysOpen)

        magnifier.frame = NSRect(x: Self.inset, y: (frame.height - 16) / 2, width: 16, height: 16)
        magnifier.contentTintColor = Self.grey300
        magnifier.setAccessibilityElement(false)
        addSubview(magnifier)

        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 17, weight: .medium)
        field.textColor = NSColor(srgbRed: 0.961, green: 0.961, blue: 0.969, alpha: 1)
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.usesSingleLineMode = true
        field.delegate = self
        field.placeholderAttributedString = NSAttributedString(string: hotbarText("Search"), attributes: [
            .font: NSFont.systemFont(ofSize: 17, weight: .medium), .foregroundColor: NSColor(white: 1, alpha: 0.4), .kern: -0.17,
        ])
        field.setAccessibilityLabel(hotbarText("Search"))
        addSubview(field)

        let escLabel = NSTextField(labelWithString: "esc")
        escLabel.font = .systemFont(ofSize: 11, weight: .medium)
        escLabel.textColor = Self.grey400
        escLabel.attributedStringValue = NSAttributedString(string: "esc", attributes: [.font: NSFont.systemFont(ofSize: 11, weight: .medium),
                                                                                         .foregroundColor: Self.grey400, .kern: 0.22])
        escLabel.sizeToFit()
        let escWidth = ceil(escLabel.frame.width) + 12
        esc.frame = NSRect(x: right - escWidth, y: (frame.height - 20) / 2, width: escWidth, height: 20)
        esc.wantsLayer = true
        esc.layer?.cornerRadius = 5
        esc.layer?.borderWidth = 1
        esc.layer?.borderColor = NSColor(white: 1, alpha: 0.16).cgColor
        escLabel.frame.origin = NSPoint(x: 6, y: ((20 - escLabel.frame.height) / 2).rounded())
        esc.addSubview(escLabel)
        esc.setAccessibilityElement(false)
        escLabel.setAccessibilityElement(false)
        addSubview(esc)

        token.wantsLayer = true
        token.layer?.cornerRadius = 7
        token.layer?.cornerCurve = .continuous
        token.layer?.backgroundColor = Self.selected.cgColor
        tokenGlyph.frame = NSRect(x: 8, y: 6, width: 12, height: 12)
        tokenGlyph.setAccessibilityElement(false)
        tokenLabel.font = .systemFont(ofSize: 13, weight: .medium)
        tokenLabel.textColor = Self.primary
        tokenClear.target = self
        tokenClear.action = #selector(pickClear)
        token.addSubview(tokenGlyph)
        token.addSubview(tokenLabel)
        token.addSubview(tokenClear)
        addSubview(token)

        filterTitle.lineBreakMode = .byTruncatingTail
        addSubview(filterTitle)
        titleClear.target = self
        titleClear.action = #selector(pickClear)
        addSubview(titleClear)
        show(searching: false, filter: nil, count: 0, accent: accent)
    }

    required init?(coder: NSCoder) { nil }

    /// Lays the header out for the shelf's state. Every view already exists; this only hides, moves and retitles.
    func show(searching: Bool, filter: ShelfFilter?, count: Int, accent: NSColor) {
        self.searching = searching
        self.accent = accent
        filterActive = filter != nil
        showControls()
        magnifier.isHidden = !searching
        field.isHidden = !searching
        esc.isHidden = !searching
        token.isHidden = !searching || filter == nil
        filterTitle.isHidden = searching || filter == nil
        titleClear.isHidden = filterTitle.isHidden
        setFilterHighlight(filter != nil)
        var fieldX = Self.inset + 16 + 10
        if let filter, searching {
            tokenGlyph.contentTintColor = accent
            tokenLabel.stringValue = filter.name
            tokenLabel.sizeToFit()
            tokenLabel.frame.origin = NSPoint(x: 26, y: ((24 - tokenLabel.frame.height) / 2).rounded())
            tokenClear.frame.origin = NSPoint(x: tokenLabel.frame.maxX + 6, y: 4)
            token.frame = NSRect(x: fieldX, y: (frame.height - 24) / 2, width: tokenClear.frame.maxX + 4, height: 24)
            token.setAccessibilityLabel(filter.name)
            fieldX = token.frame.maxX + 10
        }
        field.frame = NSRect(x: fieldX, y: ((frame.height - 22) / 2).rounded(), width: esc.frame.minX - 12 - fieldX, height: 22)
        if let filter, !searching {
            let title = NSMutableAttributedString(string: filter.name, attributes: [.font: Self.titleFont, .foregroundColor: Self.primary, .kern: -0.17])
            title.append(NSAttributedString(string: " · \(count)", attributes: [.font: Self.titleFont, .foregroundColor: Self.secondary, .kern: -0.17]))
            filterTitle.attributedStringValue = title
            filterTitle.sizeToFit()
            let width = min(filterTitle.frame.width, frame.width / 2)
            filterTitle.frame = NSRect(x: Self.inset, y: ((frame.height - filterTitle.frame.height) / 2).rounded(), width: width, height: filterTitle.frame.height)
            titleClear.frame.origin = NSPoint(x: filterTitle.frame.maxX + 10, y: (frame.height - 20) / 2)
        }
    }

    private func showControls() {
        settingsButton.isHidden = searching
        for button in [searchButton, filterButton] { button.isHidden = searching || adding }
        addButton.isHidden = searching || adding || !canAdd
        for view in [doneButton, staysOpen] { view.isHidden = searching || !adding }
    }

    /// The filter button sits on the selected fill with its glyph in the page's accent while a filter applies or its menu
    /// is open (Paper 14b, 14c).
    func setFilterHighlight(_ on: Bool) {
        let on = on || filterActive
        filterButton.layer?.backgroundColor = on ? Self.selected.cgColor : nil
        filterButton.contentTintColor = filterActive ? accent : Self.secondary
    }

    /// The field takes keys with the caret after `text`.
    func focusField(_ text: String) {
        field.stringValue = text
        window?.makeFirstResponder(field)
        field.currentEditor()?.selectedRange = NSRange(location: (text as NSString).length, length: 0)
    }

    func controlTextDidChange(_ notification: Notification) {
        onAction?(.text(field.stringValue))
    }

    @objc private func pickSearch() { onAction?(.search) }
    @objc private func pickFilter() { onAction?(.filter) }
    @objc private func pickSettings() { onAction?(.settings) }
    @objc private func pickAdd() { onAction?(.add) }
    @objc private func pickDone() { onAction?(.done) }
    @objc private func pickClear() { onAction?(.clearFilter) }

    /// A 28 pt button with a 16 pt glyph in the secondary label colour (Paper 15, Controls).
    private static func headerButton(_ glyph: NSImage, label: String) -> ShelfButton {
        let button = ShelfButton(frame: .zero)
        button.isBordered = false
        button.image = glyph
        button.imagePosition = .imageOnly
        button.contentTintColor = secondary
        button.wantsLayer = true
        button.layer?.cornerRadius = 6
        button.layer?.cornerCurve = .continuous
        button.setAccessibilityLabel(label)
        return button
    }

    /// Paper's clear button: a white 18% circle with an ×.
    private static func clearButton(side: CGFloat, glyph: CGFloat) -> ShelfButton {
        let button = ShelfButton(frame: NSRect(x: 0, y: 0, width: side, height: side))
        button.isBordered = false
        button.image = ShelfGlyph.cross(side: glyph, viewBox: 8, inset: 1.5, width: side > 16 ? 1.5 : 1.6)
        button.imagePosition = .imageOnly
        button.contentTintColor = primary
        button.wantsLayer = true
        button.layer?.cornerRadius = side / 2
        button.layer?.backgroundColor = NSColor(white: 1, alpha: 0.18).cgColor
        button.setAccessibilityLabel(hotbarText("Clear Filter"))
        return button
    }
}
