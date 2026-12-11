import AppKit
import Observation
import SwiftUI
import UniformTypeIdentifiers
import HandlersCore

enum AppSection: Hashable {
    case overview
    case apps
    case schemes
    case types
    case extensions
    case overrides
    case loginItems
    case leftovers
    case insight(String)

    var title: String {
        switch self {
        case .overview: return "Overview"
        case .apps: return "Applications"
        case .schemes: return "URL Schemes"
        case .types: return "File Types"
        case .extensions: return "App Extensions"
        case .overrides: return "Default Overrides"
        case .loginItems: return "Login Items & Agents"
        case .leftovers: return "Leftovers"
        case .insight: return "Insight"
        }
    }
}

enum AppFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case installed = "Installed"
    case missing = "Missing"
    var id: String { rawValue }

    func matches(_ a: AppRecord) -> Bool {
        switch self {
        case .all: return true
        case .installed: return a.exists
        case .missing: return !a.exists
        }
    }
}

enum Inspected: Hashable {
    case app(String)
    case scheme(String)
    case type(String)
    case ext(String)
}

@MainActor
@Observable
final class AppModel {
    var snapshot = Snapshot.empty
    var scanning = false
    var progress = ""
    var section: AppSection = .overview {
        didSet { if oldValue != section { inspected = nil; treeSelection = nil; appSelection = [] } }
    }
    var groupByApp = UserDefaults.standard.bool(forKey: "groupByApp") {
        didSet { UserDefaults.standard.set(groupByApp, forKey: "groupByApp"); treeSelection = nil }
    }
    var treeSelection: String?

    var sectionSupportsGrouping: Bool {
        switch section {
        case .schemes, .types, .extensions, .loginItems: return true
        default: return false
        }
    }
    var search = ""
    var showApple = true
    var showThirdParty = true
    var appFilter: AppFilter = .all
    var appSelection = Set<String>()
    var inspected: Inspected?
    var showInspector = true
    var lastError: String?

    private(set) var appsByPath: [String: AppRecord] = [:]
    private(set) var appsByBundleID: [String: AppRecord] = [:]

    func refresh() {
        guard !scanning else { return }
        scanning = true
        progress = "Starting…"
        Task.detached(priority: .userInitiated) {
            let snap = Scanner().scan { msg in
                Task { @MainActor in self.progress = msg }
            }
            await MainActor.run { self.apply(snap) }
        }
    }

    private func apply(_ snap: Snapshot) {
        snapshot = snap
        appsByPath = Dictionary(snap.apps.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
        var byID: [String: AppRecord] = [:]
        for a in snap.apps where a.exists {
            if let id = a.bundleID, byID[id] == nil { byID[id] = a }
        }
        appsByBundleID = byID
        scanning = false
        progress = String(format: "%d apps in %.1f s", snap.apps.count, snap.duration)
        loadBTM()
    }

    func app(_ path: String?) -> AppRecord? { path.flatMap { appsByPath[$0] } }

    func displayName(_ path: String) -> String {
        appsByPath[path]?.name ?? URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
    }

    func vendor(of path: String) -> Vendor {
        appsByPath[path]?.vendor ?? BundleReader.vendorFor(bundleID: nil, signature: .missing, location: BundleReader.classify(path: path))
    }

    // MARK: Filtering

    func shows(_ v: Vendor) -> Bool { v == .apple ? showApple : showThirdParty }

    var vendorFiltering: Bool { !(showApple && showThirdParty) }

    private func matches(_ fields: [String?]) -> Bool {
        let q = search.trimmingCharacters(in: .whitespaces)
        if q.isEmpty { return true }
        return fields.contains { $0?.localizedCaseInsensitiveContains(q) == true }
    }

    var filteredApps: [AppRecord] {
        snapshot.apps.filter {
            shows($0.vendor) && appFilter.matches($0)
                && matches([$0.name, $0.bundleID, $0.path, $0.signature.teamID] + $0.urlSchemes.map(\.scheme))
        }
    }

    var filteredSchemes: [SchemeEntry] {
        snapshot.schemes.filter { e in
            let vendorOK = (showApple && e.appleClaims) || (showThirdParty && e.thirdPartyClaims) || e.claimants.isEmpty && !vendorFiltering
            return vendorOK && matches([e.scheme] + e.claimants.map(displayName))
        }
    }

    var filteredTypes: [ContentTypeEntry] {
        snapshot.contentTypes.filter { t in
            let paths = t.claims.map(\.appPath) + t.declaredBy
            let vendorOK = !vendorFiltering || paths.contains { shows(vendor(of: $0)) }
            return vendorOK && matches([t.identifier, t.description] + t.extensions + paths.map(displayName))
        }
    }

    var filteredExtensions: [ExtensionRecord] {
        snapshot.extensions.filter {
            shows($0.vendor) && matches([$0.name, $0.bundleID, $0.point, $0.parentName, $0.path])
        }
    }

    var filteredOverrides: [HandlerOverride] {
        snapshot.overrides.filter { matches([$0.target, $0.bundleID, $0.resolvedPath]) }
    }

    func insight(_ rule: String) -> Insight? { snapshot.insights.first { $0.rule == rule } }

    // MARK: Actions

    func reveal(_ path: String) {
        if FileManager.default.fileExists(atPath: path) {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
        } else {
            NSSound.beep()
        }
    }

    func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    var pendingUnregister: [String] = []
    var unregistering = false

    var staleRegistrations: [String] {
        snapshot.apps.filter { !$0.exists && $0.registration != nil }.map(\.path)
    }

    func canUnregister(_ path: String) -> Bool {
        guard let app = app(path) else { return false }
        return !app.exists && app.registration != nil
    }

    func requestUnregister(_ paths: [String]) {
        let valid = paths.filter(canUnregister)
        guard !valid.isEmpty else { return }
        pendingUnregister = valid
    }

    func confirmUnregister() {
        let paths = pendingUnregister
        pendingUnregister = []
        guard !paths.isEmpty else { return }
        unregistering = true
        progress = "Unregistering \(paths.count) item\(paths.count == 1 ? "" : "s")…"
        Task.detached {
            let failed = Registration.unregister(paths)
            await MainActor.run {
                self.unregistering = false
                if !failed.isEmpty {
                    self.lastError = "Launch Services still lists \(failed.count) of \(paths.count) items:\n" + failed.joined(separator: "\n")
                }
                if case .app(let p) = self.inspected, paths.contains(p), !failed.contains(p) { self.inspected = nil }
                self.refresh()
            }
        }
    }

    // MARK: Privileged helper, login items, leftovers

    let helper = HelperClient()
    var loadingBTM = false
    var btmError: String?
    var pendingLaunchRemoval: LaunchItem?
    var pendingLaunchBatch: [LaunchItem] = []

    func confirmLaunchBatch() {
        let items = pendingLaunchBatch.filter { $0.scope == .userAgent && $0.isOrphaned }
        pendingLaunchBatch = []
        var failures: [String] = []
        for i in items {
            do { _ = try LaunchItemScanner.removeUserAgent(i) } catch { failures.append("\(i.label): \(error.localizedDescription)") }
        }
        if !failures.isEmpty { lastError = failures.joined(separator: "\n") }
        refresh()
    }
    var pendingTrash: [String] = []
    var leftoverSelection = Set<String>()

    func loadBTM() {
        helper.refreshState()
        guard helper.state == .enabled, !loadingBTM else { return }
        loadingBTM = true
        btmError = nil
        Task {
            let result = await helper.dumpBackgroundTasks()
            loadingBTM = false
            switch result {
            case .success(let text):
                snapshot.btm = BTMParser.parse(text)
                snapshot.insights = Insights.compute(snapshot)
            case .failure(let e):
                btmError = e.message
            }
        }
    }

    func confirmLaunchRemoval() {
        guard let item = pendingLaunchRemoval else { return }
        pendingLaunchRemoval = nil
        Task {
            if item.scope == .userAgent {
                do { _ = try LaunchItemScanner.removeUserAgent(item) } catch { lastError = error.localizedDescription; return }
            } else {
                switch await helper.removeOrphanedLaunchItem(item.path) {
                case .success: break
                case .failure(let e): lastError = e.message; return
                }
            }
            refresh()
        }
    }

    var filteredLeftovers: [Leftover] {
        snapshot.leftovers.filter { matches([$0.identifier, $0.location, $0.path]) }
    }

    func leftoverPaths(for selection: Set<String>) -> [String] {
        var paths = Set<String>()
        for id in selection {
            if id.hasPrefix("id:") {
                let ident = String(id.dropFirst(3))
                snapshot.leftovers.filter { $0.identifier == ident }.forEach { paths.insert($0.path) }
            } else if snapshot.leftovers.contains(where: { $0.path == id }) {
                paths.insert(id)
            }
        }
        return paths.sorted()
    }

    func confirmTrash() {
        let paths = pendingTrash
        pendingTrash = []
        guard !paths.isEmpty else { return }
        progress = "Moving \(paths.count) item\(paths.count == 1 ? "" : "s") to the Trash…"
        Task.detached {
            let failures = LeftoverScanner.trash(paths)
            await MainActor.run {
                if !failures.isEmpty {
                    self.lastError = "\(failures.count) of \(paths.count) items could not be moved to the Trash. Protected containers may need Full Disk Access for Handlers.\n\n"
                        + failures.prefix(8).map { "\(URL(fileURLWithPath: $0.0).lastPathComponent): \($0.1)" }.joined(separator: "\n")
                }
                self.leftoverSelection = []
                self.rescanLeftovers()
            }
        }
    }

    func rescanLeftovers() {
        let snap = snapshot
        Task.detached {
            let items = LeftoverScanner.scan(known: .init(snapshot: snap, btm: snap.btm))
            await MainActor.run {
                self.snapshot.leftovers = items
                self.snapshot.insights = Insights.compute(self.snapshot)
                self.progress = "\(items.count) leftovers"
            }
        }
    }

    func makeDefault(app path: String, scheme: String) {
        Task {
            do {
                try await NSWorkspace.shared.setDefaultApplication(at: URL(fileURLWithPath: path), toOpenURLsWithScheme: scheme)
                refresh()
            } catch {
                lastError = error.localizedDescription
            }
        }
    }

    func makeDefault(app path: String, type identifier: String) {
        guard let type = UTType(identifier) else { return }
        Task {
            do {
                try await NSWorkspace.shared.setDefaultApplication(at: URL(fileURLWithPath: path), toOpen: type)
                refresh()
            } catch {
                lastError = error.localizedDescription
            }
        }
    }

    func export() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "handlers-\(Self.stamp.string(from: Date())).json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        do {
            try enc.encode(snapshot).write(to: url)
        } catch {
            lastError = error.localizedDescription
        }
    }

    private static let stamp: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd-HHmmss"
        return f
    }()
}

@MainActor
enum IconCache {
    private static let cache = NSCache<NSString, NSImage>()

    static func icon(_ path: String) -> NSImage {
        if let hit = cache.object(forKey: path as NSString) { return hit }
        let img: NSImage
        if FileManager.default.fileExists(atPath: path) {
            img = NSWorkspace.shared.icon(forFile: path)
        } else {
            img = NSWorkspace.shared.icon(for: .applicationBundle)
        }
        cache.setObject(img, forKey: path as NSString)
        return img
    }
}
