import AppKit
import HotbarCore
import UniformTypeIdentifiers

final class FileTray {
    enum Candidate {
        case file(URL)
        /// A file its app makes only once it's dropped, as Mail does with an attachment.
        case promise(NSFilePromiseReceiver)
    }

    private enum Item {
        case empty
        case offer(Int)
        case receiving(UUID)
        case held(URL)
        case dragging(URL)
    }

    unowned let shelf: ShelfController
    #if HOTBAR_UPDATE_REHEARSAL || HOTBAR_UPDATE_RELEASE
    private var item = Item.empty {
        didSet {
            switch item {
            case .empty: HotbarUpdates.shared.trayInUse = false
            default: HotbarUpdates.shared.trayInUse = true
            }
        }
    }
    #else
    private var item = Item.empty
    #endif
    private lazy var panel = FileTrayPanel(tray: self)
    private(set) var dropX: CGFloat = 0
    private(set) var compact = false
    /// Promised files are made here. They outlive a drop, because an app may read a file well after taking it, and go when
    /// the tray is next used after a relaunch.
    private static let received = FileManager.default.temporaryDirectory
        .appending(path: "\(Bundle.main.bundleIdentifier ?? "Hotbar").tray", directoryHint: .isDirectory)

    init(shelf: ShelfController) {
        self.shelf = shelf
        try? FileManager.default.removeItem(at: Self.received)
    }

    var filename: String? {
        switch item {
        case .empty, .offer: nil
        case .receiving: ""
        case let .held(url), let .dragging(url): url.lastPathComponent
        }
    }

    var status: String? {
        if case .receiving = item { return hotbarText("Checking…") }
        return nil
    }

    var canClear: Bool {
        if case .dragging = item { return false }
        return filename != nil
    }

    var canDrag: Bool {
        if case .held = item { return true }
        return false
    }

    var canPress: Bool {
        canDrag
    }

    var holdsPointer: Bool {
        guard !compact, panel.isVisible else { return false }
        if case .offer = item { return true }
        return panel.dragging || panel.frame.contains(NSEvent.mouseLocation)
    }

    func recheckPointer() { shelf.recheckPointer() }

    static func candidate(_ info: NSDraggingInfo) -> Candidate? {
        guard info.draggingSource == nil, info.draggingSourceOperationMask.contains(.copy),
              let items = info.draggingPasteboard.pasteboardItems, items.count == 1, let first = items.first,
              !first.types.contains(.hotbarTile) else { return nil }
        // The promise first: a screenshot's thumbnail offers both, and its file is a temporary one.
        if let promise = info.draggingPasteboard.readObjects(forClasses: [NSFilePromiseReceiver.self])?.first as? NSFilePromiseReceiver {
            guard promise.fileTypes.count == 1, UTType(promise.fileTypes[0])?.conforms(to: .directory) != true else { return nil }
            return .promise(promise)
        }
        guard let raw = first.string(forType: .fileURL), let url = URL(string: raw), accepts(url) else { return nil }
        return .file(url)
    }

    private static func accepts(_ url: URL) -> Bool {
        url.isFileURL && (url.host ?? "").isEmpty && url.pathExtension.lowercased() != "app"
    }

    func offer(sequence: Int) {
        #if HOTBAR_UPDATE_REHEARSAL || HOTBAR_UPDATE_RELEASE
        guard !HotbarUpdates.shared.isInstalling else { return }
        #endif
        guard filename == nil, shelf.state.isShown else { return }
        item = .offer(sequence)
        showRow()
    }

    func accepts(_ info: NSDraggingInfo) -> Bool {
        guard case let .offer(sequence) = item else { return false }
        return sequence == info.draggingSequenceNumber && info.draggingSourceOperationMask.contains(.copy)
    }

    func ended(_ sequence: Int) {
        guard case let .offer(active) = item, sequence == active else { return }
        item = .empty
        close(clear: false)
        recheckPointer()
    }

    func park(_ info: NSDraggingInfo) -> Bool {
        guard accepts(info), shelf.state.isShown, !shelf.view.showsResults, let dropped = Self.candidate(info) else { return false }
        dropX = info.draggingLocation.x
        switch dropped {
        case let .file(url): check(url)
        case let .promise(promise): receive(promise)
        }
        return true
    }

    private func receive(_ promise: NSFilePromiseReceiver) {
        let id = UUID()
        let folder = Self.received.appending(path: id.uuidString, directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        item = .receiving(id)
        panel.refresh()
        promise.receivePromisedFiles(atDestination: folder, options: [:], operationQueue: OperationQueue()) { @Sendable [weak self] url, error in
            let failure = (error as NSError?).map { "\($0.domain) \($0.code)" }
            Task { @MainActor in
                if let failure { self?.shelf.stateLog?.record(.trayPromiseFailed, reason: failure) }
                self?.received(url, in: folder, id: id)
            }
        }
    }

    private func received(_ url: URL, in folder: URL, id: UUID) {
        guard case let .receiving(pending) = item, pending == id else {
            try? FileManager.default.removeItem(at: folder)
            return
        }
        check(url, madeIn: folder)
    }

    /// A file let go on Hotbar's Dock icon. As in the tray, never over the one it holds.
    func take(_ url: URL) -> Bool {
        #if HOTBAR_UPDATE_REHEARSAL || HOTBAR_UPDATE_RELEASE
        guard !HotbarUpdates.shared.isInstalling else { return false }
        #endif
        guard Self.accepts(url) else { return false }
        if case let .dragging(held) = item, held.path == url.path {
            item = .held(held)
            panel.refresh()
            return true
        }
        guard filename == nil else { return false }
        dropX = 0
        check(url)
        return true
    }

    private func check(_ url: URL, madeIn folder: URL? = nil) {
        item = .held(url)
        panel.refresh()
    }

    func showRow() {
        if case .empty = item { return }
        guard !panel.dragging, let area = shelf.panel.screen?.visibleFrame else { return }
        compact = false
        panel.setFrame(TrayLayout.rowFrame(attachedTo: shelf.panel.frame, in: area), display: false)
        panel.refresh()
        panel.orderFrontRegardless()
    }

    func reposition() {
        if case .empty = item { return }
        if !compact && panel.isVisible { showRow() }
    }

    func dismissed(_ dismissal: Dismissal) {
        if case .empty = item { return }
        if case .offer = item { item = .empty }
        guard filename != nil, dismissal.keepsFileCard(in: shelf.library.settings.stayOpen),
              let area = (panel.screen ?? shelf.panel.screen)?.visibleFrame else {
            close(clear: false)
            return
        }
        compact = true
        panel.setFrame(panel.cardFrame(in: area), display: false)
        panel.refresh()
        panel.orderFrontRegardless()
    }

    func close(clear: Bool) {
        if clear && canClear { item = .empty }
        panel.orderOut(nil)
        compact = false
        panel.refresh()
    }

    /// The original's own address, which the app it's dropped on copies from.
    func begin() -> NSURL? {
        guard case let .held(url) = item else { return nil }
        item = .dragging(url)
        shelf.stateLog?.record(.trayDragBegan)
        return url as NSURL
    }

    func finish(copy: Bool) {
        shelf.stateLog?.record(.trayDragEnded, reason: copy ? "copy" : "none")
        defer { if compact && shelf.state.isShown { showRow() } }
        guard case let .dragging(url) = item else { return }
        if copy {
            item = .empty
            close(clear: false)
        } else {
            item = .held(url)
            panel.refresh()
        }
    }
}
