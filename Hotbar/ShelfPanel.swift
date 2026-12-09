import AppKit

final class ShelfPanel: NSPanel {
    /// True while the panel is ordered in off-screen to warm caches: it never takes key then, so keys typed during a
    /// login launch stay with the app in front.
    var warming = false

    init(contentView: NSView) {
        super.init(contentRect: contentView.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isFloatingPanel = true
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = false
        animationBehavior = .none
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isReleasedWhenClosed = false
        self.contentView = contentView
        makeFirstResponder(contentView)
    }

    override var canBecomeKey: Bool { !warming }

    /// The shelf sees every key first, so Esc, arrows, Return and number keys work while the search field has the keys.
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown || event.type == .keyUp, let shelf = contentView as? ShelfView, shelf.handleKey(event) { return }
        super.sendEvent(event)
    }
    override var canBecomeMain: Bool { false }
}
