import AppKit
import SwiftUI
import HandlersCore
import HandlersShared

@main
struct HandlersApp: App {
    @State private var model = AppModel()

    init() {
        NSApplication.shared.setActivationPolicy(.regular)
        DispatchQueue.main.async { NSApplication.shared.activate(ignoringOtherApps: true) }
    }

    var body: some Scene {
        WindowGroup("Handlers") {
            ContentView()
                .environment(model)
                .frame(minWidth: 1100, minHeight: 640)
                .task { if model.snapshot.apps.isEmpty { model.refresh() } }
        }
        .defaultSize(width: 1440, height: 880)
        .commands {
            CommandGroup(after: .newItem) {
                Button("Rescan") { model.refresh() }
                    .keyboardShortcut("r")
                    .disabled(model.scanning)
                Button("Export JSON…") { model.export() }
                    .keyboardShortcut("e", modifiers: [.command, .shift])
                    .disabled(model.snapshot.apps.isEmpty)
            }
            CommandMenu("Clean Up") {
                let stale = model.staleRegistrations
                Button("Unregister All Stale Registrations (\(stale.count))…") { model.requestUnregister(stale) }
                    .disabled(stale.isEmpty || model.unregistering)
                Button("Review Stale Registrations") {
                    model.section = .apps
                    model.appFilter = .missing
                }
                Divider()
                let orphans = model.snapshot.launchItems.filter { $0.isOrphaned && $0.scope == .userAgent }
                Button("Remove Orphaned User Agents (\(orphans.count))…") { model.pendingLaunchBatch = orphans }
                    .disabled(orphans.isEmpty)
                Divider()
                Button("Review Leftovers") { model.section = .leftovers }
                Divider()
                Button(model.helper.state == .enabled ? "Uninstall Privileged Helper" : "Install Privileged Helper…") {
                    model.helper.state == .enabled ? model.helper.uninstall() : model.helper.install()
                }
            }
            CommandGroup(before: .toolbar) {
                Button("Overview") { model.section = .overview }.keyboardShortcut("1")
                Button("Applications") { model.section = .apps }.keyboardShortcut("2")
                Button("URL Schemes") { model.section = .schemes }.keyboardShortcut("3")
                Button("File Types") { model.section = .types }.keyboardShortcut("4")
                Button("App Extensions") { model.section = .extensions }.keyboardShortcut("5")
                Button("Default Overrides") { model.section = .overrides }.keyboardShortcut("6")
                Button("Login Items & Agents") { model.section = .loginItems }.keyboardShortcut("7")
                Button("Leftovers") { model.section = .leftovers }.keyboardShortcut("8")
                Toggle("Group by App", isOn: $model.groupByApp)
                    .keyboardShortcut("g", modifiers: [.command, .shift])
                Divider()
                Button(model.showInspector ? "Hide Inspector" : "Show Inspector") { model.showInspector.toggle() }
                    .keyboardShortcut("i", modifiers: [.command, .option])
                Divider()
            }
        }
    }
}

struct ContentView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 210, ideal: 250, max: 340)
        } detail: {
            Group {
                if model.snapshot.apps.isEmpty {
                    VStack(spacing: 12) {
                        ProgressView()
                        Text(model.progress).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    switch model.section {
                    case .overview: OverviewView()
                    case .apps: AppsTable()
                    case .schemes: if model.groupByApp { GroupedSchemesTable() } else { SchemesTable() }
                    case .types: if model.groupByApp { GroupedTypesTable() } else { TypesTable() }
                    case .extensions: if model.groupByApp { GroupedExtensionsTable() } else { ExtensionsTable() }
                    case .overrides: OverridesTable()
                    case .loginItems: LoginItemsView()
                    case .leftovers: LeftoversView()
                    case .insight(let rule): InsightView(rule: rule)
                    }
                }
            }
            .navigationTitle(model.section == .overview ? "Handlers" : sectionTitle)
            .navigationSubtitle(model.progress)
            .inspector(isPresented: $model.showInspector) {
                InspectorView()
                    .inspectorColumnWidth(min: 320, ideal: 400, max: 600)
            }
        }
        .searchable(text: $model.search, placement: .toolbar, prompt: "Name, bundle ID, scheme, type…")
        .toolbar {
            ToolbarItem(placement: .navigation) {
                HStack(spacing: 4) {
                    Toggle(isOn: $model.showApple) { Label("Apple", systemImage: "apple.logo") }
                        .help("Show Apple apps")
                    Toggle(isOn: $model.showThirdParty) { Label("Third-party", systemImage: "shippingbox") }
                        .help("Show third-party apps")
                }
                .toggleStyle(.button)
                .labelStyle(.titleAndIcon)
            }
            ToolbarItem {
                Toggle(isOn: $model.groupByApp) { Label("Group by App", systemImage: "list.bullet.indent") }
                    .toggleStyle(.button)
                    .disabled(!model.sectionSupportsGrouping)
                    .help("Show URL schemes, file types and extensions as a tree under each app")
            }
            ToolbarItem {
                Button { model.refresh() } label: { Label("Rescan", systemImage: "arrow.clockwise") }
                    .disabled(model.scanning)
                    .help("Read the Launch Services database again")
            }
            ToolbarItem {
                Button { model.export() } label: { Label("Export", systemImage: "square.and.arrow.up") }
                    .disabled(model.snapshot.apps.isEmpty)
                    .help("Export everything as JSON")
            }
            ToolbarItem {
                Button { model.showInspector.toggle() } label: { Label("Inspector", systemImage: "sidebar.right") }
                    .help("Show or hide the inspector")
            }
        }
        .alert(unregisterTitle, isPresented: Binding(get: { !model.pendingUnregister.isEmpty }, set: { if !$0 { model.pendingUnregister = [] } })) {
            Button("Unregister", role: .destructive) { model.confirmUnregister() }
            Button("Cancel", role: .cancel) { model.pendingUnregister = [] }
        } message: {
            let names = model.pendingUnregister.prefix(5).map { URL(fileURLWithPath: $0).lastPathComponent }
            let more = model.pendingUnregister.count > 5 ? "\n…and \(model.pendingUnregister.count - 5) more" : ""
            Text(names.joined(separator: "\n") + more + (model.pendingUnregister.count == 1
                ? "\n\nThis bundle is already gone from disk. Unregistering removes its leftover entry from your Launch Services database, so its URL schemes and file types are no longer claimed."
                : "\n\nThese bundles are already gone from disk. Unregistering removes their leftover entries from your Launch Services database, so their URL schemes and file types are no longer claimed."))
        }
        .alert("Remove this orphaned launch item?", isPresented: Binding(get: { model.pendingLaunchRemoval != nil }, set: { if !$0 { model.pendingLaunchRemoval = nil } })) {
            Button("Remove", role: .destructive) { model.confirmLaunchRemoval() }
            Button("Cancel", role: .cancel) { model.pendingLaunchRemoval = nil }
        } message: {
            let i = model.pendingLaunchRemoval
            Text((i?.label ?? "") + "\n\nIts program \(i?.program ?? "") no longer exists. "
                 + (i?.scope == .userAgent ? "The plist will be unloaded and moved to the Trash."
                    : "The helper will unload it and move the plist to \(HelperConstants.backupRoot)."))
        }
        .alert("Remove \(model.pendingLaunchBatch.count) orphaned user agents?", isPresented: Binding(get: { !model.pendingLaunchBatch.isEmpty }, set: { if !$0 { model.pendingLaunchBatch = [] } })) {
            Button("Remove", role: .destructive) { model.confirmLaunchBatch() }
            Button("Cancel", role: .cancel) { model.pendingLaunchBatch = [] }
        } message: {
            Text(model.pendingLaunchBatch.map(\.label).joined(separator: "\n") + "\n\nTheir programs no longer exist. Each plist is unloaded and moved to the Trash.")
        }
        .alert("Move \(model.pendingTrash.count) item\(model.pendingTrash.count == 1 ? "" : "s") to the Trash?", isPresented: Binding(get: { !model.pendingTrash.isEmpty }, set: { if !$0 { model.pendingTrash = [] } })) {
            Button("Move to Trash", role: .destructive) { model.confirmTrash() }
            Button("Cancel", role: .cancel) { model.pendingTrash = [] }
        } message: {
            let names = model.pendingTrash.prefix(6).map { URL(fileURLWithPath: $0).lastPathComponent }
            Text(names.joined(separator: "\n") + (model.pendingTrash.count > 6 ? "\n…and \(model.pendingTrash.count - 6) more" : "")
                 + "\n\nYou can put them back from the Trash.")
        }
        .alert("Something went wrong", isPresented: Binding(get: { model.lastError != nil }, set: { if !$0 { model.lastError = nil } })) {
            Button("OK") { model.lastError = nil }
        } message: {
            Text(model.lastError ?? "")
        }
    }

    private var unregisterTitle: String {
        let n = model.pendingUnregister.count
        return n == 1 ? "Unregister this stale entry?" : "Unregister \(n) stale entries?"
    }

    private var sectionTitle: String {
        if case .insight(let rule) = model.section { return model.insight(rule)?.title ?? "Insight" }
        return model.section.title
    }
}

struct SidebarView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        let s = model.snapshot
        List(selection: Binding<AppSection?>(get: {
            if case .insight = model.section { return nil }
            return model.section
        }, set: { if let v = $0 { model.section = v } })) {
            Section("Inventory") {
                row(.overview, "gauge.with.dots.needle.33percent", nil)
                row(.apps, "square.grid.2x2", s.apps.count)
                row(.schemes, "link", s.schemes.count)
                row(.types, "doc.on.doc", s.contentTypes.count)
                row(.extensions, "puzzlepiece.extension", s.extensions.count)
                row(.overrides, "hand.point.up.left", s.overrides.count)
            }
            Section("Cleanup") {
                row(.loginItems, "clock.arrow.circlepath", s.launchItems.count)
                row(.leftovers, "trash", Set(s.leftovers.map(\.identifier)).count)
            }
        }
        .listStyle(.sidebar)
    }

    private func row(_ section: AppSection, _ icon: String, _ count: Int?) -> some View {
        Label {
            HStack {
                Text(section.title)
                Spacer()
                if let count { Text("\(count)").foregroundStyle(.secondary).monospacedDigit() }
            }
        } icon: {
            Image(systemName: icon)
        }
        .tag(section)
    }
}

