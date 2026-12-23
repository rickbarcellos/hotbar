import HotbarCore
import SwiftUI

/// "3 pages", or "1 page".
func pageCount(_ count: Int) -> String {
    count == 1 ? hotbarText("1 page") : hotbarText("%@ pages", String(count))
}

/// Organize for someone who already has pages, over Settings › Pages: the offer, then the new pages to fix before they're
/// added. Their own pages are never shown here and never change.
struct OrganizeSheet: View {
    let model: SettingsModel
    let added: () -> Void

    @State private var pick: PagesPick?
    @State private var made: Made?
    @State private var showsPages = false
    /// Continue was pressed and the pages aren't made yet. Another pick, or closing the sheet, drops what's being read.
    @State private var isReading = false
    @Environment(\.dismiss) private var dismiss

    private struct Made {
        let version: Organize.Version
        let basis: Organize.Basis
        /// What + offers once they're on no page.
        let apps: [InstalledApp]
        var arrangement: PageArrangement
        let isEmpty: Bool
    }

    private var isNaming: Bool { showsPages && made?.arrangement.typedName != nil }

    var body: some View {
        VStack(spacing: 0) {
            content
                .padding(.top, 28)
                .padding(.horizontal, 48)
                .padding(.bottom, showsPages ? 4 : 24)
                .zIndex(1)
            footer
        }
        .frame(width: 600)
        .font(.system(size: 13))
        .foregroundStyle(OnboardingStyle.label)
        .background(OnboardingStyle.window)
        .task(id: isReading) {
            guard isReading, let version = pick?.version else { return }
            let usage = await model.readUsage()
            guard !Task.isCancelled else { return }
            make(version, from: usage)
            isReading = false
        }
    }

    @ViewBuilder private var content: some View {
        if showsPages, let made {
            if made.isEmpty {
                StepHeader(title: hotbarText("Nothing to add"), detail: hotbarText("Those apps are already on your pages."))
                    .padding(.vertical, 60)
            } else {
                VStack(spacing: 16) {
                    StepHeader(title: hotbarText("New pages"), detail: made.basis.detail(made.arrangement.pages))
                    ArrangementEditor(
                        arrangement: Binding(get: { self.made?.arrangement ?? made.arrangement }, set: { self.made?.arrangement = $0 }),
                        apps: made.apps)
                }
            }
        } else {
            VStack(spacing: 0) {
                StepHeader(title: hotbarText("Organize"), detail: hotbarText("Adds new pages. Yours stay as they are."))
                PagesOffer(options: PagesPick.allCases.filter { $0.version != nil }, pick: pick) { choice in
                    guard choice != pick else { return }
                    isReading = false
                    pick = choice
                }
                .padding(.top, 28)
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Button("Cancel") { dismiss() }
                .buttonStyle(PillButtonStyle(kind: .plain))
                .keyboardShortcut(isNaming ? nil : .cancelAction)
                .accessibilityIdentifier("organize.cancel")
            Spacer()
            if showsPages {
                Button("Back") {
                    made?.arrangement.finishNaming()
                    showsPages = false
                }
                .buttonStyle(PillButtonStyle(kind: .secondary))
                .accessibilityIdentifier("organize.back")
            }
            if !showsPages {
                Button("Continue", action: proceed)
                    .buttonStyle(PillButtonStyle(kind: .primary))
                    .keyboardShortcut(.defaultAction)
                    .disabled(pick == nil || isReading)
                    .accessibilityIdentifier("organize.primary")
            } else if let made, !made.isEmpty {
                Button(made.arrangement.pages.count == 1 ? hotbarText("Add 1 page") : hotbarText("Add %@ pages", String(made.arrangement.pages.count)),
                       action: add)
                    .buttonStyle(PillButtonStyle(kind: .primary))
                    .keyboardShortcut(isNaming ? nil : .defaultAction)
                    .accessibilityIdentifier("organize.primary")
            }
        }
        .padding(.horizontal, 24)
        .frame(height: showsPages ? 68 : 80)
    }

    /// The version already made keeps its edits.
    private func proceed() {
        if made?.version == pick?.version { showsPages = true } else { isReading = true }
    }

    private func make(_ version: Organize.Version, from usage: AppUsage) {
        let own = model.library.pages
        let result = Organize.pages(version, from: usage, besides: own)
        guard let arrangement = try? PageArrangement(pages: result.pages) else { return }
        made = Made(version: version, basis: result.basis, apps: usage.installed.filter { !Organize.isPlaced($0.app, on: own) },
                    arrangement: arrangement, isEmpty: result.pages.allSatisfy(\.items.isEmpty))
        showsPages = true
    }

    private func add() {
        made?.arrangement.finishNaming()
        guard let pages = made?.arrangement.pages, model.add(pages) else { return }
        dismiss()
        added()
    }
}

extension Organize.Basis {
    /// The line over the pages made: how many there are, or that they started from the Dock.
    func detail(_ pages: [Page]) -> String {
        let apps = pages.map(\.items.count).reduce(0, +)
        if self == .dock, apps > 0 { return hotbarText("Not much history yet, so this starts from your Dock.") }
        return hotbarText("%@ on %@.", appCount(apps), pageCount(pages.count))
    }
}
