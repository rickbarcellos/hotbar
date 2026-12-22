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
        case checking(UUID, URL)
        case held(TrayFile, retry: Bool)
        case exporting(TrayPromise)
        case unavailable(URL)
        case uncertain(TrayFile)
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
        case let .checking(_, url), let .unavailable(url): url.lastPathComponent
        case let .held(file, _), let .uncertain(file): file.url.lastPathComponent
        case let .exporting(promise): promise.file.url.lastPathComponent
        }
    }

    var status: String? {
        switch item {
        case .receiving, .checking: hotbarText("Checking…")
        case .held(_, retry: true): hotbarText("Couldn't copy")
        case .exporting where !panel.dragging: hotbarText("Copying…")
        case .unavailable: hotbarText("Unavailable")
        case .uncertain: hotbarText("Check folder")
        default: nil
        }
    }

    var canClear: Bool {
        #if HOTBAR_UPDATE_REHEARSAL || HOTBAR_UPDATE_RELEASE
        if case .checking = item { return false }
        #endif
        if case .exporting = item { return false }
        return filename != nil
    }

    var canDrag: Bool {
        if case .held = item { return true }
        return false
    }

    var canPress: Bool {
        if case .checking = item { return true }
        return canDrag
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
        url.isFileURL && !url.hasDirectoryPath && (url.host ?? "").isEmpty && url.pathExtension.lowercased() != "app"
            && !url.lastPathComponent.hasPrefix(".")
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
            // Named from the folder: the tray takes only a plain absolute URL, and AppKit doesn't promise one.
            let file = folder.appending(path: url.lastPathComponent, directoryHint: .notDirectory)
            let failure = (error as NSError?).map { "\($0.domain) \($0.code)" }
            Task { @MainActor in
                if let failure { self?.shelf.stateLog?.record(.trayPromiseFailed, reason: failure) }
                self?.received(file, in: folder, id: id)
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
        if case let .exporting(promise) = item, promise.file.url.path == url.path {
            item = .held(promise.file, retry: false)
            panel.refresh()
            return true
        }
        guard filename == nil else { return false }
        dropX = 0
        check(url)
        return true
    }

    private func check(_ url: URL, madeIn folder: URL? = nil) {
        let id = UUID()
        item = .checking(id, url)
        panel.refresh()
        Task { [weak self] in
            let file = await Task.detached(priority: .userInitiated) { try? TrayFile(url: url) }.value
            guard let self, case let .checking(pending, _) = item, pending == id else { return }
            item = file.map { .held($0, retry: false) } ?? .unavailable(url)
            if file == nil, let folder { try? FileManager.default.removeItem(at: folder) }
            panel.refresh()
        }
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

    func begin() -> NSFilePromiseProvider? {
        guard case let .held(file, _) = item else { return nil }
        let promise = TrayPromise(file: file) { [weak self] in self?.completed($0) }
        item = .exporting(promise)
        shelf.stateLog?.record(.trayDragBegan)
        let type = UTType(filenameExtension: file.url.pathExtension) ?? .data
        let provider = TrayFileProvider(fileType: type.identifier, delegate: promise)
        provider.userInfo = file.url
        return provider
    }

    func finish(copy: Bool) {
        shelf.stateLog?.record(.trayDragEnded, reason: copy ? "copy" : "none")
        defer { if compact && shelf.state.isShown { showRow() } }
        guard case let .exporting(promise) = item else { return }
        let transfer = promise.transfer
        transfer.finish(copy: copy)
        if copy {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.handedOver(transfer) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
                transfer.expire()
                self?.completed(transfer)
            }
        }
        completed(transfer)
    }

    /// The app took the drop and never asked for the promise, so it read the file itself, as Slack and browsers do. A late
    /// request is still answered until the transfer expires.
    private func handedOver(_ transfer: TrayTransfer) {
        guard case let .exporting(promise) = item, promise.transfer === transfer, transfer.state == .accepted else { return }
        item = .empty
        close(clear: false)
        recheckPointer()
    }

    private func completed(_ transfer: TrayTransfer) {
        guard case let .exporting(promise) = item, promise.transfer === transfer else { return }
        switch transfer.state {
        case .cancelled: item = .held(promise.file, retry: false)
        case .failed: item = .held(promise.file, retry: true)
        case .unconfirmed: item = .uncertain(promise.file)
        case .copied:
            item = .empty
            close(clear: false)
        case .dragging, .accepted, .writing, .written: return
        }
        panel.refresh()
        recheckPointer()
    }
}

/// The promise gives Finder a checked copy. The file itself is for apps that read only files, as Slack and browsers do.
private nonisolated final class TrayFileProvider: NSFilePromiseProvider {
    override func writableTypes(for pasteboard: NSPasteboard) -> [NSPasteboard.PasteboardType] {
        super.writableTypes(for: pasteboard) + [.fileURL]
    }

    override func writingOptions(forType type: NSPasteboard.PasteboardType, pasteboard: NSPasteboard) -> NSPasteboard.WritingOptions {
        type == .fileURL ? [] : super.writingOptions(forType: type, pasteboard: pasteboard)
    }

    override func pasteboardPropertyList(forType type: NSPasteboard.PasteboardType) -> Any? {
        type == .fileURL ? (userInfo as? NSURL)?.pasteboardPropertyList(forType: type) : super.pasteboardPropertyList(forType: type)
    }
}

private nonisolated final class TrayPromise: NSObject, NSFilePromiseProviderDelegate {
    let transfer = TrayTransfer()
    let file: TrayFile
    private let queue = OperationQueue()
    private let done: @MainActor @Sendable (TrayTransfer) -> Void

    init(file: TrayFile, done: @escaping @MainActor @Sendable (TrayTransfer) -> Void) {
        self.file = file
        self.done = done
        super.init()
    }

    nonisolated func operationQueue(for filePromiseProvider: NSFilePromiseProvider) -> OperationQueue { queue }

    nonisolated func filePromiseProvider(_ filePromiseProvider: NSFilePromiseProvider, fileNameForType fileType: String) -> String {
        file.url.lastPathComponent
    }

    func filePromiseProvider(_ filePromiseProvider: NSFilePromiseProvider, writePromiseTo url: URL,
                             completionHandler handler: @escaping (Error?) -> Void) {
        var receipt: TrayFile.Receipt?
        let ok = !Thread.isMainThread && transfer.fulfill { receipt = try file.copy(to: url) }
        handler(ok ? nil : TrayFile.Failure.refused)
        if ok { transfer.confirm(verified: receipt?.verified() == true) }
        Task { @MainActor [done, transfer] in done(transfer) }
    }
}
