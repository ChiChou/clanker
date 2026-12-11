import SwiftUI
import StethoscopeCore

struct LeftoverGroupItem: Hashable {
    let leftover: Leftover?
    let identifier: String
    let size: Int64?
    let modified: Date?
    let locations: [String]
}

struct LeftoverNode: Identifiable, Hashable {
    let id: String
    let item: LeftoverGroupItem
    var children: [LeftoverNode]?

    var sortName: String { item.leftover?.location ?? item.identifier }
    var sortSize: Int64 { item.size ?? -1 }
    var sortModified: Date { item.modified ?? .distantPast }
    var sortWhere: String { item.leftover?.path ?? item.locations.joined(separator: ", ") }
}

func formatBytes(_ n: Int64?) -> String {
    guard let n else { return "—" }
    return ByteCountFormatter.string(fromByteCount: n, countStyle: .file)
}

struct LeftoversView: View {
    @Environment(AppModel.self) private var model
    @State private var locationFilter = "All"
    @State private var sort = [KeyPathComparator(\LeftoverNode.sortName, comparator: .localizedStandard)]

    var body: some View {
        @Bindable var model = model
        let all = model.filteredLeftovers
        let locations = ["All"] + Array(Set(all.map(\.location))).sorted()
        let items = all.filter { locationFilter == "All" || $0.location == locationFilter }
        let nodes = Dictionary(grouping: items, by: \.identifier).map { id, list -> LeftoverNode in
            let sizes = list.compactMap(\.sizeBytes)
            let group = LeftoverGroupItem(leftover: nil, identifier: id,
                                          size: sizes.isEmpty ? nil : sizes.reduce(0, +),
                                          modified: list.compactMap(\.modified).max(),
                                          locations: Array(Set(list.map(\.location))).sorted())
            let kids = list.sorted { $0.location < $1.location }.map {
                LeftoverNode(id: $0.path, item: LeftoverGroupItem(leftover: $0, identifier: id, size: $0.sizeBytes,
                                                                   modified: $0.modified, locations: [$0.location]), children: nil)
            }
            return LeftoverNode(id: "id:" + id, item: group, children: kids.sorted(using: sort))
        }
        .sorted(using: sort)

        let split = model.trashablePaths(for: model.leftoverSelection)
        let selectedPaths = split.ok
        let anyProtected = model.snapshot.leftovers.contains(where: \.protected)
        let selectedSize = model.snapshot.leftovers.filter { selectedPaths.contains($0.path) }.compactMap(\.sizeBytes).reduce(0, +)

        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "info.circle").foregroundStyle(.secondary)
                Text("Folders and files in ~/Library named after apps that are no longer installed. Review before removing: some belong to command-line tools or apps outside the usual folders. Items go to the Trash.")
                    .font(.callout).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Picker("Location", selection: $locationFilter) {
                    ForEach(locations, id: \.self) { Text($0).tag($0) }
                }
                .frame(width: 220)
            }
            .controlSize(.small)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.bar)
            Divider()
            if anyProtected && !model.hasFullDiskAccess {
                HStack(spacing: 10) {
                    Image(systemName: "lock.fill").foregroundStyle(.orange)
                    Text("Containers and Application Scripts are protected by macOS. To move them to the Trash, give Stethoscope Full Disk Access, then check again.")
                        .font(.callout)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button("Open Full Disk Access Settings") { model.openFullDiskAccessSettings() }
                    Button("Check Again") { model.checkFullDiskAccess() }
                }
                .controlSize(.small)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Color.orange.opacity(0.08))
                Divider()
            }
            Table(nodes, children: \.children, selection: $model.leftoverSelection, sortOrder: $sort) {
                TableColumn("Identifier / Location", value: \LeftoverNode.sortName, comparator: .localizedStandard) { n in
                    if let l = n.item.leftover {
                        HStack(spacing: 6) {
                            Text(l.location)
                            if l.protected {
                                Image(systemName: "lock")
                                    .foregroundStyle(model.hasFullDiskAccess ? Color.secondary : Color.orange)
                                    .help(model.hasFullDiskAccess ? "Protected by macOS; Stethoscope has Full Disk Access" : "Protected by macOS; needs Full Disk Access to move")
                            }
                        }
                    } else {
                        HStack(spacing: 6) {
                            Text(n.item.identifier).font(.system(.body, design: .monospaced)).fontWeight(.medium).lineLimit(1)
                            Text("\(n.children?.count ?? 0)")
                                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                .padding(.horizontal, 5).background(.quaternary, in: Capsule()).fixedSize()
                        }
                    }
                }
                .width(min: 240, ideal: 340)
                TableColumn("Size", value: \LeftoverNode.sortSize) { n in Text(formatBytes(n.item.size)).monospacedDigit().foregroundStyle(n.item.size == nil ? .secondary : .primary) }
                    .width(min: 60, ideal: 80)
                TableColumn("Modified", value: \LeftoverNode.sortModified) { n in Text(n.item.modified?.formatted(date: .abbreviated, time: .omitted) ?? "") }
                    .width(min: 80, ideal: 110)
                TableColumn("Where", value: \LeftoverNode.sortWhere) { n in
                    Text(n.item.leftover?.path ?? n.item.locations.joined(separator: ", "))
                        .lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                }
                .width(min: 150, ideal: 400)
            }
            .contextMenu(forSelectionType: String.self) { ids in
                let paths = model.trashablePaths(for: ids).ok
                if paths.count == 1, let p = paths.first { Button("Show in Finder") { model.reveal(p) } }
                if !paths.isEmpty {
                    Button("Move \(paths.count) Item\(paths.count == 1 ? "" : "s") to Trash…") { model.pendingTrash = paths }
                }
            }
            FooterBar(text: "\(items.count) items from \(nodes.count) apps") {
                if !selectedPaths.isEmpty {
                    Text("\(selectedPaths.count) selected, \(formatBytes(selectedSize))").foregroundStyle(.secondary)
                }
                if !split.blocked.isEmpty {
                    Text("\(split.blocked.count) need Full Disk Access").foregroundStyle(.orange)
                }
                Button("Move to Trash…") { model.pendingTrash = selectedPaths }
                    .disabled(selectedPaths.isEmpty)
                    .keyboardShortcut(.delete, modifiers: .command)
            }
        }
    }
}
