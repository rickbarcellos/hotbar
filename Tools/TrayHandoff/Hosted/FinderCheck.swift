import AppKit
import ApplicationServices
import CryptoKit

final class FinderCheck {
  private let input: Input
  private let finder: pid_t
  private let child = Process()
  private let id = UUID()
  private let conflict: Bool
  private var folder = "Deliverables"
  private let temporary = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
  private var root: URL {
    FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Tray-\(id.uuidString)")
  }
  private var destination: URL { root.appendingPathComponent(folder) }
  private var source: URL { root.appendingPathComponent("Cover.png") }
  private var output: URL { destination.appendingPathComponent("Cover.png") }
  private var log: URL { temporary.appendingPathComponent("Events-\(id.uuidString)") }
  private var events: [Probe] {
    guard let data = try? Data(contentsOf: log) else { return [] }
    return Probe.read(data)
  }
  private var panels: [CGRect] {
    World.windows(pid: child.processIdentifier).filter { $0.alpha > 0.01 }.map(\.bounds)
  }
  private var shelf: CGRect? { panels.first { $0.width >= 544 && $0.height > 80 } }
  private func card(_ width: CGFloat) -> CGRect? {
    panels.first { $0.width == width && $0.height == 52 }
  }

  private init(input: Input, finder: pid_t, conflict: Bool) {
    self.input = input
    self.finder = finder
    self.conflict = conflict
  }

  static func run(_ options: Options) throws {
    guard hostedCI, options.has("immediate"), !options.dryRun, AXIsProcessTrusted(),
      CGPreflightPostEventAccess(), Store.load() == nil, World.displays().count == 1,
      !NSWorkspace.shared.runningApplications.contains(where: {
        ($0.bundleIdentifier ?? "").hasPrefix("app.hotbar")
      }),
      let app = appURL(options), let bundle = Bundle(url: app),
      bundle.bundleIdentifier == "app.hotbar.TrayProof", let executable = bundle.executableURL,
      let finder = NSRunningApplication.runningApplications(
        withBundleIdentifier: "com.apple.finder"
      )
      .first?.processIdentifier
    else { throw DriveError.refused("requires an idle, authorized hosted VM and isolated proof") }
    let check = FinderCheck(
      input: try prepareInput(options), finder: finder, conflict: options.has("conflict"))
    do {
      try check.exercise(executable)
    } catch {
      print(json(["signals": check.events.map(\.rawValue)]))
      if let log = try? String(contentsOf: check.log, encoding: .utf8) {
        for line in log.split(separator: "\n") where line.hasPrefix("reject ") {
          if let n = Int(line.dropFirst(7)) { print("rejection point \(n)") }
        }
      }
      throw error as? DriveError ?? DriveError.setup("synthetic fixture or proof launch failed")
    }
    print(json(["signals": check.events.map(\.rawValue)]))
  }

  private func expect(_ value: Bool, _ stage: String) throws {
    guard value && child.isRunning && !events.contains(.cardKey) else {
      throw DriveError.refused(stage)
    }
  }

  private func wait(_ stage: String, _ condition: () -> Bool) throws {
    let ready = try waitUntil(6) { !child.isRunning || condition() }
    try expect(ready, stage)
  }

  private func observed(_ signal: Probe, since mark: Int) -> Bool {
    events.dropFirst(mark).contains(signal)
  }

  private func focused(_ window: AXUIElement, title: String) -> Bool {
    guard World.frontmost()?.pid == finder,
      let app: AXUIElement = AX.get(AXUIElementCreateSystemWide(), kAXFocusedApplicationAttribute),
      AX.pid(app) == finder,
      let active: AXUIElement = AX.get(app, kAXFocusedWindowAttribute),
      CFEqual(active, window), (AX.get(active, kAXTitleAttribute) as String?) == title
    else { return false }
    return AX.find(active, depth: 3) { AX.role($0) == kAXSheetRole } == nil
  }

  private func item(_ names: Set<String>, in window: AXUIElement) throws -> CGPoint {
    let attributes = [
      kAXTitleAttribute, kAXFilenameAttribute, kAXValueAttribute, kAXDescriptionAttribute,
    ]
    let roles = [kAXImageRole, kAXTextFieldRole, kAXStaticTextRole]
    var point: CGPoint?
    try wait("no unambiguous generated Finder item") {
      let hits = AX.all(window, depth: 14) { element in
        attributes.contains { names.contains((AX.get(element, $0) as String?) ?? "") }
      }
      let ordered = hits.sorted {
        (roles.firstIndex(of: AX.role($0)) ?? roles.count)
          < (roles.firstIndex(of: AX.role($1)) ?? roles.count)
      }
      guard let frame = ordered.compactMap(AX.frame).first(where: { !$0.isEmpty }) else {
        return false
      }
      point = CGPoint(x: frame.midX, y: frame.midY)
      return true
    }
    guard let point, World.topWindow(at: point)?.pid == finder else {
      throw DriveError.refused("generated Finder item obscured")
    }
    return point
  }

  private func identity(_ url: URL, existing: Bool = false) throws -> NSNumber {
    let info = try FileManager.default.attributesOfItem(atPath: url.path)
    guard info[.type] as? FileAttributeType == .typeRegular,
      info[.size] as? Int == (existing ? 97 : 176),
      let inode = info[.systemFileNumber] as? NSNumber
    else { throw DriveError.refused("generated file changed") }
    let hash = SHA256.hash(data: try Data(contentsOf: url)).map { String(format: "%02x", $0) }
      .joined()
    let expected =
      existing
      ? "b3941ff5986a68d8bc8081f3ca1288d5b1358efaa080ba84070beb292d1e9a82"
      : "3f9b2260da7403584ddefadd57f68e3d33f3ed7f99b245a84617f03440c492e6"
    try expect(hash == expected, "synthetic PNG bytes changed")
    return inode
  }

  private func checkFiles(original: NSNumber, copy: NSNumber? = nil) throws {
    let names = try FileManager.default.contentsOfDirectory(atPath: destination.path)
      .filter { $0 != ".DS_Store" }
    try expect(try identity(source) == original, "original replaced")
    if let copy {
      try expect(names == ["Cover.png"] && copy != original, "not exactly one distinct copy")
      try expect(try identity(output, existing: conflict) == copy, "copy replaced")
    } else {
      try expect(names.isEmpty, "unexpected output before confirmation")
    }
  }

  private func witness() throws {
    guard let panel = panels.first(where: { $0.width == 96 && $0.height == 44 }) else {
      throw DriveError.refused("diagnostic destination unavailable")
    }
    let center = CGPoint(x: panel.midX, y: panel.midY)
    guard let top = World.topWindow(at: center), top.pid == child.processIdentifier,
      top.bounds == panel
    else { throw DriveError.refused("diagnostic destination obscured") }
    try input.drag(to: center)
    try wait("pointer missed diagnostic destination") { panel.contains(Input.pointer()) }
    print("OBSERVED pointer over exposed diagnostic destination")
  }

  private enum Pickup {
    case stationary, fast, calibration
  }

  private func pickup(in window: AXUIElement, _ mode: Pickup) throws {
    try wait("generated source window not focused") {
      focused(window, title: root.lastPathComponent)
    }
    _ = try item([destination.lastPathComponent], in: window)
    let start = try item(["Cover", "Cover.png"], in: window)
    let mark = events.count
    try input.move(to: start)
    let confirmed = try item(["Cover", "Cover.png"], in: window)
    try expect(start == confirmed, "source moved before mouse down")
    let drag = NSPasteboard(name: .drag)
    let generation = drag.changeCount
    try input.mouseDown(at: start)
    var holding = true
    defer {
      if holding {
        try? input.press("esc")
        input.releaseAll()
      }
    }
    try input.hold(0.2)
    try input.drag(to: CGPoint(x: start.x + 30, y: start.y))
    try input.hold(0.2)
    let dragChanged = drag.changeCount != generation
    print(dragChanged ? "OBSERVED new drag generation" : "OBSERVED unchanged drag generation")
    try input.press("opt+shift+space")
    try wait("shortcut during drag did not open shelf") { shelf != nil }
    guard let shelf else { throw DriveError.refused("lost shelf") }
    if mode == .calibration {
      try wait("held row not restored for calibration") {
        observed(.restored, since: mark) && card(544) != nil
      }
      try witness()
      try wait("drag witness did not see the generated file") {
        observed(.witness, since: mark) && observed(.concrete, since: mark)
      }
      try input.press("esc")
      try input.mouseUp()
      holding = false
      try expect(!observed(.waiting, since: mark), "diagnostic drag reached tray")
      print("PASS independent drag witness calibration")
      return
    }
    try input.drag(to: CGPoint(x: shelf.midX, y: shelf.midY))
    let offered = try waitUntil(6) {
      observed(.companion, since: mark) && observed(.offered, since: mark) && card(544) != nil
    }
    if !offered {
      try witness()
      _ = try waitUntil(2) { observed(.witness, since: mark) }
      let miss = Probe.missedPickup(Array(events.dropFirst(mark)), dragChanged: dragChanged)
      print("OBSERVED \(miss.rawValue)")
      throw DriveError.refused("no matching Finder offer on Companion page")
    }
    guard let row = card(544) else { throw DriveError.refused("lost well") }
    let fast = mode == .fast
    try input.drag(to: CGPoint(x: row.midX, y: row.midY), duration: fast ? 0.03 : 0.14)
    if !fast {
      try wait("stationary target not accepted") { observed(.target, since: mark) }
    }
    try input.mouseUp()
    holding = false
    try wait(fast ? "fast release missed" : "initial drop missed") {
      observed(.held, since: mark) && card(544) != nil
    }
    print(fast ? "PASS fast release after well appeared" : "PASS Finder drag and Companion page")
  }

  private func compact(since mark: Int) throws -> CGRect {
    try wait("automatic dismissal did not leave only the file card") {
      (observed(.glass, since: mark) || observed(.solid, since: mark)) && shelf == nil
        && card(544) == nil && card(240) != nil
    }
    guard let frame = card(240) else { throw DriveError.refused("lost compact card") }
    return frame
  }

  private func navigate(_ window: AXUIElement) throws -> CGRect {
    let folder = try item([destination.lastPathComponent], in: window)
    let mark = events.count
    try input.click(at: folder)
    let frame = try compact(since: mark)
    try wait("one Finder click did not return focus") {
      focused(window, title: root.lastPathComponent)
    }
    try input.press("cmd+down")
    try wait("first click failed to select folder in the same window") {
      focused(window, title: destination.lastPathComponent)
    }
    try expect(card(240) == frame, "card moved during navigation")
    print("PASS one click, Finder focus, same window and compact card")
    return frame
  }

  private func dropPoint(_ window: AXUIElement) throws -> CGPoint {
    guard
      let area = AX.all(window, depth: 10, { AX.role($0) == kAXScrollAreaRole })
        .compactMap(AX.frame).max(by: { $0.width < $1.width }), area.width > 180, area.height > 100
    else { throw DriveError.refused("no usable Finder content area") }
    guard let frame = AX.frame(window),
      (AX.get(window, kAXTitleAttribute) as String?) == destination.lastPathComponent
    else { throw DriveError.refused("lost generated folder") }
    let preferred = CGPoint(x: area.midX, y: area.maxY - 46)
    if let top = World.topWindow(at: preferred), top.pid != finder {
      if top.pid == child.processIdentifier {
        print(shelf == top.bounds ? "OBSERVED shelf covers center" : "OBSERVED panel covers center")
      } else {
        print("OBSERVED unrelated window covers center")
      }
    }
    for y in [area.maxY - 46, area.midY, area.minY + 66] {
      for x in [area.midX, area.minX + 45, area.maxX - 45] {
        let point = CGPoint(x: x, y: y)
        guard frame.contains(point), area.contains(point),
          World.topWindow(at: point)?.pid == finder,
          let hit = AX.element(at: point), AX.pid(hit) == finder
        else { continue }
        if point != preferred { print("OBSERVED exposed Finder area") }
        return point
      }
    }
    throw DriveError.refused("folder target obscured")
  }

  private func export(_ frame: CGRect, into window: AXUIElement, cancel: Bool) throws -> Int {
    try expect(focused(window, title: destination.lastPathComponent), "folder inactive or blocked")
    let point = try dropPoint(window)
    let start = CGPoint(x: frame.minX + (cancel ? 53 : 111), y: frame.midY)
    try wait("pickup obscured") { World.topWindow(at: start)?.pid == child.processIdentifier }
    let mark = events.count
    try input.move(to: start)
    try input.mouseDown(at: start)
    try input.drag(to: point, duration: 0.3)
    try wait("file drag never began") { observed(.dragOut, since: mark) }
    try input.hold(0.2)
    if cancel { try input.press("esc") }
    try input.mouseUp()
    return mark
  }

  private func configureProduct() throws {
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
    try Sample.png.write(to: source, options: .withoutOverwriting)
    if conflict {
      let encoded =
        "iVBORw0KGgoAAAANSUhEUgAAACQAAAAcCAIAAACGS4oPAAAAKElEQVR42u3NMQ0AAAgDsLnAH+awiYtdTfo3c1sTmUwmk8lkMplM1vIktG49IIRqvgAAAABJRU5ErkJggg=="
      guard let distinct = Data(base64Encoded: encoded) else {
        throw DriveError.setup("bad fixture")
      }
      try distinct.write(to: output, options: .withoutOverwriting)
    } else {
      try FileManager.default.createDirectory(
        at: root.appendingPathComponent("Archive"), withIntermediateDirectories: false)
    }
    let library = temporary.appendingPathComponent("Library-\(id.uuidString).json")
    let file: [String: Any] = [
      "schema": 2, "toggleShortcut": ["keyCode": 49, "modifiers": 6],
      "pages": [
        ["id": "home", "title": "Design", "items": []] as [String: Any],
        [
          "id": "paired", "title": "Finder",
          "items": [
            ["bundleID": "com.apple.Preview", "path": "/System/Applications/Preview.app"]
          ],
        ] as [String: Any],
      ],
      "settings": [
        "companionPages": ["com.apple.finder": "paired"],
        "placement": ["kind": "screenCentre"], "stayOpen": "standard",
      ] as [String: Any],
    ]
    try JSONSerialization.data(withJSONObject: file).write(
      to: library, options: .withoutOverwriting)
    child.arguments = ["-AppleLanguages", "(pt-BR)"]
    child.environment = ProcessInfo.processInfo.environment.merging(["HOTBAR_LIBRARY": library.path]
    ) { _, new in new }
  }

  private func exercise(_ executable: URL) throws {
    try Data().write(to: log, options: .withoutOverwriting)
    let stream = try FileHandle(forWritingTo: log)
    child.executableURL = executable
    try configureProduct()
    child.standardOutput = stream
    child.standardError = FileHandle.nullDevice
    try child.run()
    defer {
      input.releaseAll()
      if child.isRunning {
        child.terminate()
        _ = try? waitUntil(3) { !child.isRunning }
      }
      try? stream.close()
    }
    try wait("Portuguese launch failed") { events.contains(.portuguese) && events.contains(.ready) }
    try expect(NSWorkspace.shared.open(root), "generated folder could not open")
    try wait("proof did not open its own Finder window in Portuguese") {
      World.mainWindow(pid: finder).map { focused($0, title: root.lastPathComponent) } == true
    }
    guard let window = World.mainWindow(pid: finder), focused(window, title: root.lastPathComponent)
    else { throw DriveError.refused("proof window unavailable") }
    var origin = CGPoint(x: 16, y: 40)
    var size = CGSize(width: 600, height: 392)
    AX.set(window, kAXPositionAttribute, AXValueCreate(.cgPoint, &origin)!)
    AX.set(window, kAXSizeAttribute, AXValueCreate(.cgSize, &size)!)
    try pause(0.6)
    let original = try identity(source)
    if conflict {
      try verifyConflict(window, original: original)
      return
    }
    try checkFiles(original: original)
    try pickup(in: window, .stationary)
    try checkFiles(original: original)
    let frame = try navigate(window)
    try cancel(frame, in: window, original: original)
    let first = try copy(frame, in: window, original: original, expected: .firstFolder)
    let delivered = output
    folder = "Archive"
    try checkFiles(original: original)
    try input.press("cmd+up")
    try pickup(in: window, .fast)
    try checkFiles(original: original)
    let second = try navigate(window)
    let other = try copy(second, in: window, original: original, expected: .secondFolder)
    try expect(first != other, "outputs not distinct")
    try expect(try identity(delivered) == first, "first copy changed")
    folder = "Deliverables"
    try checkFiles(original: original, copy: first)
    print("PASS two verified copies of the same file in one session")
  }

  private func cancel(
    _ frame: CGRect, in window: AXUIElement, original: NSNumber, existing: NSNumber? = nil
  ) throws {
    let cancelled = try export(frame, into: window, cancel: true)
    try wait("cancel did not retain file") { observed(.cancelled, since: cancelled) }
    try expect(
      Array(events.dropFirst(cancelled)) == [.dragOut, .dragEnd, .cancelled],
      "unexpected request on cancel")
    try checkFiles(original: original, copy: existing)
    try expect(card(240) == frame, "source moved on cancellation")
    print("PASS cancel without a write")
  }

  private func copy(_ frame: CGRect, in window: AXUIElement, original: NSNumber, expected: Probe)
    throws -> NSNumber
  {
    let attempt = try export(frame, into: window, cancel: false)
    let terminal: Set<Probe> = [
      .resetAfterCopy, .unconfirmed, .cancelled, .failed,
    ]
    let completed = try waitUntil(12) { !terminal.isDisjoint(with: events.dropFirst(attempt)) }
    try expect(
      completed && Probe.verifiedDelivery(Array(events.dropFirst(attempt)), to: expected),
      "copy not confirmed; inspect request target, thread and callback order")
    try wait("verified card or Finder focus mismatch") {
      card(240) == nil && focused(window, title: destination.lastPathComponent)
    }
    let copy = try identity(output)
    try checkFiles(original: original, copy: copy)
    print("PASS verified distinct copy and original")
    _ = try item(["Cover", "Cover.png"], in: window)
    try checkFiles(original: original, copy: copy)
    print("PASS Finder displays the verified copy")
    return copy
  }

  private func verifyConflict(_ window: AXUIElement, original: NSNumber) throws {
    let existing = try identity(output, existing: true)
    try checkFiles(original: original, copy: existing)
    try pickup(in: window, .stationary)
    let frame = try navigate(window)
    try checkFiles(original: original, copy: existing)
    _ = try item(["Cover", "Cover.png"], in: window)
    let collision = try export(frame, into: window, cancel: false)
    let refused = try waitUntil(10) {
      (observed(.stillAvailable, since: collision) && observed(.refused, since: collision))
        || observed(.cancelled, since: collision)
    }
    try checkFiles(original: original, copy: existing)
    print("PASS original and different preexisting file intact on disk")
    let last = Array(events.dropFirst(collision))
    let active = focused(window, title: destination.lastPathComponent)
    print(
      active
        ? "OBSERVED active Finder folder without sheet" : "OBSERVED Finder focus or sheet changed")
    try expect(
      refused && Probe.verifiedRefusal(last) && card(240) == frame && active,
      "name conflict unresolved; never confirm Replace")
    _ = try item(["Cover", "Cover.png"], in: window)
    try checkFiles(original: original, copy: existing)
    print("PASS refusal preserved the different Finder item without additional output")
    try cancel(frame, in: window, original: original, existing: existing)
    print("PASS held item still draggable after refusal")
    let hide = CGPoint(x: frame.minX + 208, y: frame.midY)
    try expect(World.topWindow(at: hide)?.pid == child.processIdentifier, "Hide obscured")
    let closeMark = events.count
    try input.click(at: hide)
    try wait("Hide lost reference or focus") {
      observed(.hiddenHeld, since: closeMark) && card(240) == nil
        && focused(window, title: destination.lastPathComponent)
    }
    try input.press("opt+shift+space")
    try wait("could not restore held row") {
      observed(.restored, since: closeMark) && card(544) != nil
    }
    let mark = events.count
    try input.click(at: dropPoint(window))
    _ = try compact(since: mark)
    try checkFiles(original: original, copy: existing)
    print("PASS Hide and restore")
    try expect(focused(window, title: destination.lastPathComponent), "folder inactive or blocked")
    print("OBSERVED starting separate diagnostic gesture")
    try input.press("cmd+up")
    try pickup(in: window, .calibration)
    try checkFiles(original: original, copy: existing)
  }
}
