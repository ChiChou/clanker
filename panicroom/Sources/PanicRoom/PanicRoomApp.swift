import SwiftUI
import AppKit
import PanicRoomCore

@main
struct PanicRoomApp: App {
    @State private var model = AppModel()

    init() {
        // Allows `swift run` to show a regular, focusable app window.
        NSApplication.shared.setActivationPolicy(.regular)
        DispatchQueue.main.async { NSApplication.shared.activate(ignoringOtherApps: true) }
    }

    var body: some Scene {
        WindowGroup("PanicRoom") {
            ContentView()
                .environment(model)
                .frame(minWidth: 1200, minHeight: 720)
        }
        .commands {
            CommandGroup(after: .newItem) {
                Button("Analyze Folder…") { model.openFolderPanel() }
                    .keyboardShortcut("o")
                Button("Import from Device…") { model.showDeviceSheet = true }
                    .keyboardShortcut("i", modifiers: [.command, .shift])
                Divider()
                Button("Reindex") { model.reindex() }
                    .keyboardShortcut("r")
            }
            CommandGroup(after: .textEditing) {
                Button("Find…") { SearchField.focus() }
                    .keyboardShortcut("f")
            }
            CommandGroup(replacing: .saveItem) {
                Button("Save As…") { if let r = model.currentReport { model.saveAs(r) } }
                    .keyboardShortcut("s", modifiers: [.command, .shift])
                    .disabled(model.currentReport == nil)
            }
            CommandGroup(after: .saveItem) {
                if let r = model.currentReport {
                    ShareLink("Share", item: URL(fileURLWithPath: r.path))
                } else {
                    Button("Share") {}.disabled(true)
                }
            }
            CommandGroup(before: .toolbar) {
                Button("Dashboard") { model.sidebar = .dashboard }.keyboardShortcut("1")
                Button("Reports") { model.sidebar = .reports }.keyboardShortcut("2")
                Button("Issues") { model.sidebar = .groups }.keyboardShortcut("3")
                Divider()
            }
        }

        Settings {
            SettingsView()
                .environment(model)
        }
    }
}

struct ContentView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 200, ideal: 230, max: 320)
        } detail: {
            Group {
                if model.allReports.isEmpty && model.indexing == nil {
                    WelcomeView()
                } else {
                    VStack(spacing: 0) {
                        FilterBar()
                        Group {
                            switch model.sidebar {
                            case .reports: ReportsView()
                            case .groups: GroupsView()
                            case .dashboard, .source, .none: DashboardView()
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
        }
        .toolbar { MainToolbar() }
        .sheet(isPresented: $model.showDeviceSheet) { DeviceImportView().environment(model) }
        .sheet(isPresented: $model.showCustomRule) { CustomRuleSheet().environment(model) }
        .alert("Error", isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
            Button("OK") { model.errorMessage = nil }
        } message: {
            Text(model.errorMessage ?? "")
        }
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            Task { @MainActor in
                var urls: [URL] = []
                for p in providers {
                    if let u = try? await p.loadItem(forTypeIdentifier: "public.file-url") as? Data,
                       let url = URL(dataRepresentation: u, relativeTo: nil) { urls.append(url) }
                }
                if !urls.isEmpty { model.addFolders(urls) }
            }
            return true
        }
    }
}

struct MainToolbar: ToolbarContent {
    @Environment(AppModel.self) private var model

    var body: some ToolbarContent {
        @Bindable var model = model
        ToolbarItemGroup(placement: .navigation) {
            if let p = model.indexing {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(p.total > 0 ? "\(p.phase) \(p.done)/\(p.total)" : p.phase)
                        .font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                }
            }
        }
        ToolbarItemGroup(placement: .primaryAction) {
            Picker("Time", selection: $model.timeRange) {
                ForEach(TimeRange.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.menu)
            .help("Time range")

            Button { model.showDeviceSheet = true } label: { Label("Import from Device", systemImage: "iphone.and.arrow.forward") }
                .help("Copy crash logs from a connected, unlocked device")
            Button { model.openFolderPanel() } label: { Label("Analyze Folder", systemImage: "folder.badge.plus") }
                .help("Add a local folder of crash logs")
            Button { model.reindex() } label: { Label("Reindex", systemImage: "arrow.clockwise") }
                .disabled(model.indexing != nil)
                .help("Rescan sources for new or changed logs")
            if let r = model.currentReport {
                ShareLink(item: URL(fileURLWithPath: r.path)) {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
                .help("Share the raw .ips file")
            } else {
                Button {} label: { Label("Share", systemImage: "square.and.arrow.up") }
                    .disabled(true)
                    .help("Select a report to share its raw .ips file")
            }
            SearchField(text: $model.searchText, prompt: "Search")
                .frame(minWidth: 160, idealWidth: 240, maxWidth: 320)
        }
    }
}

/// Native NSSearchField, so it can sit anywhere in the toolbar (`.searchable` always takes the last slot).
struct SearchField: NSViewRepresentable {
    @Binding var text: String
    var prompt: String

    /// The toolbar's field, for ⌘F.
    nonisolated(unsafe) static weak var current: NSSearchField?

    static func focus() {
        guard let f = current else { return }
        f.window?.makeFirstResponder(f)
    }

    func makeNSView(context: Context) -> NSSearchField {
        let f = NSSearchField()
        f.placeholderString = prompt
        f.sendsSearchStringImmediately = true
        f.delegate = context.coordinator
        f.target = context.coordinator
        f.action = #selector(Coordinator.changed(_:))
        SearchField.current = f
        return f
    }

    func updateNSView(_ f: NSSearchField, context: Context) {
        if f.stringValue != text { f.stringValue = text }
    }

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    final class Coordinator: NSObject, NSSearchFieldDelegate {
        var text: Binding<String>
        init(text: Binding<String>) { self.text = text }
        @objc func changed(_ sender: NSSearchField) { text.wrappedValue = sender.stringValue }
        func controlTextDidChange(_ n: Notification) {
            if let f = n.object as? NSSearchField { text.wrappedValue = f.stringValue }
        }
    }
}

struct WelcomeView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "exclamationmark.triangle.text.page")
                .font(.system(size: 56, weight: .light))
                .foregroundStyle(.secondary)
            Text("PanicRoom").font(.largeTitle.bold())
            Text("Analyze iOS crash logs: visualize, group, symbolicate and search.\nDrop a folder of .ips files here, or pull logs straight from a device.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            HStack(spacing: 12) {
                Button { model.openFolderPanel() } label: { Label("Analyze Folder…", systemImage: "folder") }
                    .controlSize(.large).buttonStyle(.borderedProminent)
                Button { model.showDeviceSheet = true } label: { Label("Import from Device…", systemImage: "iphone") }
                    .controlSize(.large)
                if let synced = DeviceImporter.finderSyncedLogsPath {
                    Button { model.addFolders([URL(fileURLWithPath: synced)]) } label: { Label("Finder-Synced Logs", systemImage: "arrow.triangle.2.circlepath") }
                        .controlSize(.large)
                }
            }
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
