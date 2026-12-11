import AppKit
import Foundation
import UniformTypeIdentifiers

public final class Scanner: @unchecked Sendable {
    public typealias Progress = @Sendable (String) -> Void

    public init() {}

    public static let searchRoots: [(String, Int)] = [
        ("/Applications", 2),
        ("/System/Applications", 2),
        ("/System/Library/CoreServices", 2),
        ("/System/Volumes/Preboot/Cryptexes/App/System/Applications", 1),
        ("/Library/Application Support", 3),
        (NSHomeDirectory() + "/Applications", 2),
    ]

    public func scan(progress: Progress = { _ in }) -> Snapshot {
        let start = Date()
        progress("Reading the Launch Services database…")
        let dump = Shell.run(LSDumpParser.lsregister, ["-dump", "Bundle"])
        let (registrations, header) = LSDumpParser.parse(dump)

        var regByPath: [String: LSRegistration] = [:]
        for r in registrations where r.kind == "bundle" && r.path.hasSuffix(".app") {
            regByPath[r.path] = r
        }

        progress("Searching application folders…")
        var paths = Set(regByPath.keys)
        for (root, depth) in Self.searchRoots {
            findApps(in: URL(fileURLWithPath: root), depth: depth, into: &paths)
        }

        let sorted = paths.sorted()
        progress("Reading \(sorted.count) bundles…")
        let apps = parallelMap(sorted) { BundleReader.readApp(path: $0, registration: regByPath[$0]) }

        progress("Reading app extensions…")
        let extensions = readExtensions(apps: apps, registrations: registrations)

        progress("Resolving default handlers…")
        let overrides = readOverrides()
        let schemes = buildSchemes(apps: apps, overrides: overrides)
        let types = buildContentTypes(apps: apps, overrides: overrides)

        progress("Reading launch agents and daemons…")
        let launchItems = LaunchItemScanner.scan(apps: apps)

        progress("Looking for insights…")
        var snapshot = Snapshot(apps: apps, schemes: schemes, contentTypes: types, extensions: extensions,
                                overrides: overrides, insights: [], scannedAt: Date(), duration: 0,
                                databaseInfo: header.filter { ["Seeded System Version", "Date Initialized", "Path", "CacheSequenceNum", "Status"].contains($0.key) })
        snapshot.launchItems = launchItems
        progress("Looking for leftovers of removed apps…")
        snapshot.leftovers = LeftoverScanner.scan(known: .init(snapshot: snapshot, btm: []))
        progress("Reading plug-ins, packages and certificates…")
        let group = DispatchGroup()
        var packages: [PackageReceipt] = [], plugins: [SystemPlugin] = [], certs: [TrustedCertificate] = [], config: [ConfigEntry] = []
        DispatchQueue.global().async(group: group) { packages = PackageScanner.scan() }
        DispatchQueue.global().async(group: group) { plugins = PluginScanner.scan() }
        certs = CertificateScanner.scan()
        config = ConfigScanner.scan()
        group.wait()
        snapshot.packages = packages
        snapshot.plugins = plugins
        snapshot.certificates = certs
        snapshot.config = config
        snapshot.insights = Insights.compute(snapshot)
        snapshot.duration = Date().timeIntervalSince(start)
        return snapshot
    }

    func findApps(in dir: URL, depth: Int, into paths: inout Set<String>) {
        guard depth > 0,
              let items = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey], options: [.skipsHiddenFiles])
        else { return }
        for item in items {
            if item.pathExtension == "app" {
                paths.insert(item.path)
            } else if (try? item.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true,
                      (try? item.resourceValues(forKeys: [.isPackageKey]))?.isPackage != true {
                findApps(in: item, depth: depth - 1, into: &paths)
            }
        }
    }

    func parallelMap<T, R>(_ input: [T], _ f: (T) -> R) -> [R] {
        var out = [R?](repeating: nil, count: input.count)
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: input.count) { i in
            let r = f(input[i])
            lock.lock(); out[i] = r; lock.unlock()
        }
        return out.map { $0! }
    }

    func readExtensions(apps: [AppRecord], registrations: [LSRegistration]) -> [ExtensionRecord] {
        let entries = PluginKitParser.parse(Shell.run("/usr/bin/pluginkit", ["-mAv"]))
        var byPath: [String: PluginKitParser.Entry] = [:]
        for e in entries { byPath[e.path] = e }
        for r in registrations where r.kind == "plugin" && r.path.hasSuffix(".appex") && byPath[r.path] == nil {
            byPath[r.path] = .init(bundleID: r.identifier ?? "", version: nil, path: r.path, election: .unknown)
        }
        for app in apps {
            for p in app.embeddedExtensions where byPath[p] == nil {
                byPath[p] = .init(bundleID: "", version: nil, path: p, election: .unknown)
            }
        }
        let appsByPath = Dictionary(apps.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
        let list = Array(byPath.values)
        return parallelMap(list) { e -> ExtensionRecord in
            var r = BundleReader.readExtension(path: e.path, election: e.election, version: e.version, fallbackID: e.bundleID)
            if let parent = r.parentPath, let app = appsByPath[parent] {
                r.vendor = app.vendor
                r.parentName = app.name
            }
            return r
        }.sorted { ($0.parentName ?? "~", $0.name) < ($1.parentName ?? "~", $1.name) }
    }

    func readOverrides() -> [HandlerOverride] {
        let url = URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Library/Preferences/com.apple.LaunchServices/com.apple.launchservices.secure.plist")
        guard let data = try? Data(contentsOf: url),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let handlers = plist["LSHandlers"] as? [[String: Any]]
        else { return [] }
        let roles = ["LSHandlerRoleAll": "All", "LSHandlerRoleViewer": "Viewer", "LSHandlerRoleEditor": "Editor", "LSHandlerRoleShell": "Shell"]
        var result: [HandlerOverride] = []
        for h in handlers {
            var kind: HandlerOverride.Kind
            var target: String
            if let s = h["LSHandlerURLScheme"] as? String {
                kind = .scheme; target = s.lowercased()
            } else if let c = h["LSHandlerContentType"] as? String {
                kind = .contentType; target = c
            } else if let t = h["LSHandlerContentTag"] as? String {
                kind = .tag; target = "\(h["LSHandlerContentTagClass"] as? String ?? "tag"): \(t)"
            } else { continue }
            let mod = (h["LSHandlerModificationDate"] as? NSNumber).map { Date(timeIntervalSinceReferenceDate: $0.doubleValue) }
            for (key, label) in roles {
                guard let bid = h[key] as? String, bid != "-" else { continue }
                let resolved = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bid)?.path
                result.append(HandlerOverride(kind: kind, target: target, role: label, bundleID: bid,
                                              modified: mod, resolvedPath: resolved))
            }
        }
        return result.sorted { ($0.kind.rawValue, $0.target) < ($1.kind.rawValue, $1.target) }
    }

    func buildSchemes(apps: [AppRecord], overrides: [HandlerOverride]) -> [SchemeEntry] {
        var claimants: [String: [String]] = [:]
        for app in apps where app.exists {
            for s in app.urlSchemes { claimants[s.scheme, default: []].append(app.path) }
        }
        let vendorByPath = Dictionary(apps.map { ($0.path, $0.vendor) }, uniquingKeysWith: { a, _ in a })
        var overrideBy: [String: String] = [:]
        for o in overrides where o.kind == .scheme { overrideBy[o.target] = o.bundleID }

        let keys = Array(Set(claimants.keys).union(overrideBy.keys)).sorted()
        return parallelMap(keys) { scheme -> SchemeEntry in
            var list = claimants[scheme] ?? []
            var handler: String?
            if let url = URL(string: scheme + ":") {
                handler = NSWorkspace.shared.urlForApplication(toOpen: url)?.path
                for u in NSWorkspace.shared.urlsForApplications(toOpen: url) where !list.contains(u.path) {
                    list.append(u.path)
                }
            }
            let vendors = list.map { vendorByPath[$0] ?? BundleReader.vendorFor(bundleID: nil, signature: .missing, location: BundleReader.classify(path: $0)) }
            return SchemeEntry(scheme: scheme, claimants: list, defaultHandler: handler,
                               userOverride: overrideBy[scheme],
                               appleClaims: vendors.contains(.apple), thirdPartyClaims: vendors.contains(.thirdParty))
        }
    }

    static let wildcards: Set<String> = ["*", "****", "public.item", "public.data", "public.content", "public.text", "public.folder", "public.directory"]

    func buildContentTypes(apps: [AppRecord], overrides: [HandlerOverride]) -> [ContentTypeEntry] {
        var claims: [String: [String: ContentTypeEntry.TypeClaim]] = [:]
        var declared: [String: [String]] = [:]
        var declDesc: [String: String] = [:]
        var declExt: [String: [String]] = [:]

        for app in apps where app.exists {
            for d in app.documentTypes {
                var ids = d.contentTypes
                if ids.isEmpty {
                    for ext in d.extensions {
                        if ext == "*" { ids.append("*"); continue }
                        if let t = UTType(filenameExtension: ext) { ids.append(t.identifier) }
                    }
                }
                for id in ids where !id.trimmingCharacters(in: .whitespaces).isEmpty {
                    let current = claims[id]?[app.path]
                    if current == nil || rolePriority(d.role) > rolePriority(current?.role) {
                        claims[id, default: [:]][app.path] = .init(appPath: app.path, role: d.role, rank: d.rank)
                    }
                }
            }
            for t in app.declaredTypes where t.exported {
                declared[t.identifier, default: []].append(app.path)
                if declDesc[t.identifier] == nil { declDesc[t.identifier] = t.description }
                if declExt[t.identifier] == nil, !t.extensions.isEmpty { declExt[t.identifier] = t.extensions }
            }
        }
        var overrideBy: [String: String] = [:]
        for o in overrides where o.kind == .contentType { overrideBy[o.target.lowercased()] = o.bundleID }

        let keys = Array(Set(claims.keys).union(declared.keys)).sorted()
        return parallelMap(keys) { id -> ContentTypeEntry in
            let type = UTType(id)
            var handler: String?
            if let type, !Self.wildcards.contains(id) {
                handler = NSWorkspace.shared.urlForApplication(toOpen: type)?.path
            }
            let exts = type?.tags[.filenameExtension] ?? declExt[id] ?? []
            let list = (claims[id] ?? [:]).values.sorted { rankPriority($0.rank) > rankPriority($1.rank) || ($0.rank == $1.rank && $0.appPath < $1.appPath) }
            return ContentTypeEntry(identifier: id,
                                    description: id == "*" ? "Any file (wildcard)" : (type?.localizedDescription ?? declDesc[id]),
                                    extensions: exts, claims: list, defaultHandler: handler,
                                    userOverride: overrideBy[id.lowercased()],
                                    declaredBy: declared[id] ?? [])
        }
    }

    func rolePriority(_ role: String?) -> Int {
        switch role { case "Editor": return 3; case "Viewer": return 2; case "Shell": return 1; default: return 0 }
    }

    func rankPriority(_ rank: String?) -> Int {
        switch rank { case "Owner": return 4; case "Default": return 3; case "Alternate": return 2; case "None": return 0; default: return 1 }
    }
}
