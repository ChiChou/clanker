import Foundation
import CryptoKit

public enum ParseError: Error, LocalizedError {
    case unreadable(String)
    case empty(String)

    public var errorDescription: String? {
        switch self {
        case .unreadable(let p): return "Cannot read \(p)"
        case .empty(let p): return "Empty report \(p)"
        }
    }
}

public enum IPSParser {
    public static let supportedExtensions: Set<String> = ["ips", "crash", "panic", "synced", "beta"]

    public static func parse(path: String) throws -> ReportDetail {
        guard let data = FileManager.default.contents(atPath: path) else { throw ParseError.unreadable(path) }
        return try parse(data: data, path: path)
    }

    public static func parse(data: Data, path: String) throws -> ReportDetail {
        guard !data.isEmpty else { throw ParseError.empty(path) }
        let text = String(decoding: data, as: UTF8.self)
        let hash = SHA256.hash(data: data).prefix(12).map { String(format: "%02x", $0) }.joined()

        var header: [String: Any] = [:]
        var body = text
        if let nl = text.firstIndex(of: "\n") {
            let first = text[..<nl]
            if first.hasPrefix("{"), let h = json(String(first)) as? [String: Any] {
                header = h
                body = String(text[text.index(after: nl)...])
            }
        } else if text.hasPrefix("{"), let h = json(text) as? [String: Any] {
            header = h
            body = ""
        }

        let fileName = (path as NSString).lastPathComponent
        let name = str(header["name"]) ?? str(header["app_name"]) ?? fileName.components(separatedBy: "-").first ?? fileName
        var bugType = str(header["bug_type"]) ?? ""

        var ctx = Context(path: path, fileName: fileName, header: header, raw: text, hash: hash)
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("{"), let obj = json(trimmed) as? [String: Any] {
            if bugType.isEmpty { bugType = str(obj["bug_type"]) ?? "" }
            let kind = ReportKind.from(bugType: bugType, name: name)
            ctx.bugType = bugType
            ctx.kind = kind
            switch kind {
            case .jetsam: return parseJetsam(obj, ctx)
            case .panic: return parsePanic(obj, ctx)
            case .accessory: return parseAccessory(obj, ctx)
            default:
                if obj["threads"] != nil || obj["exception"] != nil {
                    return parseCrashJSON(obj, ctx)
                }
                return parseGenericJSON(obj, ctx, name: name)
            }
        }

        if bugType.isEmpty, let bt = firstMatch(#"(?m)^\s*(?:Bug Type|bug_type):\s*(\d+)"#, in: body) { bugType = bt }
        ctx.bugType = bugType
        ctx.kind = ReportKind.from(bugType: bugType, name: name)
        if ctx.kind == .diagnostic, body.contains("Exception Type:") { ctx.kind = .crash }
        return parseText(body, ctx, name: name)
    }

    // MARK: - Context

    struct Context {
        var path: String
        var fileName: String
        var header: [String: Any]
        var raw: String
        var hash: String
        var bugType: String = ""
        var kind: ReportKind = .diagnostic

        var headerStrings: [String: String] {
            var out: [String: String] = [:]
            for (k, v) in header { out[k] = str(v) ?? "\(v)" }
            return out
        }

        func baseReport(process: String, title: String, timestamp: Date?) -> Report {
            let osv = str(header["os_version"])
            let (os, build) = splitOS(osv)
            return Report(
                id: str(header["incident_id"]) ?? hash,
                path: path,
                fileName: fileName,
                bugType: bugType,
                kind: kind,
                process: process,
                bundleID: str(header["bundleID"]),
                appVersion: appVersionString(header["app_version"], header["build_version"]),
                osVersion: os,
                osBuild: build,
                device: nil,
                timestamp: timestamp ?? parseDate(str(header["timestamp"])) ?? fileDate(path),
                exceptionType: nil,
                signal: nil,
                exceptionSubtype: nil,
                terminationNamespace: nil,
                terminationCode: nil,
                terminationReason: nil,
                exceptionMessage: nil,
                title: title,
                signature: "",
                signatureTitle: "",
                topFrames: [],
                isFirstParty: (header["is_first_party"] as? NSNumber)?.boolValue ?? false,
                contentHash: hash,
                duplicatePaths: [],
                searchText: ""
            )
        }
    }

    // MARK: - Crash (309 / 308 / 109 JSON)

    static func parseCrashJSON(_ b: [String: Any], _ ctx: Context) -> ReportDetail {
        let process = str(b["procName"]) ?? str(ctx.header["name"]) ?? ctx.fileName
        var r = ctx.baseReport(process: process, title: "", timestamp: parseDate(str(b["captureTime"])))
        if r.id == ctx.hash, let inc = str(b["incident"]) { r.id = inc }
        r.device = str(b["modelCode"])
        if let osv = b["osVersion"] as? [String: Any] {
            r.osVersion = str(osv["train"]) ?? r.osVersion
            r.osBuild = str(osv["build"]) ?? r.osBuild
        }
        if let bi = b["bundleInfo"] as? [String: Any] {
            r.bundleID = str(bi["CFBundleIdentifier"]) ?? r.bundleID
            r.appVersion = appVersionString(bi["CFBundleShortVersionString"], bi["CFBundleVersion"]) ?? r.appVersion
        }

        let exc = b["exception"] as? [String: Any] ?? [:]
        r.exceptionType = str(exc["type"])
        r.signal = str(exc["signal"])
        r.exceptionSubtype = str(exc["subtype"])
        let term = b["termination"] as? [String: Any] ?? [:]
        r.terminationNamespace = str(term["namespace"])
        r.terminationCode = u64(term["code"])
        r.terminationReason = str(term["indicator"])
            ?? (term["reasons"] as? [Any])?.compactMap { str($0) }.joined(separator: "; ")
            ?? Knowledge.terminationDescription(namespace: r.terminationNamespace, code: r.terminationCode)?.short

        var asi: [String] = []
        if let a = b["asi"] as? [String: Any] {
            for (lib, msgs) in a.sorted(by: { $0.key < $1.key }) {
                for m in (msgs as? [Any]) ?? [] { asi.append("\(lib): \(str(m) ?? "")") }
            }
        }
        if let er = b["exceptionReason"] as? [String: Any] {
            let msg = str(er["composed_message"]) ?? str(er["format_string"]) ?? ""
            let nm = str(er["name"]) ?? str(er["type"]) ?? "Exception"
            r.exceptionMessage = "\(nm): \(msg)"
        } else if let fault = b["os_fault"] as? [String: Any] {
            r.exceptionMessage = [str(fault["subsystem"]), str(fault["format"])].compactMap { $0 }.joined(separator: ": ")
        } else if let first = asi.first {
            r.exceptionMessage = first
        } else if let m = str(exc["message"]) {
            r.exceptionMessage = m
        }

        let images: [BinaryImage] = ((b["usedImages"] as? [[String: Any]]) ?? []).enumerated().map { i, im in
            BinaryImage(
                index: i,
                name: str(im["name"]) ?? ((str(im["path"]) ?? "???") as NSString).lastPathComponent,
                path: str(im["path"]),
                uuid: str(im["uuid"]),
                base: u64(im["base"]) ?? 0,
                size: u64(im["size"]) ?? 0,
                arch: str(im["arch"]),
                source: str(im["source"])
            )
        }

        func frames(_ arr: [[String: Any]]) -> [Frame] {
            arr.enumerated().map { i, f in
                let ii = (f["imageIndex"] as? NSNumber)?.intValue
                let img = ii.flatMap { $0 >= 0 && $0 < images.count ? images[$0] : nil }
                let off = u64(f["imageOffset"]) ?? 0
                return Frame(
                    index: i,
                    imageIndex: ii,
                    imageName: img?.name ?? "???",
                    imageOffset: off,
                    address: img.map { $0.base &+ off },
                    symbol: str(f["symbol"]),
                    symbolLocation: u64(f["symbolLocation"]),
                    sourceFile: str(f["sourceFile"]),
                    sourceLine: (f["sourceLine"] as? NSNumber)?.intValue,
                    isAppCode: img?.isApp ?? false
                )
            }
        }

        let legacyQueue = ((b["legacyInfo"] as? [String: Any])?["threadTriggered"] as? [String: Any]).flatMap { str($0["queue"]) }
        let threads: [ThreadInfo] = ((b["threads"] as? [[String: Any]]) ?? []).enumerated().map { i, t in
            ThreadInfo(
                index: i,
                name: str(t["name"]),
                queue: str(t["queue"]),
                triggered: (t["triggered"] as? NSNumber)?.boolValue ?? false,
                frames: frames((t["frames"] as? [[String: Any]]) ?? [])
            )
        }
        let crashed = (b["faultingThread"] as? NSNumber)?.intValue ?? threads.firstIndex(where: { $0.triggered })
        let leb = frames((b["lastExceptionBacktrace"] as? [[String: Any]]) ?? [])

        var stack: [Frame] = leb
        if stack.isEmpty, let c = crashed, c < threads.count { stack = threads[c].frames }
        let sig = Signature.forCrash(r, stack: stack)
        r.signature = sig.id
        r.signatureTitle = sig.title
        r.topFrames = sig.frames
        r.title = sig.title

        var facts: [(String, String)] = []
        facts.append(("Process", "\(process) [\(str(b["pid"]) ?? "?")]"))
        if let p = str(b["procPath"]) { facts.append(("Path", p)) }
        if let v = r.bundleID { facts.append(("Identifier", v)) }
        if let v = r.appVersion { facts.append(("Version", v)) }
        if let v = str(b["procRole"]) { facts.append(("Role", v)) }
        if let v = str(b["parentProc"]) { facts.append(("Parent", "\(v) [\(str(b["parentPid"]) ?? "?")]")) }
        if let v = str(b["coalitionName"]) { facts.append(("Coalition", v)) }
        if let v = r.device { facts.append(("Hardware", "\(v) (\(Knowledge.deviceName(v)))")) }
        if let v = r.osVersion { facts.append(("OS", "\(v) (\(r.osBuild ?? "?"))")) }
        if let v = str(b["captureTime"]) { facts.append(("Date", v)) }
        if let v = str(b["procLaunch"]) { facts.append(("Launch", v)) }
        if let v = r.exceptionType { facts.append(("Exception Type", [v, r.signal.map { "(\($0))" }].compactMap { $0 }.joined(separator: " "))) }
        if let v = r.exceptionSubtype { facts.append(("Exception Subtype", v)) }
        if let v = str(exc["codes"]) { facts.append(("Exception Codes", v)) }
        if let ns = r.terminationNamespace {
            facts.append(("Termination", "\(ns), code \(r.terminationCodeHex ?? "?")\(r.terminationReason.map { " (\($0))" } ?? "")"))
        }
        if let q = legacyQueue { facts.append(("Triggered by", "Queue \(q)")) }
        if let v = (b["isLocked"] as? NSNumber)?.boolValue { facts.append(("Device Locked", v ? "Yes" : "No")) }
        if let notes = b["reportNotes"] as? [Any] { facts.append(("Notes", notes.compactMap { str($0) }.joined(separator: "; "))) }

        r.searchText = searchText(r, frames: stack + threads.flatMap(\.frames).prefix(200), extra: asi)
        return ReportDetail(report: r, header: ctx.headerStrings, facts: facts, threads: threads, images: images,
                            crashedThreadIndex: crashed, lastExceptionBacktrace: leb, asi: asi, extraSections: [],
                            killedProcesses: [], raw: ctx.raw)
    }

    // MARK: - Jetsam

    static func parseJetsam(_ b: [String: Any], _ ctx: Context) -> ReportDetail {
        let procs: [JetsamProcess] = ((b["processes"] as? [[String: Any]]) ?? []).map { p in
            JetsamProcess(
                pid: (p["pid"] as? NSNumber)?.intValue ?? 0,
                name: str(p["name"]) ?? "?",
                reason: str(p["reason"]),
                pages: (p["rpages"] as? NSNumber)?.intValue ?? 0,
                states: (p["states"] as? [Any])?.compactMap { str($0) } ?? []
            )
        }
        let killed = procs.filter { $0.reason != nil }
        let primary = killed.first(where: { $0.states.contains("frontmost") })
            ?? killed.max(by: { $0.pages < $1.pages })
        let largest = str(b["largestProcess"]) ?? "?"
        let process = primary?.name ?? largest
        let reason = primary?.reason ?? "no kill recorded"
        let title: String
        if killed.isEmpty {
            title = "Memory pressure snapshot (largest: \(largest))"
        } else {
            title = killed.count == 1
                ? "Jetsam killed \(process) (\(reason))"
                : "Jetsam killed \(killed.count) processes, including \(process) (\(reason))"
        }
        var r = ctx.baseReport(process: process, title: title, timestamp: parseDate(str(b["date"])))
        if r.id == ctx.hash, let inc = str(b["incident"]) { r.id = inc }
        r.device = str(b["product"])
        let (os, build) = splitOS(str(b["build"]))
        r.osVersion = os ?? r.osVersion
        r.osBuild = build ?? r.osBuild
        r.terminationReason = primary?.reason
        r.exceptionMessage = killed.isEmpty ? nil : killed.map { "\($0.name) (\($0.reason ?? ""))" }.joined(separator: ", ")
        let sigKey = "jetsam|\(primary?.reason ?? "none")|\(process)"
        r.signature = Signature.hash(sigKey)
        r.signatureTitle = killed.isEmpty ? "Jetsam snapshot" : "Jetsam: \(primary?.reason ?? "killed")"

        var facts: [(String, String)] = [("Largest Process", largest), ("Processes", "\(procs.count)"), ("Killed", "\(killed.count)")]
        if let k = str(b["kernel"]) { facts.append(("Kernel", k)) }
        if let ms = b["memoryStatus"] as? [String: Any] {
            if let pages = ms["memoryPages"] as? [String: Any] {
                let ps = Double(u64(ms["pageSize"]) ?? 16384)
                for key in ["free", "active", "inactive", "wired", "purgeable", "fileBacked", "anonymous"] {
                    if let v = u64(pages[key]) { facts.append(("Pages \(key)", String(format: "%.0f MB", Double(v) * ps / 1_048_576))) }
                }
            }
            if let z = str(ms["largestZone"]) { facts.append(("Largest Zone", z)) }
        }
        r.searchText = searchText(r, frames: [], extra: killed.map { "\($0.name) \($0.reason ?? "")" } + [largest])
        return ReportDetail(report: r, header: ctx.headerStrings, facts: facts, threads: [], images: [], crashedThreadIndex: nil,
                            lastExceptionBacktrace: [], asi: [], extraSections: [], killedProcesses: killed.sorted { $0.pages > $1.pages },
                            raw: ctx.raw)
    }

    // MARK: - Panic

    static func parsePanic(_ b: [String: Any], _ ctx: Context) -> ReportDetail {
        let panicString = str(b["panicString"]) ?? ""
        let firstLine = panicString.split(separator: "\n").first.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? "Kernel panic"
        var r = ctx.baseReport(process: "kernel", title: firstLine, timestamp: parseDate(str(b["date"])))
        if r.id == ctx.hash, let inc = str(b["incident"]) { r.id = inc }
        r.device = str(b["product"])
        let (os, build) = splitOS(str(b["build"]))
        r.osVersion = os ?? r.osVersion
        r.osBuild = build ?? r.osBuild
        r.exceptionMessage = firstLine
        let normalized = Signature.normalizeMessage(firstLine)
        r.signature = Signature.hash("panic|\(normalized)")
        r.signatureTitle = "Panic: \(normalized)"
        if let proc = firstMatch(#"(?m)^Panicked task [^:]*: [^\n]*?\b(?:pid \d+: )?([A-Za-z0-9_.\-]+)"#, in: panicString) {
            r.terminationReason = "Panicked task: \(proc)"
        }
        var facts: [(String, String)] = [("Panic", firstLine)]
        if let k = str(b["kernel"]) { facts.append(("Kernel", k)) }
        if let s = str(b["socId"]) { facts.append(("SoC", s)) }
        if let s = str(b["panicFlags"]) { facts.append(("Panic Flags", s)) }
        r.searchText = searchText(r, frames: [], extra: [panicString])
        return ReportDetail(report: r, header: ctx.headerStrings, facts: facts, threads: [], images: [], crashedThreadIndex: nil,
                            lastExceptionBacktrace: [], asi: [], extraSections: [("Panic String", panicString)], killedProcesses: [],
                            raw: ctx.raw)
    }

    // MARK: - Accessory

    static func parseAccessory(_ b: [String: Any], _ ctx: Context) -> ReportDetail {
        let model = str(b["accessory_machine_config"]) ?? "Accessory"
        let fw = str(b["accessory_os_version"])?.trimmingCharacters(in: .whitespaces)
        let role = ((b["application-info"] as? [String: Any]).flatMap { str($0["role"]) }) ?? ""
        let logs = (b["crashlogs"] as? [[String: Any]]) ?? []
        var threads: [ThreadInfo] = []
        var desc = "Accessory crash"
        var sigFrames: [String] = []
        var sections: [(String, String)] = []
        for (ci, log) in logs.enumerated() {
            let core = str(log["core"]) ?? "core\(ci)"
            guard let cl = log["crashlog"] as? [String: Any] else { continue }
            if let cs = cl["call-stack"] as? [String: Any] {
                let d = str(cs["stack-description"]) ?? "Call stack"
                let addrs = (cs["stack"] as? [Any])?.compactMap { str($0) } ?? []
                if ci == 0 { desc = "\(core): \(d)"; sigFrames = Array(addrs.prefix(3)) }
                threads.append(ThreadInfo(index: threads.count, name: "\(core) \(d.trimmingCharacters(in: CharacterSet(charactersIn: ": ")))", queue: nil, triggered: ci == 0,
                                          frames: addrs.enumerated().map { i, a in
                                              Frame(index: i, imageIndex: nil, imageName: "firmware", imageOffset: UInt64(a.dropFirst(2), radix: 16) ?? 0,
                                                    address: UInt64(a.dropFirst(2), radix: 16), symbol: a, symbolLocation: nil, isAppCode: false)
                                          }))
            }
            if let h = str(cl["heap-usage"]) { sections.append(("\(core) heap usage", h)) }
            if let tasks = cl["tasks"] as? [[String: Any]] {
                sections.append(("\(core) tasks", tasks.compactMap { str($0["description"]) }.joined(separator: "\n")))
            }
        }
        let process = "\(model)\(role.isEmpty ? "" : " (\(role))")"
        var r = ctx.baseReport(process: process, title: desc, timestamp: nil)
        r.device = model
        r.exceptionMessage = desc
        r.signature = Signature.hash("accessory|\(model)|\(fw ?? "")|\(sigFrames.joined(separator: ","))")
        r.signatureTitle = "Firmware \(fw ?? "?") crash at \(sigFrames.first ?? "?")"
        r.topFrames = sigFrames
        r.appVersion = fw
        var facts: [(String, String)] = [("Accessory", model), ("Firmware", fw ?? "?"), ("Role", role)]
        if let t = str(b["accessory_type"]) { facts.append(("Type", t)) }
        if let t = str(b["crashTime"]) { facts.append(("Crash Time", t)) }
        r.searchText = searchText(r, frames: [], extra: sections.map(\.1))
        return ReportDetail(report: r, header: ctx.headerStrings, facts: facts, threads: threads, images: [], crashedThreadIndex: threads.isEmpty ? nil : 0,
                            lastExceptionBacktrace: [], asi: [], extraSections: sections, killedProcesses: [], raw: ctx.raw)
    }

    // MARK: - Generic JSON diagnostics

    static func parseGenericJSON(_ b: [String: Any], _ ctx: Context, name: String) -> ReportDetail {
        var r = ctx.baseReport(process: name, title: "\(name) diagnostic report", timestamp: nil)
        r.signature = Signature.hash("diag|\(ctx.bugType)|\(name)")
        r.signatureTitle = "\(name) (bug type \(ctx.bugType))"
        var facts: [(String, String)] = []
        for (k, v) in b.sorted(by: { $0.key < $1.key }) {
            if let s = str(v) { facts.append((k, s)) } else if let n = v as? NSNumber { facts.append((k, n.stringValue)) }
        }
        r.searchText = searchText(r, frames: [], extra: facts.map { "\($0.0) \($0.1)" })
        return ReportDetail(report: r, header: ctx.headerStrings, facts: facts, threads: [], images: [], crashedThreadIndex: nil,
                            lastExceptionBacktrace: [], asi: [], extraSections: [], killedProcesses: [], raw: ctx.raw)
    }

    // MARK: - Text reports (resource, legacy .crash, reset counter)

    static func parseText(_ body: String, _ ctx: Context, name: String) -> ReportDetail {
        var fields: [(String, String)] = []
        var dict: [String: String] = [:]
        let lines = body.components(separatedBy: "\n")
        for line in lines.prefix(120) {
            guard let colon = line.firstIndex(of: ":"), !line.hasPrefix(" "), !line.hasPrefix("\t") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces)
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            guard !key.isEmpty, key.count < 40, !value.isEmpty else { continue }
            fields.append((key, value))
            if dict[key] == nil { dict[key] = value }
        }

        let process = dict["Command"] ?? dict["Process"].map { $0.components(separatedBy: " [").first ?? $0 } ?? name
        var r = ctx.baseReport(process: process, title: "", timestamp: parseDate(dict["Date/Time"] ?? dict["Date"]))
        if r.id == ctx.hash, let inc = dict["Incident Identifier"] { r.id = inc }
        r.device = dict["Hardware model"] ?? dict["Hardware Model"]
        if r.osVersion == nil, let v = dict["OS Version"] {
            let (os, build) = splitOS(v.replacingOccurrences(of: "Build ", with: ""))
            r.osVersion = os; r.osBuild = build
        }
        if let id = dict["Identifier"] { r.bundleID = id }
        if let v = dict["Version"] { r.appVersion = v }

        var images = parseTextImages(lines)
        var threads: [ThreadInfo] = []
        var sections: [(String, String)] = []

        if let i = lines.firstIndex(where: { $0.hasPrefix("Heaviest stack for the target process") }) {
            var frames: [Frame] = []
            var j = i + 1
            while j < lines.count, !lines[j].trimmingCharacters(in: .whitespaces).isEmpty {
                if let f = parseTextFrame(lines[j], index: frames.count, images: &images) { frames.append(f) }
                j += 1
            }
            threads.append(ThreadInfo(index: 0, name: "Heaviest stack", queue: nil, triggered: true, frames: frames))
        }
        // Legacy text crash: "Thread N Crashed:" blocks.
        if ctx.kind == .crash || body.contains("Exception Type:") {
            var cur: ThreadInfo?
            for line in lines {
                if let m = firstMatch(#"^Thread (\d+)( Crashed)?:?\s*(.*)$"#, in: line), line.hasSuffix(":") || line.contains("Crashed") {
                    if let c = cur { threads.append(c) }
                    cur = ThreadInfo(index: Int(m) ?? threads.count, name: nil, queue: nil, triggered: line.contains("Crashed"), frames: [])
                } else if cur != nil, let f = parseLegacyFrame(line, index: cur!.frames.count) {
                    cur!.frames.append(f)
                } else if cur != nil, line.trimmingCharacters(in: .whitespaces).isEmpty {
                    threads.append(cur!); cur = nil
                }
            }
            if let c = cur { threads.append(c) }
            r.exceptionType = dict["Exception Type"].map { $0.components(separatedBy: " ").first ?? $0 }
            if let et = dict["Exception Type"], let sig = firstMatch(#"\((SIG[A-Z]+)\)"#, in: et) { r.signal = sig }
            r.exceptionSubtype = dict["Exception Subtype"]
            r.exceptionMessage = dict["Exception Reason"] ?? dict["Termination Reason"]
            if let tr = dict["Termination Reason"] {
                let parts = tr.split(separator: " ", maxSplits: 2).map(String.init)
                if parts.count >= 2 { r.terminationNamespace = parts[0]; r.terminationCode = parseHexOrInt(parts[1]) }
            }
        }

        switch ctx.kind {
        case .cpuResource, .diskWrites, .wakeups:
            let event = dict["Event"] ?? ctx.kind.label.lowercased()
            let metric = dict["CPU"] ?? dict["Writes"] ?? dict["Wakeups"] ?? ""
            r.title = "\(event): \(metric)"
            r.exceptionType = event
            r.exceptionMessage = metric
            r.terminationReason = dict["Action taken"]
            let appFrame = threads.first?.frames.first(where: { $0.isAppCode })
            r.signature = Signature.hash("resource|\(ctx.kind.rawValue)|\(process)|\(event)|\(appFrame?.signatureToken ?? "")")
            let pretty = event.replacingOccurrences(of: "cpu", with: "CPU")
            r.signatureTitle = pretty.prefix(1).uppercased() + pretty.dropFirst()
            r.topFrames = threads.first.map { Array($0.frames.prefix(5).map(\.signatureToken)) } ?? []
        case .reset:
            r.process = "System"
            r.title = "Reset count \(dict["Reset count"] ?? "?"), boot failures \(dict["Boot failure count"] ?? "?")"
            r.signature = Signature.hash("reset|\(dict["Boot faults"] ?? "")")
            r.signatureTitle = "Device reset"
        case .crash:
            let crashed = threads.first(where: { $0.triggered })
            let sig = Signature.forCrash(r, stack: crashed?.frames ?? [])
            r.signature = sig.id; r.signatureTitle = sig.title; r.topFrames = sig.frames; r.title = sig.title
        default:
            r.title = "\(name) report"
            r.signature = Signature.hash("diag|\(ctx.bugType)|\(name)")
            r.signatureTitle = "\(name) (bug type \(ctx.bugType))"
        }
        if r.title.isEmpty { r.title = r.signatureTitle }

        if let i = lines.firstIndex(where: { $0.hasPrefix("Powerstats for:") || $0.hasPrefix("Heaviest stack for the target process") }) {
            let tail = lines[i...].prefix(400).joined(separator: "\n")
            sections.append(("Stacks", tail))
        }
        r.searchText = searchText(r, frames: threads.flatMap(\.frames).prefix(200), extra: fields.map { "\($0.0) \($0.1)" })
        return ReportDetail(report: r, header: ctx.headerStrings, facts: fields.filter { !$0.0.isEmpty }.prefix(60).map { $0 }, threads: threads,
                            images: images, crashedThreadIndex: threads.firstIndex(where: { $0.triggered }), lastExceptionBacktrace: [],
                            asi: [], extraSections: sections, killedProcesses: [], raw: ctx.raw)
    }

    /// `   0x1846f7000 -    0x1846fffff  libsystem_pthread.dylib arm64e  <uuid>  /usr/lib/system/libsystem_pthread.dylib`
    static func parseTextImages(_ lines: [String]) -> [BinaryImage] {
        guard let start = lines.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix("Binary Images:") }) else { return [] }
        var out: [BinaryImage] = []
        let re = regex(#"^\s*\*?(0x[0-9a-fA-F]+)\s*-\s*(0x[0-9a-fA-F]+|\?\?\?)\s+(.+?)\s+<([0-9A-Fa-f\-]{32,36})>\S*\s*(\S.*)?$"#)
        for line in lines[(start + 1)...] {
            if line.trimmingCharacters(in: .whitespaces).isEmpty { if !out.isEmpty { break } else { continue } }
            let ns = line as NSString
            guard let re, let m = re.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) else { continue }
            func g(_ i: Int) -> String? { let rg = m.range(at: i); return rg.location == NSNotFound ? nil : ns.substring(with: rg) }
            let base = parseHexOrInt(g(1) ?? "") ?? 0
            let end = parseHexOrInt(g(2) ?? "") ?? base
            var nameArch = (g(3) ?? "???").trimmingCharacters(in: .whitespaces)
            var arch: String?
            for a in [" arm64e", " arm64", " x86_64"] where nameArch.hasSuffix(a) {
                arch = String(a.dropFirst()); nameArch = String(nameArch.dropLast(a.count))
            }
            if let paren = nameArch.range(of: " (") { nameArch = String(nameArch[..<paren.lowerBound]) }
            let path = g(5)?.trimmingCharacters(in: .whitespaces)
            let name = path.map { ($0 as NSString).lastPathComponent } ?? nameArch
            out.append(BinaryImage(index: out.count, name: name, path: path, uuid: g(4), base: base, size: end >= base ? end - base + 1 : 0,
                                   arch: arch, source: nil))
        }
        return out
    }

    /// `  26  ??? (libsystem_pthread.dylib + 2320) [0x1846f7910]` or `  26  foo + 12 (Bar + 345) [0x...]`
    static func parseTextFrame(_ line: String, index: Int, images: inout [BinaryImage]) -> Frame? {
        guard let m = matches(#"^\s*\*?(\d+)\s+(.+?)\s+\((.+?) \+ (\d+)\)(?: \[(0x[0-9a-fA-F]+)\])?"#, in: line) else { return nil }
        let sym = m[2] == "???" ? nil : m[2]
        var imageName = m[3]
        var imgIndex: Int?
        if imageName.hasPrefix("<"), let i = images.firstIndex(where: { "<\($0.uuid ?? "")>".caseInsensitiveCompare(imageName) == .orderedSame }) {
            imageName = images[i].name; imgIndex = i
        } else {
            imgIndex = images.firstIndex(where: { $0.name == imageName })
        }
        let off = UInt64(m[4]) ?? 0
        let isApp = imgIndex.map { images[$0].isApp } ?? false
        var symbol = sym
        var loc: UInt64?
        if let s = sym, let plus = s.range(of: " + ", options: .backwards), let l = UInt64(s[plus.upperBound...]) {
            symbol = String(s[..<plus.lowerBound]); loc = l
        }
        return Frame(index: index, imageIndex: imgIndex, imageName: imageName, imageOffset: off, address: parseHexOrInt(m[5]),
                     symbol: symbol, symbolLocation: loc, isAppCode: isApp)
    }

    /// `0   libsystem_kernel.dylib        0x00000001e0b5a2ec __pthread_kill + 8`
    static func parseLegacyFrame(_ line: String, index: Int) -> Frame? {
        guard let m = matches(#"^(\d+)\s+(\S+)\s+(0x[0-9a-fA-F]+)\s+(.+)$"#, in: line) else { return nil }
        let rest = m[4]
        var symbol: String? = rest
        var loc: UInt64?
        var offset: UInt64 = 0
        if let plus = rest.range(of: " + ", options: .backwards), let l = UInt64(rest[plus.upperBound...].trimmingCharacters(in: .whitespaces).components(separatedBy: " ").first ?? "") {
            let head = String(rest[..<plus.lowerBound])
            if head.hasPrefix("0x") { symbol = nil; offset = l } else { symbol = head; loc = l }
        }
        return Frame(index: index, imageIndex: nil, imageName: m[2], imageOffset: offset, address: parseHexOrInt(m[3]),
                     symbol: symbol, symbolLocation: loc, isAppCode: false)
    }

    // MARK: - Search text

    static func searchText<S: Sequence>(_ r: Report, frames: S, extra: [String]) -> String where S.Element == Frame {
        var parts: [String] = [r.process, r.kind.label, r.title, r.fileName]
        parts += [r.bundleID, r.appVersion, r.osVersion, r.osBuild, r.device, r.exceptionType, r.signal, r.exceptionSubtype,
                  r.terminationNamespace, r.terminationCodeHex, r.terminationReason, r.exceptionMessage].compactMap { $0 }
        var seen = Set<String>()
        for f in frames {
            let s = f.symbol.map { "\(f.imageName) \($0)" } ?? f.imageName
            if seen.insert(s).inserted { parts.append(s) }
        }
        parts += extra.map { String($0.prefix(4000)) }
        return parts.joined(separator: "\n")
    }
}

// MARK: - Helpers

func json(_ s: String) -> Any? {
    guard let d = s.data(using: .utf8) else { return nil }
    return try? JSONSerialization.jsonObject(with: d, options: [.fragmentsAllowed])
}

func str(_ v: Any?) -> String? {
    switch v {
    case let s as String: return s
    case let n as NSNumber: return n.stringValue
    default: return nil
    }
}

func u64(_ v: Any?) -> UInt64? {
    switch v {
    case let n as NSNumber: return n.uint64Value
    case let s as String: return parseHexOrInt(s)
    default: return nil
    }
}

func parseHexOrInt(_ s: String) -> UInt64? {
    let t = s.trimmingCharacters(in: .whitespaces)
    if t.lowercased().hasPrefix("0x") { return UInt64(t.dropFirst(2), radix: 16) }
    return UInt64(t)
}

func appVersionString(_ short: Any?, _ build: Any?) -> String? {
    guard let s = str(short), !s.isEmpty else { return str(build) }
    if let b = str(build), !b.isEmpty, b != s { return "\(s) (\(b))" }
    return s
}

func splitOS(_ v: String?) -> (String?, String?) {
    guard let v else { return (nil, nil) }
    if let open = v.lastIndex(of: "("), let close = v.lastIndex(of: ")"), open < close {
        let os = v[..<open].trimmingCharacters(in: .whitespaces)
        let build = v[v.index(after: open)..<close].trimmingCharacters(in: .whitespaces)
        return (os, build)
    }
    return (v, nil)
}

private let dateFormatters: [DateFormatter] = {
    ["yyyy-MM-dd HH:mm:ss Z", "yyyy-MM-dd HH:mm:ssZ", "yyyy-MM-dd HH:mm:ss"].map { f in
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = f
        return df
    }
}()
private let dateLock = NSLock()

func parseDate(_ s: String?) -> Date? {
    guard var s = s?.trimmingCharacters(in: .whitespaces), !s.isEmpty else { return nil }
    // Drop fractional seconds: "2026-12-08 17:42:16.1681 +0100"
    if let r = s.range(of: #"\.\d+"#, options: .regularExpression) { s.removeSubrange(r) }
    dateLock.lock(); defer { dateLock.unlock() }
    for f in dateFormatters { if let d = f.date(from: s) { return d } }
    return nil
}

func fileDate(_ path: String) -> Date {
    // Crash file names embed "YYYY-MM-DD-HHMMSS"
    let name = (path as NSString).lastPathComponent
    if let m = matches(#"(\d{4})-(\d{2})-(\d{2})-(\d{2})(\d{2})(\d{2})"#, in: name) {
        var c = DateComponents()
        c.year = Int(m[1]); c.month = Int(m[2]); c.day = Int(m[3]); c.hour = Int(m[4]); c.minute = Int(m[5]); c.second = Int(m[6])
        if let d = Calendar.current.date(from: c) { return d }
    }
    let attrs = try? FileManager.default.attributesOfItem(atPath: path)
    return (attrs?[.modificationDate] as? Date) ?? Date()
}

func firstMatch(_ pattern: String, in s: String) -> String? {
    matches(pattern, in: s).flatMap { $0.count > 1 ? $0[1] : $0.first }
}

private var regexCache: [String: NSRegularExpression] = [:]
private let regexLock = NSLock()

func regex(_ pattern: String) -> NSRegularExpression? {
    regexLock.lock(); defer { regexLock.unlock() }
    if let r = regexCache[pattern] { return r }
    let r = try? NSRegularExpression(pattern: pattern)
    regexCache[pattern] = r
    return r
}

func matches(_ pattern: String, in s: String) -> [String]? {
    guard let re = regex(pattern) else { return nil }
    let ns = s as NSString
    guard let m = re.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) else { return nil }
    return (0..<m.numberOfRanges).map { i in
        let r = m.range(at: i)
        return r.location == NSNotFound ? "" : ns.substring(with: r)
    }
}
