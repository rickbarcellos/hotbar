import CoreText
import Foundation

// Run: swiftc Tools/Wordmark/wordmark.swift -o /tmp/wordmark && /tmp/wordmark site/public/email/geist.woff2
// Prints the "hotbar" wordmark (Geist 600, -0.045em tracking, DESIGN.md) as a compact path string at a 60 pt size,
// y down, origin at the line's top-left: Geist's ascender sits at y 0.
let data = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])) as CFData
guard let descriptor = (CTFontManagerCreateFontDescriptorsFromData(data) as? [CTFontDescriptor])?.first else { exit(1) }
let size: CGFloat = 60
let weighted = CTFontDescriptorCreateCopyWithVariation(descriptor, 2003265652 as CFNumber, 600)
let font = CTFontCreateWithFontDescriptor(weighted, size, nil)
let text = NSAttributedString(string: "hotbar", attributes: [kCTFontAttributeName as NSAttributedString.Key: font,
                                                            kCTKernAttributeName as NSAttributedString.Key: -0.045 * size])
let line = CTLineCreateWithAttributedString(text)
let ascent = CTFontGetAscent(font)
var out: [String] = []
func f(_ v: CGFloat) -> String { String(format: "%.2f", v) }
func pt(_ p: CGPoint, _ dx: CGFloat) -> String { "\(f(p.x + dx)) \(f(ascent - p.y))" }
var maxX: CGFloat = 0
for run in CTLineGetGlyphRuns(line) as! [CTRun] {
    let count = CTRunGetGlyphCount(run)
    var glyphs = [CGGlyph](repeating: 0, count: count)
    var positions = [CGPoint](repeating: .zero, count: count)
    CTRunGetGlyphs(run, CFRange(location: 0, length: count), &glyphs)
    CTRunGetPositions(run, CFRange(location: 0, length: count), &positions)
    for (glyph, position) in zip(glyphs, positions) {
        guard let path = CTFontCreatePathForGlyph(font, glyph, nil) else { continue }
        maxX = max(maxX, position.x + path.boundingBox.maxX)
        path.applyWithBlock { element in
            let e = element.pointee
            let dx = position.x
            switch e.type {
            case .moveToPoint: out.append("M \(pt(e.points[0], dx))")
            case .addLineToPoint: out.append("L \(pt(e.points[0], dx))")
            case .addQuadCurveToPoint: out.append("Q \(pt(e.points[0], dx)) \(pt(e.points[1], dx))")
            case .addCurveToPoint: out.append("C \(pt(e.points[0], dx)) \(pt(e.points[1], dx)) \(pt(e.points[2], dx))")
            case .closeSubpath: out.append("Z")
            @unknown default: break
            }
        }
    }
}
print("// width \(f(maxX)) height \(f(ascent + CTFontGetDescent(font)))")
print(out.joined(separator: " "))
