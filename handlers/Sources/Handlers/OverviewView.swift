import SwiftUI
import UniformTypeIdentifiers
import HandlersCore

struct OverviewView: View {
    @Environment(AppModel.self) private var model
    @State private var width: CGFloat = 1000

    var body: some View {
        let s = model.snapshot
        let present = s.apps.filter(\.exists)
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 12) {
                    tile("Apps on disk", present.count, .apps)
                    tile("Third-party", present.filter { $0.vendor == .thirdParty }.count, .apps, thirdPartyOnly: true)
                    tile("URL schemes", s.schemes.count, .schemes)
                    tile("Content types", s.contentTypes.filter { !$0.claims.isEmpty }.count, .types)
                    tile("App extensions", s.extensions.count, .extensions)
                    tile("Default choices", s.overrides.count, .overrides)
                    tile("Launch agents & daemons", s.launchItems.count, .loginItems)
                    tile("Apps with leftovers", Set(s.leftovers.map(\.identifier)).count, .leftovers)
                }

                HStack(alignment: .top, spacing: 18) {
                    Card("Code Signature") {
                        breakdown(SignatureKind.allCases.map { k in (k.rawValue, present.filter { $0.signature.kind == k }.count) })
                    }
                    Card("Location") {
                        breakdown(LocationKind.allCases.map { k in (k.rawValue, present.filter { $0.location == k }.count) })
                    }
                    Card("Architecture") {
                        breakdown(["Universal", "Apple silicon", "Intel", "—"].map { k in
                            (k == "—" ? "Unknown" : k, present.filter { $0.archSummary == k }.count)
                        })
                    }
                }

                if !s.insights.isEmpty {
                    Card("Insights") {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(s.insights) { i in
                                Button {
                                    model.section = .insight(i.rule)
                                } label: {
                                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                                        SeverityIcon(severity: i.severity)
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(i.title).font(.callout.weight(.medium))
                                            Text(i.explanation).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                                        }
                                        Spacer()
                                        Text("\(i.findings.count)").monospacedDigit().foregroundStyle(.secondary)
                                        Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(6)
                    }
                }

                if !s.databaseInfo.isEmpty {
                    Card("Launch Services Database") {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(s.databaseInfo.keys.sorted(), id: \.self) { k in
                                InfoRow(k, s.databaseInfo[k], mono: k == "Path")
                            }
                            InfoRow("Scanned", s.scannedAt.formatted(date: .abbreviated, time: .standard))
                        }
                        .padding(6)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(18)
            .background(GeometryReader { g in
                Color.clear
                    .onAppear { width = g.size.width }
                    .onChange(of: g.size.width) { _, w in width = w }
            })
        }
    }

    private func tile(_ title: String, _ value: Int, _ section: AppSection, thirdPartyOnly: Bool = false) -> some View {
        Button {
            model.showApple = !thirdPartyOnly
            model.showThirdParty = true
            model.section = section
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text("\(value)").font(.system(size: 28, weight: .semibold, design: .rounded)).monospacedDigit()
                Text(title).font(.callout).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func breakdown(_ rows: [(String, Int)]) -> some View {
        let total = max(1, rows.map(\.1).reduce(0, +))
        return VStack(alignment: .leading, spacing: 5) {
            ForEach(rows.filter { $0.1 > 0 }, id: \.0) { name, count in
                HStack {
                    Text(name).font(.callout)
                    Spacer()
                    Text("\(count)").monospacedDigit()
                    Text("\(Int((Double(count) / Double(total) * 100).rounded()))%")
                        .monospacedDigit().foregroundStyle(.secondary).frame(width: 40, alignment: .trailing)
                }
            }
        }
        .padding(6)
        .frame(maxWidth: .infinity)
    }
}

struct Card<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            content
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(4)
                .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}
