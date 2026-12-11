import SwiftUI
import PanicRoomCore

/// One compact bar: column dropdowns, then persistent include/exclude rules, then the hidden-count toggle.
struct FilterBar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        HStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(ReportColumn.allCases) { ColumnFilterButton(column: $0) }
                    if model.activeColumnFilterCount > 0 {
                        Button { model.clearColumnFilters() } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.plain)
                            .foregroundStyle(.secondary)
                            .help("Clear column filters")
                    }
                    Divider().frame(height: 14).padding(.horizontal, 4)
                    ForEach(model.rules) { rule in
                        RuleChip(rule: rule, hidden: model.hiddenCount(for: rule))
                    }
                    Menu {
                        RuleMenuContent()
                    } label: {
                        Image(systemName: "plus")
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("Add a hide/only rule")
                }
                .padding(.vertical, 1)
            }
            let hidden = model.hiddenByRules
            if hidden > 0 || model.bypassRules {
                Button { model.bypassRules.toggle() } label: {
                    Label(model.bypassRules ? "Showing all" : "\(hidden) hidden",
                          systemImage: model.bypassRules ? "eye" : "eye.slash")
                        .monospacedDigit()
                }
                .buttonStyle(.plain)
                .foregroundStyle(model.bypassRules ? Color.accentColor : Color.secondary)
                .help(model.bypassRules ? "Apply the rules again" : "Temporarily show the \(hidden) reports hidden by rules")
            }
        }
        .font(.callout)
        .padding(.horizontal, 10)
        .frame(height: 34)
        .background(.bar)
        .overlay(alignment: .bottom) { Divider() }
    }
}

struct RuleChip: View {
    @Environment(AppModel.self) private var model
    var rule: FilterRule
    var hidden: Int
    @State private var hovering = false

    private var tint: Color { rule.mode == .include ? .green : .red }

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: rule.mode == .include ? "checkmark.circle.fill" : "eye.slash.fill")
                .foregroundStyle(rule.enabled ? tint : .secondary)
                .font(.system(size: 10))
            Text(rule.shortTitle).lineLimit(1)
            if rule.enabled && hidden > 0 {
                Text("\(hidden)").monospacedDigit().foregroundStyle(.secondary)
            }
            Button { model.removeRule(rule.id) } label: { Image(systemName: "xmark").font(.system(size: 8, weight: .bold)) }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .opacity(hovering ? 1 : 0)
                .help("Remove rule")
        }
        .strikethrough(!rule.enabled)
        .opacity(rule.enabled ? 1 : 0.5)
        .padding(.leading, 7).padding(.trailing, 4).padding(.vertical, 2)
        .background((rule.enabled ? tint : Color.secondary).opacity(hovering ? 0.2 : 0.12), in: Capsule())
        .contentShape(Capsule())
        .onTapGesture { model.toggleRule(rule.id) }
        .onHover { hovering = $0 }
        .help("\(rule.mode == .include ? "Only show" : "Hide"): \(rule.title)\n\(rule.enabled ? "Click to disable" : "Click to enable")")
        .contextMenu {
            Button(rule.enabled ? "Disable" : "Enable") { model.toggleRule(rule.id) }
            Button(rule.mode == .include ? "Switch to Hide" : "Switch to Only") {
                if let i = model.rules.firstIndex(where: { $0.id == rule.id }) {
                    model.rules[i].mode = rule.mode == .include ? .exclude : .include
                }
            }
            Divider()
            Button("Remove", role: .destructive) { model.removeRule(rule.id) }
        }
    }
}

/// Presets and per-kind rules; shared by the filter bar and the toolbar.
struct RuleMenuContent: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Section("Not your fault") {
            Button("Hide system terminations (RunningBoard, Carousel, FrontBoard…)") {
                model.exclude(.systemKill, label: "System terminations (RunningBoard, Carousel, FrontBoard…)")
            }
            Button("Hide telemetry (CPU, disk writes, diagnostics)") {
                model.exclude(.telemetry, label: "Telemetry (CPU, disk writes, diagnostics)")
            }
            Button("Hide Apple processes") { model.exclude(.appleProcess, label: "Apple processes") }
            Button("Hide user faults") { model.exclude(.kind, ReportKind.userFault.rawValue) }
        }
        Menu("Hide Termination Namespace") {
            ForEach(namespaces, id: \.self) { ns in
                Button(ns) { model.exclude(.terminationNamespace, ns) }
            }
        }
        Menu("Hide Kind") {
            ForEach(ReportKind.allCases) { k in Button(k.label) { model.exclude(.kind, k.rawValue) } }
        }
        Menu("Only Kind") {
            ForEach(ReportKind.allCases) { k in Button(k.label) { model.includeOnly(.kind, k.rawValue) } }
        }
        Menu("Only Process") {
            ForEach(topProcesses, id: \.self) { p in Button(p) { model.includeOnly(.process, p) } }
        }
        Divider()
        Button("Custom Rule…") { model.showCustomRule = true }
        Button("Reset to Defaults") { model.resetRules() }
    }

    private var namespaces: [String] {
        Array(Set(model.allReports.compactMap(\.terminationNamespace))).sorted()
    }

    private var topProcesses: [String] {
        Analytics.countBy(model.allReports.filter { $0.kind.isFailure }) { $0.process }.prefix(20).map(\.0)
    }
}

struct CustomRuleSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var mode: FilterRule.Mode = .exclude
    @State private var field: FilterRule.Field = .process
    @State private var value = ""

    var body: some View {
        let preview = FilterRule(mode, field, value)
        let matched = model.allReports.filter(preview.matches).count
        VStack(alignment: .leading, spacing: 14) {
            Text("New Filter Rule").font(.title3.bold())
            Picker("Action", selection: $mode) {
                Text("Hide matching reports").tag(FilterRule.Mode.exclude)
                Text("Only show matching reports").tag(FilterRule.Mode.include)
            }
            .pickerStyle(.radioGroup)
            Picker("Field", selection: $field) {
                ForEach(FilterRule.Field.allCases) { Text($0.label).tag($0) }
            }
            if !field.isFlag {
                if field == .kind {
                    Picker("Kind", selection: $value) {
                        ForEach(ReportKind.allCases) { Text($0.label).tag($0.rawValue) }
                    }
                } else {
                    TextField(placeholder, text: $value).textFieldStyle(.roundedBorder)
                }
            }
            Text("Matches \(matched) of \(model.allReports.count) reports").font(.subheadline).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Add Rule") {
                    model.addRule(FilterRule(mode, field, value.trimmingCharacters(in: .whitespaces)))
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!field.isFlag && value.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 440)
        .onChange(of: field) { _, f in if f == .kind { value = ReportKind.crash.rawValue } }
    }

    private var placeholder: String {
        switch field {
        case .process: return "Exact process name, e.g. WhatsAppWatchApp"
        case .bundle: return "Bundle ID fragment, e.g. com.example"
        case .terminationNamespace: return "e.g. RUNNINGBOARD"
        case .terminationCode: return "e.g. 0xdead10cc"
        case .exception: return "e.g. EXC_BAD_ACCESS or SIGABRT"
        case .signature: return "Issue signature id"
        case .text: return "Text in the summary or message"
        default: return ""
        }
    }
}

/// Context-menu actions to include/exclude based on a report.
struct ReportRuleActions: View {
    @Environment(AppModel.self) private var model
    var report: Report

    var body: some View {
        Button("Hide This Issue") {
            model.exclude(.signature, report.signature, label: "\(report.process): \(String(report.signatureTitle.prefix(40)))")
        }
        Button("Hide Process “\(report.process)”") { model.exclude(.process, report.process) }
        if let ns = report.terminationNamespace, report.signal == "SIGKILL" {
            Button("Hide \(ns) Terminations") { model.exclude(.terminationNamespace, ns) }
        }
        Button("Hide \(report.kind.label) Reports") { model.exclude(.kind, report.kind.rawValue) }
        Divider()
        Button("Only Process “\(report.process)”") { model.includeOnly(.process, report.process) }
        Button("Only This Issue") {
            model.includeOnly(.signature, report.signature, label: "\(report.process): \(String(report.signatureTitle.prefix(40)))")
        }
    }
}
