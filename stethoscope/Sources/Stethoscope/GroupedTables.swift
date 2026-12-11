import SwiftUI
import StethoscopeCore

/// A two-level row: an app at the top, the items it owns underneath.
struct TreeRow<Item: Hashable>: Identifiable, Hashable {
    let id: String
    let appPath: String
    let item: Item?
    var children: [TreeRow]?

    var isGroup: Bool { item == nil }
}

@MainActor
func groupRows<Item: Hashable>(_ pairs: [(app: String, key: String, item: Item)],
                               name: (String) -> String) -> [TreeRow<Item>] {
    var byApp: [String: [TreeRow<Item>]] = [:]
    for p in pairs {
        byApp[p.app, default: []].append(TreeRow(id: p.app + "\u{1}" + p.key, appPath: p.app, item: p.item, children: nil))
    }
    return byApp.map { app, kids in
        TreeRow(id: app, appPath: app, item: nil, children: kids)
    }
    .sorted { name($0.appPath).localizedStandardCompare(name($1.appPath)) == .orderedAscending }
}

struct GroupCell: View {
    let path: String
    let name: String
    let count: Int
    let noun: String

    var body: some View {
        HStack(spacing: 6) {
            Image(nsImage: IconCache.icon(path.isEmpty ? "/System/Library/CoreServices/Finder.app" : path))
                .resizable()
                .frame(width: 18, height: 18)
            Text(name)
                .fontWeight(.semibold)
                .lineLimit(1)
                .layoutPriority(1)
            Text("\(count)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .padding(.horizontal, 5)
                .background(.quaternary, in: Capsule())
                .fixedSize()
                .help("\(count) \(noun)\(count == 1 ? "" : "s")")
            Spacer(minLength: 0)
        }
    }
}

private func selectionBinding<Item>(_ model: AppModel, rows: [TreeRow<Item>], childTarget: @escaping (Item) -> Inspected) -> Binding<String?> {
    Binding(
        get: { model.treeSelection },
        set: { id in
            model.treeSelection = id
            guard let id else { return }
            for group in rows {
                if group.id == id {
                    model.inspected = group.appPath.isEmpty ? nil : .app(group.appPath)
                    return
                }
                if let child = group.children?.first(where: { $0.id == id }), let item = child.item {
                    model.inspected = childTarget(item)
                    return
                }
            }
        })
}

// MARK: URL schemes by app

struct SchemeClaimItem: Hashable {
    let entry: SchemeEntry
    let claim: SchemeClaim?
}

struct GroupedSchemesTable: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let entries = model.filteredSchemes
        let pairs = entries.flatMap { e in
            e.claimants.filter { model.shows(model.vendor(of: $0)) }.map { p in
                (app: p, key: e.scheme, item: SchemeClaimItem(entry: e, claim: model.app(p)?.urlSchemes.first { $0.scheme == e.scheme }))
            }
        }
        let rows = groupRows(pairs, name: model.displayName).map { g -> TreeRow<SchemeClaimItem> in
            var g = g
            g.children?.sort { $0.item!.entry.scheme < $1.item!.entry.scheme }
            return g
        }
        VStack(spacing: 0) {
            Table(rows, children: \.children, selection: selectionBinding(model, rows: rows) { .scheme($0.entry.scheme) }) {
                TableColumn("App / Scheme") { r in
                    if let it = r.item {
                        Text(it.entry.scheme + "://").font(.system(.body, design: .monospaced))
                    } else {
                        GroupCell(path: r.appPath, name: r.appPath.isEmpty ? "No containing app" : model.displayName(r.appPath), count: r.children?.count ?? 0, noun: "scheme")
                    }
                }
                .width(min: 200, ideal: 280)
                TableColumn("Default") { r in
                    if let it = r.item {
                        if it.entry.defaultHandler == r.appPath {
                            Text("Default").foregroundStyle(.green)
                        } else if let h = it.entry.defaultHandler {
                            Text("→ " + model.displayName(h)).foregroundStyle(.secondary).lineLimit(1)
                        } else {
                            Text("None").foregroundStyle(.secondary)
                        }
                    } else if let app = model.app(r.appPath) {
                        VendorBadge(vendor: app.vendor)
                    }
                }
                .width(min: 90, ideal: 160)
                TableColumn("Other Apps") { r in
                    if let it = r.item {
                        let others = it.entry.claimants.filter { $0 != r.appPath }.map(model.displayName)
                        Text(others.joined(separator: ", ")).lineLimit(1).foregroundStyle(.secondary)
                    }
                }
                .width(min: 120, ideal: 240)
                TableColumn("URL Name") { r in
                    Text(r.item?.claim?.name ?? "").lineLimit(1).foregroundStyle(.secondary)
                }
                .width(min: 80, ideal: 200)
                TableColumn("User Choice") { r in Text(r.item?.entry.userOverride ?? "").lineLimit(1) }
                    .width(min: 60, ideal: 160)
            }
            .contextMenu(forSelectionType: String.self) { ids in
                if let id = ids.first, let row = rows.first(where: { $0.id == id }) {
                    AppContextMenu(path: row.appPath, bundleID: model.app(row.appPath)?.bundleID)
                }
            }
            FooterBar(text: "\(rows.count) apps, \(pairs.count) scheme claims")
        }
    }
}

// MARK: File types by app

struct TypeClaimItem: Hashable {
    let entry: ContentTypeEntry
    let claim: ContentTypeEntry.TypeClaim
}

struct GroupedTypesTable: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let pairs = model.filteredTypes.flatMap { t in
            t.claims.filter { model.shows(model.vendor(of: $0.appPath)) }.map { c in
                (app: c.appPath, key: t.identifier, item: TypeClaimItem(entry: t, claim: c))
            }
        }
        let rows = groupRows(pairs, name: model.displayName).map { g -> TreeRow<TypeClaimItem> in
            var g = g
            g.children?.sort { $0.item!.entry.identifier < $1.item!.entry.identifier }
            return g
        }
        VStack(spacing: 0) {
            Table(rows, children: \.children, selection: selectionBinding(model, rows: rows) { .type($0.entry.identifier) }) {
                TableColumn("App / Type Identifier") { r in
                    if let it = r.item {
                        Text(it.entry.identifier).font(.system(.body, design: .monospaced)).lineLimit(1)
                    } else {
                        GroupCell(path: r.appPath, name: r.appPath.isEmpty ? "No containing app" : model.displayName(r.appPath), count: r.children?.count ?? 0, noun: "type")
                    }
                }
                .width(min: 220, ideal: 320)
                TableColumn("Description") { r in Text(r.item?.entry.description ?? "").lineLimit(1) }
                    .width(min: 100, ideal: 180)
                TableColumn("Extensions") { r in
                    Text(r.item?.entry.extensions.prefix(6).map { "." + $0 }.joined(separator: " ") ?? "")
                        .lineLimit(1).foregroundStyle(.secondary)
                }
                .width(min: 60, ideal: 110)
                TableColumn("Role") { r in
                    if let c = r.item?.claim {
                        Text([c.role, c.rank].compactMap { $0 }.joined(separator: " · ")).foregroundStyle(.secondary)
                    } else if let app = model.app(r.appPath) {
                        VendorBadge(vendor: app.vendor)
                    }
                }
                .width(min: 80, ideal: 130)
                TableColumn("Default") { r in
                    if let it = r.item {
                        if it.entry.defaultHandler == r.appPath {
                            Text("Default").foregroundStyle(.green)
                        } else if let h = it.entry.defaultHandler {
                            Text("→ " + model.displayName(h)).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                }
                .width(min: 90, ideal: 160)
            }
            .contextMenu(forSelectionType: String.self) { ids in
                if let id = ids.first, let row = rows.first(where: { $0.id == id }) {
                    AppContextMenu(path: row.appPath, bundleID: model.app(row.appPath)?.bundleID)
                }
            }
            FooterBar(text: "\(rows.count) apps, \(pairs.count) type claims")
        }
    }
}

// MARK: Extensions by app

struct GroupedExtensionsTable: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let pairs = model.filteredExtensions.map { (app: $0.parentPath ?? "", key: $0.path, item: $0) }
        let rows = groupRows(pairs, name: { $0.isEmpty ? "\u{FFFF}" : model.displayName($0) }).map { g -> TreeRow<ExtensionRecord> in
            var g = g
            g.children?.sort { $0.item!.name.localizedStandardCompare($1.item!.name) == .orderedAscending }
            return g
        }
        VStack(spacing: 0) {
            Table(rows, children: \.children, selection: selectionBinding(model, rows: rows) { .ext($0.path) }) {
                TableColumn("App / Extension") { r in
                    if let e = r.item {
                        AppNameCell(path: e.path, name: e.name)
                    } else {
                        GroupCell(path: r.appPath, name: r.appPath.isEmpty ? "No containing app" : model.displayName(r.appPath), count: r.children?.count ?? 0, noun: "extension")
                    }
                }
                .width(min: 200, ideal: 280)
                TableColumn("Kind") { r in Text(r.item?.pointName ?? "").lineLimit(1) }
                    .width(min: 100, ideal: 170)
                TableColumn("State") { r in
                    if let e = r.item {
                        Text(e.election.rawValue)
                            .foregroundStyle(e.election == .disabled ? Color.orange : (e.election == .enabled ? .primary : .secondary))
                    } else {
                        let disabled = r.children?.filter { $0.item?.election == .disabled }.count ?? 0
                        if disabled > 0 { Text("\(disabled) disabled").foregroundStyle(.orange) }
                    }
                }
                .width(min: 60, ideal: 90)
                TableColumn("Vendor") { r in
                    if let v = r.item?.vendor ?? r.children?.first?.item?.vendor { VendorBadge(vendor: v) }
                }
                .width(min: 60, ideal: 70)
                TableColumn("Bundle ID") { r in Text(r.item?.bundleID ?? model.app(r.appPath)?.bundleID ?? "").lineLimit(1) }
                    .width(min: 120, ideal: 240)
            }
            .contextMenu(forSelectionType: String.self) { ids in
                if let id = ids.first {
                    let path = rows.first(where: { $0.id == id })?.appPath
                        ?? rows.flatMap { $0.children ?? [] }.first(where: { $0.id == id })?.item?.path
                    if let path, !path.isEmpty {
                        Button("Show in Finder") { model.reveal(path) }
                        Button("Copy Path") { model.copy(path) }
                    }
                }
            }
            FooterBar(text: "\(rows.count) apps, \(pairs.count) extensions")
        }
    }
}
