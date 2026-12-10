import HotbarCore
import os
import ServiceManagement
import SwiftUI

/// Open at login through `SMAppService.mainApp`. The status is always the system's, read after every change.
enum LoginItem {
    private static let log = Logger(subsystem: "app.hotbar.Hotbar", category: "settings")

    static var status: SMAppService.Status { SMAppService.mainApp.status }

    /// Registers or unregisters, logs the outcome and any change, and returns the status the system reports after.
    @discardableResult
    static func set(_ on: Bool, stateLog: StateLog?) -> SMAppService.Status {
        let before = status
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            log.error("Login item \(on ? "register" : "unregister", privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
        }
        let after = status
        stateLog?.record(.loginItem, reason: after.logName)
        if after != before { stateLog?.record(.settingChanged, reason: "login=\(after == .enabled ? "on" : "off")") }
        return after
    }

    static func allow() {
        SMAppService.openSystemSettingsLoginItems()
    }
}

/// The switch shows the system's status; registered but waiting for approval, it stays on beside "Needs approval" and
/// Allow…, which opens Login Items (Paper 20a). Settings › General and onboarding's Open at login share it.
struct LoginSwitch: View {
    let status: SMAppService.Status
    let set: (Bool) -> Void

    var body: some View {
        HStack(spacing: 10) {
            if status == .requiresApproval {
                HStack(spacing: 5) {
                    Image(systemName: "exclamationmark.triangle").font(.system(size: 11))
                    Text("Needs approval")
                }
                .font(.system(size: 12))
                .foregroundStyle(SettingsStyle.warning)
                .lineLimit(1)
                Button("Allow…") { LoginItem.allow() }
                    .accessibilityLabel("Allow open at login")
            }
            Toggle("Open at login", isOn: Binding(get: { status == .enabled || status == .requiresApproval }, set: { set($0) }))
                .toggleStyle(.switch)
                .labelsHidden()
        }
    }
}
