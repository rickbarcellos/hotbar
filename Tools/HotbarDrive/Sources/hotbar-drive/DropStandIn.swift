import AppKit
import UniformTypeIdentifiers
import WebKit

/// The apps on the other end of a tray drag, run as their own process by the tray cases (`hotbar-drive drop-stand-in`).
/// One window has a zone that reads only file URLs, one that reads only file promises, one that reads either, one to drag
/// a promised file from, and a web page with an upload field and a drop zone. Every drop is a line in --marker with the name and text it got.
enum DropStandIn {
    enum Zone: String, CaseIterable { case files, promises, either, source, field, page }

    nonisolated static let promisedName = "Promised sample.txt"
    nonisolated static let promisedText = "A promised file for hotbar-drive.\n"
    static let size = CGSize(width: 500, height: 300)
    private static let column = 200.0
    private static var marker: FileHandle?
    private static var window: NSWindow?

    /// The page reports through WebKit's message handler here, and through its title in Chrome.
    static let page = """
    <!doctype html><meta charset=utf-8><title>waiting</title>
    <style>html,body{margin:0;height:100%}#field,#zone{display:block;box-sizing:border-box;width:100%;height:50vh;border:2px dashed gray}</style>
    <input type=file id=field><div id=zone>Message</div>
    <img src=pic.png style="position:fixed;right:0;bottom:0;width:48px;height:48px">
    <script>
    const report = async (zone, files) => {
      const drop = {zone, count: files.length, name: files[0]?.name ?? '', text: files[0] ? await files[0].text() : ''}
      document.title = 'dropped ' + JSON.stringify(drop)
      window.webkit?.messageHandlers?.drop?.postMessage(drop)
    }
    field.onchange = () => report('field', field.files)
    zone.ondragover = e => e.preventDefault()
    zone.ondrop = e => { e.preventDefault(); report('page', e.dataTransfer.files) }
    </script>
    """

    /// Beside the case's Finder window and above the shelf, in CG points.
    static var frame: CGRect {
        let main = CGDisplayBounds(CGMainDisplayID())
        return CGRect(x: main.maxX - size.width - 4, y: main.minY + 40, width: size.width, height: size.height)
    }

    static func center(of zone: Zone) -> CGPoint {
        let f = frame, row = f.height / 4
        return switch zone {
        case .files: CGPoint(x: f.minX + column / 2, y: f.minY + row / 2)
        case .promises: CGPoint(x: f.minX + column / 2, y: f.minY + row * 1.5)
        case .either: CGPoint(x: f.minX + column / 2, y: f.minY + row * 2.5)
        case .source: CGPoint(x: f.minX + column / 2, y: f.minY + row * 3.5)
        case .field: CGPoint(x: f.minX + column + (f.width - column) / 2, y: f.minY + f.height / 4)
        case .page: CGPoint(x: f.minX + column + (f.width - column) / 2, y: f.minY + f.height * 3 / 4)
        }
    }

    static func run(_ o: Options) throws -> Never {
        guard let path = o.flags["marker"] else { throw DriveError.usage("drop-stand-in --marker PATH") }
        FileManager.default.createFile(atPath: path, contents: nil)
        marker = FileHandle(forWritingAtPath: path)
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let origin = CGPoint(x: frame.minX, y: CGDisplayBounds(CGMainDisplayID()).height - frame.maxY)
        let w = NSWindow(contentRect: NSRect(origin: origin, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        w.level = .floating
        w.collectionBehavior = .canJoinAllSpaces
        w.isReleasedWhenClosed = false
        window = w
        let content = NSView(frame: NSRect(origin: .zero, size: size))
        for (i, zone) in [Zone.source, .either, .promises, .files].enumerated() {
            content.addSubview(ZoneView(zone, frame: NSRect(x: 0, y: Double(i) * size.height / 4, width: column, height: size.height / 4)))
        }
        let configuration = WKWebViewConfiguration()
        let messages = PageMessages()
        configuration.userContentController.add(messages, name: "drop")
        let web = WKWebView(frame: NSRect(x: column, y: 0, width: size.width - column, height: size.height), configuration: configuration)
        web.navigationDelegate = messages
        content.addSubview(web)
        w.contentView = content
        w.orderFrontRegardless()
        web.loadHTMLString(page, baseURL: nil)
        app.run()
        exit(0)
    }

    static func write(_ event: String, _ fields: [String: Any]) {
        var f = fields
        f["event"] = event
        f["t_ns"] = nowNs()
        marker?.write(Data((json(f) + "\n").utf8))
    }

    static func wrote(_ zone: Zone, _ url: URL?, count: Int) {
        write("dropped", ["zone": zone.rawValue, "count": count, "name": url?.lastPathComponent ?? "", "text": url.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""])
    }
}

private final class PageMessages: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        DropStandIn.write("dropped", message.body as? [String: Any] ?? [:])
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { DropStandIn.write("ready", ["pid": Int(getpid())]) }
}

private final class ZoneView: NSView, NSDraggingSource {
    private let zone: DropStandIn.Zone
    private let promise = PromisedFile()
    private var pressed = false

    init(_ zone: DropStandIn.Zone, frame: NSRect) {
        self.zone = zone
        super.init(frame: frame)
        let label = NSTextField(labelWithString: zone.rawValue)
        label.setFrameOrigin(NSPoint(x: 12, y: 12))
        addSubview(label)
        switch zone {
        case .files: registerForDraggedTypes([.fileURL])
        case .promises: registerForDraggedTypes(NSFilePromiseReceiver.readableDraggedTypes.map { .init($0) })
        case .either: registerForDraggedTypes([.fileURL] + NSFilePromiseReceiver.readableDraggedTypes.map { .init($0) })
        default: break
        }
    }

    required init?(coder: NSCoder) { nil }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        DropStandIn.write("entered", ["zone": zone.rawValue, "types": sender.draggingPasteboard.types?.map(\.rawValue) ?? [], "mask": sender.draggingSourceOperationMask.rawValue])
        return sender.draggingSourceOperationMask.intersection(.copy)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        if zone == .files {
            let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
            DropStandIn.wrote(.files, urls.first, count: urls.count)
            return !urls.isEmpty
        }
        if zone == .either {
            let files = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self, NSFilePromiseReceiver.self]) ?? []
            DropStandIn.wrote(.either, files.first as? URL, count: files.count)
            return !files.isEmpty
        }
        guard let receiver = sender.draggingPasteboard.readObjects(forClasses: [NSFilePromiseReceiver.self])?.first as? NSFilePromiseReceiver else { return false }
        let dir = FileManager.default.temporaryDirectory.appending(path: "hotbar-drive-\(UUID().uuidString)", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        receiver.receivePromisedFiles(atDestination: dir, options: [:], operationQueue: OperationQueue()) { @Sendable url, error in
            Task { @MainActor in
                DropStandIn.write("received", ["url": url.relativeString, "base": url.baseURL?.absoluteString ?? "", "error": error.map { "\($0)" } ?? ""])
                DropStandIn.wrote(.promises, error == nil ? url : nil, count: 1)
                try? FileManager.default.removeItem(at: dir)
            }
        }
        return true
    }

    override func mouseDown(with event: NSEvent) { pressed = zone == .source }

    override func mouseDragged(with event: NSEvent) {
        guard pressed else { return }
        pressed = false
        let item = NSDraggingItem(pasteboardWriter: NSFilePromiseProvider(fileType: UTType.plainText.identifier, delegate: promise))
        item.setDraggingFrame(NSRect(origin: convert(event.locationInWindow, from: nil), size: NSSize(width: 32, height: 32)), contents: NSImage(systemSymbolName: "doc", accessibilityDescription: nil))
        beginDraggingSession(with: [item], event: event, source: self)
        DropStandIn.write("drag_began", [:])
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        DropStandIn.write("drag_ended", ["operation": operation.rawValue])
    }
}

private nonisolated final class PromisedFile: NSObject, NSFilePromiseProviderDelegate {
    private let queue = OperationQueue()

    func operationQueue(for filePromiseProvider: NSFilePromiseProvider) -> OperationQueue { queue }

    func filePromiseProvider(_ filePromiseProvider: NSFilePromiseProvider, fileNameForType fileType: String) -> String {
        DropStandIn.promisedName
    }

    func filePromiseProvider(_ filePromiseProvider: NSFilePromiseProvider, writePromiseTo url: URL, completionHandler: @escaping (Error?) -> Void) {
        do {
            try DropStandIn.promisedText.write(to: url, atomically: false, encoding: .utf8)
            completionHandler(nil)
            Task { @MainActor in DropStandIn.write("promise_written", ["to": url.path]) }
        } catch {
            completionHandler(error)
            Task { @MainActor in DropStandIn.write("promise_failed", ["to": url.path, "error": "\(error)"]) }
        }
    }
}
