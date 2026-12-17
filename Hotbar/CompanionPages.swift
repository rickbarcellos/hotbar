import AppKit
import HotbarCore
import SwiftUI

struct CompanionPages: View {
    let model: SettingsModel
    let choose: () -> Void

    var body: some View {
        let pairs = model.library.settings.companionPages
        let shortcut = model.library.companionShortcut
        SettingsGroup {
            HStack {
                Text("Companion pages").fontWeight(.semibold)
                Spacer()
                Button {
                    if shortcut == nil { model.showShortcuts?() } else { choose() }
                } label: {
                    Text(shortcut == nil ? hotbarText("Shortcuts…") : hotbarText("Pair App…"))
                        .frame(width: 92, height: 24)
                        .background(RoundedRectangle(cornerRadius: 7).fill(SettingsStyle.control))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .frame(height: 44)
            if !pairs.isEmpty {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(pairs.keys.sorted(), id: \.self) { bundleID in
                            if let id = pairs[bundleID], let page = model.library.page(id) {
                                RowDivider()
                                CompanionRow(model: model, bundleID: bundleID, page: page)
                            }
                        }
                    }
                }
                .frame(height: CGFloat(min(3, pairs.count)) * 44)
                .scrollBounceBehavior(.basedOnSize)
            }
        }
        .disabled(!model.writable)
    }
}

private struct CompanionRow: View {
    let model: SettingsModel
    let bundleID: String
    let page: Page
    @State private var path: String?

    var body: some View {
        let name = path.map { AppIcon.name($0) } ?? bundleID
        HStack(spacing: 10) {
            if let path {
                AppIcon(path: path, size: 26).accessibilityHidden(true)
            } else {
                Image(systemName: "app.dashed").frame(width: 26).accessibilityHidden(true)
            }
            Text(name).lineLimit(1)
            Spacer(minLength: 4)
            if let shortcut = model.library.companionShortcut {
                Text(hotbarText("%@ opens", shortcut.localizedDisplay)).foregroundStyle(.secondary)
            } else {
                Text("Paused").foregroundStyle(.secondary)
            }
            Menu {
                ForEach(model.library.pages) { destination in
                    Button {
                        model.pair(bundleID, with: destination.id)
                    } label: {
                        if destination.id == page.id {
                            Label(destination.title, systemImage: "checkmark")
                        } else {
                            Text(destination.title)
                        }
                    }
                }
                Divider()
                Button("Remove Pairing") { model.pair(bundleID, with: nil) }
            } label: {
                Text(page.title).lineLimit(1)
            }
            .menuStyle(.borderlessButton)
            .padding(.horizontal, 8)
            .frame(width: 142, height: 24)
            .background(RoundedRectangle(cornerRadius: 7).fill(SettingsStyle.control))
            .accessibilityLabel(hotbarText("Page for %@", name))
            .accessibilityValue(page.title)
        }
        .padding(.horizontal, 14)
        .frame(height: 43)
        .task(id: bundleID) {
            path = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)?.path
        }
    }
}

struct CompanionChooser: View {
    let model: SettingsModel
    @State var page: PageID?
    @State private var apps: [CompanionApp] = []
    @State private var selected: String?
    @State private var query = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let choices = apps.filter { query.isEmpty || $0.name.localizedStandardContains(query) }
        let destination = page.flatMap { model.library.page($0) }
        let shortcut = model.library.companionShortcut
        VStack(alignment: .leading, spacing: 14) {
            Text("Pair App").font(.system(size: 15, weight: .semibold))
            VStack(spacing: 6) {
                TextField("Search apps", text: $query)
                    .textFieldStyle(.roundedBorder)
                    .onChange(of: query) { selected = nil }
                List(choices, selection: $selected) { app in
                    HStack(spacing: 8) {
                        AppIcon(path: app.path, size: 23).accessibilityHidden(true)
                        Text(app.name).lineLimit(1)
                        if let id = model.library.settings.companionPages[app.id] {
                            Spacer()
                            Text(model.library.page(id)?.title ?? "").foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    .frame(height: 30)
                    .listRowInsets(EdgeInsets(top: 0, leading: 7, bottom: 0, trailing: 7))
                    .listRowSeparator(.hidden)
                    .selectionDisabled(model.library.settings.companionPages[app.id] != nil)
                }
                .listStyle(.plain)
                .frame(height: 132)
                .clipShape(RoundedRectangle(cornerRadius: 9))
                .overlay {
                    if !query.isEmpty && choices.isEmpty { Text("No results").foregroundStyle(.secondary) }
                }
            }
            HStack {
                if let shortcut { Text(hotbarText("%@ opens", shortcut.localizedDisplay)) }
                Spacer()
                Picker("Page", selection: $page) {
                    if page == nil { Text("Choose Page").tag(nil as PageID?) }
                    ForEach(model.library.pages) { item in
                        Text(item.title).tag(Optional(item.id))
                    }
                }
                .labelsHidden()
                .frame(width: 142)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Pair") {
                    guard let selected, let destination else { return }
                    model.pair(selected, with: destination.id)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(selected == nil || destination == nil || shortcut == nil)
            }
        }
        .padding(18)
        .frame(width: 370)
        .task { apps = await CompanionApp.installed() }
    }
}

private nonisolated struct CompanionApp: Identifiable, Sendable {
    let id: String
    let name: String
    let path: String

    @concurrent
    static func installed() async -> [CompanionApp] {
        scanApplications()
    }

    private static func scanApplications() -> [CompanionApp] {
        let files = FileManager.default
        let services = files.urls(for: .coreServiceDirectory, in: .systemDomainMask)
        let roots = files.urls(for: .applicationDirectory, in: [.localDomainMask, .systemDomainMask, .userDomainMask])
            + services.map { $0.appending(path: "Applications") }
        let options: FileManager.DirectoryEnumerationOptions = [.skipsHiddenFiles, .skipsPackageDescendants]
        let own = Bundle.main.bundleIdentifier
        var seen: Set<String> = []
        var apps: [CompanionApp] = []
        func add(_ url: URL) {
            guard let id = Bundle(url: url)?.bundleIdentifier, !id.isEmpty, id != own, seen.insert(id).inserted else { return }
            let name = files.displayName(atPath: url.path)
            apps.append(CompanionApp(id: id, name: name.hasSuffix(".app") ? String(name.dropLast(4)) : name, path: url.path))
        }
        for root in roots {
            guard let entries = files.enumerator(at: root, includingPropertiesForKeys: nil, options: options) else { continue }
            for case let url as URL in entries {
                if Task.isCancelled { return [] }
                guard url.pathExtension.lowercased() == "app" else { continue }
                entries.skipDescendants()
                add(url)
            }
        }
        for folder in services { add(folder.appending(path: "Finder.app")) }
        return apps.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}
