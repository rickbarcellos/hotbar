import AppKit
import HotbarCore
import SwiftUI

/// Paper's Onboarding tokens (PaA): label colours on the near-black window and the accent blue the Recommended tag shares.
enum OnboardingStyle {
    static let window = Color(red: 0x1E / 255, green: 0x1E / 255, blue: 0x1E / 255)
    static let label = Color.white.opacity(0.95)
    static let secondary = Color.white.opacity(0.76)
    static let tertiary = Color.white.opacity(0.4)
    static let grey300 = SettingsStyle.grey300
    static let grey400 = SettingsStyle.grey400
    static let field = Color.white.opacity(0.043)
    static let fillHover = Color.white.opacity(0.06)
    /// The accent lifted a fifth toward white, as Paper's #409CFF over the blue accent.
    static let accentText = Color(nsColor: NSColor.controlAccentColor.highlight(withLevel: 0.2) ?? .controlAccentColor)
    static let warning = SettingsStyle.warning
    static let success = Color(red: 0x30 / 255, green: 0xD1 / 255, blue: 0x58 / 255)
    static let recording = Color(red: 1, green: 0x45 / 255, blue: 0x3A / 255)
    static let primaryButton = Color(red: 0xF5 / 255, green: 0xF5 / 255, blue: 0xF7 / 255)
    static let primaryText = Color(red: 0x16 / 255, green: 0x16 / 255, blue: 0x16 / 255)
}

/// The tag beside a recommended option, in the system accent: tagged, never preselected.
struct RecommendedTag: View {
    /// White on a picked accent segment, where the accent tag would vanish.
    var onAccent = false

    var body: some View {
        Text("Recommended")
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(onAccent ? Color.white : OnboardingStyle.accentText)
            .padding(.horizontal, 6)
            .frame(height: 18)
            .background(RoundedRectangle(cornerRadius: 5).fill(onAccent ? Color.white.opacity(0.2) : Color.accentColor.opacity(0.2)))
            .fixedSize()
            .accessibilityLabel("Recommended")
    }
}

/// A shortcut as Paper's key caps: one cap per modifier, then the key.
struct KeyCaps: View {
    let shortcut: Shortcut
    var spacing: CGFloat = 4

    var body: some View {
        HStack(spacing: spacing) {
            ForEach(Array(shortcut.caps.enumerated()), id: \.offset) { _, cap in
                Text(cap)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(OnboardingStyle.label)
                    .padding(.horizontal, 7)
                    .frame(minWidth: 26, minHeight: 26)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.1))
                        .shadow(color: .black.opacity(0.5), radius: 0, y: 1))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(shortcut.localizedDisplay)
    }
}

/// The footer's pills: white for the step's main action, grey for Back, bare text for Skip. A step still waiting for
/// a pick shows its main action as a dark pill with dim text (Paper 2h A).
struct PillButtonStyle: ButtonStyle {
    enum Kind { case primary, secondary, plain }
    let kind: Kind
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: kind == .plain ? .regular : .semibold))
            .foregroundStyle(foreground)
            .padding(.horizontal, kind == .plain ? 12 : 18)
            .frame(height: 32)
            .background(Capsule().fill(fill))
            .opacity(enabled ? (configuration.isPressed ? 0.8 : 1) : kind == .primary ? 1 : 0.35)
            .contentShape(Capsule())
    }

    private var foreground: Color {
        switch kind {
        case .primary: enabled ? OnboardingStyle.primaryText : Color.white.opacity(0.4)
        case .secondary: OnboardingStyle.label
        case .plain: OnboardingStyle.grey300
        }
    }

    private var fill: Color {
        switch kind {
        case .primary: enabled ? OnboardingStyle.primaryButton : Color.white.opacity(0.08)
        case .secondary: Color.white.opacity(0.12)
        case .plain: .clear
        }
    }
}

/// The step dots: the current one a 18 pt bar.
struct StepDots: View {
    let step: OnboardingStep

    var body: some View {
        let dot = step.dot
        HStack(spacing: 6) {
            ForEach(0..<dot.count, id: \.self) { index in
                Capsule()
                    .fill(index == dot.index ? OnboardingStyle.label : Color.white.opacity(0.2))
                    .frame(width: index == dot.index ? 18 : 6, height: 6)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(hotbarText("Step %@ of %@", String(dot.index + 1), String(dot.count)))
    }
}

/// Paper's wash behind Welcome, Icon and Done: seven soft ellipses in the colourway's four card colours, the darkest
/// low on the left and the lightest low on the right, with fainter ones across the top.
struct Wash: View {
    let colorway: Colorway

    private struct Blob {
        let card: Int
        let opacity: Double
        let radius: CGSize
        let centre: UnitPoint
    }

    private static let blobs: [Blob] = [
        Blob(card: 3, opacity: 0.85, radius: CGSize(width: 0.6, height: 0.55), centre: UnitPoint(x: 0.06, y: 1.04)),
        Blob(card: 2, opacity: 0.8, radius: CGSize(width: 0.5, height: 0.5), centre: UnitPoint(x: 0.36, y: 1.12)),
        Blob(card: 1, opacity: 0.78, radius: CGSize(width: 0.48, height: 0.5), centre: UnitPoint(x: 0.7, y: 1.1)),
        Blob(card: 0, opacity: 0.78, radius: CGSize(width: 0.42, height: 0.44), centre: UnitPoint(x: 1.02, y: 1)),
        Blob(card: 3, opacity: 0.42, radius: CGSize(width: 0.75, height: 0.65), centre: UnitPoint(x: 0, y: 0)),
        Blob(card: 2, opacity: 0.34, radius: CGSize(width: 0.7, height: 0.6), centre: UnitPoint(x: 1, y: 0)),
        Blob(card: 1, opacity: 0.16, radius: CGSize(width: 0.6, height: 0.5), centre: UnitPoint(x: 0.55, y: 0.45)),
    ]

    var body: some View {
        let cards = IconColorway.palette(colorway).cards.map { Color(nsColor: $0) }
        GeometryReader { geometry in
            let size = geometry.size
            ZStack(alignment: .topLeading) {
                ForEach(Array(Self.blobs.enumerated()).reversed(), id: \.offset) { _, blob in
                    let width = blob.radius.width * size.width * 2, height = blob.radius.height * size.height * 2
                    EllipticalGradient(colors: [cards[blob.card].opacity(blob.opacity), cards[blob.card].opacity(0)],
                                       center: .center, startRadiusFraction: 0, endRadiusFraction: 0.5)
                        .frame(width: width, height: height)
                        .offset(x: blob.centre.x * size.width - width / 2, y: blob.centre.y * size.height - height / 2)
                }
            }
        }
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The colourway's icon tile, as the Dock shows it.
struct ColorwayIcon: View {
    let colorway: Colorway
    let size: CGFloat

    var body: some View {
        Image(nsImage: IconColorway.image(colorway, size: size))
            .shadow(color: .black.opacity(0.45), radius: 1, y: 1)
            .accessibilityHidden(true)
    }
}

/// "hotbar" in Geist SemiBold at 60 pt with −0.045 em tracking (DESIGN.md), as outlines so the app ships no font.
/// Tools/Wordmark/wordmark.swift prints the path from the site's Geist.
nonisolated struct Wordmark: Shape {
    static let size = CGSize(width: 176, height: 64)

    private static let commands = "M 4.22 60.30 L 4.22 17.70 L 11.90 17.70 L 11.90 35.59 L 10.92 35.57 Q 11.42 32.81 12.85 31.04 Q 14.28 29.28 16.39 28.41 Q 18.50 27.54 21.02 27.54 Q 24.56 27.54 26.97 29.08 Q 29.38 30.62 30.61 33.38 Q 31.84 36.13 31.84 39.70 L 31.84 60.30 L 24.16 60.30 L 24.16 41.59 Q 24.16 37.67 22.85 35.72 Q 21.55 33.78 18.70 33.78 Q 15.58 33.78 13.74 35.81 Q 11.90 37.84 11.90 41.77 L 11.90 60.30 Z M 50.70 61.02 Q 45.96 61.02 42.41 58.96 Q 38.86 56.89 36.90 53.12 Q 34.94 49.34 34.94 44.28 Q 34.94 39.18 36.90 35.44 Q 38.86 31.69 42.41 29.62 Q 45.96 27.54 50.70 27.54 Q 55.44 27.54 58.97 29.62 Q 62.51 31.69 64.46 35.44 Q 66.42 39.18 66.42 44.28 Q 66.42 49.34 64.46 53.12 Q 62.51 56.89 58.97 58.96 Q 55.44 61.02 50.70 61.02 Z M 50.70 54.80 Q 54.41 54.80 56.44 52.03 Q 58.48 49.25 58.48 44.28 Q 58.48 39.34 56.44 36.55 Q 54.41 33.76 50.70 33.76 Q 46.99 33.76 44.94 36.55 Q 42.89 39.34 42.89 44.28 Q 42.89 49.25 44.94 52.03 Q 46.99 54.80 50.70 54.80 Z M 81.43 60.30 Q 76.66 60.30 74.41 58.09 Q 72.16 55.88 72.16 51.13 L 72.16 20.75 L 79.84 20.75 L 79.84 50.39 Q 79.84 52.64 80.81 53.50 Q 81.78 54.35 83.78 54.35 L 88.30 54.35 L 88.30 60.30 Z M 67.14 34.21 L 67.14 28.26 L 88.30 28.26 L 88.30 34.21 Z M 108.00 61.02 Q 104.65 61.02 102.14 59.57 Q 99.64 58.13 98.26 55.55 L 98.08 60.30 L 90.80 60.30 L 90.80 17.70 L 98.48 17.70 L 98.48 32.80 Q 99.76 30.62 102.23 29.08 Q 104.70 27.54 108.00 27.54 Q 112.13 27.54 115.15 29.60 Q 118.18 31.67 119.83 35.42 Q 121.49 39.18 121.49 44.28 Q 121.49 49.38 119.83 53.14 Q 118.18 56.89 115.15 58.96 Q 112.13 61.02 108.00 61.02 Z M 106.24 54.80 Q 109.56 54.80 111.55 52.01 Q 113.54 49.21 113.54 44.28 Q 113.54 39.31 111.58 36.53 Q 109.61 33.76 106.31 33.76 Q 103.85 33.76 102.08 35.00 Q 100.32 36.24 99.40 38.59 Q 98.48 40.94 98.48 44.28 Q 98.48 47.52 99.40 49.89 Q 100.32 52.26 102.07 53.53 Q 103.81 54.80 106.24 54.80 Z M 134.52 61.02 Q 129.53 61.02 126.46 58.72 Q 123.40 56.41 123.40 52.28 Q 123.40 48.11 125.98 45.78 Q 128.56 43.45 133.80 42.42 L 144.46 40.34 Q 144.46 36.92 142.89 35.21 Q 141.32 33.49 138.29 33.49 Q 135.49 33.49 133.90 34.77 Q 132.30 36.05 131.75 38.47 L 123.94 38.08 Q 124.86 33.02 128.59 30.28 Q 132.31 27.54 138.29 27.54 Q 145.13 27.54 148.63 30.98 Q 152.14 34.42 152.14 40.84 L 152.14 52.51 Q 152.14 53.78 152.57 54.25 Q 153.01 54.71 153.91 54.71 L 154.93 54.71 L 154.93 60.30 Q 154.57 60.41 153.77 60.49 Q 152.96 60.56 152.15 60.56 Q 150.16 60.56 148.60 59.91 Q 147.05 59.26 146.18 57.69 Q 145.32 56.12 145.32 53.36 L 146.02 53.82 Q 145.50 55.93 143.93 57.57 Q 142.36 59.21 139.94 60.11 Q 137.53 61.02 134.52 61.02 Z M 136.10 55.43 Q 138.66 55.43 140.53 54.43 Q 142.39 53.42 143.42 51.61 Q 144.46 49.79 144.46 47.36 L 144.46 45.56 L 136.15 47.24 Q 133.61 47.75 132.47 48.81 Q 131.34 49.87 131.34 51.56 Q 131.34 53.40 132.58 54.41 Q 133.82 55.43 136.10 55.43 Z M 157.26 60.30 L 157.26 28.26 L 164.44 28.26 L 164.72 37.16 L 164.10 37.01 Q 164.82 32.40 166.82 30.33 Q 168.82 28.26 172.27 28.26 L 175.25 28.26 L 175.25 34.84 L 172.26 34.84 Q 169.79 34.84 168.17 35.56 Q 166.56 36.29 165.75 37.82 Q 164.94 39.35 164.94 41.84 L 164.94 60.30 Z"

    func path(in rect: CGRect) -> Path {
        let tokens = Self.commands.split(separator: " ")
        var path = Path()
        var i = 0
        func point() -> CGPoint {
            defer { i += 2 }
            return CGPoint(x: rect.minX + (Double(tokens[i]) ?? 0), y: rect.minY + (Double(tokens[i + 1]) ?? 0))
        }
        while i < tokens.count {
            let command = tokens[i]
            i += 1
            switch command {
            case "M": path.move(to: point())
            case "L": path.addLine(to: point())
            case "Q":
                let control = point()
                path.addQuadCurve(to: point(), control: control)
            case "C":
                let one = point(), two = point()
                path.addCurve(to: point(), control1: one, control2: two)
            case "Z": path.closeSubpath()
            default: break
            }
        }
        return path
    }
}

/// Welcome's icon (Paper a94X, Motion note aB7B): Original's four cards start stacked and fan open once, purple, pink,
/// orange, then yellow on top, on a 700 ms spring with bounce 0.15 and 40 ms between cards. A click or a key press
/// settles them from where they are; Reduce Motion fades the fanned icon in over 200 ms. Core Animation runs it, so the
/// main thread and the shelf never wait on it.
struct FanIcon: NSViewRepresentable {
    let size: CGFloat
    let animates: Bool
    @Binding var settle: Bool

    func makeNSView(context: Context) -> FanView {
        let view = FanView(size: size)
        if animates { view.fanOpen() }
        return view
    }

    func updateNSView(_ view: FanView, context: Context) {
        if settle { view.settle() }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: FanView, context: Context) -> CGSize? {
        CGSize(width: size, height: size)
    }
}

final class FanView: NSView {
    private let size: CGFloat
    private let tile = CALayer()
    /// Bottom to top: purple, pink, orange, yellow.
    private var cards: [CAShapeLayer] = []
    private static let angles: [CGFloat] = [0, 10, 20, 30].map { $0 * .pi / 180 }

    init(size: CGFloat) {
        self.size = size
        super.init(frame: NSRect(x: 0, y: 0, width: size, height: size))
        wantsLayer = true
        let palette = IconColorway.palette(.original)
        tile.frame = bounds
        tile.backgroundColor = palette.tile.cgColor
        tile.cornerRadius = size * 0.2238
        tile.cornerCurve = .continuous
        tile.masksToBounds = true
        layer?.addSublayer(tile)
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.45
        layer?.shadowRadius = 1
        layer?.shadowOffset = CGSize(width: 0, height: -1)
        let unit = size / 100
        for (index, color) in palette.cards.reversed().enumerated() {
            let card = CAShapeLayer()
            card.bounds = bounds
            card.anchorPoint = CGPoint(x: 0.2, y: 0.18)
            card.position = CGPoint(x: 20 * unit, y: 18 * unit)
            card.path = CGPath(roundedRect: CGRect(x: 20 * unit, y: 18 * unit, width: 62 * unit, height: 32 * unit),
                               cornerWidth: 9 * unit, cornerHeight: 9 * unit, transform: nil)
            card.fillColor = color.cgColor
            card.strokeColor = palette.tile.cgColor
            card.lineWidth = 2.5 * unit
            card.actions = ["transform": NSNull(), "opacity": NSNull()]
            card.setAffineTransform(CGAffineTransform(rotationAngle: Self.angles[index]))
            tile.addSublayer(card)
            cards.append(card)
        }
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("Hotbar")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize { NSSize(width: size, height: size) }

    func fanOpen() {
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0
            fade.toValue = 1
            fade.duration = 0.2
            layer?.add(fade, forKey: "fade")
            return
        }
        let now = CACurrentMediaTime()
        for (index, card) in cards.enumerated() where Self.angles[index] != 0 {
            let spring = CASpringAnimation(perceptualDuration: 0.7, bounce: 0.15)
            spring.keyPath = "transform.rotation.z"
            spring.fromValue = 0
            spring.toValue = Self.angles[index]
            spring.beginTime = now + Double(index - 1) * 0.04
            spring.fillMode = .backwards
            card.add(spring, forKey: "fan")
        }
    }

    /// Finishes the fan from wherever each card is now, in 150 ms.
    func settle() {
        for (index, card) in cards.enumerated() where card.animation(forKey: "fan") != nil {
            let current = (card.presentation()?.value(forKeyPath: "transform.rotation.z") as? CGFloat) ?? 0
            card.removeAnimation(forKey: "fan")
            let finish = CABasicAnimation(keyPath: "transform.rotation.z")
            finish.fromValue = current
            finish.toValue = Self.angles[index]
            finish.duration = 0.15
            finish.timingFunction = CAMediaTimingFunction(name: .easeOut)
            card.add(finish, forKey: "settle")
        }
    }
}

/// Goes behind apps that drag. Setup's window moves when its background is dragged, and macOS 26 counts a drag that starts
/// on an app too, so while this is on screen only the title bar moves the window.
struct WindowHold: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { Hold() }
    func updateNSView(_ view: NSView, context: Context) {}

    private final class Hold: NSView {
        private weak var held: NSWindow?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let held, held !== window {
                held.isMovableByWindowBackground = true
                self.held = nil
            }
            guard let window, window.isMovableByWindowBackground else { return }
            window.isMovableByWindowBackground = false
            held = window
        }
    }
}

/// The desktop behind a picture tile.
struct PictureWallpaper: View {
    var body: some View {
        LinearGradient(colors: [Color(red: 0x6F / 255, green: 0x97 / 255, blue: 0xB3 / 255),
                                Color(red: 0x23 / 255, green: 0x41 / 255, blue: 0x5A / 255),
                                Color(red: 0x0C / 255, green: 0x18 / 255, blue: 0x24 / 255)],
                       startPoint: UnitPoint(x: 0.25, y: 0.07), endPoint: UnitPoint(x: 0.75, y: 0.93))
    }
}

/// One of Placement's five picture tiles (Paper aN8G): a wallpaper with the menu bar, the Dock and Hotbar's icon on it
/// where a Dock placement aligns to, and the shelf where the option puts it. On a side Dock the picture's Dock turns.
struct PlacementPicture: View {
    let placement: Placement
    let edge: DockEdge

    private static let size = CGSize(width: 84, height: 56)

    var body: some View {
        ZStack(alignment: .topLeading) {
            PictureWallpaper()
            Rectangle().fill(Color.black.opacity(0.35)).frame(width: Self.size.width, height: 4)
            dock
            if case .dock = placement { icon }
            shelf
            if placement == .free {
                Image(systemName: "arrow.up.and.down.and.arrow.left.and.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white)
                    .offset(x: 35, y: 22)
            }
        }
        .frame(width: Self.size.width, height: Self.size.height, alignment: .topLeading)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.white.opacity(0.08)))
    }

    private var dock: some View {
        let bar = RoundedRectangle(cornerRadius: 2).fill(Color.white.opacity(0.3))
        return Group {
            switch edge {
            case .bottom: bar.frame(width: 40, height: 4).offset(x: 22, y: 50)
            case .left: bar.frame(width: 4, height: 32).offset(x: 2, y: 14)
            case .right: bar.frame(width: 4, height: 32).offset(x: 78, y: 14)
            }
        }
    }

    private var icon: some View {
        let mark = RoundedRectangle(cornerRadius: 1.5).fill(Color.white).frame(width: 6, height: 6)
        return Group {
            switch edge {
            case .bottom: mark.offset(x: 39, y: 49)
            case .left: mark.offset(x: 1, y: 27)
            case .right: mark.offset(x: 77, y: 27)
            }
        }
    }

    /// The shelf's top-left corner in the picture.
    private var shelfOrigin: CGPoint {
        switch placement {
        case .screenCentre: return CGPoint(x: 26, y: 17)
        case .free: return CGPoint(x: 10, y: 10)
        case let .dock(alignment):
            switch edge {
            case .bottom:
                let x: CGFloat = switch alignment { case .start: 13; case .centre: 26; case .end: 39 }
                return CGPoint(x: x, y: 26)
            case .left, .right:
                let y: CGFloat = switch alignment { case .start: 10; case .centre: 20; case .end: 30 }
                return CGPoint(x: edge == .left ? 10 : 42, y: y)
            }
        }
    }

    private var shelf: some View {
        RoundedRectangle(cornerRadius: 4)
            .fill(Color(red: 0x14 / 255, green: 0x14 / 255, blue: 0x14 / 255))
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.white.opacity(0.22)))
            .frame(width: 32, height: 20)
            .offset(x: shelfOrigin.x, y: shelfOrigin.y)
    }
}

/// Off | On with nothing picked until the user picks, Recommended inside its segment (Paper 2d window A aS98).
struct OffOnCard: View {
    let title: String
    let value: Bool?
    let recommended: Bool
    let id: String
    let pick: (Bool) -> Void

    var body: some View {
        HStack(spacing: 12) {
            Text(title)
                .font(.system(size: 13, weight: .medium))
                .lineLimit(1)
                .accessibilityHidden(true)
            Spacer(minLength: 0)
            HStack(spacing: 0) {
                segment(false, hotbarText("Off"))
                Rectangle().fill(Color.white.opacity(0.12)).frame(width: 1, height: 14)
                segment(true, hotbarText("On"))
            }
            .padding(2)
            .background(RoundedRectangle(cornerRadius: 9).fill(Color.white.opacity(0.08)))
            .fixedSize()
        }
        .padding(.leading, 14)
        .padding(.trailing, 10)
        .frame(width: 420, height: 56)
        .background(RoundedRectangle(cornerRadius: 14).fill(OnboardingStyle.field))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(value == nil ? Color.accentColor : Color.white.opacity(0.07)))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }

    private func segment(_ on: Bool, _ label: String) -> some View {
        let selected = value == on
        let tagged = on == recommended
        return Button { pick(on) } label: {
            HStack(spacing: 6) {
                Text(label)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(selected ? Color.white : OnboardingStyle.label)
                if tagged { RecommendedTag(onAccent: selected) }
            }
            .padding(.leading, tagged ? 12 : 0)
            .padding(.trailing, tagged ? 8 : 0)
            .frame(minWidth: 56)
            .frame(height: 28)
            .background(RoundedRectangle(cornerRadius: 7).fill(selected ? Color.accentColor : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title), \(label)" + (tagged ? hotbarText(", recommended") : ""))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("onboarding.\(id).\(on ? "on" : "off")")
    }
}

/// Placement's Closes on (Paper 6c aUSY): the label over three segments, Click away tagged Recommended, nothing chosen
/// until a click.
struct ClosesOnCard: View {
    let value: StayOpen?
    let pick: (StayOpen) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Closes on")
                .font(.system(size: 13, weight: .medium))
                .accessibilityHidden(true)
            HStack(spacing: 0) {
                segment(.standard, grows: false)
                divider
                segment(.whilePointerInside, grows: true)
                divider
                segment(.untilClicked, grows: true)
            }
            .padding(2)
            .background(RoundedRectangle(cornerRadius: 9).fill(Color.white.opacity(0.08)))
        }
        .padding(EdgeInsets(top: 12, leading: 14, bottom: 10, trailing: 10))
        .frame(width: 420, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14).fill(OnboardingStyle.field))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(value == nil ? Color.accentColor : Color.white.opacity(0.07)))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Closes on")
    }

    private var divider: some View {
        Rectangle().fill(Color.white.opacity(0.12)).frame(width: 1, height: 14)
    }

    private func segment(_ stayOpen: StayOpen, grows: Bool) -> some View {
        let selected = value == stayOpen
        let tagged = stayOpen == Onboarding.recommendedStayOpen
        return Button { pick(stayOpen) } label: {
            HStack(spacing: 6) {
                Text(stayOpen.label)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(selected ? Color.white : OnboardingStyle.label)
                    .fixedSize()
                if tagged { RecommendedTag(onAccent: selected) }
            }
            .padding(.horizontal, 8)
            .frame(maxWidth: grows ? .infinity : nil)
            .frame(height: 28)
            .background(RoundedRectangle(cornerRadius: 7).fill(selected ? Color.accentColor : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize(horizontal: !grows, vertical: false)
        .accessibilityLabel(hotbarText("Closes on, %@", stayOpen.label) + (tagged ? hotbarText(", recommended") : ""))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("onboarding.stayOpen.\(stayOpen.rawValue)")
    }
}

extension StayOpen {
    /// The segment's words in Settings and on Placement (Paper 20n, 6c).
    var label: String {
        switch self {
        case .standard: hotbarText("Click away")
        case .whilePointerInside: hotbarText("Pointer leaves")
        case .untilClicked: hotbarText("Click Hotbar")
        }
    }
}

extension View {
    /// Paper 2h A: a control the step still waits on is ringed by a 1 pt outline in the system accent.
    func waiting(_ waiting: Bool, radius: CGFloat, padding: EdgeInsets = EdgeInsets()) -> some View {
        overlay {
            RoundedRectangle(cornerRadius: radius)
                .strokeBorder(waiting ? Color.accentColor : .clear)
                .padding(EdgeInsets(top: -padding.top, leading: -padding.leading, bottom: -padding.bottom, trailing: -padding.trailing))
                .allowsHitTesting(false)
        }
    }
}
