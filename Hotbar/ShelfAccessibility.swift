import AppKit
import HotbarCore

/// An element VoiceOver can press: a tile, a result, a row on this Mac, or the page title's pop-up.
nonisolated final class ShelfPressElement: NSAccessibilityElement {
    /// Set and called on the main thread, where AppKit asks for accessibility.
    nonisolated(unsafe) var press: (@MainActor () -> Void)?

    override func accessibilityPerformPress() -> Bool {
        guard let press else { return false }
        MainActor.assumeIsolated { press() }
        return true
    }
}

/// VoiceOver over the shelf (architecture.md, VoiceOver, keyboard): the header's buttons and field are AppKit controls;
/// the page title is a pop-up button for the page menu, and each icon is a button named for its app that launches it,
/// or says the app is missing. The elements are built when VoiceOver asks after the page or the results changed, never
/// on the open path.
extension ShelfView {
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .group }
    override func accessibilityLabel() -> String? { "Hotbar" }

    override func accessibilityChildren() -> [Any]? {
        var children: [Any] = subviews.filter { !$0.isHidden && $0 !== resultsView && !($0 is NSVisualEffectView) }
        if showsResults {
            children.append(resultsView)
        } else {
            if accessibilityTiles?.page != strip.page || accessibilityTiles?.plain != (display == nil) {
                accessibilityTiles = (strip.page, display == nil, makePageElements())
            }
            children += accessibilityTiles?.elements ?? []
        }
        return NSAccessibility.unignoredChildren(from: children)
    }

    /// The page's apps or names changed: the elements are built again on VoiceOver's next look. A page change is noticed
    /// then too, so a flip does nothing here.
    func invalidateAccessibility() {
        accessibilityTiles = nil
    }

    private func makePageElements() -> [NSAccessibilityElement] {
        var elements: [NSAccessibilityElement] = []
        let page = strip.page
        if display == nil {
            let title = ShelfPressElement()
            title.setAccessibilityRole(.popUpButton)
            title.setAccessibilityLabel(pages[page].title)
            title.setAccessibilityFrameInParentSpace(strip.titleArea)
            title.setAccessibilityParent(self)
            title.press = { [weak self] in self?.popUpPageMenu() }
            elements.append(title)
        }
        for (index, app) in pages[page].items.enumerated() {
            let tile = ShelfPressElement()
            tile.setAccessibilityRole(.button)
            let name = name(of: app)
            tile.setAccessibilityLabel(missing[app.path] == nil ? name : hotbarText("%@, missing", name))
            tile.setAccessibilityFrameInParentSpace(layout.icon(index))
            tile.setAccessibilityParent(self)
            tile.press = { [weak self] in
                guard let self, strip.page == page, index < pages[page].items.count else { return }
                let app = pages[page].items[index]
                if FileManager.default.fileExists(atPath: app.path) {
                    onEvent?(.launch(app, reason: "click"))
                } else {
                    onEvent?(.missing(app, index: index))
                }
            }
            elements.append(tile)
        }
        if display == nil, let frame = strip.slotFrame {
            let slot = ShelfPressElement()
            slot.setAccessibilityRole(.button)
            slot.setAccessibilityLabel(hotbarText("Add App…"))
            slot.setAccessibilityFrameInParentSpace(frame)
            slot.setAccessibilityParent(self)
            slot.press = { [weak self] in self?.onEvent?(.addApp) }
            elements.append(slot)
        }
        return elements
    }
}

/// Results read as sections of buttons, the filter's grid as buttons, and apps on this Mac as rows with their Add button.
extension ShelfResultsView {
    override func accessibilityChildren() -> [Any]? {
        var children: [Any] = subviews.filter { !$0.isHidden }
        children += accessibilityItems
        return NSAccessibility.unignoredChildren(from: children)
    }

    /// Built with the content; `open` opens a shown tile, `openRow` a row.
    func buildAccessibility(sections: [Section]?, name: (AppRef) -> String, open: @escaping (Int) -> Void, openRow: @escaping (Int) -> Void) {
        var items: [NSAccessibilityElement] = []
        func button(_ index: Int) -> ShelfPressElement {
            let element = ShelfPressElement()
            element.setAccessibilityRole(.button)
            element.setAccessibilityLabel(name(self.shown[index]))
            element.setAccessibilityFrameInParentSpace(self.boxes[index])
            element.press = { open(index) }
            return element
        }
        if let sections {
            var index = 0
            for section in sections where index < shown.count {
                let group = NSAccessibilityElement()
                group.setAccessibilityRole(.group)
                group.setAccessibilityLabel(section.title)
                group.setAccessibilityParent(self)
                var members: [NSAccessibilityElement] = []
                var frame = CGRect.null
                for _ in section.apps where index < shown.count {
                    let element = button(index)
                    element.setAccessibilityParent(group)
                    members.append(element)
                    frame = frame.union(boxes[index])
                    index += 1
                }
                group.setAccessibilityFrameInParentSpace(frame)
                group.setAccessibilityChildren(members)
                items.append(group)
            }
        } else if !rows.isEmpty {
            let line = NSAccessibilityElement()
            line.setAccessibilityRole(.staticText)
            line.setAccessibilityValue(hotbarText("No matches in Hotbar"))
            line.setAccessibilityParent(self)
            items.append(line)
            for (index, app) in rows.enumerated() {
                let row = ShelfPressElement()
                row.setAccessibilityRole(.button)
                row.setAccessibilityLabel(app.name)
                row.setAccessibilityFrameInParentSpace(rowFrame(index))
                row.setAccessibilityParent(self)
                row.press = { openRow(index) }
                items.append(row)
            }
        } else {
            for index in shown.indices {
                let element = button(index)
                element.setAccessibilityParent(self)
                items.append(element)
            }
        }
        accessibilityItems = items
    }
}
