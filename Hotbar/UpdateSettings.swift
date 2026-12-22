#if HOTBAR_UPDATE_REHEARSAL || HOTBAR_UPDATE_RELEASE
import HotbarCore
import SwiftUI

func updateText(_ key: String) -> String {
    Bundle.main.localizedString(forKey: key, value: key, table: "Updates")
}

struct UpdateSettings: View {
    private let updates = HotbarUpdates.shared
    #if HOTBAR_UPDATE_RELEASE
    private let disclosure = updateText(HotbarUpdates.disclosure)
    #else
    private let disclosure = updateText(
        "Contacts the local test server daily. No tracking. You choose when to install.")
    #endif

    var body: some View {
        SettingsGroup {
            if let version = HotbarUpdates.version {
                SettingsRow(title: updateText("Version")) {
                    Text(version)
                        .foregroundStyle(.secondary)
                        .accessibilityLabel(updateText("Version"))
                        .accessibilityValue(version)
                }
                RowDivider()
            }
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(updateText("Check for updates automatically"))
                    Text(disclosure)
                        .font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 12)
                Toggle(
                    updateText("Check for updates automatically"),
                    isOn: Binding(get: { updates.automatic }, set: updates.setAutomatic)
                )
                .toggleStyle(.switch).labelsHidden().accessibilityHint(disclosure)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            RowDivider()
            HStack {
                Text(status)
                Spacer(minLength: 12)
                switch updates.phase {
                case .offer:
                    Button(updateText("Not Now")) { updates.respond(install: false) }
                    Button(updateText("Install and Relaunch")) { updates.respond(install: true) }
                        .disabled(updates.trayInUse)
                case .queued, .checking:
                    ProgressView().controlSize(.small)
                    Button(hotbarText("Cancel"), action: updates.closeSettings)
                case .downloading:
                    ProgressView().controlSize(.small)
                    Button(hotbarText("Cancel"), action: updates.cancelDownload)
                case .installing, .cancelling:
                    ProgressView().controlSize(.small)
                default:
                    Button(updateText("Check for Updates…"), action: updates.check)
                }
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
            if case .offer = updates.phase, updates.trayInUse {
                Text(
                    updateText("File Tray is in use. Finish the transfer or choose Clear on the shelf, then try again.")
                )
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14)
                .padding(.bottom, 10)
            }
        }
    }

    private var status: String {
        switch updates.phase {
        case .idle: updateText("Updates")
        case .queued, .checking: updateText("Checking for updates…")
        case .current: updateText("Hotbar is up to date.")
        case .failed: updateText("Update failed. Try again.")
        case .available(let version), .offer(let version, _):
            version.map { String(format: updateText("Hotbar %@ available"), $0) } ?? updateText("New version available")
        case .downloading, .installing, .cancelling: updateText("Installing update…")
        }
    }
}
#endif
