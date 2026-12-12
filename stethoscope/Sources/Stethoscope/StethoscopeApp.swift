import AppKit
import SwiftUI
import StethoscopeCore
import StethoscopeShared

@main
struct StethoscopeApp: App {
    @State private var model = AppModel()

    init() {
        NSApplication.shared.setActivationPolicy(.regular)
        DispatchQueue.main.async { NSApplication.shared.activate(ignoringOtherApps: true) }
    }

    var body: some Scene {
        WindowGroup("Stethoscope") {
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
                let orphans = model.snapshot.launchItems.filter { $0.isOrphaned && $0.scope == .userAgent }
                Button("Remove Orphaned User Agents (\(orphans.count))…") { model.pendingLaunchBatch = orphans }
                    .disabled(orphans.isEmpty)
                Divider()
                ForEach(AppSection.groups.last!.sections, id: \.self) { sec in
                    Button("Review \(sec.title)") { model.section = sec }
                }
                Divider()
                Button(model.helper.state == .enabled ? "Uninstall Privileged Helper" : "Install Privileged Helper…") {
                    model.helper.state == .enabled ? model.helper.uninstall() : model.helper.install()
                }
            }
            CommandGroup(before: .toolbar) {
                let numbered = Array(([AppSection.overview] + AppSection.groups.flatMap(\.sections)).prefix(9))
                ForEach(Array(numbered.enumerated()), id: \.offset) { n, sec in
                    Button(sec.title) { model.section = sec }
                        .keyboardShortcut(KeyEquivalent(Character("\(n + 1)")))
                }
                Divider()
                Picker("Vendors", selection: $model.vendorScope) {
                    ForEach(VendorScope.allCases) { Text($0.title).tag($0) }
                }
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
                    case .apps, .staleApps: AppsTable(stale: model.section == .staleApps).id(model.section)
                    case .schemes: if model.groupByApp { GroupedSchemesTable() } else { SchemesTable() }
                    case .types: if model.groupByApp { GroupedTypesTable() } else { TypesTable() }
                    case .extensions: if model.groupByApp { GroupedExtensionsTable() } else { ExtensionsTable() }
                    case .overrides: OverridesTable()
                    case .loginItems, .agents, .daemons, .orphanedLaunchItems: LoginItemsView(section: model.section).id(model.section)
                    case .appData: LeftoversView()
                    case .plugins: PluginsView()
                    case .packages: PackagesView()
                    case .certificates: CertificatesView()
                    case .hooks, .network, .profiles: ConfigView(section: model.section).id(model.section)
                    case .insight(let rule): InsightView(rule: rule)
                    }
                }
            }
            .navigationTitle(sectionTitle)
            .navigationSubtitle(model.sectionUsesVendor && model.vendorScope != .all
                                ? model.vendorScope.title + " · " + model.progress : model.progress)
            .inspector(isPresented: Binding(get: { model.showInspector && model.inspected != nil && model.section != .overview },
                                            set: { if !$0 && model.inspected != nil { model.showInspector = false } })) {
                InspectorView()
                    .inspectorColumnWidth(min: 320, ideal: 380, max: 600)
            }
            .transaction { $0.disablesAnimations = true; $0.animation = nil }
        }
        .searchable(text: $model.search, placement: .toolbar, prompt: "Name, bundle ID, scheme, type…")
        .toolbar {
            ToolbarItem {
                Menu {
                    Picker("Show", selection: $model.vendorScope) {
                        ForEach(VendorScope.allCases) { Label($0.title, systemImage: $0.icon).tag($0) }
                    }
                    .pickerStyle(.inline)
                } label: {
                    Label("Vendor", systemImage: model.vendorScope == .all ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                }
                .disabled(!model.sectionUsesVendor)
                .help(model.sectionUsesVendor ? "Show apps from all vendors, third parties only, or Apple only" : "This section is not filtered by vendor")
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
                Button { model.export() } label: { Label("Export JSON", systemImage: "square.and.arrow.down") }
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
        .alert("Remove \(model.pendingLaunchBatch.count) orphaned launch item\(model.pendingLaunchBatch.count == 1 ? "" : "s")?", isPresented: Binding(get: { !model.pendingLaunchBatch.isEmpty }, set: { if !$0 { model.pendingLaunchBatch = [] } })) {
            Button("Remove", role: .destructive) { model.confirmLaunchBatch() }
            Button("Cancel", role: .cancel) { model.pendingLaunchBatch = [] }
        } message: {
            Text(model.pendingLaunchBatch.map(\.label).joined(separator: "\n")
                 + "\n\nTheir programs no longer exist. User agents are unloaded and moved to the Trash; items in /Library are unloaded by the helper and moved to \(HelperConstants.backupRoot).")
        }
        .alert("Move \(model.pendingTrash.count) item\(model.pendingTrash.count == 1 ? "" : "s") to the Trash?", isPresented: Binding(get: { !model.pendingTrash.isEmpty }, set: { if !$0 { model.pendingTrash = [] } })) {
            Button("Move to Trash", role: .destructive) { model.confirmTrash() }
            Button("Cancel", role: .cancel) { model.pendingTrash = [] }
        } message: {
            let names = model.pendingTrash.prefix(6).map { URL(fileURLWithPath: $0).lastPathComponent }
            Text(names.joined(separator: "\n") + (model.pendingTrash.count > 6 ? "\n…and \(model.pendingTrash.count - 6) more" : "")
                 + (model.pendingTrash.count == 1 ? "\n\nYou can put it back from the Trash." : "\n\nYou can put them back from the Trash."))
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
        List(selection: Binding<AppSection?>(get: {
            if case .insight = model.section { return nil }
            return model.section
        }, set: { if let v = $0 { model.section = v } })) {
            row(.overview)
            ForEach(AppSection.groups) { g in
                Section(g.title) {
                    ForEach(g.sections, id: \.self) { row($0) }
                }
            }
        }
        .listStyle(.sidebar)
    }

    private func row(_ section: AppSection) -> some View {
        let count = model.sidebarCount(section)
        return Label {
            HStack {
                Text(section.title).lineLimit(1)
                Spacer()
                if let count {
                    if section.isCleanup && count > 0 {
                        Text("\(count)").monospacedDigit().font(.caption.weight(.semibold))
                            .padding(.horizontal, 6).padding(.vertical, 1)
                            .background(Capsule().fill(Color.orange.opacity(0.25)))
                    } else {
                        Text("\(count)").foregroundStyle(.secondary).monospacedDigit()
                    }
                }
            }
        } icon: {
            Image(systemName: section.icon)
        }
        .tag(section)
    }
}

