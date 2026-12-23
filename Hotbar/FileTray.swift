import AppKit
import HotbarCore

/// The files the tray holds, and whether it shows: as a row beside the open shelf, or as a card once the shelf closes.
final class FileTray {
    enum Candidate {
        case file(URL)
        /// A file its app makes only once it's dropped, as Mail does with an attachment.
        case promise(NSFilePromiseReceiver)
    }

    /// One entry as the tray draws it.
    struct Line {
        let id: TrayContents.Entry.ID
        let url: URL?
        let name: String
        /// Why it can't be dragged out right now.
        let status: String?
        let image: NSImage
        let isLeaving: Bool
    }

    /// Files dragged over the shelf or the tray, until they're let go or the drag ends elsewhere.
    private struct Offer {
        let sequence: Int
        /// How many aren't in the tray yet.
        let new: Int
        /// Over the shelf or the tray right now.
        var over = false
    }

    unowned let shelf: ShelfController
    private var contents = TrayContents() {
        didSet { markInUse() }
    }
    private var offer: Offer? {
        didSet { markInUse() }
    }
    /// What a drag out of the tray carries.
    private var leaving: Set<TrayContents.Entry.ID> = []
    /// Opened from the Dock menu, so it shows even with nothing in it.
    private var isAskedFor = false
    private(set) var isListOpen = false
    private(set) var dropX: CGFloat = 0
    /// On screen as a card, with the shelf closed.
    private(set) var compact = false
    private lazy var panel = FileTrayPanel(tray: self)
    private let inbox = TrayInbox(root: FileManager.default.temporaryDirectory
        .appending(path: "\(Bundle.main.bundleIdentifier ?? "Hotbar").tray", directoryHint: .isDirectory))
    /// The files other apps still have to make, by the dragged item that promised them.
    private var awaited: [UUID: [UUID]] = [:]

    init(shelf: ShelfController) {
        self.shelf = shelf
        inbox.tidy()
    }

    /// An empty tray never holds up an update.
    private func markInUse() {
        #if HOTBAR_UPDATE_REHEARSAL || HOTBAR_UPDATE_RELEASE
        HotbarUpdates.shared.trayInUse = offer != nil || !contents.isEmpty
        #endif
    }

    private var isUpdating: Bool {
        #if HOTBAR_UPDATE_REHEARSAL || HOTBAR_UPDATE_RELEASE
        HotbarUpdates.shared.isInstalling
        #else
        false
        #endif
    }

    // MARK: What it shows

    var isEmpty: Bool { contents.isEmpty }

    var lines: [Line] {
        contents.entries.map { entry in
            Line(id: entry.id, url: entry.file?.url, name: entry.file?.url.lastPathComponent.components(separatedBy: .newlines).joined(separator: " ") ?? "",
                 status: Self.status(of: entry), image: TrayIcon.image(for: entry), isLeaving: leaving.contains(entry.id))
        }
    }

    private static func status(of entry: TrayContents.Entry) -> String? {
        switch entry {
        case .arriving: hotbarText("Checking…")
        case .failed: hotbarText("Unavailable")
        case let .file(file):
            switch file.problem {
            case .missing: hotbarText("Not found")
            case .notDownloaded: hotbarText("Online only")
            case nil: nil
            }
        }
    }

    /// What several files say together, or what a drag over the tray would do to it. Nil for one file, which has its own
    /// name, and for an empty tray.
    var summary: String? {
        guard !isEmpty else { return nil }
        if let offer, offer.over { return offer.new > 0 ? hotbarText("Add %@", offer.new.formatted()) : hotbarText("Already here") }
        let count = contents.entries.count, ready = contents.readyCount
        guard count > 1 else { return nil }
        return ready == count ? hotbarText("%@ files", count.formatted()) : hotbarText("%@ of %@ ready", ready.formatted(), count.formatted())
    }

    var canClear: Bool { !isEmpty && leaving.isEmpty }
    var canDrag: Bool { leaving.isEmpty && contents.readyCount > 0 }
    var canOpenList: Bool { contents.entries.count > 1 }

    /// The shelf and the tray are one drop zone: both light up, and files let go on either are held.
    var isTargeted: Bool { offer?.over == true }

    var holdsPointer: Bool {
        guard !compact, panel.isVisible else { return false }
        return offer != nil || panel.dragging || panel.frame.contains(NSEvent.mouseLocation)
    }

    func recheckPointer() { shelf.recheckPointer() }

    private func refresh() {
        if canOpenList { dropX = 0 } else { isListOpen = false }
        panel.refresh()
        shelf.view.takesFile = isTargeted
    }

    func toggleList() {
        guard canOpenList else { return }
        isListOpen.toggle()
        refresh()
    }

    // MARK: Files coming in

    /// The files a drag carries, without the apps, which belong on a page.
    static func candidates(_ info: NSDraggingInfo) -> [Candidate] {
        guard info.draggingSource == nil, info.draggingSourceOperationMask.contains(.copy),
              let items = info.draggingPasteboard.pasteboardItems, !items.contains(where: { $0.types.contains(.hotbarTile) }) else { return [] }
        let promises = info.draggingPasteboard.readObjects(forClasses: [NSFilePromiseReceiver.self]) as? [NSFilePromiseReceiver] ?? []
        let promised = Set(NSFilePromiseReceiver.readableDraggedTypes)
        // The promise first: a screenshot's thumbnail offers both, and its file is a temporary one.
        let files = items.filter { promised.isDisjoint(with: $0.types.map(\.rawValue)) }
            .compactMap { $0.string(forType: .fileURL).flatMap(URL.init(string:)) }.filter(accepts)
        return files.map(Candidate.file) + promises.map(Candidate.promise)
    }

    private static func accepts(_ url: URL) -> Bool {
        url.isFileURL && (url.host ?? "").isEmpty && url.pathExtension.lowercased() != "app"
    }

    /// A drag reached the shelf or the tray.
    func offer(_ files: [Candidate], _ info: NSDraggingInfo) {
        guard !files.isEmpty, !isUpdating, offer?.sequence != info.draggingSequenceNumber, shelf.state.isShown || compact else { return }
        let urls = files.compactMap { if case let .file(url) = $0 { url } else { nil } }
        offer = Offer(sequence: info.draggingSequenceNumber, new: contents.countNew(urls) + files.count - urls.count)
        if !compact { showRow() }
    }

    /// Runs on every move over the shelf or the tray.
    func hover(_ info: NSDraggingInfo) -> NSDragOperation {
        guard let offer, offer.sequence == info.draggingSequenceNumber else { return [] }
        let takes = info.draggingSourceOperationMask.contains(.copy)
        if takes != offer.over {
            self.offer?.over = takes
            refresh()
        }
        return takes ? .copy : []
    }

    func hoverEnded() {
        guard isTargeted else { return }
        offer?.over = false
        refresh()
    }

    func ended(_ sequence: Int) {
        guard offer?.sequence == sequence else { return }
        offer = nil
        if isEmpty, !isAskedFor { close(clear: false) } else { refresh() }
        recheckPointer()
    }

    func park(_ info: NSDraggingInfo) -> Bool {
        guard hover(info) == .copy else { return false }
        let dropped = Self.candidates(info)
        guard !dropped.isEmpty else { return false }
        offer = nil
        if isEmpty {
            let x = info.draggingDestinationWindow?.convertPoint(toScreen: info.draggingLocation).x
            dropX = compact ? 0 : (x ?? panel.frame.midX) - panel.frame.minX
        }
        contents.add(dropped.compactMap { if case let .file(url) = $0 { url } else { nil } })
        receive(dropped.compactMap { if case let .promise(promise) = $0 { promise } else { nil } })
        isAskedFor = false
        refresh()
        return true
    }

    private func receive(_ promises: [NSFilePromiseReceiver]) {
        guard !promises.isEmpty else { return }
        // macOS wants every promise in a drop made in the same folder.
        let folder = inbox.newFolder()
        for promise in promises {
            let item = UUID()
            promise.receivePromisedFiles(atDestination: folder, options: [:], operationQueue: OperationQueue()) { @Sendable [weak self] url, error in
                let failure = (error as NSError?).map { "\($0.domain) \($0.code)" }
                Task { @MainActor in
                    if let failure { self?.shelf.stateLog?.record(.trayPromiseFailed, reason: failure) }
                    // With an error, the address means nothing.
                    self?.received(failure == nil ? url : nil, from: item)
                }
            }
            // An older app can promise several files at once, and their names are known only now.
            let files = (0..<max(1, promise.fileNames.count)).map { _ in UUID() }
            awaited[item] = files
            files.forEach { contents.expect($0) }
        }
    }

    private func received(_ url: URL?, from item: UUID) {
        guard let promise = awaited[item]?.first else { return }
        awaited[item]?.removeFirst()
        if awaited[item]?.isEmpty == true { awaited[item] = nil }
        contents.arrive(url.map { TrayFile(at: $0) }, for: promise)
        refresh()
    }

    /// Files and folders let go on Hotbar's Dock icon. False when one was left out.
    func take(_ urls: [URL]) -> Bool {
        guard !isUpdating else { return false }
        let files = urls.filter(Self.accepts)
        // One dragged out of the tray and let go there stays.
        leaving.subtract(files.map(TrayContents.id(of:)))
        if isEmpty { dropX = 0 }
        contents.add(files)
        refresh()
        return files.count == urls.count
    }

    /// Looks at the files again as the tray appears and as the pointer reaches it. Off the main thread, because a network
    /// disk can stall.
    func look() {
        let files = contents.files
        guard !files.isEmpty else { return }
        Task { [weak self] in
            let now = await Task.detached(priority: .userInitiated) { files.map { TrayFile(at: $0.url) } }.value
            guard let self, now != files else { return }
            contents.update(now)
            refresh()
        }
    }

    // MARK: Row and card

    func showRow() {
        guard offer != nil || !isEmpty || isAskedFor, !panel.dragging, let area = shelf.panel.screen?.visibleFrame else { return }
        if compact { isListOpen = false }
        compact = false
        show(TrayLayout.rowFrame(attachedTo: shelf.panel.frame, in: area), in: area)
    }

    func reposition() {
        if !compact && panel.isVisible { showRow() }
    }

    /// Open File Tray in the Dock menu. The card stays, empty or not, while someone goes looking for files.
    func open(at origin: CGPoint, in area: CGRect) {
        isAskedFor = isEmpty
        if shelf.state.isShown { return showRow() }
        compact = true
        isListOpen = false
        show(CGRect(origin: origin, size: TrayLayout.cardSize), in: area)
    }

    func dismissed(_ dismissal: Dismissal) {
        offer = nil
        isListOpen = false
        guard !isEmpty || isAskedFor, dismissal.keepsFileCard(in: shelf.library.settings.stayOpen),
              let area = (panel.screen ?? shelf.panel.screen)?.visibleFrame else { return close(clear: false) }
        let card = panel.cardFrame(in: area)
        compact = true
        show(card, in: area)
    }

    private func show(_ line: CGRect, in area: CGRect) {
        panel.place(line, in: area)
        panel.orderFrontRegardless()
        shelf.view.takesFile = isTargeted
        look()
    }

    func close(clear: Bool) {
        if clear && canClear { contents = TrayContents() }
        isAskedFor = false
        isListOpen = false
        panel.orderOut(nil)
        compact = false
        refresh()
    }

    // MARK: Files going out

    /// The originals' own addresses, for the app they're dropped on to read or copy: the file asked for, or every one that's
    /// ready.
    func begin(_ id: TrayContents.Entry.ID?) -> [Line] {
        let files = contents.files.filter { id == nil || TrayContents.id(of: $0.url) == id }.map { TrayFile(at: $0.url) }
        contents.update(files)
        leaving = Set(files.filter { $0.problem == nil }.map { TrayContents.id(of: $0.url) })
        for file in contents.files where leaving.contains(TrayContents.id(of: file.url)) {
            shelf.stateLog?.record(.trayDragBegan, path: file.url.path)
        }
        refresh()
        return lines.filter(\.isLeaving)
    }

    /// What was dropped leaves once the app takes it, and the rest stays. If a copy then fails, the original is still in
    /// place.
    func finish(copy: Bool) {
        shelf.stateLog?.record(.trayDragEnded, reason: copy ? "copy" : "none")
        defer { if compact && shelf.state.isShown { showRow() } }
        if copy { contents.remove(leaving) }
        leaving = []
        if isEmpty { close(clear: false) } else { refresh() }
    }

    func remove(_ id: TrayContents.Entry.ID) {
        guard leaving.isEmpty else { return }
        contents.remove([id])
        if isEmpty { close(clear: false) } else { refresh() }
        recheckPointer()
    }
}
