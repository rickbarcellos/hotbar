import AppKit
import HotbarCore

@MainActor
final class TrayTrial {
    static var current: TrayTrial?
    private let shelf: ShelfController
    private let source: URL
    private let destination: URL
    private let next: URL
    private let copying: Bool
    private var armed = false
    private var accepted = false
    private var blockedInsideReply = false
    private var sequence = 0

    init(shelf: ShelfController, directory: URL, copying: Bool) {
        self.shelf = shelf
        source = directory.appendingPathComponent("sample.txt")
        destination = directory.appendingPathComponent("received/sample.txt")
        next = directory.appendingPathComponent("next.txt")
        self.copying = copying
    }

    private var tray: FileTray? {
        Mirror(reflecting: shelf).descendant("fileTray", "some") as? FileTray
    }

    private var panel: FileTrayPanel? {
        NSApp.windows.compactMap { $0 as? FileTrayPanel }.first
    }

    private var updates: HotbarUpdates { .shared }

    var valid: Bool {
        !updates.automatic && UserDefaults.standard.string(forKey: "HotbarAutomaticUpdateChecks") == nil
            && SPUUpdater.payloads == (accepted ? 1 : 0)
    }

    func waiting(_ step: String) -> Bool {
        switch step {
        case "trayHeld", "trayRecovered": return tray?.status == hotbarText("Checking…")
        case "trayWritten": return HBWriterState() == 1
        case "trayCopied": return HBWriterState() == 3 && tray?.status == hotbarText("Copying…")
        default: return false
        }
    }

    private func enter(_ url: URL) -> any NSDraggingInfo {
        sequence += 1
        let drag = HBFixtureDrag(url, sequence)
        _ = shelf.view.draggingEntered(drag)
        return drag
    }

    private func drop(_ url: URL) -> Bool {
        guard shelf.state.isShown, shelf.panel.isVisible, !shelf.view.showsResults else { return false }
        let drag = enter(url)
        defer { shelf.view.draggingEnded(drag) }
        guard let tray, updates.trayInUse, tray.accepts(drag), let panel, panel.isVisible,
              let row = panel.contentView, HBRowDrop(row, drag) else { return false }
        return !tray.canClear && tray.filename == url.lastPathComponent && tray.status == hotbarText("Checking…")
    }

    private func button(_ title: String) -> Bool {
        guard let panel, panel.isVisible, let row = panel.contentView else { return false }
        let candidates = row.subviews.flatMap(\.subviews).compactMap { $0 as? NSButton }
        let controls = candidates.filter {
            $0.window === panel && $0.attributedTitle.string == hotbarText(title)
                && !$0.isHiddenOrHasHiddenAncestor && $0.isEnabled
        }
        guard controls.count == 1, let control = controls.first else { return false }
        control.performClick(nil)
        return !panel.isVisible
    }

    private func veto() -> Bool {
        guard updates.trayInUse, !armed, !accepted else { return false }
        updates.respond(install: true)
        guard case .offer("20", _) = updates.phase else { return false }
        return SPUUpdater.payloads == 0 && SPUUpdater.current?.sessionInProgress == true
    }

    private func refused() -> Bool {
        guard let tray, updates.isInstalling, shelf.state.isShown, shelf.panel.isVisible,
              !shelf.view.showsResults, tray.filename == nil else { return false }
        let drag = enter(next)
        return FileTray.candidate(drag) == next && !tray.accepts(drag) && !tray.park(drag) && !updates.trayInUse
    }

    func installReply() {
        guard armed, !accepted, updates.isInstalling, !updates.trayInUse else { return }
        accepted = true
        armed = false
        if !shelf.state.isShown { shelf.trigger(.hotkey) }
        blockedInsideReply = refused()
    }

    func command(_ step: String) -> Bool {
        switch step {
        case "trayOpen":
            guard !shelf.state.isShown, !updates.trayInUse else { return false }
            shelf.trigger(.hotkey)
            return shelf.state.isShown
        case "trayPark":
            return drop(source) && veto()
        case "trayHeld":
            guard let tray, tray.canDrag, tray.canClear, veto() else { return false }
            shelf.dismiss(.outsideClick(inDockBand: false, at: ProcessInfo.processInfo.systemUptime))
            return !shelf.state.isShown && tray.compact && panel?.isVisible == true && veto()
        case "trayHide":
            return button("Hide") && tray?.canDrag == true && veto()
        case "trayKept":
            return SPUUpdater.dismissed == 1 && tray?.canDrag == true && updates.trayInUse
        case "trayRestore":
            guard !shelf.state.isShown, tray?.canDrag == true, veto() else { return false }
            shelf.trigger(.hotkey)
            return shelf.state.isShown
        case "trayCancelDrag":
            guard let tray, shelf.state.isShown, tray.canDrag else { return false }
            tray.showRow()
            guard panel?.isVisible == true, tray.begin() != nil, !tray.canClear, veto() else { return false }
            tray.finish(copy: false)
            guard tray.canDrag, veto() else { return false }
            shelf.dismiss(.outsideClick(inDockBand: false, at: ProcessInfo.processInfo.systemUptime))
            return tray.compact && panel?.isVisible == true && veto()
        case "trayCopy":
            guard copying, let tray, tray.compact, panel?.isVisible == true,
                  let provider = tray.begin() else { return false }
            tray.finish(copy: true)
            tray.close(clear: true)
            guard !tray.canClear, tray.status == hotbarText("Copying…"), panel?.isVisible == false,
                  veto() else { return false }
            return HBSubmitWriter(provider, destination)
        case "trayWritten":
            return HBWriterState() == 2 && tray?.canClear == false && veto()
        case "trayReceipt":
            guard HBWriterState() == 2, veto() else { return false }
            HBReleaseReceipt()
            return true
        case "trayCopied":
            return HBWriterState() == 3 && tray?.filename == nil && !updates.trayInUse && !accepted
        case "trayClear":
            guard !copying, let tray, tray.canClear, veto() else { return false }
            tray.showRow()
            guard button("Clear"), !updates.trayInUse, tray.filename == nil else { return false }
            shelf.dismiss(.esc)
            return !accepted
        case "trayArm":
            guard case .offer("20", _) = updates.phase, !updates.trayInUse, !accepted,
                  SPUUpdater.payloads == 0, SPUUpdater.manual == 2 else { return false }
            armed = true
            return true
        case "trayLocked":
            guard accepted, blockedInsideReply, SPUUpdater.payloads == 1, refused() else { return false }
            updates.respond(install: true)
            guard SPUUpdater.payloads == 1, let engine = SPUUpdater.current else { return false }
            engine.endInstall(failed: copying)
            guard !updates.isInstalling else { return false }
            return drop(next)
        case "trayRecovered":
            guard let tray, tray.canDrag, tray.canClear, tray.filename == next.lastPathComponent,
                  updates.trayInUse, !updates.isInstalling else { return false }
            tray.showRow()
            guard button("Clear"), !updates.trayInUse, tray.filename == nil else { return false }
            shelf.dismiss(.esc)
            return SPUUpdater.payloads == 1
        default: return false
        }
    }
}
