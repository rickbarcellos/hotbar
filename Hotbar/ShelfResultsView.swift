import AppKit
import HotbarCore

/// An app on this Mac that Spotlight found for a search with no matches in Hotbar (Paper 15).
nonisolated struct MacApp: Sendable, Hashable {
    let path: String
    let bundleID: String
    let name: String
    let icon: CGImage?

    var app: AppRef { AppRef(bundleID: bundleID, path: path) }

    static func == (a: MacApp, b: MacApp) -> Bool { a.path == b.path }
    func hash(into hasher: inout Hasher) { hasher.combine(path) }
}

/// What the shelf's body shows for a search or a filter, under the header, in place of the page strip. Flipped, so it
/// lays out top-down like Paper: search sections with names under the tiles (Paper 4), the filter's flat grid (14c),
/// no matches with apps on this Mac (15 left), or a filter's one line (15 right). It keeps the shelf's height: what
/// doesn't fit doesn't show.
final class ShelfResultsView: NSView {
    struct Section {
        let title: String
        let apps: [AppRef]
    }

    enum Content {
        case sections([Section])
        /// The shown page of the filter's grid. Its icons are on the shelf's filter strip, which turns the pages; this view
        /// keeps their cells for the ring, clicks and VoiceOver.
        case grid([AppRef])
        /// `full`: the committed page has no room, so Add to <page> is off.
        case noMatches([MacApp], page: String, full: Bool)
        case empty(String, allPages: Bool)
    }

    /// A tile: 96 pt wide, the icon 16 pt from its top, the name 20 pt under the icon (Paper 6U4-1).
    private static let tile: CGFloat = 96
    private static let nameFont = NSFont.systemFont(ofSize: 12)
    private static let nameFontSelected = NSFont.systemFont(ofSize: 12, weight: .medium)
    private static let white = NSColor(srgbRed: 0.961, green: 0.961, blue: 0.969, alpha: 1)
    private static let grey300 = NSColor(srgbRed: 0.631, green: 0.631, blue: 0.651, alpha: 1)
    private static let grey400 = NSColor(srgbRed: 0.557, green: 0.557, blue: 0.576, alpha: 1)
    private static let selected = NSColor(white: 1, alpha: 0.14)
    private static let ink = NSColor(srgbRed: 0.086, green: 0.086, blue: 0.086, alpha: 1)

    var onAdd: ((MacApp) -> Void)?
    var onAllPages: (() -> Void)?
    /// The tiles shown, in display order: number keys and arrows count through these.
    private(set) var shown: [AppRef] = []
    /// Each shown tile's 96 pt box.
    private(set) var boxes: [CGRect] = []
    private(set) var rows: [MacApp] = []
    private var rowFrames: [CGRect] = []
    private(set) var content: Content?
    /// The highlighted tile or row: the first by default in search, the focused one once arrows move.
    private(set) var highlighted: Int?
    private var ringShown = false
    private let canvas = NoActionLayer()
    private let highlight = NoActionLayer()
    private let ring = NoActionLayer()
    /// The filter strip's host, between the highlight and the ring, in the shelf's own bottom-up coordinates: this
    /// view's origin is the shelf's.
    let filterStage = NoActionLayer()
    private var tiles: [(icon: NoActionLayer, name: NoActionTextLayer?)] = []
    private var subviewsAdded: [NSView] = []
    private var layout = ShelfLayout(fullestPage: 0)
    /// Rebuilt with the content; VoiceOver reads these (ShelfAccessibility.swift).
    var accessibilityItems: [NSAccessibilityElement] = []

    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.addSublayer(canvas)
        canvas.frame = bounds
        filterStage.isGeometryFlipped = true
        filterStage.frame = bounds
        highlight.cornerRadius = 14
        highlight.cornerCurve = .continuous
        highlight.backgroundColor = Self.selected.cgColor
        ring.cornerRadius = 17.5
        ring.cornerCurve = .continuous
        ring.borderWidth = 3.5
    }

    required init?(coder: NSCoder) { nil }

    override func makeBackingLayer() -> CALayer { NoActionLayer() }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        canvas.frame = bounds
        filterStage.frame = bounds
    }

    /// Builds the layers for the content. `icon` is the shelf's rasterized icon for a path, `name` the app's name.
    func render(_ content: Content, layout: ShelfLayout, icon: (String) -> CGImage?, scale: CGFloat, name: (AppRef) -> String,
                accent: NSColor, badges: Bool) {
        self.content = content
        self.layout = layout
        canvas.sublayers?.forEach { $0.removeFromSuperlayer() }
        subviewsAdded.forEach { $0.removeFromSuperview() }
        subviewsAdded = []
        shown = []
        boxes = []
        rows = []
        rowFrames = []
        tiles = []
        highlighted = nil
        ringShown = false
        ring.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.7).cgColor
        canvas.addSublayer(highlight)
        canvas.addSublayer(filterStage)
        highlight.isHidden = true
        switch content {
        case let .sections(sections):
            layOutSections(sections, icon: icon, scale: scale, name: name, accent: accent, badges: badges)
            highlighted = shown.isEmpty ? nil : 0
        case let .grid(apps):
            layOutGrid(apps)
        case let .noMatches(apps, page, full):
            layOutNoMatches(apps, page: page, full: full, scale: scale)
            highlighted = rows.isEmpty ? nil : 0
        case let .empty(line, allPages):
            layOutEmpty(line, allPages: allPages)
        }
        canvas.addSublayer(ring)
        ring.isHidden = true
        applyHighlight()
    }

    /// Icons that landed after the results were drawn.
    func refreshIcons(_ icon: (String) -> CGImage?, scale: CGFloat) {
        for (app, tile) in zip(shown, tiles) {
            guard let image = icon(app.path) else { continue }
            tile.icon.contentsScale = scale
            tile.icon.contents = image
        }
    }

    /// Moves the highlight; `ring` adds the keyboard focus ring (Paper 14e).
    func setHighlight(_ index: Int?, ring: Bool) {
        highlighted = index
        ringShown = ring && index != nil
        applyHighlight()
    }

    func hideRing() {
        guard ringShown else { return }
        ringShown = false
        applyHighlight()
    }

    var showsRing: Bool { ringShown }

    /// A search tile's icon layer, in display order.
    func iconLayer(_ index: Int) -> CALayer? {
        index < tiles.count ? tiles[index].icon : nil
    }

    func tile(at point: CGPoint) -> Int? {
        boxes.firstIndex { $0.contains(point) }
    }

    func rowFrame(_ index: Int) -> CGRect {
        rowFrames[index]
    }

    func row(at point: CGPoint) -> Int? {
        rowFrames.firstIndex { $0.contains(point) }
    }

    var showsRows: Bool {
        if case .noMatches = content { true } else { false }
    }

    private func applyHighlight() {
        if showsRows {
            let frame = highlighted.map { rowFrames[$0] }
            highlight.isHidden = frame == nil
            if let frame { highlight.frame = frame }
            highlight.cornerRadius = 10
            ring.isHidden = true
            return
        }
        highlight.cornerRadius = 14
        let box = highlighted.flatMap { $0 < boxes.count ? boxes[$0] : nil }
        let isSearch = if case .sections = content { true } else { false }
        highlight.isHidden = box == nil || (!isSearch && !ringShown)
        ring.isHidden = box == nil || !ringShown
        if let box {
            highlight.frame = box
            ring.frame = box.insetBy(dx: -3.5, dy: -3.5)
        }
        for (index, tile) in tiles.enumerated() {
            guard let name = tile.name else { continue }
            let on = isSearch && index == highlighted
            name.font = on ? Self.nameFontSelected : Self.nameFont
            name.foregroundColor = (on ? Self.white : Self.grey300).cgColor
        }
    }

    // MARK: Layouts

    /// Section titles, then rows of six tiles with names under them; a row that would cross the bottom doesn't show,
    /// except the first, so a one-row shelf still shows its best match.
    private func layOutSections(_ sections: [Section], icon: (String) -> CGImage?, scale: CGFloat, name: (AppRef) -> String,
                                accent: NSColor, badges: Bool) {
        var y: CGFloat = 13
        let bottom = bounds.height - 4
        sectionLoop: for section in sections {
            let rows = stride(from: 0, to: section.apps.count, by: ShelfLayout.columns).map {
                Array(section.apps[$0..<min($0 + ShelfLayout.columns, section.apps.count)])
            }
            for (rowIndex, row) in rows.enumerated() {
                let names = row.map(name)
                let twoLines = names.contains { Self.lines($0) > 1 }
                let height: CGFloat = twoLines ? 132 : 116
                let top = rowIndex == 0 ? y + 20 : y
                guard top + height <= bottom || shown.isEmpty else { break sectionLoop }
                if rowIndex == 0 {
                    let title = textLayer(section.title, font: .systemFont(ofSize: 12, weight: .semibold), color: Self.grey400, scale: scale)
                    title.frame = CGRect(x: ShelfLayout.gridLeft + 16, y: y, width: 544, height: 16)
                    canvas.addSublayer(title)
                }
                for (column, app) in row.enumerated() {
                    let x = ShelfLayout.gridLeft + CGFloat(column) * Self.tile
                    let box = CGRect(x: x, y: top, width: Self.tile, height: Self.tile)
                    let iconLayer = iconLayer(app, icon: icon, scale: scale)
                    iconLayer.frame = CGRect(x: x + 16, y: top + 16, width: ShelfLayout.icon, height: ShelfLayout.icon)
                    canvas.addSublayer(iconLayer)
                    let label = textLayer(names[column], font: Self.nameFont, color: Self.grey300, scale: scale)
                    label.alignmentMode = .center
                    label.isWrapped = true
                    label.truncationMode = .end
                    label.frame = CGRect(x: x + 4, y: top + 100, width: 88, height: twoLines ? 32 : 16)
                    canvas.addSublayer(label)
                    if badges, shown.count < 9 { canvas.addSublayer(Self.badge(shown.count + 1, at: CGPoint(x: x + 18, y: top + 14), accent: accent, scale: scale)) }
                    shown.append(app)
                    boxes.append(box)
                    tiles.append((iconLayer, label))
                }
                y = top + height + 8
            }
        }
    }

    /// The page grid's own cells (Paper 14c); the icons are drawn under them on the filter strip.
    private func layOutGrid(_ apps: [AppRef]) {
        for (index, app) in apps.enumerated() {
            shown.append(app)
            boxes.append(flip(layout.cell(index)))
        }
    }

    /// One line, then apps on this Mac under a divider, each with Add to <page> (Paper aLUH), or "<page> is full", off,
    /// when the page has no room (Paper 20f).
    private func layOutNoMatches(_ apps: [MacApp], page: String, full: Bool, scale: CGFloat) {
        let left = ShelfLayout.gridLeft + 16
        let line = textLayer("No matches in Hotbar", font: .systemFont(ofSize: 13), color: Self.grey300, scale: scale)
        line.frame = CGRect(x: left, y: 21, width: 544, height: 16)
        canvas.addSublayer(line)
        guard !apps.isEmpty else { return }
        let divider = textLayer("On this Mac", font: .systemFont(ofSize: 12, weight: .semibold), color: Self.grey400, scale: scale)
        let dividerWidth = ceil(("On this Mac" as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 12, weight: .semibold)]).width)
        divider.frame = CGRect(x: left, y: 51, width: dividerWidth, height: 16)
        canvas.addSublayer(divider)
        let rule = NoActionLayer()
        rule.backgroundColor = NSColor(white: 1, alpha: 0.08).cgColor
        rule.frame = CGRect(x: left + dividerWidth + 10, y: 59, width: 544 - dividerWidth - 10, height: 1)
        canvas.addSublayer(rule)
        var y: CGFloat = 73
        for app in apps where y + 44 <= bounds.height - 8 {
            let frame = CGRect(x: left, y: y, width: 544, height: 44)
            let iconLayer = NoActionLayer()
            iconLayer.contents = app.icon
            iconLayer.contentsScale = scale
            iconLayer.frame = CGRect(x: left + 8, y: y + 6, width: 32, height: 32)
            canvas.addSublayer(iconLayer)
            let add = ShelfView.pillButton(full ? "\(page) is full" : "Add to \(page)", height: 22, radius: 6, fontSize: 12, padding: 10)
            add.frame.origin = NSPoint(x: frame.maxX - 8 - add.frame.width, y: y + 11)
            add.tag = rows.count
            add.target = self
            add.action = #selector(addRow(_:))
            if full {
                ShelfView.disable(add, fill: 0.04)
            } else {
                add.setAccessibilityLabel("Add \(app.name) to \(page)")
            }
            addSubview(add)
            subviewsAdded.append(add)
            let name = textLayer(app.name, font: .systemFont(ofSize: 13), color: Self.white, scale: scale)
            name.truncationMode = .end
            name.frame = CGRect(x: left + 50, y: y + 14, width: add.frame.minX - 12 - (left + 50), height: 16)
            canvas.addSublayer(name)
            rows.append(app)
            rowFrames.append(frame)
            y += 46
        }
    }

    /// A filter with no results: its line, centred, and All Pages when it looked at this page only (Paper aLW4).
    private func layOutEmpty(_ text: String, allPages: Bool) {
        let top = max(13, ((bounds.height - 52) / 2 - 15).rounded())
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 13)
        label.textColor = Self.grey300
        label.alignment = .center
        label.frame = NSRect(x: 0, y: top, width: bounds.width, height: 16)
        addSubview(label)
        subviewsAdded.append(label)
        guard allPages else { return }
        let button = ShelfView.pillButton("All Pages")
        button.frame.origin = NSPoint(x: ((bounds.width - button.frame.width) / 2).rounded(), y: top + 28)
        button.target = self
        button.action = #selector(pickAllPages)
        addSubview(button)
        subviewsAdded.append(button)
    }

    // MARK: Parts

    private func iconLayer(_ app: AppRef, icon: (String) -> CGImage?, scale: CGFloat) -> NoActionLayer {
        let layer = NoActionLayer()
        layer.contentsScale = scale
        layer.contents = icon(app.path) ?? ShelfView.placeholder
        return layer
    }

    private func textLayer(_ text: String, font: NSFont, color: NSColor, scale: CGFloat) -> NoActionTextLayer {
        let layer = NoActionTextLayer()
        layer.string = text
        layer.font = font
        layer.fontSize = font.pointSize
        layer.foregroundColor = color.cgColor
        layer.contentsScale = scale
        return layer
    }

    /// An 18 pt number badge in the page's accent with an ink digit (Paper 4).
    static func badge(_ number: Int, at origin: CGPoint, accent: NSColor, scale: CGFloat) -> NoActionLayer {
        let badge = NoActionLayer()
        badge.frame = CGRect(origin: origin, size: CGSize(width: 18, height: 18))
        badge.cornerRadius = 9
        badge.backgroundColor = accent.cgColor
        badge.shadowColor = NSColor.black.cgColor
        badge.shadowOpacity = 0.4
        badge.shadowRadius = 1.5
        badge.shadowOffset = CGSize(width: 0, height: 1)
        badge.shadowPath = CGPath(ellipseIn: CGRect(x: 0, y: 0, width: 18, height: 18), transform: nil)
        let digit = NoActionTextLayer()
        digit.string = "\(number)"
        digit.font = NSFont.systemFont(ofSize: 11, weight: .bold)
        digit.fontSize = 11
        digit.foregroundColor = ink.cgColor
        digit.contentsScale = scale
        digit.alignmentMode = .center
        digit.frame = CGRect(x: 0, y: 2, width: 18, height: 14)
        badge.addSublayer(digit)
        return badge
    }

    /// A rect in the shelf's y-up coordinates, in this flipped view, whose bottom is the shelf's.
    private func flip(_ rect: CGRect) -> CGRect {
        CGRect(x: rect.minX, y: bounds.height - rect.maxY, width: rect.width, height: rect.height)
    }

    private static func lines(_ name: String) -> Int {
        let height = (name as NSString).boundingRect(with: NSSize(width: 88, height: 100), options: .usesLineFragmentOrigin,
                                                     attributes: [.font: nameFont]).height
        return height > 17 ? 2 : 1
    }

    @objc private func addRow(_ sender: NSButton) {
        guard sender.tag < rows.count else { return }
        onAdd?(rows[sender.tag])
    }

    @objc private func pickAllPages() {
        onAllPages?()
    }
}
