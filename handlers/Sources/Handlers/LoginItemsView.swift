import SwiftUI
import HandlersCore

/// One row in Login Items: a launchd plist, a background task record, or both.
struct LoginRow: Identifiable, Hashable {
    let id: String
    let name: String
    let kind: String
    let ownerApp: String?
    let program: String?
    let programMissing: Bool
    let status: String
    let settings: String?
    let signature: String
    let lastRun: String?
    let path: String?
    let item: LaunchItem?
    let btm: BTMRecord?
}

extension AppModel {
    var loginRows: [LoginRow] {
        let s = snapshot
        var byPlist: [String: BTMRecord] = [:]
        for r in s.btm { if let p = r.urlPath, p.hasSuffix(".plist") { byPlist[p] = r } }

        var rows: [LoginRow] = s.launchItems.map { i in
            let b = byPlist[i.path]
            let status: String
            if i.isOrphaned { status = "Program missing" }
            else if let pid = i.pid { status = "Running (\(pid))" }
            else if i.loaded { status = "Loaded" }
            else if i.disabled == true { status = "Disabled in launchd" }
            else { status = "Not loaded" }
            return LoginRow(id: i.path, name: i.label, kind: i.scope.rawValue, ownerApp: i.ownerApp,
                            program: i.program, programMissing: i.isOrphaned, status: status,
                            settings: b.map { $0.allowed ? "On" : "Off" }, signature: i.signature.kind.rawValue,
                            lastRun: b?.lastUse, path: i.path, item: i, btm: b)
        }
        let used = Set(byPlist.filter { p, _ in s.launchItems.contains { $0.path == p } }.values.map(\.uuid))
        for r in s.btm where !r.isGroup && !used.contains(r.uuid) {
            let target = r.targetPath
            var owner: String?
            if let t = target, let range = t.range(of: ".app") { owner = String(t[..<range.upperBound]) }
            let missing = target.map { !FileManager.default.fileExists(atPath: $0) } ?? false
            rows.append(LoginRow(id: "btm:" + r.uuid, name: r.name, kind: r.type.capitalized, ownerApp: owner,
                                 program: target, programMissing: missing,
                                 status: missing ? "Program missing" : "—",
                                 settings: r.allowed ? "On" : "Off", signature: r.teamID.map { "Team \($0)" } ?? "",
                                 lastRun: r.lastUse, path: target, item: nil, btm: r))
        }
        return rows.filter { r in
            let v = r.item?.vendor ?? (r.btm?.teamID == nil && r.name.hasPrefix("com.apple.") ? .apple : .thirdParty)
            return shows(v) && matchesSearch([r.name, r.kind, r.program, r.ownerApp.map(displayName), r.btm?.developer])
        }
    }

    func matchesSearch(_ fields: [String?]) -> Bool {
        let q = search.trimmingCharacters(in: .whitespaces)
        if q.isEmpty { return true }
        return fields.contains { $0?.localizedCaseInsensitiveContains(q) == true }
    }
}

struct HelperBanner: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let state = model.helper.state
        HStack(spacing: 10) {
            Image(systemName: state == .enabled ? "lock.open.fill" : "lock.fill")
                .foregroundStyle(state == .enabled ? Color.green : Color.secondary)
            VStack(alignment: .leading, spacing: 2) {
                switch state {
                case .enabled:
                    Text(model.snapshot.btm.isEmpty ? "Helper enabled" : "\(model.snapshot.btm.count) background task records loaded")
                        .font(.callout.weight(.medium))
                    if let e = model.btmError { Text(e).font(.caption).foregroundStyle(.red) }
                case .needsApproval:
                    Text("Approve “Handlers” in System Settings › General › Login Items to finish installing the helper.")
                        .font(.callout)
                default:
                    Text("Install the helper to read what System Settings records for each item: on/off state, last run, and Quick Look, Spotlight and Dock entries.")
                        .font(.callout)
                    if case .unavailable(let why) = state { Text(why).font(.caption).foregroundStyle(.red) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            switch state {
            case .enabled:
                Button(model.loadingBTM ? "Loading…" : "Reload") { model.loadBTM() }.disabled(model.loadingBTM)
            case .needsApproval:
                Button("Open Login Items Settings") { model.helper.openSettings() }
                Button("Check Again") { model.helper.refreshState(); model.loadBTM() }
            default:
                Button("Install Helper…") { model.helper.install() }
            }
        }
        .controlSize(.small)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.bar)
    }
}

struct LoginItemsView: View {
    @Environment(AppModel.self) private var model
    @State private var selected: String?

    var body: some View {
        let rows = model.loginRows
        VStack(spacing: 0) {
            HelperBanner()
            Divider()
            if model.groupByApp {
                grouped(rows)
            } else {
                flat(rows)
            }
            FooterBar(text: "\(rows.count) items, \(rows.filter(\.programMissing).count) with a missing program")
        }
    }

    private func select(_ id: String?, rows: [LoginRow]) {
        selected = id
        guard let id else { return }
        if let r = rows.first(where: { $0.id == id }), let owner = r.ownerApp, model.app(owner) != nil {
            model.inspected = .app(owner)
        } else if model.app(id) != nil {
            model.inspected = .app(id)
        }
    }

    @ViewBuilder
    private func menu(_ r: LoginRow) -> some View {
        if let p = r.path { Button("Show in Finder") { model.reveal(p) } }
        if let prog = r.program, !r.programMissing, prog != r.path { Button("Show Program in Finder") { model.reveal(prog) } }
        if let owner = r.ownerApp, model.app(owner) != nil {
            Button("Inspect \(model.displayName(owner))") { model.inspected = .app(owner); model.showInspector = true }
        }
        if let i = r.item {
            Divider()
            let domain = i.scope == .daemon ? "system" : "gui/\(getuid())"
            Button("Copy launchctl print Command") { model.copy("launchctl print \(domain)/\(i.label)") }
            Button("Copy launchctl bootout Command") { model.copy((i.scope == .userAgent ? "" : "sudo ") + "launchctl bootout \(domain) \"\(i.path)\"") }
            if i.isOrphaned {
                Divider()
                Button(i.scope == .userAgent ? "Remove Orphaned Agent…" : "Remove Orphaned Item (Helper)…") { model.pendingLaunchRemoval = i }
                    .disabled(i.scope != .userAgent && model.helper.state != .enabled)
            }
        }
    }

    private func flat(_ rows: [LoginRow]) -> some View {
        Table(rows, selection: Binding(get: { selected }, set: { select($0, rows: rows) })) {
            TableColumn("Item") { r in
                HStack(spacing: 6) {
                    Image(nsImage: IconCache.icon(r.ownerApp ?? r.path ?? "/")).resizable().frame(width: 18, height: 18)
                    Text(r.name).lineLimit(1).strikethrough(r.programMissing)
                }
            }
            .width(min: 180, ideal: 260)
            TableColumn("Kind") { r in Text(r.kind) }.width(min: 80, ideal: 120)
            TableColumn("App") { r in Text(r.ownerApp.map(model.displayName) ?? "—").lineLimit(1).foregroundStyle(r.ownerApp == nil ? .secondary : .primary) }
                .width(min: 80, ideal: 150)
            TableColumn("Status") { r in
                Text(r.status).foregroundStyle(r.programMissing ? Color.orange : (r.status.hasPrefix("Running") ? .green : .secondary))
            }
            .width(min: 80, ideal: 120)
            TableColumn("Settings") { r in Text(r.settings ?? "—").foregroundStyle(r.settings == "Off" ? Color.orange : .primary) }
                .width(min: 50, ideal: 70)
            TableColumn("Signature") { r in Text(r.signature).lineLimit(1) }.width(min: 70, ideal: 110)
            TableColumn("Last Run") { r in Text(r.lastRun ?? "").lineLimit(1).foregroundStyle(.secondary) }.width(min: 80, ideal: 150)
            TableColumn("Program") { r in Text(r.program ?? "").lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary) }
                .width(min: 120, ideal: 320)
        }
        .contextMenu(forSelectionType: String.self) { ids in
            if let id = ids.first, let r = rows.first(where: { $0.id == id }) { menu(r) }
        }
    }

    private func grouped(_ rows: [LoginRow]) -> some View {
        let tree = groupRows(rows.map { (app: $0.ownerApp ?? "", key: $0.id, item: $0) },
                             name: { $0.isEmpty ? "\u{FFFF}" : model.displayName($0) })
        return Table(tree, children: \.children, selection: Binding(get: { selected }, set: { id in
            selected = id
            if let id, let g = tree.first(where: { $0.id == id }), !g.appPath.isEmpty { model.inspected = .app(g.appPath) }
        })) {
            TableColumn("App / Item") { r in
                if let it = r.item {
                    Text(it.name).lineLimit(1).strikethrough(it.programMissing)
                } else {
                    GroupCell(path: r.appPath, name: r.appPath.isEmpty ? "No app found" : model.displayName(r.appPath),
                              count: r.children?.count ?? 0, noun: "item")
                }
            }
            .width(min: 220, ideal: 300)
            TableColumn("Kind") { r in Text(r.item?.kind ?? "") }.width(min: 80, ideal: 120)
            TableColumn("Status") { r in
                if let it = r.item {
                    Text(it.status).foregroundStyle(it.programMissing ? Color.orange : (it.status.hasPrefix("Running") ? .green : .secondary))
                }
            }
            .width(min: 80, ideal: 120)
            TableColumn("Settings") { r in Text(r.item?.settings ?? "") }.width(min: 50, ideal: 70)
            TableColumn("Last Run") { r in Text(r.item?.lastRun ?? "").foregroundStyle(.secondary) }.width(min: 80, ideal: 150)
            TableColumn("Program") { r in Text(r.item?.program ?? "").lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary) }
                .width(min: 120, ideal: 300)
        }
        .contextMenu(forSelectionType: String.self) { ids in
            if let id = ids.first, let r = tree.flatMap({ $0.children ?? [] }).first(where: { $0.id == id })?.item { menu(r) }
        }
    }
}
