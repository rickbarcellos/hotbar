import AppKit
import UniformTypeIdentifiers

/// An app that makes its files only once they're dropped, as Mail does with attachments, run as its own process by T17
/// (`hotbar-drive promise-stand-in`). Its window has a zone for each drag. Every file it's asked for is a line in --marker.
enum PromiseStandIn {
    enum Zone: Int, CaseIterable {
        case three, sameName, oneFails

        var names: [String] {
            switch self {
            case .three: ["One.txt", "Two.txt", "Three.txt"]
            case .sameName: ["Same.txt", "Same.txt"]
            case .oneFails: ["Good.txt", "Bad.txt"]
            }
        }
    }

    private static let column = DropStandIn.size.width / CGFloat(Zone.allCases.count)
    private static var marker: FileHandle?
    private static var window: NSWindow?

    static func text(_ name: String) -> String { "\(name), made at the drop.\n" }

    static func center(of zone: Zone) -> CGPoint {
        let f = DropStandIn.frame
        return CGPoint(x: f.minX + column * (CGFloat(zone.rawValue) + 0.5), y: f.midY)
    }

    static func run(_ o: Options) throws -> Never {
        guard let path = o.flags["marker"] else { throw DriveError.usage("promise-stand-in --marker PATH") }
        FileManager.default.createFile(atPath: path, contents: nil)
        marker = FileHandle(forWritingAtPath: path)
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let f = DropStandIn.frame, origin = CGPoint(x: f.minX, y: CGDisplayBounds(CGMainDisplayID()).height - f.maxY)
        let w = NSWindow(contentRect: NSRect(origin: origin, size: f.size), styleMask: .borderless, backing: .buffered, defer: false)
        w.level = .floating
        w.collectionBehavior = .canJoinAllSpaces
        w.isReleasedWhenClosed = false
        window = w
        let content = NSView(frame: NSRect(origin: .zero, size: f.size))
        for zone in Zone.allCases {
            content.addSubview(PromiseView(zone, frame: NSRect(x: column * CGFloat(zone.rawValue), y: 0, width: column, height: f.height)))
        }
        w.contentView = content
        w.orderFrontRegardless()
        write("ready", ["pid": Int(getpid())])
        app.run()
        exit(0)
    }

    static func write(_ event: String, _ fields: [String: Any]) {
        var f = fields
        f["event"] = event
        f["t_ns"] = nowNs()
        marker?.write(Data((json(f) + "\n").utf8))
    }
}

private final class PromiseView: NSView, NSDraggingSource, NSFilePromiseProviderDelegate {
    private let zone: PromiseStandIn.Zone
    private var isDragging = false

    init(_ zone: PromiseStandIn.Zone, frame: NSRect) {
        self.zone = zone
        super.init(frame: frame)
        let label = NSTextField(labelWithString: "\(zone)")
        label.setFrameOrigin(NSPoint(x: 12, y: 12))
        addSubview(label)
    }

    required init?(coder: NSCoder) { nil }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {}

    override func mouseDragged(with event: NSEvent) {
        guard !isDragging else { return }
        isDragging = true
        let at = convert(event.locationInWindow, from: nil), icon = NSWorkspace.shared.icon(for: .plainText)
        let items = zone.names.enumerated().map { index, name in
            let provider = NSFilePromiseProvider(fileType: UTType.plainText.identifier, delegate: self)
            provider.userInfo = name
            let item = NSDraggingItem(pasteboardWriter: provider)
            item.setDraggingFrame(NSRect(x: at.x - 16 + CGFloat(index) * 4, y: at.y - 16, width: 32, height: 32), contents: icon)
            return item
        }
        beginDraggingSession(with: items, event: event, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        isDragging = false
        PromiseStandIn.write("ended", ["zone": "\(zone)", "operation": operation.rawValue])
    }

    func filePromiseProvider(_ provider: NSFilePromiseProvider, fileNameForType fileType: String) -> String { provider.userInfo as? String ?? "" }

    func filePromiseProvider(_ provider: NSFilePromiseProvider, writePromiseTo url: URL, completionHandler: @escaping ((any Error)?) -> Void) {
        let name = provider.userInfo as? String ?? ""
        PromiseStandIn.write("asked", ["name": name, "as": url.lastPathComponent, "in": url.deletingLastPathComponent().lastPathComponent])
        guard name != "Bad.txt" else { return completionHandler(CocoaError(.fileWriteUnknown)) }
        do {
            try Data(PromiseStandIn.text(name).utf8).write(to: url)
            completionHandler(nil)
        } catch { completionHandler(error) }
    }
}
