import SwiftUI
import StethoscopeCore

extension PackageReceipt {
    var sortVersion: String { version ?? "" }
    var sortDate: Date { installDate ?? .distantPast }
    var sortStatus: String { status.rawValue }
}

extension SystemPlugin {
    var sortKind: String { kind.rawValue }
    var sortSignature: String { signature.kind.rawValue }
    var sortVendor: String { vendor.rawValue }
    var sortScope: String { allUsers ? "All users" : "User" }
}

extension TrustedCertificate {
    var sortExpiry: Date { notAfter ?? .distantFuture }
}

extension ConfigEntry {
    var sortCategory: String { category.rawValue }
    var sortPath: String { path ?? "" }
}

extension AppModel {
    var filteredPlugins: [SystemPlugin] {
        snapshot.plugins.filter {
            shows($0.vendor) && matchesSearch([$0.name, $0.bundleID, $0.path, $0.kind.rawValue, $0.signature.teamID])
        }
    }

    var filteredPackages: [PackageReceipt] {
        snapshot.packages.filter {
            shows($0.isApple ? .apple : .thirdParty) && matchesSearch([$0.id, $0.version] + $0.notable)
        }
    }

    var filteredCertificates: [TrustedCertificate] {
        snapshot.certificates.filter { matchesSearch([$0.subject, $0.issuer, $0.domain, $0.id]) }
    }

    func configEntries(for section: AppSection) -> [ConfigEntry] {
        snapshot.config.filter { e in
            let inSection: Bool
            switch section {
            case .hooks: inSection = e.category.isAutorun
            case .network: inSection = e.category.isNetwork
            case .profiles: inSection = e.category.isManagement
            default: inSection = false
            }
            return inSection && matchesSearch([e.name, e.detail, e.path, e.category.rawValue])
        }
    }
}

private func signatureColor(_ s: SignatureInfo) -> Color {
    s.kind.isTrusted || s.kind == .missing ? .primary : .orange
}

// MARK: Plug-ins

struct PluginsView: View {
    @Environment(AppModel.self) private var model
    @State private var sort = [KeyPathComparator(\SystemPlugin.name)]
    @State private var kind = "All"
    @State private var hideFonts = true

    var body: some View {
        let all = model.filteredPlugins.filter { !hideFonts || $0.kind != .font }
        let kinds = ["All"] + SystemPlugin.Kind.allCases.map(\.rawValue).filter { k in all.contains { $0.kind.rawValue == k } }
        let rows = all.filter { kind == "All" || $0.kind.rawValue == kind }.sorted(using: sort)
        let selection = Binding<String?>(
            get: { if case .plugin(let p) = model.inspected { return p } else { return nil } },
            set: { model.inspected = $0.map { .plugin($0) } })
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "info.circle").foregroundStyle(.secondary)
                Text("Bundles macOS loads from the Library folders into other processes: audio, Spotlight, Quick Look, input methods, the login window and more.")
                    .font(.callout).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Toggle("Hide fonts", isOn: $hideFonts).toggleStyle(.checkbox)
                Picker("Kind", selection: $kind) {
                    ForEach(kinds, id: \.self) { Text($0).tag($0) }
                }
                .frame(width: 230)
            }
            .controlSize(.small)
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(.bar)
            Divider()
            Table(rows, selection: selection, sortOrder: $sort) {
                TableColumn("Name", value: \SystemPlugin.name) { p in
                    HStack(spacing: 6) {
                        Image(nsImage: IconCache.icon(p.path)).resizable().frame(width: 18, height: 18)
                        Text(p.name).lineLimit(1)
                    }
                }
                .width(min: 160, ideal: 220)
                TableColumn("Kind", value: \SystemPlugin.sortKind) { Text($0.kind.rawValue) }.width(min: 100, ideal: 150)
                TableColumn("Loaded By") { p in
                    Text(p.kind.host).lineLimit(1)
                        .foregroundStyle(p.kind.runsInSystemProcess ? .primary : .secondary)
                }
                .width(min: 100, ideal: 190)
                TableColumn("Scope", value: \SystemPlugin.sortScope) { Text($0.sortScope) }.width(min: 60, ideal: 80)
                TableColumn("Vendor", value: \SystemPlugin.sortVendor) { VendorBadge(vendor: $0.vendor) }.width(min: 60, ideal: 70)
                TableColumn("Signature", value: \SystemPlugin.sortSignature) { p in
                    Text(p.kind == .font ? "—" : p.signature.kind.rawValue).foregroundStyle(signatureColor(p.signature))
                }
                .width(min: 80, ideal: 110)
                TableColumn("Path", value: \SystemPlugin.path) { Text($0.path).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary) }
                    .width(min: 120, ideal: 320)
            }
            .contextMenu(forSelectionType: String.self) { ids in
                if let p = ids.first {
                    Button("Show in Finder") { model.reveal(p) }
                    Button("Copy Path") { model.copy(p) }
                }
            } primaryAction: { ids in
                if let p = ids.first { model.reveal(p) }
            }
            FooterBar(text: "\(rows.count) plug-ins, \(rows.filter { $0.kind.runsInSystemProcess && $0.vendor == .thirdParty }.count) third-party in system processes")
        }
    }
}

// MARK: Packages

struct PackagesView: View {
    @Environment(AppModel.self) private var model
    @State private var sort = [KeyPathComparator(\PackageReceipt.sortDate, order: .reverse)]

    var body: some View {
        let rows = model.filteredPackages.sorted(using: sort)
        let selection = Binding<String?>(
            get: { if case .package(let p) = model.inspected { return p } else { return nil } },
            set: { model.inspected = $0.map { .package($0) } })
        VStack(spacing: 0) {
            Blurb(text: "Installer packages recorded in the receipts database (pkgutil). Status compares the apps, bundles, launchd plists and tools each package installed with what is on disk now.")
            Divider()
            Table(rows, selection: selection, sortOrder: $sort) {
                TableColumn("Package", value: \PackageReceipt.id) { p in
                    Text(p.id).font(.system(.body, design: .monospaced)).lineLimit(1)
                }
                .width(min: 200, ideal: 320)
                TableColumn("Version", value: \PackageReceipt.sortVersion) { Text($0.version ?? "").monospacedDigit() }.width(min: 50, ideal: 90)
                TableColumn("Installed", value: \PackageReceipt.sortDate) { p in
                    Text(p.installDate?.formatted(date: .abbreviated, time: .omitted) ?? "")
                }
                .width(min: 80, ideal: 110)
                TableColumn("Status", value: \PackageReceipt.sortStatus) { p in
                    Text(p.status.rawValue).foregroundStyle(p.status == .installed ? .primary : (p.status == .unknown ? .secondary : Color.orange))
                }
                .width(min: 80, ideal: 110)
                TableColumn("Items") { p in Text(p.notable.isEmpty ? "" : "\(p.notable.count - p.missing.count)/\(p.notable.count)").monospacedDigit() }
                    .width(min: 40, ideal: 60)
                TableColumn("Files", value: \PackageReceipt.fileCount) { Text("\($0.fileCount)").monospacedDigit().foregroundStyle(.secondary) }
                    .width(min: 40, ideal: 60)
                TableColumn("Location", value: \PackageReceipt.root) { Text($0.root).foregroundStyle(.secondary) }.width(min: 60, ideal: 120)
            }
            .contextMenu(forSelectionType: String.self) { ids in
                if let id = ids.first {
                    Button("Copy Package ID") { model.copy(id) }
                    Button("Copy pkgutil --files Command") { model.copy("pkgutil --files \(id)") }
                }
            }
            FooterBar(text: "\(rows.count) packages, \(rows.filter { $0.status == .removed }.count) removed, \(rows.filter { $0.status == .partial }.count) partly removed")
        }
    }
}

// MARK: Certificates

struct CertificatesView: View {
    @Environment(AppModel.self) private var model
    @State private var sort = [KeyPathComparator(\TrustedCertificate.subject)]

    var body: some View {
        let rows = model.filteredCertificates.sorted(using: sort)
        let selection = Binding<String?>(
            get: { if case .certificate(let c) = model.inspected { return c } else { return nil } },
            set: { model.inspected = $0.map { .certificate($0) } })
        VStack(spacing: 0) {
            Blurb(text: "Certificates with custom trust settings in your login keychain (User) or the System keychain (Admin). The built-in root store is not listed.")
            Divider()
            if rows.isEmpty {
                ContentUnavailableView("No custom trust", systemImage: "checkmark.seal",
                                       description: Text("Only the built-in root certificates are trusted."))
                    .frame(maxHeight: .infinity)
            } else {
                Table(rows, selection: selection, sortOrder: $sort) {
                    TableColumn("Certificate", value: \TrustedCertificate.subject) { c in
                        Label(c.subject, systemImage: c.selfSigned ? "checkmark.seal" : "doc.badge.ellipsis").lineLimit(1)
                    }
                    .width(min: 180, ideal: 260)
                    TableColumn("Domain", value: \TrustedCertificate.domain) { Text($0.domain) }.width(min: 50, ideal: 70)
                    TableColumn("Trust") { c in Text(c.trustSummary).lineLimit(1) }.width(min: 120, ideal: 240)
                    TableColumn("Issuer", value: \TrustedCertificate.issuer) { c in Text(c.selfSigned ? "Self-signed" : c.issuer).lineLimit(1).foregroundStyle(.secondary) }
                        .width(min: 100, ideal: 180)
                    TableColumn("Expires", value: \TrustedCertificate.sortExpiry) { c in
                        Text(c.notAfter?.formatted(date: .abbreviated, time: .omitted) ?? "").foregroundStyle(c.expired ? Color.orange : .primary)
                    }
                    .width(min: 80, ideal: 110)
                }
                .contextMenu(forSelectionType: String.self) { ids in
                    if let id = ids.first, let c = rows.first(where: { $0.id == id }) {
                        Button("Copy SHA-1 Fingerprint") { model.copy(String(c.id.split(separator: ":").last ?? "")) }
                        Button("Open Keychain Access") { NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Keychain Access.app")) }
                    }
                }
            }
            FooterBar(text: "\(rows.count) certificates with custom trust")
        }
    }
}

// MARK: Hooks, network, profiles

struct ConfigView: View {
    @Environment(AppModel.self) private var model
    let section: AppSection
    @State private var sort = [KeyPathComparator(\ConfigEntry.sortCategory)]

    private var blurb: String {
        switch section {
        case .hooks: return "Older ways to run commands automatically: cron, periodic scripts, login and logout hooks and Folder Actions, plus the shell startup files and PATH entries every Terminal session runs."
        case .network: return "Where names resolve and traffic goes: hosts entries, per-domain resolvers, DNS servers, proxies, VPN configurations and network system extensions."
        default: return "Configuration profiles, device management enrollment and managed preferences that can enforce settings on this Mac."
        }
    }

    var body: some View {
        let rows = model.configEntries(for: section).sorted(using: sort)
        let selection = Binding<String?>(
            get: { if case .config(let c) = model.inspected { return c } else { return nil } },
            set: { model.inspected = $0.map { .config($0) } })
        VStack(spacing: 0) {
            Blurb(text: blurb)
            Divider()
            if rows.isEmpty {
                ContentUnavailableView("Nothing configured", systemImage: "checkmark.seal",
                                       description: Text(model.search.isEmpty ? "This Mac uses the defaults here." : "No entries match the search."))
                    .frame(maxHeight: .infinity)
            } else {
                Table(rows, selection: selection, sortOrder: $sort) {
                    TableColumn("Kind", value: \ConfigEntry.sortCategory) { e in
                        HStack(spacing: 6) {
                            Circle().fill(e.noteworthy ? Color.orange : Color.clear).frame(width: 6, height: 6)
                            Text(e.category.rawValue)
                        }
                        .help(e.noteworthy ? "Not part of a default macOS install" : "")
                    }
                    .width(min: 110, ideal: 150)
                    TableColumn("Name", value: \ConfigEntry.name) { Text($0.name).lineLimit(1) }.width(min: 120, ideal: 220)
                    TableColumn("Detail", value: \ConfigEntry.detail) { Text($0.detail).lineLimit(1).truncationMode(.middle) }.width(min: 150, ideal: 360)
                    TableColumn("Modified") { e in Text(e.modified?.formatted(date: .abbreviated, time: .omitted) ?? "").foregroundStyle(.secondary) }
                        .width(min: 70, ideal: 100)
                    TableColumn("Path", value: \ConfigEntry.sortPath) { Text($0.path ?? "").lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary) }
                        .width(min: 100, ideal: 240)
                }
                .contextMenu(forSelectionType: String.self) { ids in
                    if let id = ids.first, let e = rows.first(where: { $0.id == id }) {
                        if let p = e.path { Button("Show in Finder") { model.reveal(p) } }
                        Button("Copy Detail") { model.copy(e.name + "\t" + e.detail) }
                    }
                }
            }
            FooterBar(text: "\(rows.count) entries, \(rows.filter(\.noteworthy).count) not from a default install")
        }
    }
}

// MARK: Inspector details

struct PluginDetailView: View {
    @Environment(AppModel.self) private var model
    let plugin: SystemPlugin

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Image(nsImage: IconCache.icon(plugin.path)).resizable().frame(width: 48, height: 48)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(plugin.name).font(.title3.bold())
                        Text(plugin.kind.rawValue).foregroundStyle(.secondary)
                    }
                }
                VStack(alignment: .leading, spacing: 4) {
                    InfoRow("Loaded by", plugin.kind.host)
                    InfoRow("Scope", plugin.allUsers ? "All users" : "Current user")
                    InfoRow("Bundle ID", plugin.bundleID, mono: true)
                    InfoRow("Version", plugin.version)
                    InfoRow("Signature", plugin.kind == .font ? nil : plugin.signature.kind.rawValue)
                    InfoRow("Team", plugin.signature.teamID, mono: true)
                    InfoRow("Authority", plugin.signature.authorities.first)
                    InfoRow("Hardened", plugin.kind == .font || plugin.signature.kind == .unsigned ? nil : (plugin.signature.hardenedRuntime ? "Yes" : "No"))
                    InfoRow("Modified", plugin.modified?.formatted(date: .abbreviated, time: .shortened))
                    InfoRow("Path", plugin.path, mono: true)
                }
                Button("Show in Finder") { model.reveal(plugin.path) }
            }
            .padding()
            .padding(.top, inspectorTopInset)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct PackageDetailView: View {
    let package: PackageReceipt

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(package.id).font(.title3.bold()).textSelection(.enabled)
                    Text(package.status.rawValue).foregroundStyle(package.status == .installed ? Color.secondary : .orange)
                }
                VStack(alignment: .leading, spacing: 4) {
                    InfoRow("Version", package.version)
                    InfoRow("Installed", package.installDate?.formatted(date: .abbreviated, time: .shortened))
                    InfoRow("Location", package.root, mono: true)
                    InfoRow("Files", "\(package.fileCount)")
                }
                if !package.notable.isEmpty {
                    DetailSection(title: "Installed Items", count: package.notable.count) {
                        ForEach(package.notable, id: \.self) { p in
                            let gone = package.missing.contains(p)
                            HStack(spacing: 6) {
                                Image(systemName: gone ? "xmark.circle" : "checkmark.circle").foregroundStyle(gone ? Color.orange : .green)
                                Text(p).font(.system(.caption, design: .monospaced)).lineLimit(1).truncationMode(.middle)
                                    .strikethrough(gone).help(p)
                            }
                        }
                    }
                }
            }
            .padding()
            .padding(.top, inspectorTopInset)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct CertificateDetailView: View {
    let cert: TrustedCertificate

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Image(systemName: "checkmark.seal.fill").font(.largeTitle).foregroundStyle(.orange)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(cert.subject).font(.title3.bold())
                        Text(cert.domain == "Admin" ? "System keychain (all users)" : "Login keychain").foregroundStyle(.secondary)
                    }
                }
                VStack(alignment: .leading, spacing: 4) {
                    InfoRow("Issuer", cert.selfSigned ? "Self-signed (root)" : cert.issuer)
                    InfoRow("Expires", cert.notAfter?.formatted(date: .abbreviated, time: .omitted))
                    InfoRow("SHA-1", String(cert.id.split(separator: ":").last ?? ""), mono: true)
                }
                DetailSection(title: "Trust Settings", count: max(cert.trust.count, 1)) {
                    ForEach(cert.trust.isEmpty ? ["Always trust for all uses"] : cert.trust, id: \.self) { Text($0).font(.callout) }
                }
            }
            .padding()
            .padding(.top, inspectorTopInset)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct ConfigDetailView: View {
    @Environment(AppModel.self) private var model
    let entry: ConfigEntry

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.name).font(.title3.bold()).textSelection(.enabled)
                    Text(entry.category.rawValue + (entry.noteworthy ? " — not from a default install" : "")).foregroundStyle(.secondary)
                }
                VStack(alignment: .leading, spacing: 4) {
                    InfoRow("Detail", entry.detail)
                    InfoRow("Modified", entry.modified?.formatted(date: .abbreviated, time: .shortened))
                    InfoRow("Path", entry.path, mono: true)
                }
                if let p = entry.path, let text = try? String(contentsOfFile: p, encoding: .utf8), text.count < 40_000 {
                    DetailSection(title: "Contents") {
                        Text(text).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(8)
                            .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 6))
                    }
                }
                if let p = entry.path { Button("Show in Finder") { model.reveal(p) } }
            }
            .padding()
            .padding(.top, inspectorTopInset)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
