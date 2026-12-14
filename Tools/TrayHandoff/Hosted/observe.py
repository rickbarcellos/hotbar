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
observe(cli / "main.swift", '    case "doctor":', '    case "tray-finder":\n        try FinderCheck.run(options)')
sample = (tool / "Sources/TrayHandoff/Fixture.swift").read_text()
sample = sample[sample.index("  static let png ="):sample.index("  let root:")]
(cli / "Sample.swift").write_text("import Foundation\n\nenum Sample {\n" + sample + "}\n")

observe(app / "AppDelegate.swift", "        hotKeys.reconcile(shelf.library)", """
        if hotbarText("Hide") == "Ocultar" { Probe.portuguese.send() }
        Probe.ready.send()""", after=True)

controller = app / "ShelfController.swift"
observe(controller, "        fileTray?.showRow()", "        if fileTray?.filename != nil { Probe.restored.send() }", after=True)
file = app / "FileTray.swift"
observe(file, "        item = .offer(sequence, url)", """
        if shelf.lastPageIndex == 1 { Probe.companion.send() }
        Probe.offered.send()""", after=True)
observe(file, "        item = .checking(id, url)", "        Probe.waiting.send()", after=True)
observe(file, "            item = file.map { .held($0, retry: false) } ?? .unavailable(url)",
        "            (file == nil ? Probe.invalidated : Probe.held).send()", after=True)
observe(file, "        panel.orderOut(nil)", "        if filename != nil { Probe.hiddenHeld.send() }")
observe(file, "        item = .exporting(promise)", "        Probe.dragOut.send()", after=True)
observe(file, "        transfer.finish(copy: copy)", "        Probe.dragEnd.send()")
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
        let expected = file.url.deletingLastPathComponent().appendingPathComponent("Deliverables")
            .appendingPathComponent(file.url.lastPathComponent)
        if url.resolvingSymlinksInPath().path != expected.resolvingSymlinksInPath().path {
            if url.lastPathComponent == file.url.lastPathComponent { Probe.targetName.send() }
            if url.deletingLastPathComponent().path == expected.deletingLastPathComponent().path {
                Probe.targetSameFolder.send()
            }
            Probe.offTarget.send()
        }
        (early ? Probe.requestBeforeEnd : Probe.requestAfterEnd).send()""")
observe(file, "        handler(ok ? nil : TrayFile.Failure.refused)", "        (ok ? Probe.replied : Probe.refused).send()", after=True)
view = app / "FileTrayView.swift"
observe(view, "        updateMaterial()", """
        if window?.isKeyWindow == true { Probe.cardKey.send() }
        if compact && grip.isHidden && hide.title == hotbarText("Hide") && hide.isEnabled {
            if glass != nil { Probe.glass.send() }
            else if NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency { Probe.solid.send() }
        }""", after=True)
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
