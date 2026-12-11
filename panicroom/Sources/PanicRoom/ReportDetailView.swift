import SwiftUI
import PanicRoomCore

struct ReportDetailView: View {
    @Environment(AppModel.self) private var model
    var report: Report

    enum Tab: String, CaseIterable, Identifiable {
        case overview = "Overview", threads = "Threads", images = "Images", raw = "Raw"
        var id: String { rawValue }
    }

    @State private var detail: ReportDetail?
    @State private var tab: Tab = .overview
    @State private var symbolicating = false
    @State private var symLog: [String] = []
    @State private var unresolved: [String] = []
    @State private var showAllThreads = false

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if let d = detail {
                Picker("", selection: $tab) {
                    ForEach(Tab.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .padding(.horizontal, 14).padding(.vertical, 8)
                switch tab {
                case .overview: overview(d)
                case .threads: threadsView(d)
                case .images: imagesView(d)
                case .raw: RawTextView(text: d.raw)
                }
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: report.id) { detail = await model.loadDetail(report) }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                KindBadge(kind: report.kind)
                    .fixedSize()
                Text(report.process)
                    .font(.title2.bold())
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .layoutPriority(1)
                    .textSelection(.enabled)
                if let v = report.appVersion {
                    Text(v).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                ShareLink(item: URL(fileURLWithPath: report.path)) {
                    Image(systemName: "square.and.arrow.up")
                }
                .buttonStyle(.borderless)
                .help("Share the raw .ips file")
                Menu {
                    Button("Save As…") { model.saveAs(report) }
                    ShareLink("Share…", item: URL(fileURLWithPath: report.path))
                    Divider()
                    Button("Reveal in Finder") { model.reveal(report.path) }
                    Button("Copy Path") { copyToPasteboard(report.path) }
                    Button("Copy Crashed Thread") { copyToPasteboard(crashedText()) }
                    Button("Copy Signature") { copyToPasteboard(report.signature) }
                    Divider()
                    Button("Show Issue Group") { model.showGroup(report.signature) }
                    Button("Reports from \(report.process)") { model.searchText = "process:\(report.process)" }
                    Divider()
                    ReportRuleActions(report: report)
                } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton)
                .fixedSize()
                Button { model.selectedReportID = nil } label: { Image(systemName: "xmark") }
                    .buttonStyle(.borderless)
                    .help("Close (Esc)")
            }
            Text(report.title).font(.callout).foregroundStyle(.secondary).textSelection(.enabled).lineLimit(3)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 14) { metaItems }
                VStack(alignment: .leading, spacing: 3) { metaItems }
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
        }
        .padding(14)
    }

    @ViewBuilder
    private var metaItems: some View {
        Label(report.timestamp.formatted(date: .abbreviated, time: .standard), systemImage: "clock")
        if let d = report.device { Label(Knowledge.deviceName(d), systemImage: "iphone") }
        if !report.osText.isEmpty { Label(report.osText, systemImage: "gearshape") }
        if let b = report.bundleID { Label(b, systemImage: "shippingbox").lineLimit(1) }
    }

    // MARK: Overview

    private func overview(_ d: ReportDetail) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                let group = model.group(for: report)
                let insights = Analytics.insights(for: d, group: group)
                if !insights.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(insights) { i in
                            InsightRow(insight: i, action: i.signature.map { sig in { model.showGroup(sig) } })
                        }
                    }
                }

                if !d.threads.isEmpty || !d.lastExceptionBacktrace.isEmpty {
                    symbolicationBar(d)
                }

                if !d.lastExceptionBacktrace.isEmpty {
                    Card(title: "Last Exception Backtrace") { FrameList(frames: d.lastExceptionBacktrace) }
                }
                if let c = d.crashedThreadIndex, c < d.threads.count {
                    Card(title: d.threads[c].title) { FrameList(frames: d.threads[c].frames) }
                }
                if !d.killedProcesses.isEmpty {
                    Card(title: "Killed Processes", subtitle: "sorted by resident pages") {
                        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 4) {
                            GridRow {
                                Text("Process").bold(); Text("PID").bold(); Text("Reason").bold(); Text("Memory").bold(); Text("State").bold()
                            }.font(.subheadline)
                            ForEach(d.killedProcesses) { p in
                                GridRow {
                                    Text(p.name)
                                    Text("\(p.pid)").monospacedDigit()
                                    Text(p.reason ?? "")
                                    Text(String(format: "%.1f MB", Double(p.pages) * 16384 / 1_048_576)).monospacedDigit()
                                    Text(p.states.joined(separator: ", ")).foregroundStyle(.secondary)
                                }.font(.subheadline)
                            }
                        }
                    }
                }
                ForEach(Array(d.extraSections.enumerated()), id: \.offset) { _, s in
                    Card(title: s.0) {
                        ScrollView(.horizontal) {
                            Text(s.1).font(.system(.subheadline, design: .monospaced)).textSelection(.enabled)
                        }
                        .frame(maxHeight: 320)
                    }
                }
                if !d.asi.isEmpty {
                    Card(title: "Application Specific Information") {
                        Text(d.asi.joined(separator: "\n")).font(.system(.subheadline, design: .monospaced)).textSelection(.enabled)
                    }
                }
                Card(title: "Details") {
                    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
                        ForEach(Array(d.facts.enumerated()), id: \.offset) { _, f in
                            GridRow {
                                Text(f.0).foregroundStyle(.secondary).gridColumnAlignment(.trailing)
                                Text(f.1).textSelection(.enabled)
                            }
                            .font(.subheadline)
                        }
                        GridRow {
                            Text("File").foregroundStyle(.secondary)
                            Text(report.path).textSelection(.enabled).lineLimit(2).truncationMode(.middle)
                        }.font(.subheadline)
                        GridRow {
                            Text("Signature").foregroundStyle(.secondary)
                            Text(report.signature).font(.system(.subheadline, design: .monospaced)).textSelection(.enabled)
                        }.font(.subheadline)
                    }
                }
            }
            .padding(14)
        }
    }

    private func symbolicationBar(_ d: ReportDetail) -> some View {
        let frames = d.threads.flatMap(\.frames) + d.lastExceptionBacktrace
        let missing = frames.filter { $0.symbol == nil }.count
        let appMissing = frames.filter { $0.symbol == nil && $0.isAppCode }.count
        let done = frames.filter(\.symbolicated).count
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: missing == 0 ? "checkmark.seal.fill" : "wand.and.stars")
                    .foregroundStyle(missing == 0 ? .green : .accentColor)
                if missing == 0 {
                    Text(done > 0 ? "Fully symbolicated (\(done) frames resolved)" : "All frames symbolicated")
                } else {
                    Text("\(missing) of \(frames.count) frames unsymbolicated" + (appMissing > 0 ? " (\(appMissing) in app code)" : ""))
                }
                Spacer()
                if symbolicating { ProgressView().controlSize(.small) }
                Button("Symbolicate") { Task { await runSymbolication(d) } }
                    .disabled(symbolicating || missing == 0)
                SettingsLink { Text("dSYM Folders…") }
            }
            .font(.callout)
            if !unresolved.isEmpty {
                Text("No symbols found for: " + unresolved.prefix(6).joined(separator: ", ") + (unresolved.count > 6 ? " +\(unresolved.count - 6) more" : ""))
                    .font(.subheadline).foregroundStyle(.secondary).lineLimit(3)
                Text("Add a folder with the matching dSYM/.xcarchive in Settings, or connect the device in Xcode once to populate iOS DeviceSupport for system libraries.")
                    .font(.subheadline).foregroundStyle(.tertiary)
            }
            ForEach(symLog, id: \.self) { Text($0).font(.subheadline).foregroundStyle(.secondary) }
        }
        .padding(10)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 8))
    }

    private func runSymbolication(_ d: ReportDetail) async {
        symbolicating = true
        let res = await model.symbolicate(d)
        detail = res.detail
        symLog = res.log
        unresolved = res.unresolvedImages
        symbolicating = false
    }

    private func crashedText() -> String {
        guard let d = detail else { return "" }
        let frames = (d.crashedThreadIndex.flatMap { $0 < d.threads.count ? d.threads[$0].frames : nil }) ?? []
        return frames.map { String(format: "%-3d %-32@ %@", $0.index, $0.imageName as NSString, $0.displaySymbol as NSString) }.joined(separator: "\n")
    }

    // MARK: Threads

    private func threadsView(_ d: ReportDetail) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                symbolicationBar(d)
                Toggle("Show threads without app code", isOn: $showAllThreads).font(.subheadline)
                ForEach(d.threads) { t in
                    if showAllThreads || t.triggered || t.frames.contains(where: \.isAppCode) {
                        DisclosureGroup(isExpanded: .constant(true)) {
                            FrameList(frames: t.frames)
                        } label: {
                            Text(t.title).font(.callout.weight(t.triggered ? .bold : .medium))
                                .foregroundStyle(t.triggered ? .red : .primary)
                        }
                    }
                }
                if d.threads.isEmpty { Text("No thread information in this report.").foregroundStyle(.secondary) }
            }
            .padding(14)
        }
    }

    // MARK: Images

    private func imagesView(_ d: ReportDetail) -> some View {
        Table(d.images) {
            TableColumn("Name") { (i: BinaryImage) in
                Text(i.name).fontWeight(i.isApp ? .semibold : .regular).foregroundStyle(i.isApp ? Color.accentColor : .primary)
            }
            TableColumn("Base") { (i: BinaryImage) in Text(String(format: "0x%llx", i.base)).font(.system(.subheadline, design: .monospaced)) }
                .width(130)
            TableColumn("UUID") { (i: BinaryImage) in Text(i.uuid ?? "").font(.system(.subheadline, design: .monospaced)).textSelection(.enabled) }
            TableColumn("Arch") { (i: BinaryImage) in Text(i.arch ?? "") }.width(60)
            TableColumn("Path") { (i: BinaryImage) in Text(i.path ?? "").foregroundStyle(.secondary).help(i.path ?? "") }
        }
    }
}

struct FrameList: View {
    var frames: [Frame]
    @State private var expanded = false
    private let limit = 40

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            ForEach(expanded ? frames : Array(frames.prefix(limit))) { f in
                FrameRow(frame: f)
            }
            if frames.count > limit {
                Button(expanded ? "Show fewer" : "Show all \(frames.count) frames") { expanded.toggle() }
                    .buttonStyle(.link).font(.subheadline)
            }
        }
    }
}

struct FrameRow: View {
    var frame: Frame

    private var imageColor: Color { frame.isAppCode ? Color.accentColor : Color.secondary }
    private var symbolColor: Color {
        if frame.symbol == nil { return Color.secondary }
        return frame.symbolicated ? Color.green : Color.primary
    }
    private var weight: Font.Weight { frame.isAppCode ? .semibold : .regular }
    private var rowBackground: Color { frame.isAppCode ? Color.accentColor.opacity(0.06) : Color.clear }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(String(frame.index))
                .frame(width: 28, alignment: .trailing)
                .foregroundStyle(.tertiary)
            Text(frame.imageName)
                .frame(width: 130, alignment: .leading)
                .lineLimit(1)
                .truncationMode(.middle)
                .foregroundStyle(imageColor)
                .fontWeight(weight)
                .help(frame.imageName)
            Text(frame.displaySymbol)
                .foregroundStyle(symbolColor)
                .fontWeight(weight)
                .lineLimit(2)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
                .help(frame.displaySymbol)
        }
        .padding(.horizontal, 4)
        .font(.system(size: 12, design: .monospaced))
        .padding(.vertical, 1)
        .background(rowBackground)
    }
}
