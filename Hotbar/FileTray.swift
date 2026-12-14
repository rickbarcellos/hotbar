import AppKit
import HotbarCore
import UniformTypeIdentifiers

final class FileTray {
    private enum Item {
        case empty
        case offer(Int, URL)
        case checking(UUID, URL)
        case held(TrayFile, retry: Bool)
        case exporting(TrayPromise)
        case unavailable(URL)
        case uncertain(TrayFile)
    }

    unowned let shelf: ShelfController
    private var item = Item.empty
    private lazy var panel = FileTrayPanel(tray: self)
    private var anchor = CGPoint.zero
    private(set) var compact = false

    init(shelf: ShelfController) {
        self.shelf = shelf
    }

    var filename: String? {
        switch item {
        case .empty, .offer: nil
        case let .checking(_, url), let .unavailable(url): url.lastPathComponent
        case let .held(file, _), let .uncertain(file): file.url.lastPathComponent
        case let .exporting(promise): promise.file.url.lastPathComponent
        }
    }

    var status: String? {
        switch item {
        case .checking: hotbarText("Checking…")
        case .held(_, retry: true): hotbarText("Couldn't copy")
        case .exporting where !panel.dragging: hotbarText("Copying…")
        case .unavailable: hotbarText("Unavailable")
        case .uncertain: hotbarText("Check folder")
        default: nil
        }
    }

    var canClear: Bool {
        if case .exporting = item { return false }
        return filename != nil
    }

    var canDrag: Bool {
        if case .held = item { return true }
        return false
    }

    var holdsPointer: Bool {
        guard !compact, panel.isVisible else { return false }
        if case .offer = item { return true }
        return panel.dragging || panel.frame.contains(NSEvent.mouseLocation)
    }

    func recheckPointer() { shelf.recheckPointer() }

    static func candidate(_ info: NSDraggingInfo) -> URL? {
        guard info.draggingSource == nil, info.draggingSourceOperationMask.contains(.copy),
              let items = info.draggingPasteboard.pasteboardItems, items.count == 1, let first = items.first,
              !first.types.contains(.hotbarTile),
              !first.types.contains(where: { NSFilePromiseReceiver.readableDraggedTypes.contains($0.rawValue) }),
              let raw = first.string(forType: .fileURL), let url = URL(string: raw), url.isFileURL,
              !url.hasDirectoryPath, (url.host ?? "").isEmpty, url.pathExtension.lowercased() != "app",
              !url.lastPathComponent.hasPrefix(".") else { return nil }
        return url
    }

    func offer(_ url: URL, sequence: Int) {
        guard filename == nil, shelf.state.isShown else { return }
        item = .offer(sequence, url)
        showRow()
    }

    func accepts(_ info: NSDraggingInfo) -> Bool {
        guard case let .offer(sequence, _) = item else { return false }
        return sequence == info.draggingSequenceNumber && info.draggingSourceOperationMask.contains(.copy)
    }

    func ended(_ sequence: Int) {
        guard case let .offer(active, _) = item, sequence == active else { return }
        item = .empty
        close(clear: false)
        recheckPointer()
    }

    func park(_ info: NSDraggingInfo) -> Bool {
        guard accepts(info), case let .offer(_, url) = item, shelf.state.isShown, !shelf.view.showsResults,
              Self.candidate(info) == url else { return false }
        anchor = NSEvent.mouseLocation
        let id = UUID()
        item = .checking(id, url)
        panel.refresh()
        Task { [weak self] in
            let file = await Task.detached(priority: .userInitiated) { try? TrayFile(url: url) }.value
            guard let self, case let .checking(pending, _) = item, pending == id else { return }
            item = file.map { .held($0, retry: false) } ?? .unavailable(url)
            panel.refresh()
        }
        return true
    }

    func showRow() {
        if case .empty = item { return }
        guard !panel.dragging, let area = shelf.panel.screen?.visibleFrame else { return }
        let parent = shelf.panel.frame
        let y = parent.minY - 52 >= area.minY ? parent.minY - 52 : parent.maxY
        let x = min(max(parent.midX - 272, area.minX), area.maxX - 544)
        compact = false
        panel.setFrame(CGRect(x: x, y: y, width: 544, height: 52), display: false)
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
        let x = min(max(anchor.x - 120, area.minX), area.maxX - 240)
        let y = min(max(panel.frame.minY, area.minY), area.maxY - 52)
        compact = true
        panel.setFrame(CGRect(x: x, y: y, width: 240, height: 52), display: false)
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
        let type = UTType(filenameExtension: file.url.pathExtension) ?? .data
        return NSFilePromiseProvider(fileType: type.identifier, delegate: promise)
    }

    func finish(copy: Bool) {
        guard case let .exporting(promise) = item else { return }
        let transfer = promise.transfer
        transfer.finish(copy: copy)
        if copy {
            DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
                transfer.expire()
                self?.completed(transfer)
            }
        }
        completed(transfer)
        if compact && shelf.state.isShown { showRow() }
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

    func operationQueue(for filePromiseProvider: NSFilePromiseProvider) -> OperationQueue { queue }

    func filePromiseProvider(_ filePromiseProvider: NSFilePromiseProvider, fileNameForType fileType: String) -> String {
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
