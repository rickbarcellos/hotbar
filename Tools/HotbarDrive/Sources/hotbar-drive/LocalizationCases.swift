import AppKit

private func hosted(_ r: Run) -> String? {
    hostedCI && !r.dry && !r.screenshots && r.s.bundleID == "app.hotbar.Hotbar.debug" ? nil : "requires isolated hosted Debug session"
}

private let welcome = "Boas-vindas ao Hotbar"
private let tabs: Set<String> = [kAXButtonRole, kAXRadioButtonRole, kAXCheckBoxRole]

private extension Run {
    func titled(_ title: String) -> HotbarWindow? { hotbarWindows.first { $0.title == title } }

    func localized(_ title: String, _ labels: [String], _ code: String) throws -> HotbarWindow {
        var result: HotbarWindow?
        let ready = try waitUntil(3) {
            result = self.titled(title)
            guard let w = result else { return false }
            return labels.allSatisfy(w.has)
        }
        check("locale \(code) title", result != nil)
        for (index, label) in labels.enumerated() {
            let c = result?.control(label)
            check("locale \(code) label \(index)", c != nil)
            if let c, let w = result {
                check("locale \(code) bounds \(index)", !c.frame.isEmpty && w.frame.insetBy(dx: -2, dy: -2).contains(c.frame))
            }
        }
        guard ready, let result else { throw DriveError.setup("locale \(code) window") }
        return result
    }

    func pick(_ text: String, in w: HotbarWindow, roles: Set<String>? = [kAXButtonRole]) throws {
        guard let control = w.control(text, roles: roles), control.enabled,
              try click(control, text, in: w, on: .window) else {
            check("locale pick control", false)
            throw DriveError.setup("locale control unavailable")
        }
        try pause(0.35)
    }

    func preview(_ name: String, _ w: HotbarWindow) throws {
        let mode = ProcessInfo.processInfo.environment["HOTBAR_WINDOW_PROOF"]
        guard mode == "1" || mode == name else { return }
        let titles = ["shortcut": welcome, "placement": welcome, "feedback": "Opinião", "pages": "Páginas"]
        guard hosted(self) == nil, titles[name] == w.title, let target = cgWindow(w), target.pid == targetPID,
              NSRunningApplication(processIdentifier: targetPID)?.bundleIdentifier == s.bundleID,
              abs(target.bounds.height - w.frame.height) < 2, (300...750).contains(target.bounds.width),
              (200...850).contains(target.bounds.height), World.frontmost()?.pid == targetPID else {
            check("locale \(name) isolation", false)
            return
        }
        try Shots.captureWindow(target, to: URL(fileURLWithPath: s.out).appending(path: "\(name).png").path)
    }

    var localizedLibrary: [String: Any] {
        (libraryBytes.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]) ?? [:]
    }

    func openPortugueseSettings() throws -> HotbarWindow {
        let m = mark()
        try shortcut()
        let e = try expectShow("hotkey", since: m)
        try pause(0.4)
        let shelf = shelfAX(e)
        guard try click(shelf?.control("Ajustes", roles: [kAXButtonRole]), "Ajustes", in: shelf, on: .shelf) else {
            throw DriveError.setup("locale gear")
        }
        try expectHide(nil, since: m, within: 1)
        try expectFront(s.bundleID, "locale settings frontmost")
        return try localized("Geral", ["Geral", "Páginas", "Atalhos", "Enviar opinião", "Posição"], "general")
    }
}

private let setupPT = Case("R1", "localization", "Complete the eight steps in Brazilian Portuguese and use the saved shortcut", blocked: hosted) { r in
    try r.restoringFixture(freshDefaults: true) {
        let file = try r.relaunch("R1", freshDefaults: true, languages: ["pt-BR", "en-US"]) { _ in }
        AX.set(AXUIElementCreateApplication(r.targetPID), kAXFrontmostAttribute, kCFBooleanTrue)
        if let w = r.titled(welcome) { AX.perform(w.ax, kAXRaiseAction) }
        try r.expectFront(r.s.bundleID, "locale welcome frontmost")
        var w = try r.localized(welcome, ["Etapa 1 de 8", "Começar"], "welcome")
        try r.pick("Começar", in: w)
        w = try r.localized(welcome, ["Atalhos", "Usar ⌥⇧ Espaço", "Pular", "Voltar", "Continuar"], "shortcut")
        r.check("locale listening", w.control("Atalho")?.value == "Gravando")
        try r.preview("shortcut", w)
        var m = r.mark()
        try r.pick("Usar ⌥⇧ Espaço", in: w)
        r.check("locale stable chord", try r.next("onboarding_answer", since: m)?.reason == "shortcut_use=⌥⇧ Space")
        _ = try r.localized(welcome, ["Use o atalho para testar."], "trial")
        m = r.mark()
        try r.panelKey("opt+shift+space")
        r.check("locale successful trial", try r.next("onboarding_trial", since: m)?.reason == "works")
        w = try r.localized(welcome, ["Funcionou.", "Números abrem apps, Não, sugerido"], "works")
        try r.pick("Números abrem apps, Não, sugerido", in: w)
        @MainActor func advance(_ title: String, _ code: String) throws -> HotbarWindow {
            let current = try r.localized(welcome, ["Continuar"], "next \(code)")
            try r.pick("Continuar", in: current)
            return try r.localized(welcome, [title], code)
        }
        w = try advance("Páginas", "offer")
        w = try r.localized(welcome, ["Mais usados, sugerido", "Todos os apps", "Montar do zero",
                                      "O Hotbar vê seus apps e com que frequência você os abre. Isso fica no seu Mac. Sem rastreamento."], "organize")
        try r.pick("Montar do zero", in: w)
        w = try advance("Primeira página", "firstPage")
        r.check("locale page placeholder", w.control("Nome da página")?.placeholder == "Nome da página")
        try r.pick("Nome da página", in: w, roles: [kAXTextFieldRole])
        try r.type("Trabalho")
        let icons = AX.all(w.ax, depth: 20) { ((AX.get($0, kAXIdentifierAttribute) as String?) ?? "").hasPrefix("onboarding.dock.") }
        var picked: [String] = []
        for icon in icons.prefix(2) {
            guard let f = AX.frame(icon), let id: String = AX.get(icon, kAXIdentifierAttribute) else { continue }
            try r.click(CGPoint(x: f.midX, y: f.midY), on: .window)
            picked.append(String(id.dropFirst("onboarding.dock.".count)))
            try pause(0.3)
        }
        m = r.mark()
        w = try advance("Ícone", "icon")
        _ = try r.next("saved", since: m, timeout: 2)
        let page = (r.localizedLibrary["pages"] as? [[String: Any]])?.first
        let ids = (page?["items"] as? [[String: Any]])?.compactMap { $0["bundleID"] as? String }
        r.check("locale title and Dock selections", page?["title"] as? String == "Trabalho" && !picked.isEmpty && picked == ids)
        try r.pick("Maré", in: w)
        w = try advance("Aparência", "look")
        try pause(0.4)
        guard try r.click(w.control("Opacidade"), "Opacidade", in: w, on: .window, x: 0.667) else { return }
        try pause(0.35)
        w = try advance("Posição", "placement")
        try r.pick("Ícone do Dock, Centro, sugerido", in: w)
        w = try r.localized(welcome, ["Fechar ao Clicar fora, sugerido"], "dismiss")
        try r.preview("placement", w)
        try r.pick("Fechar ao Clicar fora, sugerido", in: w)
        w = try advance("Abrir ao iniciar a sessão", "login")
        r.check("locale login off", w.control("Abrir ao iniciar a sessão", roles: [kAXCheckBoxRole, "AXSwitch"])?.value == "0")
        w = try advance("Tudo pronto", "done")
        r.check("locale Dock instruction", w.texts.contains { $0.hasPrefix("Clique no Hotbar no Dock ou pressione") })
        m = r.mark()
        try r.pick("Concluído", in: w)
        r.check("locale completed", try r.next("onboarding_closed", since: m)?.reason == "done")
        try r.expectWindowGone("welcome", w) { r.titled(welcome) }
        _ = try r.next("saved", since: m, timeout: 2)
        let settings = r.localizedLibrary["settings"] as? [String: Any]
        let toggle = r.localizedLibrary["toggleShortcut"] as? [String: Int]
        r.check("locale persisted shortcut", toggle?["keyCode"] == 49 && toggle?["modifiers"] == 6)
        r.check("locale persisted choices", settings?["icon"] as? String == "tide" && settings?["numberKeys"] as? Bool == false
            && settings?["stayOpen"] as? String == "standard" && (settings?["placement"] as? [String: Any])?["alignment"] as? String == "centre")
        try r.close()
        try r.relaunchKeeping(file, languages: ["pt-BR"])
        r.check("locale stays configured", r.titled(welcome) == nil)
        m = r.mark()
        try r.input.press("opt+shift+space")
        let e = try r.expectShow("hotkey", since: m)
        r.check("locale opens saved page", e?.page != nil && e?.page == (page?["id"] as? String))
        try r.close()
    }
}

private let settingsPT = Case("R2", "localization", "Launch an app and inspect General, Feedback and Shortcuts in Portuguese", blocked: hosted) { r in
    try r.restoringFixture {
        try r.relaunch("R2", env: ["HOTBAR_FEEDBACK_URL": "http://127.0.0.1:1/"], languages: ["de-DE", "pt-BR"]) { try Fixture.write(to: $0) }
        try r.launching(["com.apple.calculator"]) {
            let m = r.mark()
            try r.shortcut()
            let e = try r.expectShow("hotkey", since: m)
            try pause(0.4)
            guard let index = r.calculatorIndex else { throw DriveError.setup("locale calculator absent") }
            try r.clickShelfIcon(index, e)
            try r.expectHide("launch", since: m)
            try r.expectFront("com.apple.calculator", "locale Calculator launch", timeout: 5)
        }
        try r.baseline(r.env)
        var w = try r.openPortugueseSettings()
        let m = r.mark()
        try r.pick("Enviar opinião", in: w)
        let form = try r.localized("Opinião", ["Ideia", "Problema", "Cancelar", "Enviar"], "feedback")
        r.check("locale send disabled", form.control("Enviar", roles: [kAXButtonRole])?.enabled == false)
        try r.preview("feedback", form)
        try r.pick("Cancelar", in: form)
        try r.expectWindowGone("feedback", form) { r.titled("Opinião") }
        r.check("locale no feedback sent", try r.none("feedback_sent", since: m, for: 0.3))
        w = try r.localized("Geral", ["Atalhos"], "return")
        try r.pick("Atalhos", in: w, roles: tabs)
        w = try r.localized("Atalhos", ["Mostrar painel"], "bindings")
        r.check("locale shortcut displayed", w.control("Mostrar painel")?.value.contains("H") == true)
        try r.closeWindow(w, "Atalhos")
        try r.expectWindowGone("shortcuts", w) { r.titled("Atalhos") }
    }
}

private let pairingPT = Case("R3", "localization", "Persist a Portuguese Companion pair across English, fallback and Portuguese relaunches", blocked: hosted) { r in
    let pages = zip(Fixture.pages(), ["Trabalho", "Estudo", "Pessoal"]).map { Fixture.Page(id: $0.id, title: $1, items: $0.items) }
    try r.restoringFixture {
        let file = try r.relaunch("R3", languages: ["pt-BR"]) { try Fixture.write(pages, to: $0, settings: [:]) }
        var w = try r.openPortugueseSettings()
        try r.pick("Páginas", in: w, roles: tabs)
        w = try r.localized("Páginas", ["Trabalho", "Estudo", "Pessoal", "Adicionar página"], "pages")
        try r.pick("Estudo", in: w, roles: nil)
        w = try r.localized("Páginas", ["Vincular…", "Páginas por app"], "select")
        try r.pick("Vincular…", in: w)
        @MainActor func sheet() -> HotbarWindow? { r.hotbarWindows.first { $0.has("Vincular") && $0.has("Cancelar") } }
        @MainActor func searchField(_ w: HotbarWindow?) -> Control? {
            w?.control { $0.role == kAXTextFieldRole && ($0.placeholder == "Buscar apps" || $0.names("Buscar apps")) }
        }
        _ = try waitUntil(5) { searchField(sheet()) != nil }
        let chooser = sheet()
        let field = searchField(chooser)
        r.check("locale search field", field != nil)
        guard try r.click(field, "Buscar apps", in: chooser, on: .window) else { return }
        try r.type("text")
        let names = ["Editor de Texto", "TextEdit"]
        _ = try waitUntil(8) { sheet().map { names.contains(where: $0.has) } == true }
        let matches = sheet()
        guard let name = names.first(where: { matches?.has($0) == true }) else {
            r.check("locale system editor result", false)
            return
        }
        r.check("locale system editor \(name)", true)
        guard try r.click(matches?.control(name), name, in: matches, on: .window) else { return }
        r.check("locale enabled pair", try waitUntil(3) { sheet()?.control("Vincular")?.enabled == true })
        let ready = sheet()
        let m = r.mark()
        guard try r.click(ready?.control("Vincular"), "Vincular", in: ready, on: .window) else { return }
        r.check("locale saved pair", try r.next("saved", since: m) != nil)
        _ = try waitUntil(2) { sheet() == nil }
        w = try r.localized("Páginas", ["Estudo", name], "paired")
        try pause(0.4)
        let destination = AX.find(w.ax, depth: 20) { item in
            [kAXTitleAttribute, kAXDescriptionAttribute].contains { (AX.get(item, $0) as String?) == "Página de \(name)" }
        }
        r.check("locale accessible destination", destination != nil)
        try r.preview("pages", w)
        let settings = r.localizedLibrary["settings"] as? [String: Any]
        r.check("locale stable pair", settings?["companionPages"] as? [String: String] == ["com.apple.TextEdit": pages[1].id])
        try r.closeWindow(w, "Páginas")
        try r.expectWindowGone("pages", w) { r.titled("Páginas") }
        try r.baseline(r.env)
        let saved = try Data(contentsOf: file)
        for (index, languages) in [[], ["en-US", "pt-BR"], ["ja-JP"], ["pt-BR", "en-US"]].enumerated() {
            if !languages.isEmpty { try r.relaunchKeeping(file, languages: languages) }
            try r.expectFront("com.apple.TextEdit", "locale TextEdit frontmost")
            let mark = r.mark()
            try r.shortcut()
            let e = try r.expectShow("hotkey", since: mark)
            try pause(0.35)
            let label = index == 1 || index == 2 ? "Settings" : "Ajustes"
            r.check("locale language \(index)", r.shelfAX(e)?.control(label, roles: [kAXButtonRole]) != nil)
            r.check("locale companion \(index)", e?.page == pages[1].id)
            r.expectFrontNow("com.apple.TextEdit", "locale TextEdit keeps focus")
            let hide = r.mark()
            try r.shortcut()
            try r.expectHide("same_trigger", since: hide)
            let direct = r.mark()
            try r.pageShortcut(1)
            let first = try r.expectShow("page_shortcut", since: direct)
            r.check("locale direct shortcut \(index)", first?.page == pages[0].id)
            let close = r.mark()
            try r.pageShortcut(1)
            try r.expectHide("same_trigger", since: close)
            r.check("locale unchanged library \(index)", try Data(contentsOf: file) == saved)
        }
    }
}

private let existingLibrary = Case("R4", "localization", "Read an existing English library in Portuguese, then reopen it with an unsupported language", blocked: hosted) { r in
    let pages = Fixture.pages()
    try r.restoringFixture {
        let file = try r.relaunch("R4", languages: ["pt-BR"]) {
            try Fixture.write(pages, to: $0, settings: ["companionPages": ["com.apple.TextEdit": pages[1].id]])
        }
        let saved = try Data(contentsOf: file)
        for (index, label) in ["Ajustes", "Settings"].enumerated() {
            if index == 1 { try r.relaunchKeeping(file, languages: ["ja-JP"]) }
            try r.expectFront("com.apple.TextEdit", "locale existing library frontmost")
            let mark = r.mark()
            try r.shortcut()
            let e = try r.expectShow("hotkey", since: mark)
            try pause(0.4)
            r.check("locale existing companion \(index)", e?.page == pages[1].id)
            r.check("locale existing language \(index)", r.shelfAX(e)?.control(label, roles: [kAXButtonRole]) != nil)
            let hide = r.mark()
            try r.shortcut()
            try r.expectHide("same_trigger", since: hide)
            r.check("locale existing titles and bindings \(index)", try Data(contentsOf: file) == saved)
        }
    }
}

let localizationCases = [setupPT, settingsPT, pairingPT, existingLibrary]
