import SwiftUI
import Charts
import PanicRoomCore

struct DashboardView: View {
    @Environment(AppModel.self) private var model
    @State private var showAllInsights = false

    var body: some View {
        let reports = model.filteredReports
        let groups = Analytics.groups(reports)
        let insights = Analytics.insights(reports, groups: groups)
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header(reports)
                tiles(reports, groups)
                if reports.isEmpty {
                    ContentUnavailableView("No reports match", systemImage: "magnifyingglass",
                                           description: Text("Adjust the search, time range or filters."))
                } else {
                    if !insights.isEmpty { insightsCard(insights) }
                    timeline(reports)
                    HStack(alignment: .top, spacing: 16) {
                        topProcesses(reports)
                        kindDonut(reports)
                    }
                    HStack(alignment: .top, spacing: 16) {
                        exceptionBreakdown(reports)
                        hourly(reports)
                    }
                    topIssues(groups)
                    HStack(alignment: .top, spacing: 16) {
                        versionTable(title: "OS Builds", rows: Analytics.countBy(reports) { r in r.osVersion.map { "\($0) (\(r.osBuild ?? "?"))" } })
                        versionTable(title: "Devices", rows: Analytics.countBy(reports) { $0.device.map { "\(Knowledge.deviceName($0)) (\($0))" } })
                    }
                }
            }
            .padding(20)
        }
        .navigationTitle(title)
    }

    private var title: String {
        if case .source(let p) = model.sidebar { return (p as NSString).lastPathComponent }
        return "Dashboard"
    }

    @ViewBuilder
    private func header(_ reports: [Report]) -> some View {
        if let first = reports.map(\.timestamp).min(), let last = reports.map(\.timestamp).max() {
            Text("\(first.formatted(date: .abbreviated, time: .omitted)) – \(last.formatted(date: .abbreviated, time: .omitted))")
                .font(.subheadline).foregroundStyle(.secondary)
        }
    }

    private func tiles(_ reports: [Report], _ groups: [CrashGroup]) -> some View {
        let crashes = reports.filter { $0.kind == .crash }
        let realFaults = crashes.filter { $0.signal != "SIGKILL" }.count
        let procs = Set(reports.filter { $0.kind.isFailure }.map(\.process)).count
        let dup = reports.reduce(0) { $0 + $1.duplicatePaths.count }
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 6), spacing: 12) {
            StatTile(title: "Reports", value: "\(reports.count)", subtitle: dup > 0 ? "\(dup) duplicates merged" : "unique incidents")
            StatTile(title: "Issues", value: "\(groups.count)", subtitle: "distinct signatures")
            StatTile(title: "Crashes", value: "\(crashes.count)", subtitle: "\(realFaults) code faults", tint: .red)
            StatTile(title: "Jetsam", value: "\(reports.filter { $0.kind == .jetsam }.count)", subtitle: "memory pressure", tint: .purple)
            StatTile(title: "Panics", value: "\(reports.filter { $0.kind == .panic }.count)", subtitle: "device reboots",
                     tint: reports.contains { $0.kind == .panic } ? ReportKind.panic.color : .secondary)
            StatTile(title: "Processes", value: "\(procs)", subtitle: "with failures")
        }
    }

    private func timeline(_ reports: [Report]) -> some View {
        let buckets = Analytics.daily(reports) { $0.kind.label }
        let kinds = ReportKind.allCases.filter { k in reports.contains { $0.kind == k } }
        return Card(title: "Reports per Day", subtitle: "stacked by kind") {
            Chart(buckets) { b in
                BarMark(x: .value("Day", b.date ?? Date(), unit: .day), y: .value("Reports", b.count))
                    .foregroundStyle(by: .value("Kind", b.series))
            }
            .chartForegroundStyleScale(domain: kinds.map(\.label), range: kinds.map(\.color))
            .chartLegend(position: .bottom, alignment: .leading)
            .frame(height: 220)
        }
    }

    private func topProcesses(_ reports: [Report]) -> some View {
        Card(title: "Top Processes", subtitle: "Click a row to see its reports. Right-click to filter.") {
            TopProcessBars(rows: ProcessRow.top(reports))
        }
    }

    private func kindDonut(_ reports: [Report]) -> some View {
        let rows = Analytics.countBy(reports) { $0.kind.rawValue }.compactMap { k, n in ReportKind(rawValue: k).map { ($0, n) } }
        return Card(title: "By Kind") {
            Chart(rows, id: \.0) { k, n in
                SectorMark(angle: .value("Count", n), innerRadius: .ratio(0.6), angularInset: 1.5)
                    .foregroundStyle(k.color)
                    .cornerRadius(3)
            }
            .frame(height: 170)
            VStack(alignment: .leading, spacing: 4) {
                ForEach(rows, id: \.0) { k, n in
                    HStack {
                        Circle().fill(k.color).frame(width: 8, height: 8)
                        Text(k.label).font(.subheadline)
                        Spacer()
                        Text("\(n)").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { model.showReports(matching: "kind:\(k.rawValue)") }
                }
            }
        }
        .frame(width: 280)
    }

    private func exceptionBreakdown(_ reports: [Report]) -> some View {
        let crashes = reports.filter { $0.kind == .crash || $0.kind == .userFault }
        let rows = Analytics.countBy(crashes) { r -> String in
            if r.signal == "SIGKILL", let ns = r.terminationNamespace {
                let d = Knowledge.terminationDescription(namespace: ns, code: r.terminationCode)?.short ?? ""
                return "\(ns) \(r.terminationCodeHex ?? "") \(d)"
            }
            return [r.exceptionType, r.signal].compactMap { $0 }.joined(separator: " / ")
        }.prefix(8)
        return Card(title: "Crash Causes", subtitle: "exception type or termination reason") {
            if rows.isEmpty {
                Text("No crashes in selection").foregroundStyle(.secondary).font(.callout)
            } else {
                Chart(Array(rows), id: \.0) { k, n in
                    BarMark(x: .value("Count", n), y: .value("Cause", k))
                        .foregroundStyle(.red.gradient)
                        .annotation(position: .trailing) { Text("\(n)").font(.subheadline).foregroundStyle(.secondary) }
                }
                .chartYAxis { AxisMarks { _ in AxisValueLabel().font(.subheadline) } }
                .frame(height: max(120, CGFloat(rows.count) * 28))
            }
        }
    }

    private func hourly(_ reports: [Report]) -> some View {
        let buckets = Analytics.hourly(reports)
        return Card(title: "Time of Day", subtitle: "local hour") {
            Chart(buckets) { b in
                BarMark(x: .value("Hour", Int(b.key) ?? 0), y: .value("Reports", b.count), width: .fixed(9))
                    .foregroundStyle(.blue.gradient)
            }
            .chartXScale(domain: -0.5...23.5)
            .chartXAxis {
                AxisMarks(values: Array(stride(from: 0, to: 24, by: 3))) { v in
                    AxisGridLine()
                    AxisValueLabel { Text(String(format: "%02d:00", v.as(Int.self) ?? 0)).font(.subheadline) }
                }
            }
            .frame(height: 160)
        }
        .frame(minWidth: 320, maxWidth: 420)
    }

    private func insightsCard(_ insights: [Insight]) -> some View {
        Card(title: "Insights", subtitle: "automatically derived from the current selection") {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(insights.prefix(showAllInsights ? insights.count : 5)) { i in
                    InsightRow(insight: i, action: action(for: i))
                }
                if insights.count > 5 {
                    Button(showAllInsights ? "Show fewer" : "Show all \(insights.count) insights") { showAllInsights.toggle() }
                        .buttonStyle(.link)
                }
            }
        }
    }

    private func action(for i: Insight) -> (() -> Void)? {
        if let s = i.signature { return { model.showGroup(s) } }
        if let p = i.process { return { model.showReports(matching: "process:\(p)") } }
        return nil
    }

    private func topIssues(_ groups: [CrashGroup]) -> some View {
        let failures = groups.filter { $0.kind.isFailure }.prefix(8)
        let allDays = Set(model.filteredReports.map(\.day)).sorted()
        return Card(title: "Top Issues", subtitle: "grouped & de-duplicated by signature") {
            VStack(spacing: 0) {
                ForEach(Array(failures)) { g in
                    Button { model.showGroup(g.id) } label: {
                        HStack(spacing: 10) {
                            KindBadge(kind: g.kind, compact: true)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(g.process).font(.callout.weight(.semibold))
                                Text(g.title).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer()
                            Sparkline(days: allDays, reports: model.filteredReports.filter { $0.signature == g.id }, color: g.kind.color)
                                .frame(width: 140, height: 26)
                            Text("\(g.count)").font(.title3.monospacedDigit().weight(.semibold)).frame(width: 56, alignment: .trailing)
                        }
                        .padding(.vertical, 6)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        if let r = g.reportIDs.first.flatMap({ model.byID[$0] }) { ReportRuleActions(report: r) }
                    }
                    Divider()
                }
            }
        }
    }

    private func versionTable(title: String, rows: [(String, Int)]) -> some View {
        Card(title: title) {
            let total = max(1, rows.reduce(0) { $0 + $1.1 })
            VStack(spacing: 6) {
                ForEach(rows.prefix(6), id: \.0) { k, n in
                    HStack {
                        Text(k).font(.subheadline).lineLimit(1)
                        Spacer()
                        ProgressView(value: Double(n), total: Double(total)).frame(width: 90)
                        Text("\(n)").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary).frame(width: 40, alignment: .trailing)
                    }
                }
            }
        }
    }
}

struct Sparkline: View {
    var days: [Date]
    var reports: [Report]
    var color: Color = .red

    var body: some View {
        var counts: [Date: Int] = [:]
        for r in reports { counts[r.day, default: 0] += 1 }
        let points = days.map { ($0, counts[$0] ?? 0) }
        return Chart(points, id: \.0) { d, n in
            AreaMark(x: .value("Day", d), y: .value("n", n))
                .foregroundStyle(color.opacity(0.18))
                .interpolationMethod(.monotone)
            LineMark(x: .value("Day", d), y: .value("n", n))
                .foregroundStyle(color)
                .interpolationMethod(.monotone)
        }
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
    }
}

struct ProcessRow: Identifiable {
    var id: String { process }
    var process: String
    var kinds: [(ReportKind, Int)]
    var total: Int

    static func top(_ reports: [Report], limit: Int = 10) -> [ProcessRow] {
        var counts: [String: [ReportKind: Int]] = [:]
        for r in reports { counts[r.process, default: [:]][r.kind, default: 0] += 1 }
        let rows = counts.map { p, ks -> ProcessRow in
            let ordered = ReportKind.allCases.compactMap { k in ks[k].map { (k, $0) } }
            return ProcessRow(process: p, kinds: ordered, total: ks.values.reduce(0, +))
        }
        return Array(rows.sorted { $0.total == $1.total ? $0.process < $1.process : $0.total > $1.total }.prefix(limit))
    }
}

struct TopProcessBars: View {
    @Environment(AppModel.self) private var model
    var rows: [ProcessRow]

    var body: some View {
        let maxTotal = max(1, rows.first?.total ?? 1)
        VStack(spacing: 6) {
            ForEach(rows) { row in
                ProcessBarRow(row: row, maxTotal: maxTotal)
                    .contentShape(Rectangle())
                    .onTapGesture { model.showReports(matching: "process:\(row.process)") }
                    .contextMenu {
                        Button("Hide Process “\(row.process)”") { model.exclude(.process, row.process) }
                        Button("Only Process “\(row.process)”") { model.includeOnly(.process, row.process) }
                    }
            }
        }
    }
}

struct ProcessBarRow: View {
    var row: ProcessRow
    var maxTotal: Int

    var body: some View {
        HStack(spacing: 8) {
            Text(row.process)
                .font(.subheadline)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(width: 150, alignment: .trailing)
            GeometryReader { geo in
                HStack(spacing: 1) {
                    ForEach(row.kinds, id: \.0) { item in
                        segment(item.0, item.1, width: geo.size.width)
                    }
                }
            }
            .frame(height: 14)
            Text(String(row.total))
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 40, alignment: .trailing)
        }
    }

    private func segment(_ kind: ReportKind, _ n: Int, width: CGFloat) -> some View {
        let w: CGFloat = max(2, width * CGFloat(n) / CGFloat(maxTotal))
        return RoundedRectangle(cornerRadius: 2)
            .fill(kind.color)
            .frame(width: w)
            .help("\(kind.label): \(n)")
    }
}
