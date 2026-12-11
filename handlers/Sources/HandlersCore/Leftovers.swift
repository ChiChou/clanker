import AppKit
import Foundation

public struct Leftover: Identifiable, Hashable, Codable, Sendable {
    public var id: String { path }
    public var path: String
    public var location: String
    public var identifier: String
    public var sizeBytes: Int64?
    public var modified: Date?
    /// Containers are protected by macOS privacy controls; moving them may need Full Disk Access.
    public var protected: Bool
}

public enum LeftoverScanner {
    struct Place {
        let dir: String
        let label: String
        let strip: String
        let protected: Bool
    }

    static var places: [Place] {
        let lib = NSHomeDirectory() + "/Library/"
        return [
            Place(dir: lib + "Containers", label: "Containers", strip: "", protected: true),
            Place(dir: lib + "Group Containers", label: "Group Containers", strip: "", protected: true),
            Place(dir: lib + "Application Support", label: "Application Support", strip: "", protected: false),
            Place(dir: lib + "Application Scripts", label: "Application Scripts", strip: "", protected: true),
            Place(dir: lib + "Caches", label: "Caches", strip: "", protected: false),
            Place(dir: lib + "HTTPStorages", label: "HTTP Storage", strip: "", protected: false),
            Place(dir: lib + "WebKit", label: "WebKit", strip: "", protected: false),
            Place(dir: lib + "Preferences", label: "Preferences", strip: ".plist", protected: false),
            Place(dir: lib + "Saved Application State", label: "Saved State", strip: ".savedState", protected: false),
            Place(dir: lib + "Cookies", label: "Cookies", strip: ".binarycookies", protected: false),
            Place(dir: lib + "Logs", label: "Logs", strip: "", protected: false),
        ]
    }

    /// Bundle IDs, team IDs and labels that belong to something still installed.
    public struct Known: Sendable {
        var ids: Set<String>
        var teams: Set<String>

        public init(snapshot: Snapshot, btm: [BTMRecord]) {
            var ids = Set<String>()
            var teams = Set<String>()
            for a in snapshot.apps where a.exists {
                if let b = a.bundleID { ids.insert(b.lowercased()) }
                if let t = a.signature.teamID { teams.insert(t) }
            }
            for e in snapshot.extensions { ids.insert(e.bundleID.lowercased()) }
            for l in snapshot.launchItems where l.programExists { ids.insert(l.label.lowercased()) }
            for r in btm where r.targetPath.map({ FileManager.default.fileExists(atPath: $0) }) ?? false {
                r.bundleIDs.forEach { ids.insert($0.lowercased()) }
                if let t = r.teamID { teams.insert(t) }
            }
            for app in NSWorkspace.shared.runningApplications {
                if let b = app.bundleIdentifier { ids.insert(b.lowercased()) }
            }
            // Apps outside the scanned folders that Spotlight still knows about.
            let found = Shell.run("/usr/bin/mdfind", ["kMDItemContentType == 'com.apple.application-bundle'"])
            for line in found.split(separator: "\n") {
                if let info = BundleReader.infoDictionary(URL(fileURLWithPath: String(line))),
                   let b = info["CFBundleIdentifier"] as? String {
                    ids.insert(b.lowercased())
                }
            }
            self.ids = ids
            self.teams = teams
        }

        func contains(_ raw: String) -> Bool {
            var id = raw.lowercased()
            if id.hasPrefix("group.") { id = String(id.dropFirst(6)) }
            if ids.contains(id) { return true }
            // A child (com.vendor.app.helper) or parent (com.vendor) of an installed bundle ID counts as known.
            for k in ids where id.hasPrefix(k + ".") || k.hasPrefix(id + ".") { return true }
            return false
        }
    }

    /// Names used by SDKs that many apps embed, not by any one app.
    static let sdkPrefixes = ["com.crashlytics", "com.firebase", "com.plausiblelabs", "com.onevcat.kingfisher",
                              "com.google.gmp", "io.sentry", "com.squareup", "org.sparkle-project", "com.segment",
                              "com.amplitude", "com.facebook.sdk", "com.bugsnag", "com.microsoft.appcenter",
                              // Command-line toolchains keep caches under reverse-DNS names but have no app bundle.
                              "org.swift", "org.python", "org.llvm", "org.nodejs", "org.rust-lang", "org.homebrew",
                              "dev.biomejs", "com.github.cli", "org.golang", "com.docker.cli"]

    static let reverseDNS = try! NSRegularExpression(pattern: "^[A-Za-z0-9-]+(\\.[A-Za-z0-9_-]+){2,}$")
    static let teamPrefixed = try! NSRegularExpression(pattern: "^([A-Z0-9]{10})\\.(.+)$")

    static func matches(_ re: NSRegularExpression, _ s: String) -> NSTextCheckingResult? {
        re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s))
    }

    public static func scan(known: Known) -> [Leftover] {
        let fm = FileManager.default
        var found: [(String, Place, String)] = []
        for place in places {
            guard let names = try? fm.contentsOfDirectory(atPath: place.dir) else { continue }
            for name in names where !name.hasPrefix(".") {
                var id = name
                if !place.strip.isEmpty {
                    guard name.hasSuffix(place.strip) else { continue }
                    id = String(name.dropLast(place.strip.count))
                }
                if let m = matches(teamPrefixed, id) {
                    let team = (id as NSString).substring(with: m.range(at: 1))
                    let rest = (id as NSString).substring(with: m.range(at: 2))
                    if known.teams.contains(team) || known.contains(rest) { continue }
                    if rest.lowercased().contains("com.apple.") { continue }
                } else {
                    guard matches(reverseDNS, id) != nil else { continue }
                    let lower = id.lowercased()
                    if lower.hasPrefix("com.apple.") || lower.hasPrefix("group.com.apple.") { continue }
                    if sdkPrefixes.contains(where: { lower == $0 || lower.hasPrefix($0 + ".") }) { continue }
                    if known.contains(id) { continue }
                }
                found.append((place.dir + "/" + name, place, id))
            }
        }
        var out = [Leftover?](repeating: nil, count: found.count)
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: found.count) { i in
            let (path, place, id) = found[i]
            let attrs = try? fm.attributesOfItem(atPath: path)
            let size = place.protected ? nil : allocatedSize(path)
            let item = Leftover(path: path, location: place.label, identifier: id, sizeBytes: size,
                                modified: attrs?[.modificationDate] as? Date, protected: place.protected)
            lock.lock(); out[i] = item; lock.unlock()
        }
        return out.compactMap { $0 }
    }

    static func allocatedSize(_ path: String) -> Int64? {
        let url = URL(fileURLWithPath: path)
        let keys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey, .isRegularFileKey]
        if let v = try? url.resourceValues(forKeys: keys), v.isRegularFile == true {
            return Int64(v.totalFileAllocatedSize ?? 0)
        }
        guard let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: Array(keys), options: [], errorHandler: { _, _ in true })
        else { return nil }
        var total: Int64 = 0
        for case let f as URL in e {
            total += Int64((try? f.resourceValues(forKeys: keys))?.totalFileAllocatedSize ?? 0)
        }
        return total
    }

    /// Moves leftovers to the Trash. Returns the paths that could not be moved with the reason.
    public static func trash(_ paths: [String]) -> [(String, String)] {
        var failures: [(String, String)] = []
        for p in paths {
            do {
                try FileManager.default.trashItem(at: URL(fileURLWithPath: p), resultingItemURL: nil)
            } catch {
                failures.append((p, error.localizedDescription))
            }
        }
        return failures
    }
}
