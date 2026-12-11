import SwiftUI
import Charts
import PanicRoomCore

struct GroupsView: View {
    @Environment(AppModel.self) private var model
    @State private var sortOrder = [KeyPathComparator(\CrashGroup.count, order: .reverse)]
    @SceneStorage("issueColumns") private var columns = TableColumnCustomization<CrashGroup>()

    var body: some View {
        @Bindable var model = model
        let groups = model.filteredGroups.sorted(using: sortOrder)
        HSplitView {
            VStack(spacing: 0) {
                Table(groups, selection: $model.selectedGroupID, sortOrder: $sortOrder, columnCustomization: $columns) {
                    TableColumn("Count", value: \.count) { g in
                        Text("\(g.count)").monospacedDigit().fontWeight(.semibold)
                    }
                    .width(min: 58, ideal: 64)
                    .customizationID("count")
                    TableColumn("Kind", value: \.kind.label) { g in KindBadge(kind: g.kind) }
                        .width(min: 104, ideal: 116)
                        .customizationID("kind")
                    TableColumn("Process", value: \.process) { g in Text(g.process).fontWeight(.medium).help(g.process) }
                        .width(min: 110, ideal: 170)
                        .customizationID("process")
                    TableColumn("Issue", value: \.title) { g in Text(g.title).lineLimit(2).help(g.title) }
                        .width(min: 160, ideal: 320)
                        .customizationID("issue")
                    TableColumn("Last Seen", value: \.lastSeen) { g in
                        Text(compactDate.string(from: g.lastSeen)).monospacedDigit()
                            .help(g.lastSeen.formatted(date: .complete, time: .standard))
                    }
                    .width(min: 96, ideal: 104)
                    .customizationID("lastSeen")
                    TableColumn("Versions", value: \.versionCount) { g in Text("\(g.versionCount)").foregroundStyle(.secondary) }
                        .width(min: 56, ideal: 64)
                        .customizationID("versions")
                }
                .onExitCommand { model.selectedGroupID = nil }
                .contextMenu(forSelectionType: CrashGroup.ID.self) { ids in
                    if let id = ids.first, let g = groups.first(where: { $0.id == id }),
                       let r = g.reportIDs.first.flatMap({ model.byID[$0] }) {
                        Button("Show Reports") { model.showReports(matching: "sig:\(g.id)") }
                        Divider()
                        ReportRuleActions(report: r)
                    }
                }
                Divider()
                Text("\(groups.count) issues from \(groups.reduce(0) { $0 + $1.count }) reports")
                    .font(.subheadline).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10).padding(.vertical, 5)
            }
            .frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)

            if let id = model.selectedGroupID,
               let g = groups.first(where: { $0.id == id }) ?? Analytics.groups(model.allReports.filter { $0.signature == id }).first {
                GroupDetailView(group: g)
                    .id(g.id)
                    .frame(minWidth: 420, idealWidth: 600, maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .navigationTitle("Issues")
    }
}

struct GroupDetailView: View {
    @Environment(AppModel.self) private var model
    var group: CrashGroup
    @State private var representative: ReportDetail?

    var body: some View {
        let reports = group.reportIDs.compactMap { model.byID[$0] }
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 8) {
                    KindBadge(kind: group.kind)
                    Spacer(minLength: 0)
                    if let r = group.reportIDs.first.flatMap({ model.byID[$0] }) {
                        Menu("Filter") { ReportRuleActions(report: r) }
                            .menuStyle(.borderlessButton)
                            .fixedSize()
                    }
                    Button("Show Reports") { model.showReports(matching: "sig:\(group.id)") }
                        .fixedSize()
                    Button { model.selectedGroupID = nil } label: { Image(systemName: "xmark") }
                        .buttonStyle(.borderless)
                        .help("Close (Esc)")
                }
                Text(group.process)
                    .font(.title2.bold())
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                Text(group.title).font(.callout).textSelection(.enabled)

                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), spacing: 10) {
                    StatTile(title: "Occurrences", value: "\(group.count)")
                    StatTile(title: "First Seen", value: group.firstSeen.formatted(.dateTime.month(.abbreviated).day()), subtitle: group.firstSeen.formatted(date: .omitted, time: .shortened))
                    StatTile(title: "Last Seen", value: group.lastSeen.formatted(.dateTime.month(.abbreviated).day()), subtitle: group.lastSeen.formatted(date: .omitted, time: .shortened))
                    StatTile(title: "Duplicates", value: "\(group.duplicates)", subtitle: "merged copies")
                }

                Card(title: "Occurrences per Day") {
                    let buckets = Analytics.daily(reports) { $0.appVersion ?? "No version" }
                    let multi = Set(buckets.map(\.series)).count > 1
                    Chart(buckets) { b in
                        BarMark(x: .value("Day", b.date ?? Date(), unit: .day), y: .value("Count", b.count))
                            .foregroundStyle(by: .value("Version", b.series))
                    }
                    .chartLegend(position: .bottom, alignment: .leading)
                    .chartLegend(multi ? .visible : .hidden)
                    .frame(height: 170)
                }

                if let d = representative {
                    let insights = Analytics.insights(for: d, group: nil).filter { $0.title != "Message" || group.kind != .crash || true }
                    ForEach(insights.prefix(3)) { InsightRow(insight: $0) }
                    if !d.lastExceptionBacktrace.isEmpty {
                        Card(title: "Representative Exception Backtrace") { FrameList(frames: d.lastExceptionBacktrace) }
                    } else if let c = d.crashedThreadIndex, c < d.threads.count {
                        Card(title: "Representative Stack", subtitle: d.threads[c].title) { FrameList(frames: d.threads[c].frames) }
                    }
                }

                if !group.topFrames.isEmpty {
                    Card(title: "Signature Frames", subtitle: "used to group these reports") {
                        Text(group.topFrames.joined(separator: "\n")).font(.system(.subheadline, design: .monospaced)).textSelection(.enabled)
                    }
                }

                HStack(alignment: .top, spacing: 12) {
                    distribution("App Versions", group.appVersions, reports.map(\.appVersion))
                    distribution("OS Builds", group.osVersions, reports.map { r in r.osVersion.map { "\($0) (\(r.osBuild ?? "?"))" } })
                }

                Card(title: "Reports", subtitle: "most recent first") {
                    VStack(spacing: 0) {
                        ForEach(reports.prefix(50)) { r in
                            Button {
                                model.selectedReportID = r.id
                                model.showReports(matching: "sig:\(group.id)")
                            } label: {
                                HStack {
                                    Text(shortDate.string(from: r.timestamp)).monospacedDigit()
                                    Text(r.appVersion ?? "").foregroundStyle(.secondary)
                                    Spacer()
                                    Text(r.fileName).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                                }
                                .font(.subheadline)
                                .padding(.vertical, 3)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            Divider()
                        }
                        if reports.count > 50 { Text("+ \(reports.count - 50) more").font(.subheadline).foregroundStyle(.secondary) }
                    }
                }
            }
            .padding(16)
        }
        .task(id: group.id) {
            if let r = reports.first { representative = await model.loadDetail(r) }
        }
    }

    private func distribution(_ title: String, _ keys: [String], _ values: [String?]) -> some View {
        var c: [String: Int] = [:]
        for v in values.compactMap({ $0 }) { c[v, default: 0] += 1 }
        return Card(title: title) {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(keys.prefix(6), id: \.self) { k in
                    HStack {
                        Text(k).font(.subheadline).lineLimit(1)
                        Spacer()
                        Text("\(c[k] ?? 0)").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
                if keys.isEmpty { Text("None").foregroundStyle(.secondary) }
            }
        }
    }
}
