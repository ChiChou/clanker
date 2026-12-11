import SwiftUI
import PanicRoomCore

struct ReportsView: View {
    @Environment(AppModel.self) private var model
    @State private var sortOrder = [KeyPathComparator(\Report.timestamp, order: .reverse)]
    @SceneStorage("reportColumns") private var columns = TableColumnCustomization<Report>()

    var body: some View {
        @Bindable var model = model
        let rows = model.filteredReports.sorted(using: sortOrder)
        HSplitView {
            VStack(spacing: 0) {
                Table(rows, selection: $model.selectedReportID, sortOrder: $sortOrder, columnCustomization: $columns) {
                    TableColumn("Date", value: \.timestamp) { r in
                        Text(compactDate.string(from: r.timestamp)).monospacedDigit()
                            .help(r.timestamp.formatted(date: .complete, time: .standard))
                    }
                    .width(min: 96, ideal: 104)
                    .customizationID("date")
                    TableColumn("Kind", value: \.kind.label) { r in KindBadge(kind: r.kind) }
                        .width(min: 104, ideal: 116)
                        .customizationID("kind")
                    TableColumn("Process", value: \.process) { r in
                        HStack(spacing: 4) {
                            Text(r.process).fontWeight(.medium)
                            if !r.duplicatePaths.isEmpty {
                                Image(systemName: "doc.on.doc").font(.subheadline).foregroundStyle(.secondary)
                                    .help("\(r.duplicatePaths.count) duplicate file(s)")
                            }
                        }
                    }
                    .width(min: 110, ideal: 170)
                    .customizationID("process")
                    TableColumn("Version", value: \.versionText).width(min: 50, ideal: 80)
                        .customizationID("version")
                    TableColumn("Cause", value: \.exceptionText) { r in Text(r.exceptionText).help(r.exceptionText) }
                        .width(min: 80, ideal: 150)
                        .customizationID("cause")
                    TableColumn("Summary", value: \.title) { r in Text(r.title).foregroundStyle(.secondary).help(r.title) }
                        .width(min: 120, ideal: 260)
                        .customizationID("summary")
                    TableColumn("OS", value: \.osText).width(min: 60, ideal: 140)
                        .customizationID("os")
                        .defaultVisibility(.hidden)
                    TableColumn("Device", value: \.deviceText).width(min: 60, ideal: 90)
                        .customizationID("device")
                        .defaultVisibility(.hidden)
                }
                .onExitCommand { model.selectedReportID = nil }
                .contextMenu(forSelectionType: Report.ID.self) { ids in
                    if let id = ids.first, let r = model.byID[id] {
                        Button("Show Issue Group") { model.showGroup(r.signature) }
                        Divider()
                        ReportRuleActions(report: r)
                        Divider()
                        Button("Save As…") { model.saveAs(r) }
                        ShareLink("Share…", item: URL(fileURLWithPath: r.path))
                        Button("Reveal in Finder") { model.reveal(r.path) }
                        Button("Copy Path") { copyToPasteboard(r.path) }
                    }
                }
                Divider()
                HStack {
                    Text("\(rows.count) report\(rows.count == 1 ? "" : "s")")
                    if model.isSearching { Text("matching “\(model.searchText)”").foregroundStyle(.secondary) }
                    Spacer()
                }
                .font(.subheadline)
                .padding(.horizontal, 10).padding(.vertical, 5)
            }
            .frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)

            if let id = model.selectedReportID, let r = model.byID[id] {
                ReportDetailView(report: r)
                    .id(r.id)
                    .frame(minWidth: 420, idealWidth: 600, maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .navigationTitle("Reports")
        .onChange(of: rows.map(\.id)) { _, ids in
            if let sel = model.selectedReportID, !ids.contains(sel) { model.selectedReportID = nil }
        }
    }
}
