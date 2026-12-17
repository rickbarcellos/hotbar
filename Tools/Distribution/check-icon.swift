import AppKit

let app = CommandLine.arguments[1]
let finderImage = NSWorkspace.shared.icon(forFile: app)
let size = 128
let rect = NSRect(x: 0, y: 0, width: size, height: size)
let image = NSImage(size: rect.size, flipped: false) { bounds in
    finderImage.draw(in: bounds)
    return true
}
guard let data = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: data) else { exit(1) }
var yellow = 0
var violet = 0
for y in 0..<bitmap.pixelsHigh {
    for x in 0..<bitmap.pixelsWide {
        guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), color.alphaComponent > 0.8 else { continue }
        if color.redComponent > 0.8 && color.greenComponent > 0.62 && color.blueComponent < 0.5 { yellow += 1 }
        if color.blueComponent > 0.7 && color.greenComponent < 0.45 && color.redComponent < 0.75 { violet += 1 }
    }
}
let pixels = bitmap.pixelsHigh * bitmap.pixelsWide
guard yellow > pixels / 20, violet > pixels / 200 else { exit(1) }
