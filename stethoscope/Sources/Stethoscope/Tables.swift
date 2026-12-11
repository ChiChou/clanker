import SwiftUI
import StethoscopeCore

extension AppRecord {
    var sortBundleID: String { bundleID ?? "" }
    var sortVersion: String { version ?? "" }
    var sortTeam: String { signature.teamID ?? "" }
    var sortSignature: String { signature.kind.rawValue }
    var sortVendor: String { vendor.rawValue }
    var sortLocation: String { location.rawValue }
    var schemeCount: Int { urlSchemes.count }
    var docTypeCount: Int { documentTypes.count }
    var extensionCount: Int { embeddedExtensions.count }
}

extension SchemeEntry {
    var claimantCount: Int { claimants.count }
}

extension ContentTypeEntry {
    var sortDescription: String { description ?? "" }
    var claimCount: Int { claims.count }
    var sortExtensions: String { extensions.joined(separator: ", ") }
}

extension ExtensionRecord {
    var sortParent: String { parentName ?? "" }
    var sortVersion: String { version ?? "" }
    var pointName: String { ExtensionPoints.name(point) }
    var sortElection: String { election.rawValue }
}

extension HandlerOverride {
    var sortKind: String { kind.rawValue }
    var sortModified: Date { modified ?? .distantPast }
}

enum ExtensionPoints {
    static let names: [String: String] = [
        "com.apple.share-services": "Share",
        "com.apple.FinderSync": "Finder Sync",
        "com.apple.quicklook.preview": "Quick Look Preview",
        "com.apple.quicklook.thumbnail": "Quick Look Thumbnail",
        "com.apple.Safari.web-extension": "Safari Web Extension",
        "com.apple.Safari.extension": "Safari App Extension",
        "com.apple.Safari.content-blocker": "Safari Content Blocker",
        "com.apple.widgetkit-extension": "Widget",
        "com.apple.widget-extension": "Widget (legacy)",
        "com.apple.fileprovider-nonui": "File Provider",
        "com.apple.fileprovider-actionsui": "File Provider Actions",
        "com.apple.services": "Action",
        "com.apple.intents-service": "Siri Intents",
        "com.apple.intents-ui-service": "Siri Intents UI",
        "com.apple.appintents-extension": "App Intents",
        "com.apple.photo-editing": "Photo Editing",
        "com.apple.photo-project": "Photo Project",
        "com.apple.usernotifications.service": "Notification Service",
        "com.apple.usernotifications.content-extension": "Notification Content",
        "com.apple.authentication-services-credential-provider-ui": "Password AutoFill",
        "com.apple.authentication-services-account-authentication-modification-ui": "Account Security Upgrade",
        "com.apple.spotlight.import": "Spotlight Importer",
        "com.apple.spotlight.index": "Spotlight Index",
        "com.apple.keyboard-service": "Keyboard",
        "com.apple.broadcast-services-upload": "Broadcast Upload",
        "com.apple.message-payload-provider": "Messages",
        "com.apple.mail-extension": "Mail",
        "com.apple.textinput-service": "Text Input",
        "com.apple.background-asset-downloader-extension": "Background Assets",
        "com.apple.networkextension.packet-tunnel": "VPN (packet tunnel)",
        "com.apple.networkextension.app-proxy": "App Proxy",
        "com.apple.networkextension.filter-data": "Content Filter",
        "com.apple.networkextension.dns-proxy": "DNS Proxy",
        "com.apple.screensaver": "Screen Saver",
        "com.apple.wallpaper": "Wallpaper",
        "com.apple.contact.provider.extension": "Contacts Provider",
        "com.apple.classkit.context-provider": "ClassKit",
        "com.apple.ctk-tokens": "CryptoTokenKit",
        "com.apple.printing.discovery": "Printer Discovery",
        "com.apple.storekit.message-extension": "StoreKit Messages",
        "com.apple.extensionkit.app-extension": "ExtensionKit",
    ]

    static func name(_ id: String) -> String { names[id] ?? id }
}

struct AppNameCell: View {
    let path: String
    let name: String
    var missing = false

    var body: some View {
        HStack(spacing: 6) {
            Image(nsImage: IconCache.icon(path))
                .resizable()
                .frame(width: 18, height: 18)
                .opacity(missing ? 0.4 : 1)
            Text(name)
                .strikethrough(missing)
                .foregroundStyle(missing ? .secondary : .primary)
                .lineLimit(1)
        }
    }
}

struct VendorBadge: View {
    let vendor: Vendor
    var body: some View {
        Text(vendor == .apple ? "Apple" : "3rd party")
            .font(.caption)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(vendor == .apple ? Color.secondary.opacity(0.15) : Color.accentColor.opacity(0.18),
                        in: RoundedRectangle(cornerRadius: 4))
            .fixedSize()
    }
}

struct AppContextMenu: View {
    @Environment(AppModel.self) private var model
    let path: String
    var bundleID: String?

    var body: some View {
        Button("Show in Finder") { model.reveal(path) }
        Button("Open") { NSWorkspace.shared.open(URL(fileURLWithPath: path)) }
            .disabled(!FileManager.default.fileExists(atPath: path))
        Divider()
        Button("Copy Path") { model.copy(path) }
        if let bundleID { Button("Copy Bundle ID") { model.copy(bundleID) } }
        Divider()
        Button("Inspect") {
            model.inspected = .app(path)
            model.showInspector = true
        }
        if model.canUnregister(path) {
            Divider()
            Button("Unregister from Launch Services…") { model.requestUnregister([path]) }
        }
    }
}

struct AppsTable: View {
    @Environment(AppModel.self) private var model
    let stale: Bool
    @State private var sort = [KeyPathComparator(\AppRecord.name)]

    var body: some View {
        @Bindable var model = model
        let rows = model.filteredApps.sorted(using: sort)
        let selection = Binding<Set<String>>(
            get: { model.appSelection },
            set: { sel in
                model.appSelection = sel
                if sel.count == 1, let p = sel.first { model.inspected = .app(p) }
            })
        let staleSelected = model.appSelection.filter(model.canUnregister)
        VStack(spacing: 0) {
            if stale {
                Blurb(text: "Bundles the Launch Services database still lists but that are gone from disk: deleted builds, ejected disk images, translocated copies. They can keep claiming URL schemes and file types. Unregistering removes the database entry only.")
                Divider()
            }
            if stale && rows.isEmpty {
                ContentUnavailableView("No stale registrations", systemImage: "checkmark.seal",
                                       description: Text("Every registered bundle still exists on disk."))
                    .frame(maxHeight: .infinity)
            } else {
            Table(rows, selection: selection, sortOrder: $sort) {
                Group {
                    TableColumn("Name", value: \AppRecord.name) { a in
                        AppNameCell(path: a.path, name: a.name, missing: !a.exists)
                    }
                    .width(min: 160, ideal: 220)
                    TableColumn("Bundle ID", value: \AppRecord.sortBundleID) { Text($0.bundleID ?? "—").lineLimit(1) }
                        .width(min: 120, ideal: 220)
                    TableColumn("Version", value: \AppRecord.sortVersion) { Text($0.version ?? "").monospacedDigit() }
                        .width(min: 50, ideal: 70)
                    TableColumn("Vendor", value: \AppRecord.sortVendor) { VendorBadge(vendor: $0.vendor) }
                        .width(min: 60, ideal: 70)
                    TableColumn("Signature", value: \AppRecord.sortSignature) { a in
                        Text(a.signature.kind.rawValue)
                            .foregroundStyle(a.signature.kind.isTrusted || a.signature.kind == .missing ? .primary : Color.orange)
                    }
                    .width(min: 80, ideal: 110)
                }
                Group {
                    TableColumn("Team", value: \AppRecord.sortTeam) { Text($0.signature.teamID ?? "").font(.system(.body, design: .monospaced)) }
                        .width(min: 60, ideal: 90)
                    TableColumn("Arch", value: \AppRecord.archSummary) { Text($0.archSummary) }
                        .width(min: 60, ideal: 90)
                    TableColumn("Location", value: \AppRecord.sortLocation) { Text($0.location.rawValue) }
                        .width(min: 60, ideal: 90)
                    TableColumn("Schemes", value: \AppRecord.schemeCount) { a in Text(a.schemeCount == 0 ? "" : "\(a.schemeCount)").monospacedDigit() }
                        .width(min: 40, ideal: 55)
                    TableColumn("Types", value: \AppRecord.docTypeCount) { a in Text(a.docTypeCount == 0 ? "" : "\(a.docTypeCount)").monospacedDigit() }
                        .width(min: 40, ideal: 50)
                    TableColumn("Path", value: \AppRecord.path) { Text($0.path).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary) }
                        .width(min: 120, ideal: 320)
                }
            }
            .contextMenu(forSelectionType: String.self) { paths in
                if paths.count == 1, let p = paths.first {
                    AppContextMenu(path: p, bundleID: model.app(p)?.bundleID)
                } else if paths.count > 1 {
                    let stale = paths.filter(model.canUnregister)
                    Button("Copy \(paths.count) Paths") { model.copy(paths.sorted().joined(separator: "\n")) }
                    if !stale.isEmpty {
                        Divider()
                        Button("Unregister \(stale.count) Stale Entr\(stale.count == 1 ? "y" : "ies")…") { model.requestUnregister(Array(stale)) }
                    }
                }
            } primaryAction: { paths in
                if let p = paths.first { model.reveal(p) }
            }
            }
            if stale {
                FooterBar(text: model.appSelection.isEmpty ? "\(rows.count) stale entries" : "\(model.appSelection.count) selected of \(rows.count)") {
                    Button("Select All") { model.appSelection = Set(rows.map(\.path)) }
                        .disabled(rows.isEmpty)
                    Button(model.unregistering ? "Unregistering…" : "Unregister \(staleSelected.count)…") { model.requestUnregister(Array(staleSelected)) }
                        .disabled(staleSelected.isEmpty || model.unregistering)
                        .help("Remove the selected entries from the Launch Services database")
                }
            } else {
                FooterBar(text: model.appSelection.count > 1
                          ? "\(model.appSelection.count) selected of \(rows.count) apps"
                          : "\(rows.count) apps")
            }
        }
    }
}

struct FooterBar<Accessory: View>: View {
    let text: String
    @ViewBuilder var accessory: Accessory

    var body: some View {
        HStack {
            Text(text).foregroundStyle(.secondary)
            Spacer()
            accessory
        }
        .font(.callout)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(.bar)
    }
}

extension FooterBar where Accessory == EmptyView {
    init(text: String) {
        self.text = text
        self.accessory = EmptyView()
    }
}

struct SchemesTable: View {
    @Environment(AppModel.self) private var model
    @State private var sort = [KeyPathComparator(\SchemeEntry.scheme)]

    var body: some View {
        let rows = model.filteredSchemes.sorted(using: sort)
        let selection = Binding<String?>(
            get: { if case .scheme(let s) = model.inspected { return s } else { return nil } },
            set: { model.inspected = $0.map { .scheme($0) } })
        VStack(spacing: 0) {
            Table(rows, selection: selection, sortOrder: $sort) {
                TableColumn("Scheme", value: \.scheme) { e in
                    Text(e.scheme + "://").font(.system(.body, design: .monospaced))
                }
                .width(min: 100, ideal: 160)
                TableColumn("Default Handler") { e in
                    if let h = e.defaultHandler {
                        AppNameCell(path: h, name: model.displayName(h))
                    } else {
                        Text("None").foregroundStyle(.secondary)
                    }
                }
                .width(min: 140, ideal: 200)
                TableColumn("Apps", value: \.claimantCount) { e in
                    Text("\(e.claimantCount)").monospacedDigit()
                        .foregroundStyle(Set(e.claimants.map(model.displayName)).count > 1 ? Color.orange : .primary)
                }
                .width(min: 36, ideal: 44)
                TableColumn("Claimed By") { e in
                    Text(e.claimants.map(model.displayName).joined(separator: ", ")).lineLimit(1).foregroundStyle(.secondary)
                }
                .width(min: 150, ideal: 320)
                TableColumn("Vendors") { e in
                    HStack(spacing: 3) {
                        if e.appleClaims { VendorBadge(vendor: .apple) }
                        if e.thirdPartyClaims { VendorBadge(vendor: .thirdParty) }
                    }
                }
                .width(min: 80, ideal: 130)
                TableColumn("User Choice") { e in
                    Text(e.userOverride ?? "").lineLimit(1)
                }
                .width(min: 80, ideal: 180)
            }
            .contextMenu(forSelectionType: String.self) { ids in
                if let s = ids.first {
                    Button("Copy Scheme") { model.copy(s) }
                    if let h = model.snapshot.schemes.first(where: { $0.scheme == s })?.defaultHandler {
                        Button("Show Default Handler in Finder") { model.reveal(h) }
                    }
                }
            }
            FooterBar(text: "\(rows.count) URL schemes")
        }
    }
}

struct TypesTable: View {
    @Environment(AppModel.self) private var model
    @State private var sort = [KeyPathComparator(\ContentTypeEntry.identifier)]
    @State private var claimedOnly = true

    var body: some View {
        let rows = model.filteredTypes.filter { !claimedOnly || !$0.claims.isEmpty }.sorted(using: sort)
        let selection = Binding<String?>(
            get: { if case .type(let s) = model.inspected { return s } else { return nil } },
            set: { model.inspected = $0.map { .type($0) } })
        VStack(spacing: 0) {
            Table(rows, selection: selection, sortOrder: $sort) {
                TableColumn("Type Identifier", value: \.identifier) { t in
                    Text(t.identifier).font(.system(.body, design: .monospaced)).lineLimit(1)
                }
                .width(min: 160, ideal: 260)
                TableColumn("Description", value: \.sortDescription) { Text($0.description ?? "").lineLimit(1) }
                    .width(min: 100, ideal: 180)
                TableColumn("Extensions", value: \.sortExtensions) { t in
                    Text(t.extensions.prefix(6).map { "." + $0 }.joined(separator: " ")).lineLimit(1).foregroundStyle(.secondary)
                }
                .width(min: 60, ideal: 120)
                TableColumn("Default Handler") { t in
                    if let h = t.defaultHandler {
                        AppNameCell(path: h, name: model.displayName(h))
                    } else {
                        Text("—").foregroundStyle(.secondary)
                    }
                }
                .width(min: 120, ideal: 180)
                TableColumn("Apps", value: \.claimCount) { Text("\($0.claimCount)").monospacedDigit() }
                    .width(min: 36, ideal: 44)
                TableColumn("Declared By") { t in
                    Text(t.declaredBy.map(model.displayName).joined(separator: ", ")).lineLimit(1).foregroundStyle(.secondary)
                }
                .width(min: 80, ideal: 160)
                TableColumn("User Choice") { Text($0.userOverride ?? "").lineLimit(1) }
                    .width(min: 60, ideal: 140)
            }
            .contextMenu(forSelectionType: String.self) { ids in
                if let s = ids.first { Button("Copy Type Identifier") { model.copy(s) } }
            }
            FooterBar(text: "\(rows.count) content types") {
                Toggle("Only types some app opens", isOn: $claimedOnly)
                    .toggleStyle(.checkbox)
                    .help("Hide types that apps only declare but do not open")
            }
        }
    }
}

struct ExtensionsTable: View {
    @Environment(AppModel.self) private var model
    @State private var sort = [KeyPathComparator(\ExtensionRecord.sortParent)]

    var body: some View {
        let rows = model.filteredExtensions.sorted(using: sort)
        let selection = Binding<String?>(
            get: { if case .ext(let p) = model.inspected { return p } else { return nil } },
            set: { model.inspected = $0.map { .ext($0) } })
        VStack(spacing: 0) {
            Table(rows, selection: selection, sortOrder: $sort) {
                TableColumn("Extension", value: \.name) { e in AppNameCell(path: e.path, name: e.name) }
                    .width(min: 140, ideal: 200)
                TableColumn("Kind", value: \.pointName) { Text($0.pointName).lineLimit(1) }
                    .width(min: 100, ideal: 160)
                TableColumn("App", value: \.sortParent) { e in
                    if let p = e.parentPath { AppNameCell(path: p, name: e.parentName ?? "") } else { Text("—").foregroundStyle(.secondary) }
                }
                .width(min: 120, ideal: 170)
                TableColumn("State", value: \.sortElection) { e in
                    Text(e.election.rawValue).foregroundStyle(e.election == .disabled ? Color.orange : (e.election == .enabled ? .primary : .secondary))
                }
                .width(min: 60, ideal: 70)
                TableColumn("Vendor") { VendorBadge(vendor: $0.vendor) }
                    .width(min: 60, ideal: 70)
                TableColumn("Bundle ID", value: \.bundleID) { Text($0.bundleID).lineLimit(1) }
                    .width(min: 120, ideal: 240)
                TableColumn("Path", value: \.path) { Text($0.path).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary) }
                    .width(min: 120, ideal: 300)
            }
            .contextMenu(forSelectionType: String.self) { paths in
                if let p = paths.first {
                    Button("Show in Finder") { model.reveal(p) }
                    Button("Copy Path") { model.copy(p) }
                }
            }
            FooterBar(text: "\(rows.count) extensions")
        }
    }
}

struct OverridesTable: View {
    @Environment(AppModel.self) private var model
    @State private var sort = [KeyPathComparator(\HandlerOverride.target)]
    @State private var selected: String?

    var body: some View {
        let rows = model.filteredOverrides.sorted(using: sort)
        VStack(spacing: 0) {
            Table(rows, selection: Binding(get: { selected }, set: { id in
                selected = id
                if let o = rows.first(where: { $0.id == id }), let p = o.resolvedPath { model.inspected = .app(p) }
            }), sortOrder: $sort) {
                TableColumn("Kind", value: \.sortKind) { Text($0.kind.rawValue) }
                    .width(min: 80, ideal: 100)
                TableColumn("Target", value: \.target) { Text($0.target).font(.system(.body, design: .monospaced)).lineLimit(1) }
                    .width(min: 120, ideal: 240)
                TableColumn("Role", value: \.role) { Text($0.role) }
                    .width(min: 40, ideal: 60)
                TableColumn("Chosen App") { o in
                    if let p = o.resolvedPath {
                        AppNameCell(path: p, name: model.displayName(p))
                    } else {
                        Label("Not installed", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                    }
                }
                .width(min: 120, ideal: 180)
                TableColumn("Bundle ID", value: \.bundleID) { Text($0.bundleID).lineLimit(1) }
                    .width(min: 120, ideal: 220)
                TableColumn("Changed", value: \.sortModified) { o in
                    Text(o.modified.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "")
                }
                .width(min: 90, ideal: 140)
            }
            FooterBar(text: "\(rows.count) choices stored in com.apple.launchservices.secure.plist")
        }
    }
}

struct SeverityIcon: View {
    let severity: Severity
    var body: some View {
        switch severity {
        case .warning: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        case .notice: Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.yellow)
        case .info: Image(systemName: "info.circle").foregroundStyle(.secondary)
        }
    }
}

struct InsightView: View {
    @Environment(AppModel.self) private var model
    let rule: String

    var body: some View {
        if let insight = model.insight(rule) {
            let findings = insight.findings.filter { f in
                let q = model.search.trimmingCharacters(in: .whitespaces)
                return q.isEmpty || f.subject.localizedCaseInsensitiveContains(q) || f.detail.localizedCaseInsensitiveContains(q)
            }
            List(findings, selection: Binding<String?>(
                get: { if case .app(let p) = model.inspected { return findings.first { $0.appPath == p }?.id } else { return nil } },
                set: { id in if let p = findings.first(where: { $0.id == id })?.appPath { model.inspected = .app(p) } })
            ) { f in
                HStack(spacing: 8) {
                    if let p = f.appPath {
                        Image(nsImage: IconCache.icon(p)).resizable().frame(width: 22, height: 22)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(f.subject).font(.body.weight(.medium))
                        Text(f.detail).font(.callout).foregroundStyle(.secondary).lineLimit(3).textSelection(.enabled)
                    }
                }
                .padding(.vertical, 2)
                .contextMenu {
                    if let p = f.appPath { AppContextMenu(path: p, bundleID: model.app(p)?.bundleID) }
                    Button("Copy Detail") { model.copy(f.subject + "\t" + f.detail) }
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                VStack(spacing: 0) {
                    HStack(alignment: .top, spacing: 10) {
                        Button { model.section = .overview } label: { Image(systemName: "chevron.left").font(.title3.weight(.semibold)).frame(width: 22, height: 22) }
                            .buttonStyle(.borderless)
                            .help("Back to Overview")
                            .keyboardShortcut("[", modifiers: .command)
                        SeverityIcon(severity: insight.severity).font(.title2)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(insight.title).font(.title3.bold()).lineLimit(1)
                            Text(insight.explanation).foregroundStyle(.secondary).lineLimit(3)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        if rule == "stale-registration" {
                            Button(model.unregistering ? "Unregistering…" : "Unregister All…") {
                                model.requestUnregister(findings.compactMap(\.appPath))
                            }
                            .disabled(model.unregistering || findings.isEmpty)
                            .help("Remove every listed entry from the Launch Services database")
                        }
                    }
                    .padding(14)
                    Divider()
                }
                .background(.bar)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                FooterBar(text: "\(findings.count) findings")
            }
        } else {
            ContentUnavailableView("Nothing to report", systemImage: "checkmark.seal", description: Text("This insight has no findings after the last scan."))
        }
    }
}
