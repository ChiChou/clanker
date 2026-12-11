import SwiftUI
import PanicRoomCore

struct DeviceImportView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    @State private var devices: [DeviceInfo] = []
    @State private var selected: DeviceInfo.ID?
    @State private var loading = false
    @State private var copying = false
    @State private var log: [String] = []
    @State private var copied = 0
    @State private var error: String?
    @State private var filter = ""
    @State private var finished = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Image(systemName: "iphone.and.arrow.forward").font(.title)
                VStack(alignment: .leading) {
                    Text("Import from Device").font(.title2.bold())
                    Text("Copies crash and diagnostic logs from a connected, unlocked and trusted device. Logs stay on the device.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }

            if !DeviceImporter.isAvailable {
                GroupBox {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("libimobiledevice is required", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        Text("Install it with Homebrew, then reopen this window:")
                        Text("brew install libimobiledevice").font(.system(.body, design: .monospaced)).textSelection(.enabled)
                        if let synced = DeviceImporter.finderSyncedLogsPath {
                            Divider()
                            Text("Alternatively, analyze logs Finder already synced from your devices:")
                            Button("Add Finder-Synced Logs") { model.addFolders([URL(fileURLWithPath: synced)]); dismiss() }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                HStack {
                    Text("Devices").font(.headline)
                    Spacer()
                    if loading { ProgressView().controlSize(.small) }
                    Button { Task { await refresh() } } label: { Label("Refresh", systemImage: "arrow.clockwise") }
                        .disabled(loading || copying)
                }
                List(devices, selection: $selected) { d in
                    HStack {
                        Image(systemName: d.isNetwork ? "wifi" : "cable.connector")
                        VStack(alignment: .leading) {
                            Text(d.displayName).fontWeight(.medium)
                            Text(d.udid).font(.subheadline.monospaced()).foregroundStyle(.secondary)
                            if let e = d.error { Text(e).font(.subheadline).foregroundStyle(.orange) }
                        }
                    }
                    .tag(d.id)
                }
                .frame(height: 130)
                .overlay {
                    if devices.isEmpty && !loading {
                        Text("No devices found. Connect an iPhone via USB, unlock it and tap “Trust”.")
                            .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center).padding()
                    }
                }

                HStack {
                    TextField("Only process name (optional, e.g. MyApp)", text: $filter)
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 300)
                    Spacer()
                    if copying { ProgressView().controlSize(.small); Text("\(copied) files").monospacedDigit().foregroundStyle(.secondary) }
                }

                if !log.isEmpty || error != nil {
                    ScrollViewReader { proxy in
                        ScrollView {
                            VStack(alignment: .leading, spacing: 1) {
                                ForEach(Array(log.suffix(400).enumerated()), id: \.offset) { i, l in
                                    Text(l).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary).id(i)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(height: 120)
                        .padding(6)
                        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 6))
                        .onChange(of: log.count) { proxy.scrollTo(min(log.count, 400) - 1, anchor: .bottom) }
                    }
                    if let error { Label(error, systemImage: "xmark.octagon.fill").foregroundStyle(.red).font(.callout) }
                }
                if finished && error == nil {
                    Label("Copied \(copied) files. They are being indexed now.", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                }
            }

            HStack {
                if let synced = DeviceImporter.finderSyncedLogsPath, DeviceImporter.isAvailable {
                    Button("Add Finder-Synced Logs") { model.addFolders([URL(fileURLWithPath: synced)]); dismiss() }
                        .help(synced)
                }
                Spacer()
                Button(finished ? "Done" : "Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Copy Logs") { Task { await copy() } }
                    .keyboardShortcut(.defaultAction)
                    .disabled(selectedDevice == nil || copying || !DeviceImporter.isAvailable)
            }
        }
        .padding(20)
        .frame(width: 620)
        .task {
            await refresh()
            // Keep watching so a phone plugged in or unlocked while the sheet is open shows up.
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                if !copying { await refresh(quiet: true) }
            }
        }
    }

    private var selectedDevice: DeviceInfo? { devices.first { $0.id == selected } }

    private func refresh(quiet: Bool = false) async {
        if !quiet { loading = true }
        let found = await Task.detached { DeviceImporter.listDevices() }.value
        if found != devices { devices = found }
        if selected == nil || !devices.contains(where: { $0.id == selected }) { selected = devices.first(where: { $0.error == nil })?.id ?? devices.first?.id }
        loading = false
    }

    private func copy() async {
        guard let d = selectedDevice else { return }
        copying = true; finished = false; error = nil; log = []; copied = 0
        let dest = DeviceImporter.destination(for: d)
        log.append("Saving to \(dest.path)")
        do {
            let n = try await DeviceImporter.copyLogs(from: d, to: dest, filter: filter.isEmpty ? nil : filter) { line in
                Task { @MainActor in
                    log.append(line)
                    if line.hasPrefix("Copy:") { copied += 1 }
                }
            }
            copied = n
            finished = true
            if let existing = model.sources.first(where: { $0.path == dest.path }) {
                _ = existing
                model.reindex()
            } else {
                model.addFolders([dest])
            }
        } catch {
            self.error = error.localizedDescription
        }
        copying = false
    }
}

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var selection: String?

    var body: some View {
        @Bindable var model = model
        Form {
            Section {
                List(model.dsymPaths, id: \.self, selection: $selection) { p in
                    Label(p, systemImage: "folder").lineLimit(1).truncationMode(.middle).help(p)
                }
                .frame(height: 120)
                .overlay {
                    if model.dsymPaths.isEmpty {
                        Text("No folders yet. Add the folder with your app's .dSYM or .xcarchive files.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding()
                    }
                }
                HStack {
                    Button("Add Folder…") { model.addDSYMFolderPanel() }
                    Button("Remove") {
                        if let s = selection { model.dsymPaths.removeAll { $0 == s } }
                    }
                    .disabled(selection == nil)
                }
            } header: {
                Text("Symbol Search Paths")
            } footer: {
                Text("Folders are scanned for .dSYM bundles and Mach-O binaries (matched by UUID). Spotlight-indexed dSYMs and Xcode's iOS/watchOS DeviceSupport symbols are used automatically.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            Section("Index") {
                LabeledContent("Reports", value: "\(model.allReports.count)")
                LabeledContent("Database") { PathButton(path: model.store.path) }
                LabeledContent("Device copies") { PathButton(path: DeviceImporter.devicesDirectory.path) }
            }
        }
        .formStyle(.grouped)
        .frame(width: 600, height: 440)
    }
}

/// A path that reveals itself in Finder when clicked.
struct PathButton: View {
    @Environment(AppModel.self) private var model
    var path: String

    var body: some View {
        Button { model.reveal(path) } label: {
            HStack(spacing: 4) {
                Text((path as NSString).abbreviatingWithTildeInPath)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Image(systemName: "arrow.right.circle.fill").foregroundStyle(.secondary)
            }
        }
        .buttonStyle(.plain)
        .help("Reveal in Finder: \(path)")
    }
}
