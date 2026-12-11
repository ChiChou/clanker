import Foundation
import StethoscopeShared

public struct LaunchItem: Identifiable, Hashable, Codable, Sendable {
    public enum Scope: String, Codable, Sendable, CaseIterable {
        case userAgent = "User agent"
        case globalAgent = "Agent (all users)"
        case daemon = "Daemon (root)"
    }

    public var id: String { path }
    public var path: String
    public var label: String
    public var scope: Scope
    public var program: String?
    public var programExists: Bool
    public var runAtLoad: Bool
    public var keepAlive: Bool
    public var ownerApp: String?
    public var ownerReason: String?
    public var signature: SignatureInfo
    public var vendor: Vendor
    public var pid: Int?
    public var loaded: Bool
    public var disabled: Bool?
    public var modified: Date?

    public var isOrphaned: Bool { program != nil && !programExists }
    public var isUserOwned: Bool { scope == .userAgent }
}

public struct BTMRecord: Identifiable, Hashable, Codable, Sendable {
    public var id: String { uuid }
    public var uuid: String
    public var uid: Int
    public var name: String
    public var developer: String?
    public var teamID: String?
    public var type: String
    public var disposition: [String]
    public var identifier: String?
    public var url: String?
    public var executablePath: String?
    public var lastUse: String?
    public var bundleIDs: [String]
    public var parent: String?

    public var enabled: Bool { disposition.contains("enabled") }
    /// The switch in System Settings › Login Items › Background App Activity.
    public var allowed: Bool { disposition.contains("allowed") }

    /// File path for `URL`, which is a plain path for legacy plists and a file URL for apps.
    public var urlPath: String? {
        guard let url, url != "(null)" else { return nil }
        if url.hasPrefix("file://") { return URL(string: url)?.path }
        return url
    }

    public var targetPath: String? { executablePath ?? urlPath }

    /// Legacy launchd records use "<type>.<label>" as their identifier, e.g. "16.com.vendor.daemon".
    public var launchdLabel: String? {
        guard let identifier, let dot = identifier.firstIndex(of: "."),
              Int(identifier[..<dot]) != nil else { return nil }
        return String(identifier[identifier.index(after: dot)...])
    }

    /// Developer rows group other records and point to no file.
    public var isGroup: Bool { type == "developer" }
}

public enum BTMParser {
    public static func parse(_ text: String) -> [BTMRecord] {
        var records: [BTMRecord] = []
        var uid = 0
        var fields: [String: String] = [:]
        var bundleIDs: [String] = []

        func flush() {
            defer { fields = [:]; bundleIDs = [] }
            guard let uuid = fields["UUID"], let name = fields["Name"] else { return }
            let type = (fields["Type"] ?? "").components(separatedBy: " (0x").first ?? ""
            records.append(BTMRecord(
                uuid: uuid, uid: uid, name: name,
                developer: fields["Developer Name"].flatMap { $0 == "(null)" ? nil : $0 },
                teamID: fields["Team Identifier"],
                type: type,
                disposition: list(fields["Disposition"]),
                identifier: fields["Identifier"],
                url: fields["URL"],
                executablePath: fields["Executable Path"],
                lastUse: fields["Last Use"],
                bundleIDs: bundleIDs,
                parent: fields["Parent Identifier"]))
        }

        for sub in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = sub.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("Records for UID") {
                flush()
                let parts = line.components(separatedBy: " ")
                uid = parts.count > 3 ? Int(parts[3]) ?? 0 : 0
                continue
            }
            if line.hasPrefix("#"), line.hasSuffix(":"), Int(line.dropFirst().dropLast()) != nil {
                flush()
                continue
            }
            guard let colon = line.range(of: ": ") else { continue }
            let key = String(line[..<colon.lowerBound])
            let value = String(line[colon.upperBound...]).trimmingCharacters(in: .whitespaces)
            if key == "Assoc. Bundle IDs" {
                bundleIDs = list(value)
            } else if fields[key] == nil {
                fields[key] = value
            }
        }
        flush()
        return records
    }

    /// "[ a, b ] (0x5)" or "[a, b]" -> ["a", "b"]
    static func list(_ s: String?) -> [String] {
        guard let s, let open = s.firstIndex(of: "["), let close = s.firstIndex(of: "]"), open < close else { return [] }
        return s[s.index(after: open)..<close].split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
}

public enum LaunchItemScanner {
    public static func scan(apps: [AppRecord]) -> [LaunchItem] {
        let home = NSHomeDirectory()
        let dirs: [(String, LaunchItem.Scope)] = [
            (home + "/Library/LaunchAgents", .userAgent),
            ("/Library/LaunchAgents", .globalAgent),
            ("/Library/LaunchDaemons", .daemon),
        ]
        let userList = parseList(Shell.run("/bin/launchctl", ["list"]))
        let systemList = parsePrintServices(Shell.run("/bin/launchctl", ["print", "system"]))
        let uid = getuid()
        let userDisabled = parseDisabled(Shell.run("/bin/launchctl", ["print-disabled", "gui/\(uid)"]))
        let systemDisabled = parseDisabled(Shell.run("/bin/launchctl", ["print-disabled", "system"]))

        let present = apps.filter(\.exists)
        let byBundleID = present.compactMap { a in a.bundleID.map { ($0.lowercased(), a) } }
            .sorted { $0.0.count > $1.0.count }

        var items: [LaunchItem] = []
        let fm = FileManager.default
        for (dir, scope) in dirs {
            guard let names = try? fm.contentsOfDirectory(atPath: dir) else { continue }
            for name in names.sorted() where name.hasSuffix(".plist") {
                let path = dir + "/" + name
                let plist = LaunchPlist.read(path) ?? [:]
                let label = (plist["Label"] as? String) ?? String(name.dropLast(6))
                let program = LaunchPlist.program(plist)
                let programExists = program.map { fm.fileExists(atPath: $0) } ?? false

                var owner: String?
                var reason: String?
                if let program, let r = program.range(of: ".app/") {
                    owner = String(program[..<r.lowerBound]) + ".app"
                    reason = "Program is inside the app"
                } else if let assoc = (plist["AssociatedBundleIdentifiers"] as? [String])?.first,
                          let app = present.first(where: { $0.bundleID == assoc }) {
                    owner = app.path
                    reason = "AssociatedBundleIdentifiers"
                } else {
                    let l = label.lowercased()
                    if let match = byBundleID.first(where: { l == $0.0 || l.hasPrefix($0.0 + ".") || $0.0.hasPrefix(prefix(l, 3)) && prefix(l, 3).split(separator: ".").count >= 3 }) {
                        owner = match.1.path
                        reason = "Label matches the bundle ID"
                    }
                }

                var signTarget: String?
                if let program, programExists {
                    if let r = program.range(of: ".app/") { signTarget = String(program[..<r.lowerBound]) + ".app" } else { signTarget = program }
                }
                let signature = signTarget.map { CodeSigning.inspect(URL(fileURLWithPath: $0)) } ?? .missing
                let vendor: Vendor = label.hasPrefix("com.apple.") && (signature.kind == .applePlatform || signature.kind == .missing) ? .apple : .thirdParty

                let running = scope == .daemon ? systemList[label] : userList[label]
                let disabledMap = scope == .daemon ? systemDisabled : userDisabled
                items.append(LaunchItem(
                    path: path, label: label, scope: scope, program: program, programExists: programExists,
                    runAtLoad: BundleReader.bool(plist["RunAtLoad"]),
                    keepAlive: plist["KeepAlive"] != nil && !(plist["KeepAlive"] as? Bool == false),
                    ownerApp: owner, ownerReason: reason, signature: signature, vendor: vendor,
                    pid: running.flatMap { $0 },
                    loaded: running != nil,
                    disabled: disabledMap[label],
                    modified: (try? fm.attributesOfItem(atPath: path)[.modificationDate]) as? Date))
            }
        }
        return items
    }

    static func prefix(_ s: String, _ n: Int) -> String {
        s.split(separator: ".").prefix(n).joined(separator: ".")
    }

    /// `launchctl list`: "PID\tStatus\tLabel"; PID is "-" when loaded but not running.
    static func parseList(_ text: String) -> [String: Int?] {
        var out: [String: Int?] = [:]
        for line in text.split(separator: "\n").dropFirst() {
            let f = line.split(separator: "\t")
            guard f.count >= 3 else { continue }
            out[String(f[2])] = Int(f[0])
        }
        return out
    }

    /// The `services = { pid status label }` block of `launchctl print system`.
    static func parsePrintServices(_ text: String) -> [String: Int?] {
        var out: [String: Int?] = [:]
        var inside = false
        for raw in text.split(separator: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line == "services = {" { inside = true; continue }
            if inside && line == "}" { break }
            guard inside else { continue }
            let f = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard f.count >= 3 else { continue }
            let pid = Int(f[0]) ?? 0
            out[String(f[2])] = pid > 0 ? pid : nil
        }
        return out
    }

    /// `launchctl print-disabled`: `"label" => disabled|enabled`
    static func parseDisabled(_ text: String) -> [String: Bool] {
        var out: [String: Bool] = [:]
        for raw in text.split(separator: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard line.hasPrefix("\""), let end = line.dropFirst().firstIndex(of: "\"") else { continue }
            let label = String(line[line.index(after: line.startIndex)..<end])
            out[label] = line.hasSuffix("disabled") || line.hasSuffix("true")
        }
        return out
    }

    /// Boots an orphaned per-user agent out of launchd and moves its plist to the Trash. No admin rights needed.
    public static func removeUserAgent(_ item: LaunchItem) throws -> URL? {
        guard item.scope == .userAgent else { throw CocoaError(.featureUnsupported) }
        _ = Shell.run("/bin/launchctl", ["bootout", "gui/\(getuid())", item.path])
        var result: NSURL?
        try FileManager.default.trashItem(at: URL(fileURLWithPath: item.path), resultingItemURL: &result)
        return result as URL?
    }
}
