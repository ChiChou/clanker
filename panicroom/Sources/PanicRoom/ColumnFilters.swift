import SwiftUI
import PanicRoomCore

/// Per-column checkbox dropdowns shown in the filter bar.
struct ColumnFilterButton: View {
    @Environment(AppModel.self) private var model
    var column: ReportColumn
    @State private var open = false

    private var summary: String? {
        guard let ex = model.columnExclusions[column], !ex.isEmpty else { return nil }
        let shown = model.columnValues(column).map(\.value).filter { !ex.contains($0) }
        if shown.count == 1 { return ": \(shown[0])" }
        if ex.count == 1, let only = ex.first { return ": not \(only)" }
        if shown.isEmpty { return ": none" }
        return ": \(ex.count) hidden"
    }

    var body: some View {
        let s = summary
        Button { open.toggle() } label: {
            HStack(spacing: 3) {
                Text(column.rawValue + (s.map { String($0.prefix(26)) } ?? ""))
                    .lineLimit(1)
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(s != nil ? Color.accentColor.opacity(0.2) : Color.clear, in: Capsule())
            .foregroundStyle(s != nil ? Color.accentColor : Color.primary)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help("Filter by \(column.rawValue.lowercased())")
        .popover(isPresented: $open, arrowEdge: .bottom) {
            ColumnFilterPopover(column: column)
        }
    }
}

struct ColumnFilterPopover: View {
    @Environment(AppModel.self) private var model
    var column: ReportColumn
    @State private var query = ""

    var body: some View {
        let all = model.columnValues(column)
        let values = query.isEmpty ? all : all.filter { $0.value.localizedCaseInsensitiveContains(query) }
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(column.rawValue).font(.headline)
                Spacer()
                Button("All") { model.setAllColumnValues(column, shown: true) }
                Button("None") { model.setAllColumnValues(column, shown: false) }
            }
            .controlSize(.small)
            if all.count > 8 {
                TextField("Filter values", text: $query)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(values, id: \.value) { item in
                        ColumnValueRow(column: column, value: item.value, count: item.count)
                    }
                    if values.isEmpty {
                        Text("No values").font(.subheadline).foregroundStyle(.secondary)
                    }
                }
            }
            .frame(maxHeight: 360)
        }
        .padding(12)
        .frame(width: 320)
    }
}

struct ColumnValueRow: View {
    @Environment(AppModel.self) private var model
    var column: ReportColumn
    var value: String
    var count: Int
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 6) {
            Toggle(isOn: Binding(get: { model.isColumnValueShown(column, value) },
                                 set: { model.setColumnValue(column, value, shown: $0) })) {
                Text(value).lineLimit(1).truncationMode(.middle)
            }
            .toggleStyle(.checkbox)
            Spacer(minLength: 4)
            if hovering {
                Button("Only") { model.showOnly(column, value) }
                    .buttonStyle(.link)
                    .font(.subheadline)
            }
            Text("\(count)").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
        }
        .font(.callout)
        .padding(.vertical, 1)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
    }
}
