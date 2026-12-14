import AppKit
import HotbarCore
import UniformTypeIdentifiers

final class TrayCard: NSPanel {
  override var canBecomeKey: Bool { false }
  override var canBecomeMain: Bool { false }
  private let row: TrayRow
  var dragging: Bool { row.session != nil }
  var hasGlass: Bool { row.hasGlass }

  init(proof: TrayProof) {
    row = TrayRow(proof: proof)
    super.init(
      contentRect: row.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
      defer: false)
    contentView = row
    level = proof.shelf.panel.level
    animationBehavior = .none
    isOpaque = false
    backgroundColor = .clear
    hidesOnDeactivate = false
    hasShadow = true
    isReleasedWhenClosed = false
  }

  func refresh() { row.refresh() }
}

private final class CompactFile: NSView {
  static let thumbnail = NSRect(x: 35, y: 12, width: 36, height: 28)
  static let radius: CGFloat = 15
  let label = NSTextField(labelWithString: "")
  let hide = ShelfButton(frame: NSRect(x: 182, y: 10, width: 52, height: 32))
  private let image: NSImage?

  init(frame: NSRect, image: NSImage?) {
    self.image = image
    super.init(frame: frame)
    label.frame = NSRect(x: Self.thumbnail.maxX + 8, y: 17, width: 100, height: 18)
    label.font = .systemFont(ofSize: 14, weight: .semibold)
    label.textColor = .labelColor
    label.lineBreakMode = .byTruncatingMiddle
    addSubview(label)
    hide.isBordered = false
    hide.title = hotbarText("Hide")
    hide.font = .systemFont(ofSize: 13, weight: .medium)
    hide.contentTintColor = .labelColor
    addSubview(hide)
  }

  required init?(coder: NSCoder) { nil }

  override func draw(_ dirtyRect: NSRect) {
    NSColor.secondaryLabelColor.setFill()
    for x in [CGFloat(14), 20] {
      for y in [CGFloat(21), 26, 31] {
        NSBezierPath(ovalIn: NSRect(x: x - 1.3, y: y - 1.3, width: 2.6, height: 2.6)).fill()
      }
    }
    image?.draw(in: Self.thumbnail)
  }
}

private final class TrayRow: NSView, NSDraggingSource {
  unowned let proof: TrayProof
  lazy var image = NSImage(data: Fixture.png)
  let clear = ShelfView.pillButton(hotbarText("Clear"), height: 28)
  private var file: CompactFile?
  private var glass: NSGlassEffectView?
  var hasGlass: Bool { glass?.superview === self && glass?.contentView === file }
  private var displayObserver: NSObjectProtocol?
  var session: NSDraggingSession?
  private var press: NSPoint?
  private var active = false

  init(proof: TrayProof) {
    self.proof = proof
    super.init(frame: NSRect(x: 0, y: 0, width: 544, height: 52))
    autoresizingMask = [.width, .height]
    clear.target = self
    clear.action = #selector(closeRow(_:))
    addSubview(clear)
    registerForDraggedTypes([.fileURL])
    addTrackingArea(
      NSTrackingArea(
        rect: .zero, options: [.inVisibleRect, .mouseEnteredAndExited, .activeAlways], owner: self))
  }

  required init?(coder: NSCoder) { nil }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override func mouseExited(with event: NSEvent) { proof.shelf.recheckPointer() }
  private var compact: Bool { proof.presentation == .compact }
  private var thumbnail: NSRect {
    compact ? CompactFile.thumbnail : NSRect(x: 14, y: 12, width: 36, height: 28)
  }
  private var label: String {
    switch proof.tray {
    case .checkDestination: hotbarText("Check folder")
    case .exporting: session == nil ? hotbarText("Copying…") : Fixture.name
    default: Fixture.name
    }
  }

  override func hitTest(_ point: NSPoint) -> NSView? {
    guard let hit = super.hitTest(point) else { return nil }
    guard let file else { return hit }
    let hide = file.hide
    return hide.bounds.contains(hide.convert(point, from: superview)) ? hide : self
  }

  func refresh() {
    clear.isHidden = compact || !proof.tray.occupied
    clear.isEnabled = proof.writer == nil
    clear.setFrameOrigin(NSPoint(x: bounds.width - clear.frame.width - 12, y: 12))
    if compact, file == nil {
      let file = CompactFile(frame: bounds, image: image)
      file.hide.target = self
      file.hide.action = #selector(closeRow(_:))
      self.file = file
      displayObserver = NSWorkspace.shared.notificationCenter.addObserver(
        forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil,
        queue: .main
      ) { [weak self] _ in
        MainActor.assumeIsolated { self?.updateMaterial() }
      }
      updateMaterial()
    } else if !compact, let displayObserver {
      NSWorkspace.shared.notificationCenter.removeObserver(displayObserver)
      self.displayObserver = nil
      glass?.removeFromSuperview()
      glass = nil
      file?.removeFromSuperview()
      file = nil
    }
    file?.label.stringValue = label
    needsDisplay = true
  }

  private func updateMaterial() {
    guard let file else { return }
    if NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency {
      guard file.superview !== self else { return }
      glass?.removeFromSuperview()
      glass = nil
      file.appearance = NSAppearance(named: .darkAqua)
      addSubview(file)
    } else {
      guard glass == nil else { return }
      file.removeFromSuperview()
      file.appearance = nil
      let glass = NSGlassEffectView(frame: bounds)
      glass.style = .regular
      glass.cornerRadius = CompactFile.radius
      if #available(macOS 27.0, *) { glass.effectIsInteractive = false }
      glass.contentView = file
      addSubview(glass)
      self.glass = glass
    }
    needsDisplay = true
  }

  @objc private func closeRow(_ sender: NSButton) {
    if sender === clear { proof.tray.clear() }
    proof.display(.hidden)
    proof.shelf.recheckPointer()
  }

  override func draw(_ dirtyRect: NSRect) {
    if glass != nil {
      dirtyRect.fill(using: .clear)
      return
    }
    let radius = compact ? CompactFile.radius : 13
    let edge = NSBezierPath(
      roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: radius, yRadius: radius)
    let accent = proof.shelf.pages[0].accent
    NSColor(white: 0.09, alpha: 1).setFill()
    edge.fill()
    if !proof.tray.occupied {
      edge.setLineDash([4, 3], count: 2, phase: 0)
      edge.lineWidth = 1.5
      (active ? accent : NSColor.lightGray).setStroke()
      edge.stroke()
      let prompt = hotbarText("Drop in Tray")
      drawText(prompt, x: bounds.midX - textWidth(prompt) / 2, color: active ? accent : .white)
      return
    }
    NSColor(white: 1, alpha: 0.18).setStroke()
    edge.stroke()
    if compact { return }
    image?.draw(in: thumbnail)
    drawText(label, x: thumbnail.maxX + 9, color: .white)
    if case .held = proof.tray {
      let hint = hotbarText("Drag to copy")
      drawText(hint, x: clear.frame.minX - 16 - textWidth(hint), color: .lightGray)
    }
  }

  private func textWidth(_ text: String) -> CGFloat {
    (text as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 13)]).width
  }

  private func drawText(_ text: String, x: CGFloat, color: NSColor) {
    (text as NSString).draw(
      at: NSPoint(x: x, y: 18),
      withAttributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: color])
  }

  override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
    Probe.rowStarted.send()
    guard proof.eligible(sender) else { return [] }
    return draggingUpdated(sender)
  }

  override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
    let valid =
      proof.offerID == sender.draggingSequenceNumber
      && sender.draggingSourceOperationMask.contains(.copy)
      && bounds.contains(convert(sender.draggingLocation, from: nil))
    if valid != active {
      active = valid
      if active { Probe.target.send() }
      needsDisplay = true
    }
    return valid ? .copy : []
  }

  override func draggingExited(_ sender: NSDraggingInfo?) {
    Probe.rowLeft.send()
    active = false
    needsDisplay = true
  }
  override func draggingEnded(_ sender: NSDraggingInfo) {
    proof.ended(sender.draggingSequenceNumber)
  }

  override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
    defer { active = false }
    return draggingUpdated(sender) == .copy && proof.park(sender)
  }

  override func mouseDown(with event: NSEvent) {
    press = nil
    guard proof.tray.occupied else { return }
    let point = convert(event.locationInWindow, from: nil)
    if compact && point.x < 29 {
      window?.performDrag(with: event)
      return
    }
    if case .held = proof.tray { press = point }
  }

  override func mouseDragged(with event: NSEvent) {
    let point = convert(event.locationInWindow, from: nil)
    guard let press, hypot(point.x - press.x, point.y - press.y) > ShelfView.dragThreshold,
      let image, let transfer = proof.tray.begin()
    else { return }
    self.press = nil
    let writer = PromiseWriter(fixture: proof.fixture, job: transfer, fail: proof.failOnce) {
      [weak proof] in
      proof?.completed(transfer)
    }
    proof.writer = writer
    let promise = NSFilePromiseProvider(fileType: UTType.png.identifier, delegate: writer)
    let item = NSDraggingItem(pasteboardWriter: promise)
    item.setDraggingFrame(thumbnail, contents: image)
    session = beginDraggingSession(with: [item], event: event, source: self)
    proof.report(.dragOut)
    refresh()
  }

  func draggingSession(
    _ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext
  ) -> NSDragOperation {
    context == .outsideApplication ? .copy : []
  }

  func draggingSession(
    _ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation
  ) {
    guard session === self.session else { return }
    self.session = nil
    defer { proof.shelf.recheckPointer() }
    guard let job = proof.writer?.job else { return }
    Probe.dragEnd.send()
    job.finish(copy: operation == .copy)
    if operation == .copy {
      proof.failOnce = false
      proof.report(.accepted)
      DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak proof] in
        job.expire()
        proof?.completed(job)
      }
    }
    proof.completed(job)
    refresh()
  }
}

nonisolated final class PromiseWriter: NSObject, NSFilePromiseProviderDelegate {
  let job: Transfer
  private let fixture: Fixture
  private let fail: Bool
  private let queue = OperationQueue()
  private let done: @MainActor @Sendable () -> Void

  init(fixture: Fixture, job: Transfer, fail: Bool, done: @escaping @MainActor @Sendable () -> Void)
  {
    self.fixture = fixture
    self.job = job
    self.fail = fail
    self.done = done
    super.init()
  }

  func operationQueue(for filePromiseProvider: NSFilePromiseProvider) -> OperationQueue { queue }

  func filePromiseProvider(
    _ filePromiseProvider: NSFilePromiseProvider, fileNameForType fileType: String
  ) -> String { Fixture.name }

  func filePromiseProvider(
    _ filePromiseProvider: NSFilePromiseProvider, writePromiseTo url: URL,
    completionHandler handler: @escaping (Error?) -> Void
  ) {
    let early = job.state == .dragging
    if Thread.isMainThread { Probe.mainThread.send() }
    let exactTarget = url.resolvingSymlinksInPath().path == fixture.output.path
    if !exactTarget {
      if url.hasDirectoryPath { Probe.targetDirectory.send() }
      if url.lastPathComponent == Fixture.name { Probe.targetName.send() }
      if url.deletingLastPathComponent().path == fixture.output.deletingLastPathComponent().path {
        Probe.targetSameFolder.send()
      }
      Probe.offTarget.send()
    }
    (early ? Probe.requestBeforeEnd : Probe.requestAfterEnd).send()
    let ok =
      !Thread.isMainThread
      && job.fulfill {
        guard !fail, exactTarget, url.isFileURL, !url.hasDirectoryPath,
          url.lastPathComponent == Fixture.name
        else { throw Fixture.Failure.refused }
        try fixture.write(to: fixture.output)
      }
    handler(ok ? nil : Fixture.Failure.refused)
    (ok ? Probe.replied : Probe.refused).send()
    if ok { job.confirm(verified: (try? fixture.verified()) == true) }
    Task { @MainActor [done] in done() }
  }
}
