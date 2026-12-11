import SwiftUI
import UniformTypeIdentifiers
import HandlersCore

struct InspectorView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        switch model.inspected {
        case .app(let path):
            if let app = model.app(path) {
                AppDetailView(app: app).id(path)
            } else {
                missing(path)
            }
        case .scheme(let s):
            if let e = model.snapshot.schemes.first(where: { $0.scheme == s }) { SchemeDetailView(entry: e).id(s) } else { empty }
        case .type(let t):
            if let e = model.snapshot.contentTypes.first(where: { $0.identifier == t }) { TypeDetailView(entry: e) } else { empty }
        case .ext(let p):
            if let e = model.snapshot.extensions.first(where: { $0.path == p }) { ExtensionDetailView(ext: e) } else { empty }
        case nil:
            empty
        }
    }

    private var empty: some View {
        ContentUnavailableView("No Selection", systemImage: "sidebar.right", description: Text("Select an app, scheme, type or extension."))
    }

    private func missing(_ path: String) -> some View {
        ContentUnavailableView("Not Scanned", systemImage: "questionmark.app", description: Text(path))
    }
}

// MARK: Building blocks

struct InfoRow: View {
    let label: String
    let value: String?
    var mono = false

    init(_ label: String, _ value: String?, mono: Bool = false) {
        self.label = label
        self.value = value
        self.mono = mono
    }

    var body: some View {
        if let value, !value.isEmpty {
            HStack(alignment: .firstTextBaseline) {
                Text(label).foregroundStyle(.secondary).frame(width: 110, alignment: .trailing)
                Text(value)
                    .font(mono ? .system(.callout, design: .monospaced) : .callout)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .font(.callout)
        }
    }
}

struct DetailSection<Content: View>: View {
    let title: String
    var count: Int?
    @ViewBuilder var content: Content
    @State private var expanded = true

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: 5) { content }
                .padding(.top, 4)
                .padding(.leading, 2)
        } label: {
            HStack {
                Text(title).font(.headline)
                if let count { Text("\(count)").foregroundStyle(.secondary).monospacedDigit() }
            }
        }
    }
}

struct PathList: View {
    @Environment(AppModel.self) private var model
    let paths: [String]

    var body: some View {
        ForEach(paths, id: \.self) { p in
            HStack(spacing: 6) {
                Image(nsImage: IconCache.icon(p)).resizable().frame(width: 16, height: 16)
                Text(URL(fileURLWithPath: p).lastPathComponent).lineLimit(1).truncationMode(.middle)
                Spacer()
                Button { model.reveal(p) } label: { Image(systemName: "arrow.right.circle") }
                    .buttonStyle(.borderless)
                    .help(p)
            }
            .font(.callout)
        }
    }
}

func yesNo(_ b: Bool) -> String { b ? "Yes" : "No" }

// MARK: App

struct AppDetailView: View {
    @Environment(AppModel.self) private var model
    let app: AppRecord
    @State private var verify: (ok: Bool, message: String)?
    @State private var verifying = false
    @State private var entitlements: String?

    static let notableFrameworks: [(String, String)] = [
        ("Electron Framework.framework", "Electron"),
        ("Sparkle.framework", "Sparkle updater"),
        ("Squirrel.framework", "Squirrel updater"),
        ("Chromium Embedded Framework.framework", "Chromium Embedded"),
        ("QtCore.framework", "Qt"),
        ("FlutterMacOS.framework", "Flutter"),
        ("Mono.framework", "Mono"),
        ("Python.framework", "Python"),
        ("libswiftCore.dylib", "Swift runtime (bundled)"),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header
                Divider()
                general
                signature
                origin
                handlers
                embedded
                privacy
            }
            .padding(14)
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(nsImage: IconCache.icon(app.path)).resizable().frame(width: 64, height: 64)
                .opacity(app.exists ? 1 : 0.4)
            VStack(alignment: .leading, spacing: 3) {
                Text(app.name).font(.title2.bold()).textSelection(.enabled)
                Text(app.bundleID ?? "No bundle ID").font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                HStack(spacing: 6) {
                    VendorBadge(vendor: app.vendor)
                    if let v = app.version { Text("Version \(v)" + (app.build.map { $0 == v ? "" : " (\($0))" } ?? "")).font(.caption).foregroundStyle(.secondary) }
                }
                if !app.exists {
                    Label("Missing from disk", systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.orange)
                }
                HStack {
                    if model.canUnregister(app.path) {
                        Button("Unregister…") { model.requestUnregister([app.path]) }
                            .help("Remove this leftover entry from the Launch Services database")
                    } else {
                        Button("Show in Finder") { model.reveal(app.path) }.disabled(!app.exists)
                    }
                    Button("Copy Path") { model.copy(app.path) }
                }
                .controlSize(.small)
                .padding(.top, 4)
            }
        }
    }

    private var general: some View {
        DetailSection(title: "General") {
            InfoRow("Path", app.path, mono: true)
            InfoRow("Location", app.location.rawValue + (app.isTranslocated ? " (App Translocation)" : ""))
            InfoRow("Architecture", app.archs.isEmpty ? nil : "\(app.archSummary) — \(app.archs.joined(separator: ", "))")
            InfoRow("Minimum OS", app.minOS)
            InfoRow("Category", app.category.map { $0.replacingOccurrences(of: "public.app-category.", with: "") })
            InfoRow("Kind", kind)
            InfoRow("Modified", app.modified?.formatted(date: .abbreviated, time: .shortened))
            InfoRow("Executable", app.executable.map { URL(fileURLWithPath: $0).lastPathComponent }, mono: true)
            InfoRow("Copyright", app.copyright)
            if let r = app.registration {
                InfoRow("Registered", r.registered?.formatted(date: .abbreviated, time: .shortened))
                InfoRow("LS state", [r.mounted ? "Mounted" : "Volume not mounted", r.isSystemManaged ? "System managed" : nil]
                    .compactMap { $0 }.joined(separator: ", "))
            } else {
                InfoRow("Registered", "Not in the Launch Services database")
            }
        }
    }

    private var kind: String {
        var parts: [String] = []
        if app.isiOSApp { parts.append("iPhone/iPad app") }
        else if app.isCatalyst { parts.append("Mac Catalyst") }
        if app.isAgent { parts.append("Agent (no Dock icon)") }
        if app.isBackgroundOnly { parts.append("Background only") }
        return parts.isEmpty ? "Regular app" : parts.joined(separator: ", ")
    }

    private var signature: some View {
        let s = app.signature
        return DetailSection(title: "Code Signature") {
            InfoRow("Signed by", s.kind.rawValue)
            InfoRow("Team ID", s.teamID, mono: true)
            InfoRow("Signing ID", s.signingID, mono: true)
            InfoRow("Authority", s.authorities.isEmpty ? nil : s.authorities.joined(separator: "\n"))
            InfoRow("Hardened", s.kind == .missing ? nil : yesNo(s.hardenedRuntime))
            InfoRow("Sandboxed", s.kind == .missing ? nil : yesNo(s.sandboxed))
            InfoRow("Ticket", s.kind == .developerID ? (s.stapledTicket ? "Notarization ticket stapled" : "No stapled ticket") : nil)
            if !s.entitlementKeys.isEmpty {
                InfoRow("Entitlements", s.entitlementKeys.map { $0.replacingOccurrences(of: "com.apple.security.", with: "…") }.joined(separator: "\n"), mono: true)
            }
            if app.exists && s.kind != .unsigned {
                HStack {
                    Button(verifying ? "Verifying…" : "Verify Deeply") {
                        verifying = true
                        let url = URL(fileURLWithPath: app.path)
                        Task.detached {
                            let r = CodeSigning.deepVerify(url)
                            await MainActor.run { verify = r; verifying = false }
                        }
                    }
                    .disabled(verifying)
                    Button("Entitlements…") { entitlements = CodeSigning.entitlementsXML(URL(fileURLWithPath: app.path)) ?? "No entitlements" }
                }
                .controlSize(.small)
                .padding(.leading, 118)
                if let v = verify {
                    Label(v.message, systemImage: v.ok ? "checkmark.seal.fill" : "xmark.seal.fill")
                        .foregroundStyle(v.ok ? .green : .red)
                        .font(.callout)
                        .padding(.leading, 118)
                        .textSelection(.enabled)
                }
            }
        }
        .sheet(item: Binding(get: { entitlements.map { TextBox(text: $0) } }, set: { entitlements = $0?.text })) { box in
            VStack(alignment: .trailing) {
                ScrollView([.vertical, .horizontal]) {
                    Text(box.text).font(.system(.callout, design: .monospaced)).textSelection(.enabled).padding()
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                Button("Done") { entitlements = nil }.keyboardShortcut(.defaultAction).padding()
            }
            .frame(width: 620, height: 480)
        }
    }

    @ViewBuilder private var origin: some View {
        if let q = app.quarantine {
            DetailSection(title: "Download Origin") {
                InfoRow("Downloaded by", q.agent)
                InfoRow("Date", q.date?.formatted(date: .abbreviated, time: .shortened))
                InfoRow("From", q.whereFroms.isEmpty ? nil : q.whereFroms.joined(separator: "\n"), mono: true)
                InfoRow("Quarantine", q.flags, mono: true)
            }
        }
    }

    @ViewBuilder private var handlers: some View {
        if !app.urlSchemes.isEmpty {
            DetailSection(title: "URL Schemes", count: app.urlSchemes.count) {
                ForEach(app.urlSchemes, id: \.scheme) { s in
                    let entry = model.snapshot.schemes.first { $0.scheme == s.scheme }
                    HStack {
                        Text(s.scheme + "://").font(.system(.callout, design: .monospaced))
                        if entry?.defaultHandler == app.path {
                            Text("Default").font(.caption.bold()).foregroundStyle(.green)
                        } else if let h = entry?.defaultHandler {
                            Text("→ \(model.displayName(h))").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button { model.inspected = .scheme(s.scheme) } label: { Image(systemName: "chevron.right.circle") }
                            .buttonStyle(.borderless)
                    }
                }
            }
        }
        if !app.documentTypes.isEmpty {
            DetailSection(title: "Opens Documents", count: app.documentTypes.count) {
                ForEach(Array(app.documentTypes.enumerated()), id: \.offset) { _, d in
                    VStack(alignment: .leading, spacing: 1) {
                        HStack {
                            Text(d.name ?? "Untitled").font(.callout.weight(.medium))
                            Spacer()
                            Text([d.role, d.rank].compactMap { $0 }.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
                        }
                        Text((d.contentTypes + d.extensions.map { "." + $0 }).joined(separator: ", "))
                            .font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                }
            }
        }
        if !app.declaredTypes.isEmpty {
            DetailSection(title: "Declares Types", count: app.declaredTypes.count) {
                ForEach(app.declaredTypes, id: \.self) { t in
                    VStack(alignment: .leading, spacing: 1) {
                        HStack {
                            Text(t.identifier).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                            Spacer()
                            Text(t.exported ? "Exported" : "Imported").font(.caption).foregroundStyle(t.exported ? .primary : .secondary)
                        }
                        Text([t.description, t.extensions.isEmpty ? nil : t.extensions.map { "." + $0 }.joined(separator: " "),
                              t.conformsTo.isEmpty ? nil : "conforms to " + t.conformsTo.joined(separator: ", ")]
                            .compactMap { $0 }.joined(separator: " — "))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        if !app.services.isEmpty {
            DetailSection(title: "Services Menu", count: app.services.count) {
                ForEach(app.services, id: \.self) { s in
                    HStack {
                        Text(s.title).font(.callout)
                        Spacer()
                        Text(s.sendTypes.joined(separator: ", ")).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }
        }
    }

    @ViewBuilder private var embedded: some View {
        let exts = model.snapshot.extensions.filter { $0.parentPath == app.path }
        if !exts.isEmpty {
            DetailSection(title: "App Extensions", count: exts.count) {
                ForEach(exts) { e in
                    HStack(spacing: 6) {
                        Image(nsImage: IconCache.icon(e.path)).resizable().frame(width: 16, height: 16)
                        Text(e.name).font(.callout)
                        Text(e.pointName).font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        if e.election == .disabled { Text("Disabled").font(.caption).foregroundStyle(.orange) }
                    }
                }
            }
        }
        if !app.loginItems.isEmpty {
            DetailSection(title: "Login Items & Agents", count: app.loginItems.count) { PathList(paths: app.loginItems) }
        }
        if !app.privilegedHelpers.isEmpty {
            DetailSection(title: "Privileged Helpers & Daemons", count: app.privilegedHelpers.count) { PathList(paths: app.privilegedHelpers) }
        }
        if !app.systemExtensions.isEmpty {
            DetailSection(title: "System Extensions", count: app.systemExtensions.count) { PathList(paths: app.systemExtensions) }
        }
        if !app.xpcServices.isEmpty {
            DetailSection(title: "XPC Services", count: app.xpcServices.count) { PathList(paths: app.xpcServices) }
        }
        let notable = Self.notableFrameworks.filter { app.frameworks.contains($0.0) }.map(\.1)
        if !app.frameworks.isEmpty {
            DetailSection(title: "Bundled Frameworks", count: app.frameworks.count) {
                if !notable.isEmpty { InfoRow("Built with", notable.joined(separator: ", ")) }
                Text(app.frameworks.joined(separator: ", ")).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            }
        }
    }

    @ViewBuilder private var privacy: some View {
        if !app.usageDescriptions.isEmpty {
            DetailSection(title: "Privacy Prompts", count: app.usageDescriptions.count) {
                ForEach(app.usageDescriptions.keys.sorted(), id: \.self) { k in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(k.replacingOccurrences(of: "NS", with: "").replacingOccurrences(of: "UsageDescription", with: ""))
                            .font(.callout.weight(.medium))
                        Text(app.usageDescriptions[k] ?? "").font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                }
            }
        }
    }
}

struct TextBox: Identifiable {
    var id: String { text }
    let text: String
}

// MARK: Scheme / type / extension

struct ClaimantRow: View {
    @Environment(AppModel.self) private var model
    let path: String
    let isDefault: Bool
    var note: String?
    var makeDefault: (() -> Void)?

    var body: some View {
        HStack(spacing: 8) {
            Image(nsImage: IconCache.icon(path)).resizable().frame(width: 24, height: 24)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(model.displayName(path)).font(.callout.weight(.medium))
                    VendorBadge(vendor: model.vendor(of: path))
                }
                Text(note ?? path).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            if isDefault {
                Text("Default").font(.caption.bold()).foregroundStyle(.green)
            } else if let makeDefault, FileManager.default.fileExists(atPath: path) {
                Button("Make Default", action: makeDefault).controlSize(.small)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { model.inspected = .app(path) }
        .contextMenu { AppContextMenu(path: path, bundleID: model.app(path)?.bundleID) }
    }
}

struct SchemeDetailView: View {
    @Environment(AppModel.self) private var model
    let entry: SchemeEntry

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(entry.scheme + "://").font(.system(.title2, design: .monospaced).bold()).textSelection(.enabled)
                if let o = entry.userOverride {
                    InfoRow("User choice", o, mono: true)
                }
                URLSender(entry: entry)
                DetailSection(title: "Apps That Can Open It", count: entry.claimants.count) {
                    ForEach(entry.claimants, id: \.self) { p in
                        ClaimantRow(path: p, isDefault: p == entry.defaultHandler,
                                    note: model.app(p)?.urlSchemes.first { $0.scheme == entry.scheme }?.name) {
                            model.makeDefault(app: p, scheme: entry.scheme)
                        }
                    }
                }
                Text("Double-click an app to inspect it. Changing the default for http and https asks for confirmation.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(14)
        }
    }
}

struct URLSender: View {
    @Environment(AppModel.self) private var model
    let entry: SchemeEntry
    @State private var text = ""
    @State private var target = ""
    @State private var status: (ok: Bool, message: String)?
    @FocusState private var focused: Bool

    private var targets: [String] { entry.claimants.filter { FileManager.default.fileExists(atPath: $0) } }

    private var parsed: URL? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: t), let scheme = url.scheme, !scheme.isEmpty else { return nil }
        return url
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Send a URL").font(.headline)
            HStack(spacing: 6) {
                TextField("\(entry.scheme)://…", text: $text)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(.callout, design: .monospaced))
                    .focused($focused)
                    .onSubmit(send)
                Button("Send", action: send)
                    .keyboardShortcut(.return, modifiers: [.command])
                    .disabled(parsed == nil)
            }
            Picker("Open with", selection: $target) {
                Text(entry.defaultHandler.map { "Default (\(model.displayName($0)))" } ?? "Default").tag("")
                if !targets.isEmpty { Divider() }
                ForEach(targets, id: \.self) { Text(model.displayName($0)).tag($0) }
            }
            .controlSize(.small)
            if let url = parsed, url.scheme?.lowercased() != entry.scheme {
                Label("This URL uses \(url.scheme ?? "")://, not \(entry.scheme)://", systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(.orange)
            }
            if let status {
                Label(status.message, systemImage: status.ok ? "checkmark.circle.fill" : "xmark.octagon.fill")
                    .font(.caption)
                    .foregroundStyle(status.ok ? Color.green : Color.red)
                    .textSelection(.enabled)
            }
        }
        .padding(10)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
        .onAppear {
            if text.isEmpty { text = entry.scheme + "://" }
        }
    }

    private func send() {
        guard let url = parsed else {
            status = (false, "Not a valid URL")
            return
        }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        let appPath = target
        let done: @Sendable (NSRunningApplication?, Error?) -> Void = { app, error in
            Task { @MainActor in
                if let error {
                    status = (false, error.localizedDescription)
                } else {
                    let name = app?.localizedName ?? (appPath.isEmpty ? "the default app" : model.displayName(appPath))
                    status = (true, "Sent to \(name)")
                }
            }
        }
        if appPath.isEmpty {
            NSWorkspace.shared.open(url, configuration: config, completionHandler: done)
        } else {
            NSWorkspace.shared.open([url], withApplicationAt: URL(fileURLWithPath: appPath), configuration: config, completionHandler: done)
        }
    }
}

struct TypeDetailView: View {
    @Environment(AppModel.self) private var model
    let entry: ContentTypeEntry

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(entry.description ?? entry.identifier).font(.title2.bold())
                VStack(alignment: .leading, spacing: 5) {
                    InfoRow("Identifier", entry.identifier, mono: true)
                    InfoRow("Extensions", entry.extensions.map { "." + $0 }.joined(separator: " "))
                    InfoRow("Conforms to", conformance)
                    InfoRow("User choice", entry.userOverride, mono: true)
                }
                DetailSection(title: "Apps That Open It", count: entry.claims.count) {
                    ForEach(entry.claims, id: \.appPath) { c in
                        ClaimantRow(path: c.appPath, isDefault: c.appPath == entry.defaultHandler,
                                    note: [c.role, c.rank].compactMap { $0 }.joined(separator: " · ")) {
                            model.makeDefault(app: c.appPath, type: entry.identifier)
                        }
                    }
                }
                if let h = entry.defaultHandler, !entry.claims.contains(where: { $0.appPath == h }) {
                    DetailSection(title: "Default Through Inheritance") {
                        ClaimantRow(path: h, isDefault: true, note: "Claims a parent type")
                    }
                }
                if !entry.declaredBy.isEmpty {
                    DetailSection(title: "Declared By", count: entry.declaredBy.count) { PathList(paths: entry.declaredBy) }
                }
            }
            .padding(14)
        }
    }

    private var conformance: String? {
        guard let t = UTType(entry.identifier) else { return nil }
        let names = t.supertypes.map(\.identifier).filter { $0 != entry.identifier }.sorted()
        return names.isEmpty ? nil : names.joined(separator: ", ")
    }
}

struct ExtensionDetailView: View {
    @Environment(AppModel.self) private var model
    let ext: ExtensionRecord

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Image(nsImage: IconCache.icon(ext.path)).resizable().frame(width: 48, height: 48)
                    VStack(alignment: .leading) {
                        Text(ext.name).font(.title2.bold())
                        Text(ext.pointName).foregroundStyle(.secondary)
                    }
                }
                VStack(alignment: .leading, spacing: 5) {
                    InfoRow("Bundle ID", ext.bundleID, mono: true)
                    InfoRow("Point", ext.point, mono: true)
                    InfoRow("Version", ext.version)
                    InfoRow("State", ext.election.rawValue)
                    InfoRow("Path", ext.path, mono: true)
                }
                HStack {
                    Button("Show in Finder") { model.reveal(ext.path) }
                    Button("Copy pluginkit Command") { model.copy("pluginkit -m -v -i \(ext.bundleID)") }
                }
                .controlSize(.small)
                if let p = ext.parentPath, let app = model.app(p) {
                    Divider()
                    Text("Containing App").font(.headline)
                    ClaimantRow(path: app.path, isDefault: false, note: app.bundleID)
                        .onTapGesture { model.inspected = .app(app.path) }
                }
            }
            .padding(14)
        }
    }
}
