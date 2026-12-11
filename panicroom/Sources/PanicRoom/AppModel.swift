import Foundation
import SwiftUI
import AppKit
import PanicRoomCore

enum SidebarItem: Hashable {
    case dashboard
    case reports
    case groups
    case source(String)
}

enum ReportColumn: String, CaseIterable, Identifiable {
    case kind = "Kind", process = "Process", version = "Version", cause = "Cause", os = "OS", device = "Device"
    var id: String { rawValue }

    func value(_ r: Report) -> String {
        let v: String
        switch self {
        case .kind: v = r.kind.label
        case .process: v = r.process
        case .version: v = r.versionText
        case .cause: v = r.exceptionText
        case .os: v = r.osText
        case .device: v = r.device.map { "\(Knowledge.deviceName($0)) (\($0))" } ?? ""
        }
        return v.isEmpty ? "(none)" : v
    }
}

enum TimeRange: String, CaseIterable, Identifiable {
    case all = "All Time", day = "Last 24 Hours", week = "Last 7 Days", month = "Last 30 Days"
    var id: String { rawValue }
    var interval: TimeInterval? {
        switch self {
        case .all: return nil
        case .day: return 86400
        case .week: return 7 * 86400
        case .month: return 30 * 86400
        }
    }
}

/// Parsed search: `field:value` filters plus free text for the full-text index.
struct SearchQuery {
    var text: String = ""
    var kind: [String] = []
    var process: [String] = []
    var version: [String] = []
    var os: [String] = []
    var device: [String] = []
    var signature: [String] = []
    var exception: [String] = []
    /// `-term` / `-field:value` tokens.
    var negativeText: [String] = []
    var negative: [SearchQuery] = []

    init(_ raw: String) {
        var free: [String] = []
        for var tok in ReportStore.tokenize(raw) {
            if tok.hasPrefix("-"), tok.count > 1 {
                tok.removeFirst()
                if tok.contains(":") { negative.append(SearchQuery(tok)) } else { negativeText.append(tok) }
                continue
            }
            guard let colon = tok.firstIndex(of: ":"), colon != tok.startIndex else { free.append(tok); continue }
            let key = tok[..<colon].lowercased()
            let value = String(tok[tok.index(after: colon)...]).lowercased()
            guard !value.isEmpty else { continue }
            switch key {
            case "kind", "type": kind.append(value)
            case "process", "proc", "app": process.append(value)
            case "version", "v": version.append(value)
            case "os": os.append(value)
            case "device", "model": device.append(value)
            case "sig", "signature", "group": signature.append(value)
            case "exc", "exception", "code": exception.append(value)
            default: free.append(tok)
            }
        }
        text = free.map { $0.contains(" ") ? "\"\($0)\"" : $0 }.joined(separator: " ")
    }

    var hasFilters: Bool {
        !negative.isEmpty || !(kind.isEmpty && process.isEmpty && version.isEmpty && os.isEmpty && device.isEmpty && signature.isEmpty && exception.isEmpty)
    }

    func matches(_ r: Report) -> Bool {
        if negative.contains(where: { $0.matchesPositive(r) }) { return false }
        return matchesPositive(r)
    }

    func matchesPositive(_ r: Report) -> Bool {
        func any(_ needles: [String], _ hay: [String?]) -> Bool {
            needles.isEmpty || needles.contains { n in hay.contains { $0?.lowercased().contains(n) ?? false } }
        }
        return any(kind, [r.kind.rawValue, r.kind.label])
            && any(process, [r.process, r.bundleID])
            && any(version, [r.appVersion])
            && any(os, [r.osVersion, r.osBuild])
            && any(device, [r.device])
            && (signature.isEmpty || signature.contains { r.signature.hasPrefix($0) })
            && any(exception, [r.exceptionType, r.signal, r.terminationCodeHex, r.terminationNamespace, r.exceptionSubtype])
    }
}

@MainActor
@Observable
final class AppModel {
    let store: ReportStore
    let symbolicator: Symbolicator

    var sources: [Source] = []
    var allReports: [Report] = [] { didSet { reindexDerived() } }
    private(set) var byID: [String: Report] = [:]

    var sidebar: SidebarItem? = .dashboard
    var searchText: String = "" { didSet { scheduleSearch() } }
    var timeRange: TimeRange = .all
    var rules: [FilterRule] {
        didSet {
            if let d = try? JSONEncoder().encode(rules) { UserDefaults.standard.set(d, forKey: "filterRules") }
        }
    }
    /// Temporarily shows everything the rules hide.
    var bypassRules = false

    var selectedReportID: Report.ID?
    var selectedGroupID: CrashGroup.ID?

    var indexing: IndexProgress?
    var lastIndexResult: IndexResult?
    var errorMessage: String?
    var showDeviceSheet = false
    var showCustomRule = false

    var dsymPaths: [String] {
        didSet {
            UserDefaults.standard.set(dsymPaths, forKey: "dsymPaths")
            symbolicator.searchPaths = dsymPaths
        }
    }

    private var ftsHits: [String]? = nil
    private var ftsExcluded: Set<String> = []
    private var searchTask: Task<Void, Never>?

    init() {
        do {
            store = try ReportStore()
        } catch {
            let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("panicroom-\(UUID().uuidString).sqlite").path
            store = try! ReportStore(path: tmp)
            errorMessage = "Could not open the index: \(error.localizedDescription). Using a temporary index."
        }
        if let d = UserDefaults.standard.data(forKey: "filterRules"), let r = try? JSONDecoder().decode([FilterRule].self, from: d) {
            rules = r
        } else {
            rules = FilterRule.defaults
        }
        let paths = UserDefaults.standard.stringArray(forKey: "dsymPaths") ?? []
        dsymPaths = paths
        symbolicator = Symbolicator(searchPaths: paths)
        sources = store.sources()
        allReports = store.allReports()
        reindexDerived()
        if !sources.isEmpty { reindex() }
    }

    // MARK: Derived data

    private func reindexDerived() {
        byID = Dictionary(allReports.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    }

    /// Reports in the selected source and time range, before include/exclude rules.
    var unruledReports: [Report] {
        var rs = allReports
        if case .source(let path) = sidebar {
            let prefix = path.hasSuffix("/") ? path : path + "/"
            rs = rs.filter { $0.path.hasPrefix(prefix) || $0.duplicatePaths.contains { $0.hasPrefix(prefix) } }
        }
        if let iv = timeRange.interval {
            let cutoff = Date().addingTimeInterval(-iv)
            rs = rs.filter { $0.timestamp >= cutoff }
        }
        return rs
    }

    var activeRules: [FilterRule] { rules.filter(\.enabled) }

    var scopedReports: [Report] {
        bypassRules ? unruledReports : RuleEngine.apply(rules, to: unruledReports)
    }

    var hiddenByRules: Int {
        let all = unruledReports
        return all.count - RuleEngine.apply(rules, to: all).count
    }

    func hiddenCount(for rule: FilterRule) -> Int {
        guard rule.mode == .exclude else { return 0 }
        return unruledReports.filter(rule.matches).count
    }

    // MARK: Rules

    func addRule(_ r: FilterRule) {
        if let i = rules.firstIndex(where: { $0.mode == r.mode && $0.field == r.field && $0.value == r.value }) {
            rules[i].enabled = true
        } else {
            // An include and an exclude of the same thing contradict; the newest wins.
            rules.removeAll { $0.field == r.field && $0.value == r.value }
            rules.append(r)
        }
        bypassRules = false
    }

    func exclude(_ field: FilterRule.Field, _ value: String = "", label: String? = nil) {
        addRule(FilterRule(.exclude, field, value, label: label))
    }

    func includeOnly(_ field: FilterRule.Field, _ value: String, label: String? = nil) {
        addRule(FilterRule(.include, field, value, label: label))
    }

    func toggleRule(_ id: FilterRule.ID) {
        if let i = rules.firstIndex(where: { $0.id == id }) { rules[i].enabled.toggle() }
    }

    func removeRule(_ id: FilterRule.ID) {
        rules.removeAll { $0.id == id }
    }

    func resetRules() { rules = FilterRule.defaults }

    /// Reports after scope, filters and search.
    /// Reports after scope, rules and search, before column filters.
    var searchedReports: [Report] {
        var rs = scopedReports
        let q = SearchQuery(searchText)
        if q.hasFilters { rs = rs.filter(q.matches) }
        if let hits = ftsHits {
            let set = Set(hits)
            rs = rs.filter { set.contains($0.id) }
        }
        if !ftsExcluded.isEmpty { rs = rs.filter { !ftsExcluded.contains($0.id) } }
        return rs
    }

    /// Reports after scope, rules, search and column filters.
    var filteredReports: [Report] { applyColumnFilters(searchedReports) }

    // MARK: Column filters

    /// Values unchecked in each column's dropdown. Absent or empty = everything shown.
    var columnExclusions: [ReportColumn: Set<String>] = [:]

    var activeColumnFilterCount: Int { columnExclusions.values.filter { !$0.isEmpty }.count }

    func applyColumnFilters(_ rs: [Report], except skip: ReportColumn? = nil) -> [Report] {
        let active = columnExclusions.filter { $0.key != skip && !$0.value.isEmpty }
        guard !active.isEmpty else { return rs }
        return rs.filter { r in active.allSatisfy { col, ex in !ex.contains(col.value(r)) } }
    }

    /// Distinct values of a column with counts, given every other column's filter (faceted).
    func columnValues(_ col: ReportColumn) -> [(value: String, count: Int)] {
        var c: [String: Int] = [:]
        for r in applyColumnFilters(searchedReports, except: col) { c[col.value(r), default: 0] += 1 }
        for v in columnExclusions[col] ?? [] where c[v] == nil { c[v] = 0 }
        return c.map { ($0.key, $0.value) }.sorted { $0.count == $1.count ? $0.value < $1.value : $0.count > $1.count }
    }

    func isColumnValueShown(_ col: ReportColumn, _ v: String) -> Bool { !(columnExclusions[col]?.contains(v) ?? false) }

    func setColumnValue(_ col: ReportColumn, _ v: String, shown: Bool) {
        var ex = columnExclusions[col] ?? []
        if shown { ex.remove(v) } else { ex.insert(v) }
        columnExclusions[col] = ex
    }

    func showOnly(_ col: ReportColumn, _ v: String) {
        columnExclusions[col] = Set(columnValues(col).map(\.value).filter { $0 != v })
    }

    func setAllColumnValues(_ col: ReportColumn, shown: Bool) {
        columnExclusions[col] = shown ? [] : Set(columnValues(col).map(\.value))
    }

    func clearColumnFilters() { columnExclusions = [:] }

    var filteredGroups: [CrashGroup] { Analytics.groups(filteredReports) }

    var isSearching: Bool { !searchText.trimmingCharacters(in: .whitespaces).isEmpty }

    private func scheduleSearch() {
        searchTask?.cancel()
        let q = SearchQuery(searchText)
        let text = q.text.trimmingCharacters(in: .whitespaces)
        let negatives = q.negativeText
        if text.isEmpty { ftsHits = nil }
        if negatives.isEmpty { ftsExcluded = [] }
        guard !text.isEmpty || !negatives.isEmpty else { return }
        let store = self.store
        searchTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 150_000_000)
            if Task.isCancelled { return }
            let (hits, excluded) = await Task.detached { () -> ([String]?, Set<String>) in
                let h = text.isEmpty ? nil : store.search(text)
                var ex = Set<String>()
                for n in negatives { ex.formUnion(store.search(n)) }
                return (h, ex)
            }.value
            if Task.isCancelled { return }
            self?.ftsHits = hits
            self?.ftsExcluded = excluded
        }
    }

    func group(for r: Report) -> CrashGroup? {
        Analytics.groups(allReports.filter { $0.signature == r.signature }).first
    }

    // MARK: Sources & indexing

    func addFolders(_ urls: [URL]) {
        for u in urls {
            let path = u.standardizedFileURL.path
            guard !sources.contains(where: { $0.path == path }) else { continue }
            try? store.addSource(Source(path: path, label: u.lastPathComponent, isDevice: path.hasPrefix(DeviceImporter.devicesDirectory.path), added: Date()))
        }
        sources = store.sources()
        reindex()
    }

    func openFolderPanel() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        panel.message = "Choose folders containing .ips / .crash logs (searched recursively)"
        panel.prompt = "Analyze"
        if panel.runModal() == .OK { addFolders(panel.urls) }
    }

    func addDSYMFolderPanel() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.message = "Choose folders containing .dSYM bundles, .xcarchive files or app binaries"
        if panel.runModal() == .OK {
            for u in panel.urls where !dsymPaths.contains(u.path) { dsymPaths.append(u.path) }
        }
    }

    func removeSource(_ s: Source) {
        try? store.removeSource(s.path)
        sources = store.sources()
        if case .source(let p) = sidebar, p == s.path { sidebar = .dashboard }
        allReports = store.allReports()
    }

    func reindex() {
        guard indexing == nil else { return }
        let roots = sources.map(\.path)
        let store = self.store
        indexing = IndexProgress(phase: "Scanning", done: 0, total: 0)
        Task {
            let result: Result<IndexResult, Error> = await Task.detached {
                do {
                    return .success(try Indexer.index(roots: roots, store: store) { p in
                        Task { @MainActor [weak self] in self?.indexing = p }
                    })
                } catch { return .failure(error) }
            }.value
            let reports = await Task.detached { store.allReports() }.value
            self.allReports = reports
            switch result {
            case .success(let r): self.lastIndexResult = r
            case .failure(let e): self.errorMessage = e.localizedDescription
            }
            self.indexing = nil
            self.scheduleSearch()
        }
    }

    // MARK: Detail

    func loadDetail(_ r: Report) async -> ReportDetail? {
        await Task.detached { try? IPSParser.parse(path: r.path) }.value.map { d in
            var d = d
            d.report.duplicatePaths = r.duplicatePaths
            return d
        }
    }

    func symbolicate(_ d: ReportDetail) async -> SymbolicationResult {
        let s = symbolicator
        return await Task.detached { s.symbolicate(d) }.value
    }

    // MARK: Navigation helpers

    func showGroup(_ id: String) {
        selectedGroupID = id
        sidebar = .groups
    }

    func showReports(matching query: String) {
        searchText = query
        sidebar = .reports
    }

    /// The report that File › Save As and Share act on.
    var currentReport: Report? {
        switch sidebar {
        case .reports: return selectedReportID.flatMap { byID[$0] }
        case .groups:
            return selectedGroupID.flatMap { id in
                allReports.filter { $0.signature == id }.max { $0.timestamp < $1.timestamp }
            }
        default: return nil
        }
    }

    func saveAs(_ r: Report) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = r.fileName
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.message = "Save a copy of the raw crash report"
        guard panel.runModal() == .OK, let dest = panel.url else { return }
        do {
            if FileManager.default.fileExists(atPath: dest.path) { try FileManager.default.removeItem(at: dest) }
            try FileManager.default.copyItem(at: URL(fileURLWithPath: r.path), to: dest)
        } catch {
            errorMessage = "Could not save: \(error.localizedDescription)"
        }
    }

    func reveal(_ path: String) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }
}
