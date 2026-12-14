import os
from pathlib import Path
import shutil
import sys
import tempfile

tool = Path(__file__).resolve().parent
repo = tool.parents[1]
work = Path(tempfile.mkdtemp(prefix="TrayProof-", dir=sys.argv[1]))
app = work / "Hotbar"
for name in ("Hotbar", "Hotbar.xcodeproj", "HotbarCore"):
    shutil.copytree(repo / name, work / name, ignore=shutil.ignore_patterns(".build", ".swiftpm", "xcuserdata"))
for source in [*tool.glob("Sources/TrayHandoff/*.swift"), *tool.glob("Mac/*.swift")]:
    shutil.copyfile(source, app / source.name)

translations = {
    "Drop in Tray": "Solte aqui", "Clear": "Limpar", "Drag to copy": "Arraste para copiar",
    "Hide": "Ocultar", "Copying…": "Copiando…", "Check folder": "Veja a pasta",
}
for locale in ("en", "pt-BR"):
    strings = app / f"{locale}.lproj" / "Localizable.strings"
    before = strings.read_text()
    with strings.open("a") as target:
        for key, value in translations.items():
            if f'"{key}" =' in before:
                raise SystemExit("Review existing tray translation")
            target.write(f'"{key}" = "{key if locale == "en" else value}";\n')

if sys.argv[2:] == ["--hosted"]:
    drive = work / "HotbarDrive"
    shutil.copytree(repo / "Tools/HotbarDrive", drive, ignore=shutil.ignore_patterns(".build", ".swiftpm"))
    cli = drive / "Sources/hotbar-drive"
    shutil.copyfile(tool / "Hosted/FinderCheck.swift", cli / "FinderCheck.swift")
    shutil.copyfile(app / "Probe.swift", cli / "Probe.swift")
    entry = cli / "main.swift"
    marker = '    case "doctor":'
    if entry.read_text().count(marker) != 1:
        raise SystemExit("Review the isolated driver command")
    entry.write_text(entry.read_text().replace(marker, '    case "tray-finder":\n        try FinderCheck.run(options)\n' + marker))


def hook(name, before, after):
    path = app / (name + ".swift")
    text = path.read_text()
    if text.count(before) != 1:
        raise SystemExit(f"Review the tray proof hook in {name} before building")
    path.write_text(text.replace(before, after))


hook("ShelfDragging", "            let apps = Self.apps(on: info.draggingPasteboard)",
     """            if (NSApp.delegate as? TrayProof)?.offer(info) == true { return [] }
            let apps = Self.apps(on: info.draggingPasteboard)""")
hook("ShelfView", "override func draggingEnded(_ sender: any NSDraggingInfo) { dragEnded() }",
     """override func draggingEnded(_ sender: any NSDraggingInfo) {
        (NSApp.delegate as? TrayProof)?.ended(sender.draggingSequenceNumber)
        dragEnded()
    }""")
hook("ShelfController", "    private func recheckPointer() {", "    func recheckPointer() {")
hook("ShelfController", "        let inside = panel.frame.contains(NSEvent.mouseLocation)",
     """        let inside = panel.frame.contains(NSEvent.mouseLocation)
            || (NSApp.delegate as? TrayProof)?.holdingPointer == true""")
hook("ShelfController", "        dismiss(.pointerLeft)",
     """        if (NSApp.delegate as? TrayProof)?.holdingPointer == true { return }
        dismiss(.pointerLeft)""")
print(os.fspath(work))
