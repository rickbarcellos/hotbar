#if HOTBAR_UPDATE_REHEARSAL || HOTBAR_UPDATE_RELEASE
import AppKit
import HotbarCore
import SwiftUI

/// One small window for what's due after Done or at a launch: the news of an update, with Done, and the one-time question
/// for a copy that never answered, Turn On or Not Now, each written through the Settings switch. Both due share it, the
/// news above the question. It has no title-bar buttons, so quitting leaves the question unanswered and it asks again at
/// the next launch; the news shows once either way.
final class UpdatePromptWindow: NSObject {
    /// When it opens: after Done it takes focus as setup did; at launch it comes up in front without taking focus, so
    /// keys typed during a login launch stay with the app in front.
    enum Moment: String {
        case setup, launch
    }

    var onClose: (() -> Void)?
    private let window: NSWindow
    private let stateLog: StateLog?

    init(notice: UpdatePolicy.Notice, colorway: Colorway, stateLog: StateLog?) {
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
        let hosting = FirstClickHostingView(rootView: UpdatePromptView(notice: notice, colorway: colorway) { [weak self] in self?.close($0) })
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

    private func close(_ answer: UpdatePromptView.Answer) {
        switch answer {
        case .on: HotbarUpdates.shared.setAutomatic(true)
        case .off: HotbarUpdates.shared.setAutomatic(false)
        case .done: break
        }
        stateLog?.record(.updatePromptClosed, reason: answer.rawValue)
        window.close()
        onClose?()
    }
}

/// The first click on the window while Hotbar is in the background presses the button under it.
private final class FirstClickHostingView: NSHostingView<UpdatePromptView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Laid out as onboarding's Done board: the colourway's icon over the wash, the title, its one line, and the buttons in
/// an 80 pt footer. Not Now is the cancel action; Turn On has no default key, so a Return held from Done never turns
/// checks on.
struct UpdatePromptView: View {
    enum Answer: String {
        case on, off, done
    }

    let notice: UpdatePolicy.Notice
    let colorway: Colorway
    let answer: (Answer) -> Void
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
                switch notice {
                case .question:
                    question
                case .updated(let version):
                    StepHeader(title: updateText("Hotbar was updated"))
                    detail(String(format: updateText("You now have version %@."), version))
                case .updatedQuestion(let version):
                    Text(String(format: updateText("Hotbar was updated to version %@."), version))
                        .font(.system(size: 15, weight: .semibold))
                        .padding(.bottom, 12)
                    question
                }
            }
            .padding(.top, 20)
            .padding(.horizontal, 48)
            .padding(.bottom, 24)
            HStack {
                if case .updated = notice {
                    Spacer()
                    Button(hotbarText("Done")) { answer(.done) }
                        .buttonStyle(PillButtonStyle(kind: .primary))
                        .keyboardShortcut(.defaultAction)
                        .accessibilityIdentifier("updatePrompt.done")
                } else {
                    Text(updateText("You can change this in Settings."))
                        .font(.system(size: 12))
                        .foregroundStyle(OnboardingStyle.grey400)
                    Spacer()
                    HStack(spacing: 8) {
                        Button(updateText("Not Now")) { answer(.off) }
                            .buttonStyle(PillButtonStyle(kind: .secondary))
                            .keyboardShortcut(.cancelAction)
                            .accessibilityIdentifier("updatePrompt.off")
                        Button(updateText("Turn On")) { answer(.on) }
                            .buttonStyle(PillButtonStyle(kind: .primary))
                            .accessibilityIdentifier("updatePrompt.on")
                    }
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

    @ViewBuilder private var question: some View {
        StepHeader(title: updateText("Check for updates automatically?"))
        detail(line)
    }

    private func detail(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13))
            .foregroundStyle(OnboardingStyle.secondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: 440)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 10)
    }
}
#endif
