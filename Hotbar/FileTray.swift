import AppKit
import HotbarCore

final class FileTray {
    enum Candidate {
        case file(URL)
        /// A file its app makes only once it's dropped, as Mail does with an attachment.
        case promise(NSFilePromiseReceiver)
    }

    private enum Item {
        case empty
        /// The drag that could fill the tray, and whether it's over the shelf or the tray now.
        case offer(Int, over: Bool)
        case receiving(UUID)
        /// An app never made the file it promised.
        case failed
        case held(TrayFile)
        case dragging(TrayFile)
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
    private let inbox = TrayInbox(root: FileManager.default.temporaryDirectory
        .appending(path: "\(Bundle.main.bundleIdentifier ?? "Hotbar").tray", directoryHint: .isDirectory))

    init(shelf: ShelfController) {
        self.shelf = shelf
        inbox.tidy()
    }

    var filename: String? {
        switch item {
        case .empty, .offer: nil
        case .receiving, .failed: ""
        case let .held(file), let .dragging(file): file.url.lastPathComponent
        }
    }

    var isFolder: Bool {
        switch item {
        case let .held(file), let .dragging(file): file.url.hasDirectoryPath
        default: false
        }
    }

    var status: String? {
        switch item {
        case .receiving: hotbarText("Checking…")
        case .failed: hotbarText("Unavailable")
        case let .held(file):
            switch file.problem {
            case .missing: hotbarText("Not found")
            case .notDownloaded: hotbarText("Online only")
            case nil: nil
            }
        case .empty, .offer, .dragging: nil
        }
    }

    var canClear: Bool {
        if case .dragging = item { return false }
        return filename != nil
    }

    var canDrag: Bool {
        if case let .held(file) = item { return file.problem == nil }
        return false
    }

    var holdsPointer: Bool {
        guard !compact, panel.isVisible else { return false }
        if case .offer = item { return true }
        return panel.dragging || panel.frame.contains(NSEvent.mouseLocation)
    }

    /// The shelf and the tray are one drop zone: both light up, and a file let go on either is held.
    var isTargeted: Bool {
        if case .offer(_, over: true) = item { return true }
        return false
    }

    func recheckPointer() { shelf.recheckPointer() }

    private func refresh() {
        panel.refresh()
        shelf.view.takesFile = isTargeted
    }

    static func candidate(_ info: NSDraggingInfo) -> Candidate? {
        guard info.draggingSource == nil, info.draggingSourceOperationMask.contains(.copy),
              let items = info.draggingPasteboard.pasteboardItems, items.count == 1, let first = items.first,
              !first.types.contains(.hotbarTile) else { return nil }
        // The promise first: a screenshot's thumbnail offers both, and its file is a temporary one.
        if let promise = info.draggingPasteboard.readObjects(forClasses: [NSFilePromiseReceiver.self])?.first as? NSFilePromiseReceiver {
            return promise.fileTypes.count == 1 ? .promise(promise) : nil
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
        item = .offer(sequence, over: false)
        showRow()
    }

    /// Runs on every move over the shelf or the tray.
    func hover(_ info: NSDraggingInfo) -> NSDragOperation {
        guard case let .offer(sequence, over) = item, sequence == info.draggingSequenceNumber else { return [] }
        let takes = info.draggingSourceOperationMask.contains(.copy)
        if takes != over {
            item = .offer(sequence, over: takes)
            refresh()
        }
        return takes ? .copy : []
    }

    func hoverEnded() {
        guard case let .offer(sequence, over: true) = item else { return }
        item = .offer(sequence, over: false)
        refresh()
    }

    func ended(_ sequence: Int) {
        guard case .offer(sequence, _) = item else { return }
        item = .empty
        close(clear: false)
        recheckPointer()
    }

    func park(_ info: NSDraggingInfo) -> Bool {
        guard hover(info) == .copy, shelf.state.isShown, let dropped = Self.candidate(info) else { return false }
        dropX = (info.draggingDestinationWindow?.convertPoint(toScreen: info.draggingLocation).x ?? panel.frame.midX) - panel.frame.minX
        switch dropped {
        case let .file(url): hold(url)
        case let .promise(promise): receive(promise)
        }
        return true
    }

    private func receive(_ promise: NSFilePromiseReceiver) {
        let id = UUID()
        let folder = inbox.newFolder()
        item = .receiving(id)
        refresh()
        promise.receivePromisedFiles(atDestination: folder, options: [:], operationQueue: OperationQueue()) { @Sendable [weak self] url, error in
            let failure = (error as NSError?).map { "\($0.domain) \($0.code)" }
            Task { @MainActor in
                if let failure { self?.shelf.stateLog?.record(.trayPromiseFailed, reason: failure) }
                self?.received(url, in: folder, id: id)
            }
        }
    }

    private func received(_ url: URL, in folder: URL, id: UUID) {
        guard case .receiving(id) = item else {
            try? FileManager.default.removeItem(at: folder)
            return
        }
        let file = TrayFile(at: url)
        if file.problem == nil {
            item = .held(file)
        } else {
            item = .failed
            try? FileManager.default.removeItem(at: folder)
        }
        refresh()
    }

    /// A file or folder let go on Hotbar's Dock icon. As in the tray, never over the one it holds.
    func take(_ url: URL) -> Bool {
        #if HOTBAR_UPDATE_REHEARSAL || HOTBAR_UPDATE_RELEASE
        guard !HotbarUpdates.shared.isInstalling else { return false }
        #endif
        guard Self.accepts(url) else { return false }
        if case let .dragging(file) = item, file.url.path == url.path {
            item = .held(file)
            refresh()
            return true
        }
        guard filename == nil else { return false }
        dropX = 0
        hold(url)
        return true
    }

    private func hold(_ url: URL) {
        item = .held(TrayFile(at: url))
        refresh()
    }

    /// Looks at the held file again as the tray appears and as the pointer reaches it. Off the main thread, because a
    /// network disk can stall.
    func look() {
        guard case let .held(file) = item else { return }
        Task { [weak self] in
            let now = await Task.detached(priority: .userInitiated) { TrayFile(at: file.url) }.value
            guard let self, case .held(file) = item, now != file else { return }
            item = .held(now)
            refresh()
        }
    }

    func showRow() {
        if case .empty = item { return }
        guard !panel.dragging, let area = shelf.panel.screen?.visibleFrame else { return }
        compact = false
        panel.setFrame(TrayLayout.rowFrame(attachedTo: shelf.panel.frame, in: area), display: false)
        refresh()
        panel.orderFrontRegardless()
        look()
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
        refresh()
        panel.orderFrontRegardless()
        look()
    }

    func close(clear: Bool) {
        if clear && canClear { item = .empty }
        panel.orderOut(nil)
        compact = false
        refresh()
    }

    /// The original's own address, for the app it's dropped on to read or copy.
    func begin() -> URL? {
        guard case let .held(held) = item else { return nil }
        let file = TrayFile(at: held.url)
        guard file.problem == nil else {
            item = .held(file)
            refresh()
            return nil
        }
        item = .dragging(file)
        shelf.stateLog?.record(.trayDragBegan, path: file.url.path)
        return file.url
    }

    /// The tray empties once the app takes the drop. If its copy then fails, the original is still in place.
    func finish(copy: Bool) {
        shelf.stateLog?.record(.trayDragEnded, reason: copy ? "copy" : "none")
        defer { if compact && shelf.state.isShown { showRow() } }
        guard case let .dragging(file) = item else { return }
        if copy {
            item = .empty
            close(clear: false)
        } else {
            item = .held(file)
            refresh()
        }
    }
}
