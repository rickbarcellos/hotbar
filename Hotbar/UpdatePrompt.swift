#if HOTBAR_UPDATE_REHEARSAL || HOTBAR_UPDATE_RELEASE
import AppKit
import HotbarCore
import SwiftUI

/// The one-time question after Done, or at launch for a copy set up but never answered: Turn On or Not Now, each
/// written through the Settings switch. It has no title-bar buttons, so quitting leaves it unanswered and it asks again
/// at the next launch.
final class UpdatePromptWindow: NSObject {
    /// When it asks, and the reason the state log gives: after Done it takes focus as setup did; at launch it comes up
    /// in front without taking focus, so keys typed during a login launch stay with the app in front.
    enum Moment: String {
        case setup, launch
    }

    var onAnswer: (() -> Void)?
    private let window: NSWindow
    private let stateLog: StateLog?

    init(colorway: Colorway, stateLog: StateLog?) {
        self.stateLog = stateLog
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 400),
                          styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: true)
        super.init()
        window.appearance = NSAppearance(named: .darkAqua)
        window.collectionBehavior = .moveToActiveSpace
        window.isReleasedWhenClosed = false
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.title = updateText("Updates")
        window.isMovableByWindowBackground = true
        window.backgroundColor = NSColor(srgbRed: 0x1E / 255, green: 0x1E / 255, blue: 0x1E / 255, alpha: 1)
        for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            window.standardWindowButton(button)?.isHidden = true
        }
        let hosting = FirstClickHostingView(rootView: UpdatePromptView(colorway: colorway) { [weak self] on in self?.answer(on) })
        hosting.safeAreaRegions = []
        window.contentView = hosting
        window.setContentSize(hosting.fittingSize)
    }

    func show(_ moment: Moment) {
        place()
        switch moment {
        case .setup:
            NSApp.unhide(nil)
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
        case .launch:
            window.orderFrontRegardless()
        }
    }

    /// Onboarding's rule: centred across, its top a sixth of the way down the screen under the pointer, so the shelf
    /// left open beside Done keeps its room below.
    private func place() {
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }) ?? NSScreen.main
        else { return window.center() }
        let visible = screen.visibleFrame
        let size = window.frame.size
        let top = min(visible.maxY, max(visible.maxY - visible.height / 6, visible.minY + size.height))
        window.setFrameTopLeftPoint(NSPoint(x: visible.midX - size.width / 2, y: top))
    }

    private func answer(_ on: Bool) {
        HotbarUpdates.shared.setAutomatic(on)
        stateLog?.record(.updatePromptClosed, reason: on ? "on" : "off")
        window.close()
        onAnswer?()
    }
}

/// The first click on the window while Hotbar is in the background presses the button under it.
private final class FirstClickHostingView: NSHostingView<UpdatePromptView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Laid out as onboarding's Done board: the colourway's icon over the wash, the question, its one line, and the
/// answers in an 80 pt footer. Not Now is the cancel action; Turn On has no default key, so a Return held from Done
/// never turns checks on.
struct UpdatePromptView: View {
    let colorway: Colorway
    let answer: (Bool) -> Void
    #if HOTBAR_UPDATE_RELEASE
    private let line = updateText(HotbarUpdates.question)
    #else
    private let line = updateText(
        "Once a day, Hotbar checks the local test server for a new version. No tracking. You choose when to install.")
    #endif

    var body: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: 44)
            VStack(spacing: 0) {
                ColorwayIcon(colorway: colorway, size: 72).padding(.bottom, 20)
                StepHeader(title: updateText("Check for updates automatically?"))
                Text(line)
                    .font(.system(size: 13))
                    .foregroundStyle(OnboardingStyle.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 440)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 10)
            }
            .padding(.top, 20)
            .padding(.horizontal, 48)
            .padding(.bottom, 24)
            HStack {
                Text(updateText("You can change this in Settings."))
                    .font(.system(size: 12))
                    .foregroundStyle(OnboardingStyle.grey400)
                Spacer()
                HStack(spacing: 8) {
                    Button(updateText("Not Now")) { answer(false) }
                        .buttonStyle(PillButtonStyle(kind: .secondary))
                        .keyboardShortcut(.cancelAction)
                        .accessibilityIdentifier("updatePrompt.off")
                    Button(updateText("Turn On")) { answer(true) }
                        .buttonStyle(PillButtonStyle(kind: .primary))
                        .accessibilityIdentifier("updatePrompt.on")
                }
            }
            .padding(.leading, 28)
            .padding(.trailing, 24)
            .frame(height: 80)
        }
        .frame(width: 600)
        .fixedSize(horizontal: false, vertical: true)
        .ignoresSafeArea()
        .background {
            ZStack {
                OnboardingStyle.window
                Wash(colorway: colorway)
            }
            .ignoresSafeArea()
        }
        .font(.system(size: 13))
        .foregroundStyle(OnboardingStyle.label)
    }
}
#endif
