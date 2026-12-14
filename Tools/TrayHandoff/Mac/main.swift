import AppKit
import HotbarCore

@MainActor final class TrayProof: NSObject, NSApplicationDelegate {
  let fixture: Fixture
  let shelf: ShelfController
  let keys: HotKeyCenter
  var tray = Tray.empty
  var offerID: Int?
  var presentation = Tray.Presentation.hidden
  var writer: PromiseWriter?
  var failOnce: Bool
  var card: TrayCard?
  private var anchor = CGPoint.zero

  init(mode: StayOpen, failOnce: Bool, shortcut: Bool, id: UUID) throws {
    self.failOnce = failOnce
    fixture = try Fixture(id: id)
    let page = Page(
      title: "Finder",
      items: [AppRef(bundleID: "com.apple.Preview", path: "/System/Applications/Preview.app")])
    let toggle = shortcut ? Shortcut(keyCode: 49, modifiers: [.option, .shift]) : nil
    var settings = Settings(placement: .screenCentre, stayOpen: mode)
    settings.companionPages = ["com.apple.finder": page.id]
    let library = try Library(
      pages: [Page(title: "Design"), page], toggleShortcut: toggle, settings: settings)
    shelf = ShelfController(
      loaded: .init(library: library, writer: nil, notice: nil, kept: nil, fresh: false))
    keys = HotKeyCenter(stateLog: nil)
    super.init()
  }

  func applicationDidFinishLaunching(_ notification: Notification) {
    keys.onPress = { [weak self] _ in self?.trigger(dock: false) }
    keys.reconcile(shelf.library)
    shelf.onHide = { [weak self] reason in self?.hidden(reason) }
    let bar = NSMenu()
    let item = bar.addItem(withTitle: "Hotbar", action: nil, keyEquivalent: "")
    let menu = NSMenu()
    menu.addItem(
      withTitle: hotbarText("Quit Hotbar"), action: #selector(NSApplication.terminate(_:)),
      keyEquivalent: "q")
    item.submenu = menu
    NSApp.mainMenu = bar
    if hotbarText("Hide") == "Ocultar" { Probe.portuguese.send() }
    report(NSWorkspace.shared.open(fixture.root) ? .ready : .finderUnavailable)
  }

  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool
  {
    trigger(dock: true)
    return false
  }

  private func trigger(dock: Bool) {
    if dock { shelf.reopen() } else { shelf.trigger(.hotkey) }
    if shelf.state.isShown && tray.occupied {
      display(.row)
      report(.restored)
    }
  }

  private func hidden(_ reason: HideReason) {
    offerID = nil
    guard tray.occupied else {
      display(.hidden)
      return
    }
    let dock: Bool
    if case .hidden(.outsideClick(inDockBand: true, at: _)) = shelf.state {
      dock = true
    } else {
      dock = false
    }
    display(Tray.dismiss(reason, mode: shelf.library.settings.stayOpen, dock: dock))
  }

  var holdingPointer: Bool {
    guard presentation == .row, let card else { return false }
    return card.frame.contains(NSEvent.mouseLocation) || card.dragging || offerID != nil
  }

  func eligible(_ info: NSDraggingInfo) -> Bool {
    func reject(_ reason: Probe) -> Bool {
      reason.send()
      return false
    }
    guard !tray.occupied else { return reject(.occupied) }
    guard shelf.state.isShown else { return reject(.notShown) }
    guard !shelf.view.showsResults else { return reject(.results) }
    guard info.draggingSource == nil else { return reject(.internalSource) }
    guard let items = info.draggingPasteboard.pasteboardItems, items.count == 1,
      let item = items.first
    else { return reject(.wrongCount) }
    guard !item.types.contains(.hotbarTile) else { return reject(.tile) }
    if item.types.contains(where: {
      NSFilePromiseReceiver.readableDraggedTypes.contains($0.rawValue)
    }) {
      Probe.promiseRepresentation.send()
    }
    guard let raw = item.string(forType: .fileURL), let url = URL(string: raw) else {
      return reject(.noFileURL)
    }
    guard url.isFileURL, ["", "localhost"].contains(url.host ?? ""), url.query == nil,
      url.fragment == nil, !url.hasDirectoryPath
    else { return reject(.notLocal) }
    if url.path == fixture.source.path {
      Probe.exactURL.send()
    } else {
      guard url.lastPathComponent == Fixture.name,
        url.resolvingSymlinksInPath().path == fixture.source.path
      else { return reject(.differentFile) }
      Probe.alternateURL.send()
    }
    guard info.draggingSourceOperationMask.contains(.copy) else { return reject(.noCopy) }
    return true
  }

  func offer(_ info: NSDraggingInfo) -> Bool {
    guard eligible(info) else {
      Probe.rejected.send()
      return false
    }
    offerID = info.draggingSequenceNumber
    display(.row)
    if shelf.lastPageIndex == 1 { Probe.companion.send() }
    report(.offered)
    return true
  }

  func ended(_ sequence: Int) {
    guard sequence == offerID else { return }
    offerID = nil
    display(.hidden)
    shelf.recheckPointer()
    report(.notParked)
  }

  func park(_ info: NSDraggingInfo) -> Bool {
    guard offerID == info.draggingSequenceNumber, eligible(info), tray.park() else { return false }
    anchor = NSEvent.mouseLocation
    offerID = nil
    display(.row)
    report(.held)
    return true
  }

  func display(_ next: Tray.Presentation) {
    let wasCompact = presentation == .compact
    presentation = next
    if next == .hidden {
      card?.orderOut(nil)
      if wasCompact { card?.refresh() }
      if tray.occupied { report(.hiddenHeld) }
      return
    }
    let card = card ?? TrayCard(proof: self)
    self.card = card
    let parent = shelf.panel.frame
    if next == .compact {
      let screen = NSScreen.screens.first { $0.frame.contains(anchor) } ?? shelf.panel.screen
      guard let area = screen?.visibleFrame else {
        display(.hidden)
        return
      }
      let x = min(max(anchor.x - 120, area.minX), area.maxX - 240)
      let y = min(max(card.frame.minY, area.minY), area.maxY - 52)
      card.setFrame(NSRect(x: x, y: y, width: 240, height: 52), display: false)
    } else {
      card.setFrame(
        NSRect(x: parent.midX - 272, y: parent.minY - 52, width: 544, height: 52), display: false)
    }
    card.refresh()
    card.orderFrontRegardless()
    if next == .compact {
      report(card.hasGlass ? .glass : .solid)
    }
  }

  func completed(_ job: Transfer) {
    guard case .exporting(let current) = tray, current === job else { return }
    tray.update(job)
    if case .exporting = tray { return }
    writer = nil
    switch job.state {
    case .copied:
      display(.hidden)
      report(.verified)
    case .failed: report(.failed)
    case .cancelled: report(.cancelled)
    case .unconfirmed: report(.unconfirmed)
    default: break
    }
    card?.refresh()
    shelf.recheckPointer()
  }

  func report(_ event: Probe) {
    if card?.isKeyWindow == true { Probe.cardKey.send() }
    event.send()
  }
}

let app = NSApplication.shared
let arguments = ProcessInfo.processInfo.arguments
let hosted = arguments.count == 7 && arguments.suffix(2) == ["-AppleLanguages", "(pt-BR)"]
guard arguments.count == 4 || hosted,
  let id = hosted ? UUID(uuidString: arguments[4]) : UUID(),
  let mode = StayOpen(rawValue: arguments[1]),
  ["normal", "fail"].contains(arguments[2]),
  ["shortcut", "mouse"].contains(arguments[3]),
  Bundle.main.bundleIdentifier == "app.hotbar.TrayProof"
else { exit(2) }
do {
  let delegate = try TrayProof(
    mode: mode, failOnce: arguments[2] == "fail", shortcut: arguments[3] == "shortcut", id: id)
  app.delegate = delegate
  withExtendedLifetime(delegate) { app.run() }
} catch {
  Probe.setupFailed.send()
  exit(1)
}
