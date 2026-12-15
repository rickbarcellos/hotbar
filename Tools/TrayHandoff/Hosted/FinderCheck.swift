import AppKit
import ApplicationServices
import CryptoKit

final class FinderCheck {
  private let input: Input
  private let finder: pid_t
  private let child = Process()
  private let id = UUID()
  private let conflict: Bool
  private let catchAt: Int?
  private let idle: String?
  private let motionControl: Bool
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
  private var motion: [String] {
    guard let log = try? String(contentsOf: log, encoding: .utf8) else { return [] }
    return log.components(separatedBy: "\n").dropLast().compactMap {
      $0.hasPrefix("motion ") ? String($0.dropFirst(7)) : nil
    }
  }
  private var panels: [CGRect] {
    World.windows(pid: child.processIdentifier).filter { $0.alpha > 0.01 }.map(\.bounds)
  }
  private var shelf: CGRect? { panels.first { $0.width >= 544 && $0.height > 80 } }
  private func card(_ width: CGFloat) -> CGRect? {
    panels.first { $0.width == width && $0.height == 52 }
  }

  private init(input: Input, finder: pid_t, options: Options) {
    self.input = input
    self.finder = finder
    conflict = options.has("conflict")
    catchAt = options.has("early") ? 45 : options.has("late") ? 105 : nil
    idle = options.flags["hidden"]
    motionControl = options.has("motion-control")
  }

  static func run(_ options: Options) throws {
    let hidden = options.flags["hidden"]
    guard hostedCI, options.has("immediate"), !options.dryRun, AXIsProcessTrusted(),
      hidden.map({ ["base", "product", "held"].contains($0) }) ?? true,
      !options.has("motion-control")
        || (hidden == nil && (options.has("early") || options.has("late"))),
      CGPreflightPostEventAccess(), Store.load() == nil, World.displays().count == 1,
      !NSWorkspace.shared.runningApplications.contains(where: {
        ($0.bundleIdentifier ?? "").hasPrefix("app.hotbar")
      }),
      let app = appURL(options), let bundle = Bundle(url: app),
      bundle.bundleIdentifier == (hidden == nil ? "app.hotbar.TrayProof" : "app.hotbar.Hotbar"),
      hidden == nil || app.deletingLastPathComponent().lastPathComponent == "Release",
      let executable = bundle.executableURL,
      let finder = NSRunningApplication.runningApplications(
        withBundleIdentifier: "com.apple.finder"
      )
      .first?.processIdentifier
    else { throw DriveError.refused("requires an idle, authorized hosted VM and isolated proof") }
    let check = FinderCheck(
      input: try prepareInput(options), finder: finder, options: options)
    let locale = Locale.current.identifier
    print(
      "OBSERVED system locale " + (["en_US", "pt_BR", "en_GB"].contains(locale) ? locale : "other"))
    defer {
      for entry in check.motion where !entry.hasPrefix("start ") { print("MOTION \(entry)") }
    }
    do {
      try check.exercise(executable)
      if check.motion.contains(where: { $0.contains("clipped") || $0.contains("shifted") }) {
        throw DriveError.refused("layout or label fit failed")
      }
      if check.motion.contains("staticGrip") {
        guard check.events.contains(.solid), !check.events.contains(.glass),
          !check.events.contains(.cardKey), check.motion.contains("row name fits aligned"),
          check.motion.contains("card name fits aligned"),
          !check.conflict || check.motion.contains("card failure fits aligned")
        else { throw DriveError.refused("missing static card evidence") }
      }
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

  private func verifyFolder(_ folder: CGPoint, window: AXUIElement) throws {
    guard let main = World.mainWindow(pid: finder), CFEqual(main, window),
      (AX.get(window, kAXTitleAttribute) as String?) == root.lastPathComponent,
      AX.find(window, depth: 3, { AX.role($0) == kAXSheetRole }) == nil,
      let frame = AX.frame(window), frame.contains(folder), World.frontmost()?.pid == finder
    else { throw DriveError.refused("generated window inactive or blocked") }
    let owner = World.focusedPID()
    let shelfKey = owner == child.processIdentifier && motion.contains("shelfKey")
    try expect(shelfKey || owner == finder, "unexpected focus owner")
    let confirmed = try item([destination.lastPathComponent], in: window)
    guard confirmed == folder, World.topWindow(at: folder)?.pid == finder,
      let hit = AX.element(at: folder), AX.pid(hit) == finder,
      let target: AXUIElement = AX.get(hit, kAXWindowAttribute), CFEqual(target, window)
    else { throw DriveError.refused("folder not exposed in the generated Finder window") }
    print(
      focused(window, title: root.lastPathComponent)
        ? "OBSERVED Finder already focused" : "OBSERVED exposed Finder target before focus returned"
    )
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
    let fixed = catchAt != nil && motion.contains("staticGrip")
    if fixed {
      guard focused(window, title: root.lastPathComponent),
        let hit = AX.element(at: start), AX.pid(hit) == finder,
        let target: AXUIElement = AX.get(hit, kAXWindowAttribute), CFEqual(target, window)
      else { throw DriveError.refused("source not in the generated Finder window") }
    }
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
    if fixed {
      try wait("Finder did not initiate the source drag") { drag.changeCount != generation }
    }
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
      let before = Array(events.dropFirst(mark))
      if before.contains(.companion) { print("OBSERVED Companion before witness") }
      if before.contains(.offered) { print("OBSERVED offer before witness") }
      if card(544) != nil { print("OBSERVED well before witness") }
      try witness()
      _ = try waitUntil(2) { observed(.witness, since: mark) }
      let miss = Probe.missedPickup(Array(events.dropFirst(mark)), dragChanged: dragChanged)
      print("OBSERVED \(miss.rawValue)")
      throw DriveError.refused("no matching Finder offer on Companion page")
    }
    guard let row = card(544) else { throw DriveError.refused("lost well") }
    let fast = mode == .fast
    let release = CGPoint(x: row.minX + releaseX, y: row.midY)
    try input.drag(to: release, duration: fast ? 0.03 : 0.14)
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

  private var releaseX: CGFloat {
    guard let catchAt else { return 272 }
    return catchAt == 45 ? 15 : 506
  }

  private func quickCatch(_ window: AXUIElement, original: NSNumber, at milliseconds: Int) throws {
    try pickup(in: window, .stationary)
    guard let row = card(544) else { throw DriveError.refused("attached file missing") }
    let point = CGPoint(x: row.minX + releaseX, y: row.midY)
    let folder = try item([destination.lastPathComponent], in: window)
    try input.move(to: folder)
    try verifyFolder(folder, window: window)
    let beginning = events.count
    let trace = motion.count
    try input.mouseDown(at: folder)
    try input.hold(0.012)
    try input.mouseUp()
    let limit = ProcessInfo.processInfo.systemUptime + 3
    var origin: Double?
    while origin == nil && ProcessInfo.processInfo.systemUptime < limit {
      if let line = motion.dropFirst(trace).first(where: { $0.hasPrefix("start ") }) {
        origin = Double(line.dropFirst(6))
      } else {
        try pause(0.002)
      }
    }
    guard let origin else { throw DriveError.refused("no compact timing anchor") }
    try input.move(to: point, duration: 0.01)
    try wait("original release did not reach compact file") {
      guard let top = World.topWindow(at: point) else { return false }
      return top.pid == child.processIdentifier && top.bounds.width == 240
        && top.bounds.height == 52
    }
    let fixed = motion.contains("staticGrip")
    let mark = events.count
    let target = origin + Double(milliseconds) / 1000
    let remaining = target - ProcessInfo.processInfo.systemUptime
    if remaining > 0 { try input.hold(remaining) }
    try input.mouseDown(at: point)
    if !fixed { try input.hold(0.021) }
    try input.drag(to: CGPoint(x: point.x, y: point.y - 14), duration: 0.01)
    try cancelPickup(since: mark)
    let frame = try compact(since: beginning)
    let retry = CGPoint(x: frame.minX + (milliseconds == 45 ? 111 : 53), y: frame.midY)
    try expect(World.topWindow(at: retry)?.pid == child.processIdentifier, "retry obscured")
    try input.move(to: retry, duration: 0.01)
    let second = events.count
    try input.mouseDown(at: retry)
    try input.drag(to: CGPoint(x: retry.x, y: retry.y - 12), duration: 0.01)
    try cancelPickup(since: second)
    try checkFiles(original: original)
    let samples = motion.dropFirst(trace).compactMap(Probe.Timing.init)
    let progress = motion.dropFirst(trace).compactMap { line -> Int? in
      guard line.hasPrefix("remaining ") else { return nil }
      return Int(line.dropFirst(10))
    }
    let caught =
      Probe.Timing.caught(samples) && progress.count >= 2
      && progress[0] > progress[1] && progress[1] > 0
    print(caught ? "PASS caught visibly moving grip" : "OBSERVED moving grip not proven")
    print("PASS two actual rapid drags and cancellations without output")
    try expect(focused(window, title: root.lastPathComponent), "focus lost on rapid drag")
    try input.press("cmd+down")
    try wait("original folder click lost after quick drag") {
      focused(window, title: destination.lastPathComponent)
    }
    try expect(card(240) == frame, "compact card moved after cancellation")
    print("PASS rapid gesture preserved first Finder click and keyboard focus")
    try expect(World.topWindow(at: point)?.pid == child.processIdentifier, "press point lost")
    try input.move(to: point)
    let reattach = events.count
    try input.mouseDown(at: point)
    try input.press("opt+shift+space")
    try wait("shortcut did not restore held file") {
      observed(.restored, since: reattach) && card(544) != nil
    }
    try input.drag(to: CGPoint(x: point.x + 1, y: point.y), duration: 0.01)
    try wait("small post reattachment move not observed") {
      motion.dropFirst(trace).contains("belowThreshold") || observed(.dragOut, since: reattach)
    }
    try expect(!observed(.dragOut, since: reattach), "window movement started a drag")
    let dragMark = events.count
    try input.drag(to: CGPoint(x: point.x + 12, y: point.y), duration: 0.01)
    try cancelPickup(since: dragMark)
    try checkFiles(original: original)
    print("PASS press across reattachment and cancellation")
    if !motionControl && motion.contains("staticGrip") {
      try expect(
        Probe.Timing.stationary(samples, fixed: true) && progress.prefix(2).elementsEqual([0, 0]),
        "fixed grip pickup not verified")
      print("PASS stationary grip during rapid pickup")
    } else if !motionControl && motion.contains("reduceMotion") {
      try expect(
        Probe.Timing.stationary(samples) && progress.prefix(2).elementsEqual([0, 0]),
        "reduced motion pickup not verified")
      print("PASS static grip with reduced motion during rapid pickup")
    } else {
      try expect(caught, "gesture did not prove motion overlap")
    }
  }

  private func cancelPickup(since mark: Int) throws {
    try wait("actual pickup did not start") { observed(.dragOut, since: mark) }
    try input.press("esc")
    try input.mouseUp()
    try wait("rapid cancellation failed") { observed(.cancelled, since: mark) }
    try expect(
      Array(events.dropFirst(mark)) == [.dragOut, .dragEnd, .cancelled],
      "unexpected write on rapid cancel")
  }

  private func checkIdle(_ window: AXUIElement, original: NSNumber, kind: String) throws {
    try expect(focused(window, title: root.lastPathComponent), "generated folder not active")
    if kind == "held" {
      let start = try item(["Cover", "Cover.png"], in: window)
      try input.move(to: start)
      try expect(
        start == (try item(["Cover", "Cover.png"], in: window)), "source moved before mouse down")
      try input.mouseDown(at: start)
      try input.hold(0.2)
      try input.drag(to: CGPoint(x: start.x + 30, y: start.y))
      try input.hold(0.2)
    }
    try input.press("opt+shift+space")
    try wait("unmodified shelf did not open") { shelf != nil }
    if kind == "held" {
      guard let shelf else { throw DriveError.refused("release lost shelf") }
      try input.drag(to: CGPoint(x: shelf.midX, y: shelf.midY))
      try wait("unmodified tray did not appear") { card(544) != nil }
      guard let row = card(544) else { throw DriveError.refused("release lost well") }
      try input.drag(to: CGPoint(x: row.midX, y: row.midY), duration: 0.14)
      try input.mouseUp()
      try wait("release did not show the file name") { fileLabel() }
    }
    try input.press("esc")
    try wait("release window still shown") {
      shelf == nil && card(544) == nil && card(240) == nil
        && focused(window, title: root.lastPathComponent)
    }
    let usage = try Idle.measure(pid: child.processIdentifier, seconds: 60)
    try expect(shelf == nil && card(544) == nil && card(240) == nil, "release window reopened")
    guard let cpu = usage["cpu_percent"] as? Double,
      let interrupts = usage["interrupt_wakeups_per_s"] as? Double,
      let package = usage["package_idle_wakeups_per_s"] as? Double,
      let footprint = usage["footprint_mb"] as? Double,
      let duration = usage["seconds"] as? Double, duration >= 59
    else { throw DriveError.refused("invalid idle sample") }
    print(
      "IDLE \(kind) seconds \(duration) cpu \(cpu) interrupts \(interrupts) package \(package) mb \(footprint)"
    )
    try checkFiles(original: original)
    if kind == "held" {
      try input.press("opt+shift+space")
      try wait("reference not held through idle") { card(544) != nil && fileLabel() }
      try input.press("esc")
      try wait("release still visible") { shelf == nil && card(544) == nil }
      print("PASS unobserved release kept the reference across hidden idle")
    }
    try expect(usage["ok"] as? Bool == true, "idle exceeded the application limits")
  }

  private func fileLabel() -> Bool {
    AX.find(AXUIElementCreateApplication(child.processIdentifier), depth: 12) {
      AX.role($0) == kAXStaticTextRole && (AX.get($0, kAXValueAttribute) as String?) == "Cover.png"
    } != nil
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
    child.arguments = ["-AppleLanguages", catchAt == 105 ? "(en)" : "(pt-BR)"]
    if motionControl { child.arguments?.append("--motion-control") }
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
    if idle != nil {
      try wait("release app did not reach Dock") {
        World.dockItem(
          executable.deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()) != nil
      }
    } else {
      try wait("localized launch failed") {
        events.contains(catchAt == 105 ? .english : .portuguese) && events.contains(.ready)
      }
    }
    try expect(NSWorkspace.shared.open(root), "generated folder could not open")
    try wait("proof did not open its own Finder window") {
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
    if let idle {
      try checkIdle(window, original: original, kind: idle)
      return
    }
    if let catchAt {
      try quickCatch(window, original: original, at: catchAt)
      return
    }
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
