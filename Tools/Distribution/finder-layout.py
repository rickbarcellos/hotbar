from pathlib import Path
import sys


volume = Path(sys.argv[1])
art = (volume / ".background.tiff").stat()
layout = Path(__file__).with_name("FinderLayout").read_bytes()
mac_epoch = 2082844800
for placeholder, value, count in [
    (0xAFBFCFDF, int(volume.stat().st_birthtime) + mac_epoch, 2),
    (0xAEBECEDE, int(art.st_birthtime) + mac_epoch, 2),
    (0xACBCCCDC, art.st_ino, 1),
]:
    marker = placeholder.to_bytes(4, "big")
    if layout.count(marker) != count:
        sys.exit("Unexpected Finder background alias")
    layout = layout.replace(marker, value.to_bytes(4, "big"))
sys.stdout.buffer.write(layout)
