import SwiftUI
import StethoscopeCore

struct OverviewView: View {
    @Environment(AppModel.self) private var model
    @State private var width: CGFloat = 1000
    @State private var showAllInsights = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 215), spacing: 14, alignment: .top)], alignment: .leading, spacing: 16) {
                    ForEach(AppSection.groups.filter { $0.title != "Cleanup" }) { g in
                        groupCard(g)
                    }
                }
                if width > 860 {
                    HStack(alignment: .top, spacing: 16) {
                        attention.frame(maxWidth: .infinity)
                        VStack(spacing: 16) {
                            cleanup
                            composition
                        }
                        .frame(width: min(380, width * 0.38))
                    }
                } else {
                    attention
                    cleanup
                    composition
                }
            }
            .frame(maxWidth: 1240, alignment: .leading)
            .padding(24)
            .frame(maxWidth: .infinity)
            .background(GeometryReader { g in
                Color.clear
                    .onAppear { width = g.size.width }
                    .onChange(of: g.size.width) { _, w in width = w }
            })
        }
    }

    // MARK: Header

    private var header: some View {
        let insights = model.snapshot.insights
        let warnings = insights.filter { $0.severity == .warning }.count
        let notices = insights.filter { $0.severity == .notice }.count
        let s = model.snapshot
        return HStack(alignment: .center, spacing: 16) {
            Image(systemName: warnings > 0 ? "exclamationmark.shield.fill" : "checkmark.shield.fill")
                .font(.system(size: 40))
                .foregroundStyle(warnings > 0 ? Color.orange : .green)
            VStack(alignment: .leading, spacing: 4) {
                Text(warnings + notices == 0 ? "Nothing needs attention" : "\(warnings + notices) things worth a look")
                    .font(.title2.weight(.semibold))
                HStack(spacing: 12) {
                    pill("\(warnings) warning\(warnings == 1 ? "" : "s")", .orange, warnings > 0)
                    pill("\(notices) notice\(notices == 1 ? "" : "s")", .yellow, notices > 0)
                    pill("\(insights.count - warnings - notices) info", .secondary, false)
                }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 4) {
                Text("Scanned \(s.scannedAt.formatted(.relative(presentation: .named)))").font(.callout)
                Text("\(s.apps.count) bundles in \(String(format: "%.1f", s.duration)) s").font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(18)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 14))
    }

    private func pill(_ text: String, _ color: Color, _ strong: Bool) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 7, height: 7).opacity(strong ? 1 : 0.4)
            Text(text).font(.callout).foregroundStyle(.secondary)
        }
    }

    // MARK: Group cards

    private func groupCard(_ g: AppSection.Group) -> some View {
        Panel(title: g.title) {
            VStack(spacing: 0) {
                ForEach(g.sections, id: \.self) { sec in
                    NavRow(icon: sec.icon, title: sec.title, value: model.sidebarCount(sec), note: note(sec)) {
                        model.section = sec
                    }
                }
            }
        }
    }

    private func note(_ sec: AppSection) -> String? {
        let s = model.snapshot
        switch sec {
        case .apps: return "\(s.apps.filter { $0.exists && $0.vendor == .thirdParty }.count) third-party"
        case .daemons: return model.startupCount(.daemons) > 0 ? "run as root" : nil
        case .plugins:
            let n = s.plugins.filter { $0.vendor == .thirdParty && $0.kind.runsInSystemProcess }.count
            return n > 0 ? "\(n) in system processes" : nil
        case .packages:
            let n = s.packages.filter { $0.status == .removed }.count
            return n > 0 ? "\(n) removed" : nil
        case .certificates: return s.certificates.isEmpty ? nil : "hand-trusted"
        default: return nil
        }
    }

    // MARK: Attention

    private var attention: some View {
        let insights = model.snapshot.insights
        let shown = showAllInsights ? insights : Array(insights.prefix(8))
        return Panel(title: "Attention", trailing: insights.count > 8 ? AnyView(
            Button(showAllInsights ? "Show Less" : "Show All \(insights.count)") { showAllInsights.toggle() }
                .buttonStyle(.link).font(.callout)) : nil) {
            if insights.isEmpty {
                Text("No findings.").foregroundStyle(.secondary).padding(12)
            } else {
                VStack(spacing: 0) {
                    ForEach(shown) { i in
                        Button {
                            model.section = .insight(i.rule)
                        } label: {
                            HStack(spacing: 10) {
                                SeverityIcon(severity: i.severity).frame(width: 18)
                                Text(i.title).lineLimit(1)
                                Spacer(minLength: 8)
                                Text("\(i.findings.count)").monospacedDigit().foregroundStyle(.secondary)
                                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                            }
                            .padding(.horizontal, 12).padding(.vertical, 8)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(RowButtonStyle())
                        .help(i.explanation)
                        if i.id != shown.last?.id { Divider().padding(.leading, 40) }
                    }
                }
            }
        }
    }

    // MARK: Cleanup

    private var cleanup: some View {
        Panel(title: "Cleanup") {
            VStack(spacing: 0) {
                ForEach(AppSection.groups.last!.sections, id: \.self) { sec in
                    let n = model.sidebarCount(sec) ?? 0
                    NavRow(icon: n == 0 ? "checkmark.circle" : sec.icon, title: sec.title, value: n, note: nil,
                           tint: n == 0 ? .green : .orange) {
                        model.section = sec
                    }
                }
            }
        }
    }

    // MARK: Composition

    private var composition: some View {
        let present = model.snapshot.apps.filter(\.exists)
        let sig: [(String, Int, Color)] = [
            ("Apple", present.filter { $0.signature.kind == .applePlatform }.count, .blue),
            ("App Store", present.filter { $0.signature.kind == .appStore }.count, .teal),
            ("Developer ID", present.filter { $0.signature.kind == .developerID }.count, .green),
            ("Other", present.filter { ![.applePlatform, .appStore, .developerID].contains($0.signature.kind) }.count, .orange),
        ]
        let arch: [(String, Int, Color)] = [
            ("Universal", present.filter { $0.archSummary == "Universal" }.count, .blue),
            ("Apple silicon", present.filter { $0.archSummary == "Apple silicon" }.count, .teal),
            ("Intel", present.filter { $0.archSummary == "Intel" }.count, .orange),
            ("Unknown", present.filter { $0.archSummary == "—" }.count, .gray),
        ]
        let palette: [Color] = [.blue, .teal, .green, .purple, .orange, .pink, .gray]
        let loc: [(String, Int, Color)] = LocationKind.allCases.enumerated().map { i, k in
            (k.rawValue, present.filter { $0.location == k }.count, palette[i % palette.count])
        }
        return Panel(title: "\(present.count) Apps on Disk") {
            VStack(alignment: .leading, spacing: 14) {
                StackedBar(title: "Signature", parts: sig)
                StackedBar(title: "Architecture", parts: arch)
                StackedBar(title: "Location", parts: loc)
            }
            .padding(12)
        }
    }
}

// MARK: Building blocks

struct Panel<Content: View>: View {
    let title: String
    var trailing: AnyView?
    @ViewBuilder var content: Content

    init(title: String, trailing: AnyView? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.trailing = trailing
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title).font(.headline)
                Spacer()
                trailing
            }
            .padding(.horizontal, 4)
            content
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
        }
    }
}

struct RowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(configuration.isPressed ? Color.primary.opacity(0.08) : Color.clear)
    }
}

struct NavRow: View {
    let icon: String
    let title: String
    let value: Int?
    let note: String?
    var tint: Color = .accentColor
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon).foregroundStyle(tint).frame(width: 20)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                    if let note { Text(note).font(.caption).foregroundStyle(.secondary) }
                }
                Spacer(minLength: 8)
                if let value {
                    Text(value.formatted()).font(.system(.title3, design: .rounded).weight(.semibold)).monospacedDigit()
                }
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 12).padding(.vertical, 7)
            .frame(minHeight: 40)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowButtonStyle())
    }
}

struct StackedBar: View {
    let title: String
    let parts: [(String, Int, Color)]

    var body: some View {
        let shown = parts.filter { $0.1 > 0 }
        let total = max(1, shown.map(\.1).reduce(0, +))
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.subheadline).foregroundStyle(.secondary)
            GeometryReader { g in
                HStack(spacing: 2) {
                    ForEach(shown, id: \.0) { name, n, color in
                        color.frame(width: max(3, (g.size.width - CGFloat(shown.count - 1) * 2) * CGFloat(n) / CGFloat(total)))
                            .help("\(name): \(n)")
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 4))
            }
            .frame(height: 10)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), spacing: 8, alignment: .leading)], alignment: .leading, spacing: 4) {
                ForEach(shown, id: \.0) { name, n, color in
                    HStack(spacing: 5) {
                        Circle().fill(color).frame(width: 7, height: 7)
                        Text(name).lineLimit(1)
                        Text("\(n)").monospacedDigit().foregroundStyle(.secondary)
                    }
                    .font(.caption)
                }
            }
        }
    }
}
