import SwiftUI
import PanicRoomCore

struct SidebarView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        List(selection: $model.sidebar) {
            Section("Analyze") {
                Label("Dashboard", systemImage: "chart.bar.xaxis").tag(SidebarItem.dashboard)
                Label {
                    HStack { Text("Reports"); Spacer(); CountBadge(n: RuleEngine.apply(model.rules, to: model.allReports).count) }
                } icon: { Image(systemName: "list.bullet.rectangle") }
                    .tag(SidebarItem.reports)
                Label {
                    HStack { Text("Issues"); Spacer(); CountBadge(n: Set(RuleEngine.apply(model.rules, to: model.allReports).map(\.signature)).count) }
                } icon: { Image(systemName: "square.stack.3d.up") }
                    .tag(SidebarItem.groups)
            }
            Section {
                ForEach(model.sources) { s in
                    let count = countFor(s)
                    Label {
                        HStack {
                            Text(s.label).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            CountBadge(n: count)
                        }
                    } icon: {
                        Image(systemName: s.isDevice ? "iphone" : "folder")
                    }
                    .help(s.path)
                    .tag(SidebarItem.source(s.path))
                    .contextMenu {
                        Button("Reveal in Finder") { model.reveal(s.path) }
                        Button("Remove Source", role: .destructive) { model.removeSource(s) }
                    }
                }
                Button { model.openFolderPanel() } label: { Label("Add Folder…", systemImage: "plus") }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
            } header: {
                Text("Sources")
            }
            Section("Device") {
                Button { model.showDeviceSheet = true } label: { Label("Import from Device…", systemImage: "iphone.and.arrow.forward") }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom) {
            if let r = model.lastIndexResult {
                Text("\(model.allReports.count) reports from \(r.scanned) files" + (r.failures.isEmpty ? "" : ", \(r.failures.count) failed"))
                    .font(.subheadline).foregroundStyle(.secondary)
                    .padding(8)
                    .help(r.failures.prefix(20).joined(separator: "\n"))
            }
        }
    }

    private func countFor(_ s: Source) -> Int {
        let prefix = s.path.hasSuffix("/") ? s.path : s.path + "/"
        return model.allReports.reduce(0) { $0 + ($1.path.hasPrefix(prefix) ? 1 : 0) }
    }
}

struct CountBadge: View {
    var n: Int
    var body: some View {
        Text("\(n)")
            .font(.subheadline.monospacedDigit())
            .foregroundStyle(.secondary)
    }
}
