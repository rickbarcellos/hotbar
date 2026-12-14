import AppKit

final class DragWitness: NSView {
  static let panel: NSPanel = {
    let bounds = NSRect(x: 0, y: 0, width: 96, height: 44)
    let panel = NSPanel(
      contentRect: bounds, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
      defer: false)
    let view = DragWitness(frame: bounds)
    var types: [NSPasteboard.PasteboardType] = [.fileURL, .URL, .string, .png, .tiff, .hotbarTile]
    types += NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) }
    view.registerForDraggedTypes(types)
    panel.contentView = view
    panel.hidesOnDeactivate = false
    panel.animationBehavior = .none
    panel.isReleasedWhenClosed = false
    return panel
  }()

  static func show(above shelf: NSPanel) {
    guard let area = shelf.screen?.visibleFrame else { return }
    let origin = NSPoint(x: shelf.frame.maxX - 112, y: shelf.frame.maxY + 20)
    guard area.contains(NSRect(origin: origin, size: panel.frame.size)) else { return }
    panel.level = shelf.level
    panel.setFrameOrigin(origin)
    panel.orderFrontRegardless()
  }

  static func inspect(_ info: NSDraggingInfo) {
    guard info.draggingSource == nil else { return Probe.localDrag.send() }
    guard info.draggingSourceOperationMask.contains(.copy) else { return Probe.noMask.send() }
    guard let items = info.draggingPasteboard.pasteboardItems, items.count == 1,
      let item = items.first
    else { return Probe.multiple.send() }
    guard !item.types.contains(.hotbarTile) else { return Probe.privateTile.send() }
    guard
      !item.types.contains(where: {
        NSFilePromiseReceiver.readableDraggedTypes.contains($0.rawValue)
      })
    else { return Probe.promiseOnly.send() }
    guard let raw = item.string(forType: .fileURL), let url = URL(string: raw), url.isFileURL,
      (url.host ?? "").isEmpty, !url.hasDirectoryPath
    else { return Probe.notFile.send() }
    (url.lastPathComponent == "Cover.png" ? Probe.concrete : Probe.wrongFile).send()
  }

  override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
    Probe.witness.send()
    Self.inspect(sender)
    return []
  }
}
