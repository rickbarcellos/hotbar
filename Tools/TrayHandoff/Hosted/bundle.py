import pathlib
import plistlib
import subprocess
import sys


def read(path):
    return plistlib.loads(subprocess.check_output(["plutil", "-convert", "binary1", "-o", "-", path]))


contents = pathlib.Path(sys.argv[1]) / "Contents"
info = read(contents / "Info.plist")
expected = {
    "CFBundleIdentifier": "app.hotbar.Hotbar",
    "CFBundleVersion": "4",
    "CFBundleShortVersionString": "0.1.0",
    "CFBundleDevelopmentRegion": "en",
    "LSMinimumSystemVersion": "26.0",
}
if any(info.get(key) != value for key, value in expected.items()) or "SUFeedURL" in info:
    sys.exit(1)
en, pt = [read(contents / "Resources" / (code + ".lproj") / "Localizable.strings") for code in ("en", "pt-BR")]
if len(en) != 251 or en.keys() != pt.keys() or not all(value.strip() for value in [*en.values(), *pt.values()]):
    sys.exit(1)
if any(en[key].count("%@") != pt[key].count("%@") for key in en):
    sys.exit(1)
translations = {
    "Get started": "Começar", "Add page": "Adicionar página", "Page for %@": "Página de %@",
    "Check folder": "Veja a pasta", "Checking…": "Verificando…", "Clear": "Limpar",
    "Copying…": "Copiando…", "Couldn't copy": "Falha na cópia", "Drag to copy": "Arraste para copiar",
    "Drag to move": "Arraste para mover", "Drop in Tray": "Solte aqui", "File Tray": "Bandeja de arquivos",
    "Hide": "Ocultar", "Unavailable": "Indisponível",
}
if any(en.get(key) != key or pt.get(key) != value for key, value in translations.items()):
    sys.exit(1)
