import AppKit
import ApplicationServices

extension ReleaseControls {
    enum UpdateButton: CaseIterable {
        case check, decline, install, cancel

        func label(_ portuguese: Bool) -> String {
            switch self {
            case .check: portuguese ? "Buscar Atualizações…" : "Check for Updates…"
            case .decline: portuguese ? "Agora não" : "Not Now"
            case .install: portuguese ? "Instalar e Reabrir" : "Install and Relaunch"
            case .cancel: portuguese ? "Cancelar" : "Cancel"
            }
        }
    }

    enum UpdateRow: CaseIterable {
        case idle, offered, blocked, downloading, current

        func label(_ portuguese: Bool) -> String {
            switch self {
            case .idle: portuguese ? "Atualizações" : "Updates"
            case .offered, .blocked: portuguese ? "Versão 20 disponível" : "Build 20 available"
            case .downloading: portuguese ? "Instalando atualização…" : "Installing update…"
            case .current: portuguese ? "O Hotbar está atualizado." : "Hotbar is up to date."
            }
        }

        var buttons: [UpdateButton] {
            switch self {
            case .idle, .current: [.check]
            case .offered, .blocked: [.decline, .install]
            case .downloading: [.cancel]
            }
        }
    }

    private func controls(_ row: UpdateRow) throws -> (AXUIElement, [UpdateButton: AXUIElement]) {
        let window = try focused(text("General", "Geral"))
        let nodes = try descendants(window)
        guard let bounds = frame(window) else { throw Pending.windowBounds }

        func exact(_ node: AXUIElement, _ text: String) -> Bool {
            (get(node, kAXTitleAttribute) as String?) == text ||
                (get(node, kAXDescriptionAttribute) as String?) == text ||
                (role(node) == kAXStaticTextRole && (get(node, kAXValueAttribute) as String?) == text)
        }

        func visible(_ element: AXUIElement) throws {
            guard mine(element), let rect = frame(element),
                  bounds.insetBy(dx: -1, dy: -1).contains(rect) else { throw Stop.focus }
        }

        let switches = nodes.filter { [kAXCheckBoxRole, "AXSwitch"].contains(role($0)) }
        let label = text("Check for updates automatically", "Buscar atualizações automaticamente")
        var seen: [AXUIElement] = []
        for name in [label, text("Open at login", "Abrir ao iniciar a sessão")] {
            let toggle = try one(switches.filter { exact($0, name) })
            try visible(toggle)
            guard !seen.contains(where: { CFEqual($0, toggle) }), enabled(toggle),
                  (get(toggle, kAXValueAttribute) as NSNumber?) == NSNumber(value: 0)
            else { throw Stop.context }
            seen.append(toggle)
        }
        let texts = nodes.filter { role($0) == kAXStaticTextRole }
        let disclosure = text("Contacts the local test server daily. No tracking. You choose when to install.",
                              "Consulta o servidor de teste local uma vez por dia, sem rastreamento. Você escolhe quando instalar.")
        let busy = text("File Tray is in use. Finish the transfer or choose Clear on the shelf, then try again.",
                        "A bandeja está em uso. Conclua a transferência ou clique em Limpar no painel e tente de novo.")
        var required = [label, disclosure, row.label(portuguese)]
        if row == .blocked { required.append(busy) }
        for name in required {
            let element = try one(texts.filter { exact($0, name) })
            try visible(element)
            guard !seen.contains(where: { CFEqual($0, element) }) else { throw Stop.ambiguous }
            seen.append(element)
        }
        var forbidden = [text("Checking for updates…", "Buscando atualizações…"),
                         text("Update failed. Try again.", "Falha na atualização. Tente de novo.")]
        if row != .blocked { forbidden.append(busy) }
        forbidden += UpdateRow.allCases.map { $0.label(portuguese) }.filter { $0 != row.label(portuguese) }
        guard !texts.contains(where: { node in forbidden.contains { exact(node, $0) } }) else {
            throw Stop.context
        }
        let buttons = nodes.filter { role($0) == kAXButtonRole }
        var found: [UpdateButton: AXUIElement] = [:]
        for button in UpdateButton.allCases {
            let matches = buttons.filter { exact($0, button.label(portuguese)) }
            if !row.buttons.contains(button) {
                guard matches.isEmpty else { throw Stop.ambiguous }
                continue
            }
            let match = try one(matches)
            try visible(match)
            guard !found.values.contains(where: { CFEqual($0, match) }) else { throw Stop.ambiguous }
            if row == .blocked && button == .install {
                guard !enabled(match) else { throw Pending.installEnabled }
            } else if row == .offered && button == .install {
                guard enabled(match) else { throw Pending.buttonDisabled }
            } else {
                guard enabled(match) else { throw Stop.unsupported }
            }
            found[button] = match
        }
        return (window, found)
    }

    func observe(_ row: UpdateRow) async throws {
        _ = try await wait { try controls(row) }
    }

    enum Choice {
        case check, decline, install
    }

    func press(_ choice: Choice) throws -> UInt64 {
        let button: UpdateButton = switch choice {
        case .check: .check
        case .decline: .decline
        case .install: .install
        }
        try owned()
        let (window, targets) = try controls(choice == .check ? .idle : .offered)
        guard let target = targets[button] else { throw Stop.missing }
        return try act(target, in: window)
    }

    func attemptInstall() throws {
        try owned()
        let (_, targets) = try controls(.blocked)
        guard let target = targets[.install], !enabled(target) else { throw Stop.context }
        _ = AXUIElementPerformAction(target, kAXPressAction as CFString)
    }
}
