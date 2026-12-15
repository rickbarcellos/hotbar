from pathlib import Path
import shutil
import sys

tool = Path(__file__).resolve().parents[1]
product, prepared = map(Path, sys.argv[1:])
app = prepared / "Hotbar"
if app.exists():
    raise SystemExit("A fresh checkout is required")
for name in ("Hotbar", "Hotbar.xcodeproj", "HotbarCore", "Tools/HotbarDrive"):
    source = product / name
    shutil.copytree(source, prepared / source.name, ignore=shutil.ignore_patterns(".build", ".swiftpm", "xcuserdata"))


def observe(path, marker, line, after=False):
    source = path.read_text()
    if source.count(marker) != 1:
        raise SystemExit(f"Review the observation point in {path.name}")
    replacement = marker + "\n" + line if after else line + "\n" + marker
    path.write_text(source.replace(marker, replacement))


cli = prepared / "HotbarDrive/Sources/hotbar-drive"
for directory in (cli, app):
    shutil.copyfile(tool / "Sources/TrayHandoff/Probe.swift", directory / "Probe.swift")
shutil.copyfile(tool / "Hosted/FinderCheck.swift", cli / "FinderCheck.swift")
shutil.copyfile(tool / "Hosted/DragWitness.swift", app / "DragWitness.swift")
shutil.copyfile(tool / "Hosted/MotionCheck.swift", app / "MotionCheck.swift")
observe(cli / "main.swift", '    case "doctor":', '    case "tray-finder":\n        try FinderCheck.run(options)')
sample = (tool / "Sources/TrayHandoff/Fixture.swift").read_text()
sample = sample[sample.index("  static let png ="):sample.index("  let root:")]
(cli / "Sample.swift").write_text("import Foundation\n\nenum Sample {\n" + sample + "}\n")

observe(app / "AppDelegate.swift", "        hotKeys.reconcile(shelf.library)", """
        if hotbarText("Hide") == "Ocultar" { Probe.portuguese.send() }
        if hotbarText("Hide") == "Hide" { Probe.english.send() }
        MotionCheck.write(MotionCheck.control ? "positiveControl" : "systemPreference")
        MotionCheck.write(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? "reduceMotion" : "motionEnabled")
        MotionCheck.write(NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency ? "reduceTransparency" : "transparencyEnabled")
        Probe.ready.send()""", after=True)

controller = app / "ShelfController.swift"
observe(controller, "        fileTray?.showRow()", "        DragWitness.show(above: panel)", after=True)
observe(controller, "        fileTray?.showRow()", '        if panel.isKeyWindow { MotionCheck.write("shelfKey") }', after=True)
observe(controller, "        panel.orderOut(nil)\n        endSession()", "        DragWitness.panel.orderOut(nil)")
observe(controller, "        fileTray?.showRow()", "        if fileTray?.filename != nil { Probe.restored.send() }", after=True)
drag = app / "ShelfDragging.swift"
observe(drag, "    func dragEntered(_ info: NSDraggingInfo) -> NSDragOperation {", """
        Probe.gridEntered.send()
        if drag != nil { Probe.gridBusy.send() }""", after=True)
observe(drag, "                    onEvent?(.fileOffer(url, sequence: info.draggingSequenceNumber))",
        """                } else {
                    Probe.unsupported.send()
                    DragWitness.inspect(info)""", after=True)
observe(drag, "            drag = ShelfDragState(source: .outside(apps), sequence: info.draggingSequenceNumber)",
        "            Probe.appRoute.send()")
file = app / "FileTray.swift"
observe(file, "        guard filename == nil, shelf.state.isShown else { return }", """
        Probe.candidate.send()
        if filename != nil { Probe.gateOccupied.send() }
        if !shelf.state.isShown { Probe.gateClosed.send() }""")
observe(file, "        item = .offer(sequence, url)", "        Probe.gateOpen.send()")
observe(file, "        item = .offer(sequence, url)", """
        if shelf.lastPageIndex == 1 { Probe.companion.send() }
        Probe.offered.send()""", after=True)
observe(file, "        item = .checking(id, url)", "        Probe.waiting.send()", after=True)
observe(file, "            item = file.map { .held($0, retry: false) } ?? .unavailable(url)",
        "            (file == nil ? Probe.invalidated : Probe.held).send()", after=True)
observe(file, "        panel.orderOut(nil)", "        if filename != nil { Probe.hiddenHeld.send() }")
observe(file, "        item = .exporting(promise)", "        Probe.dragOut.send()", after=True)
observe(file, "        transfer.finish(copy: copy)", "        Probe.dragEnd.send()")
observe(file, "        case .dragging, .accepted, .writing, .written: return\n        }", """
        if transfer.state == .copied && filename == nil { Probe.resetAfterCopy.send() }
        if transfer.state == .failed && canDrag { Probe.stillAvailable.send() }""", after=True)
observe(file, "        if copy {", "            Probe.accepted.send()", after=True)
observe(file, "        switch transfer.state {", """
        switch transfer.state {
        case .cancelled: Probe.cancelled.send()
        case .failed: Probe.failed.send()
        case .unconfirmed: Probe.unconfirmed.send()
        case .copied: Probe.verified.send()
        default: break
        }""")
observe(file, "        var receipt: TrayFile.Receipt?", """
        let early = transfer.state == .dragging
        if Thread.isMainThread { Probe.mainThread.send() }
        let base = file.url.deletingLastPathComponent()
        let folder = url.deletingLastPathComponent().resolvingSymlinksInPath().path
        let first = folder == base.appendingPathComponent("Deliverables").resolvingSymlinksInPath().path
        let second = folder == base.appendingPathComponent("Archive").resolvingSymlinksInPath().path
        if first { Probe.firstFolder.send() }
        if second { Probe.secondFolder.send() }
        if (!first && !second) || url.lastPathComponent != file.url.lastPathComponent {
            if url.lastPathComponent == file.url.lastPathComponent { Probe.targetName.send() }
            if first || second { Probe.targetSameFolder.send() }
            Probe.offTarget.send()
        }
        (early ? Probe.requestBeforeEnd : Probe.requestAfterEnd).send()""")
observe(file, "        handler(ok ? nil : TrayFile.Failure.refused)", "        (ok ? Probe.replied : Probe.refused).send()", after=True)
view = app / "FileTrayView.swift"
if "grip.isHidden = !compact" in view.read_text():
    if "NSGlassEffectView" in view.read_text() or "dragGrip" in view.read_text():
        raise SystemExit("Review the static material and grip")
    observe(app / "AppDelegate.swift", "        Probe.ready.send()", """
        MotionCheck.fixed = true
        MotionCheck.write("staticGrip")""")
    observe(view, "        grip.isHidden = !compact", """
        if window?.isKeyWindow == true { Probe.cardKey.send() }
        if compact && grip.isHidden {
            MotionCheck.begin()
            if face.superview === self && face.appearance?.name == .darkAqua
                && hide.title == hotbarText("Hide") && hide.isEnabled { Probe.solid.send() }
        }""")
else:
    observe(view, "\n        updateMaterial()", """
        if window?.isKeyWindow == true { Probe.cardKey.send() }
        if compact && grip.isHidden && hide.title == hotbarText("Hide") && hide.isEnabled {
            if glass != nil { Probe.glass.send() }
            else if NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency { Probe.solid.send() }
        }""", after=True)
    preference = "guard visible, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {"
    if view.read_text().count(preference) != 1:
        raise SystemExit("Review the grip preference input")
    view.write_text(view.read_text().replace(preference, "guard visible, !MotionCheck.reduceGrip else {"))
    observe(view, "        guard visible, !MotionCheck.reduceGrip else {",
            "        if entering && MotionCheck.reduceGrip { MotionCheck.begin() }")
    observe(view, '        layer?.add(reveal, forKey: "dragGrip")', '        MotionCheck.begin()', after=True)
observe(view, "        updatePromptColor()\n        needsDisplay = true\n    }", """
        MotionCheck.layout(compact: compact, icon: icon, label: label, hint: hint, hide: hide,
                           clear: clear, status: status)""")
observe(view, "        } else if tray.canPress, let window {",
        '            MotionCheck.record("press", grip: grip, event: event)', after=True)
observe(view, "        guard let press, let window, session == nil, tray.canDrag,", """
        if let press, let window, !tray.compact, tray.canDrag,
           press.lift(at: point, screenPoint: window.convertPoint(toScreen: event.locationInWindow),
                      threshold: ShelfView.dragThreshold) == nil {
            MotionCheck.write("belowThreshold")
        }""")
observe(view, "        session = beginDraggingSession(with: [item], event: event, source: self)",
        '        MotionCheck.record("lift", grip: grip, event: event)')
core = prepared / "HotbarCore/Sources/HotbarCore/TrayFile.swift"
lines = core.read_text().splitlines(keepends=True)
for index, line in enumerate(lines):
    if "throw Failure." in line:
        record = f'FileHandle.standardOutput.write(Data("reject {index+1}\\n".utf8)); '
        lines[index] = line.replace("throw Failure.", record + "throw Failure.")
core.write_text("".join(lines))
observe(core, "        if try Self.status(output).st_gid != info.st_gid {",
        '            FileHandle.standardOutput.write(Data("different inherited group\\n".utf8))', after=True)
observe(view, "            guard targeted != oldValue else { return }", "            if targeted { Probe.target.send() }", after=True)
