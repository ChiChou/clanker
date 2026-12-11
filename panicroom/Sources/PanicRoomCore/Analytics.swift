import Foundation

public struct CrashGroup: Identifiable, Hashable, Sendable {
    public var id: String
    public var title: String
    public var kind: ReportKind
    public var process: String
    public var bundleID: String?
    public var count: Int
    public var firstSeen: Date
    public var lastSeen: Date
    public var appVersions: [String]
    public var osVersions: [String]
    public var devices: [String]
    public var reportIDs: [String]
    public var topFrames: [String]
    public var exceptionType: String?
    public var terminationCode: String?
    public var duplicates: Int
}

public enum Severity: Int, Comparable, Sendable {
    case info, notice, warning, critical
    public static func < (a: Severity, b: Severity) -> Bool { a.rawValue < b.rawValue }
}

public struct Insight: Identifiable, Hashable, Sendable {
    public var id: String { title + (signature ?? "") + (process ?? "") }
    public var severity: Severity
    public var title: String
    public var detail: String
    public var signature: String?
    public var process: String?
}

public struct Bucket: Identifiable, Hashable, Sendable {
    public var id: String { "\(key)-\(series)-\(date?.timeIntervalSince1970 ?? 0)" }
    public var key: String
    public var series: String
    public var date: Date?
    public var count: Int
}

public enum Analytics {
    public static func groups(_ reports: [Report]) -> [CrashGroup] {
        var map: [String: [Report]] = [:]
        for r in reports { map[r.signature, default: []].append(r) }
        return map.map { sig, rs in
            let sorted = rs.sorted { $0.timestamp < $1.timestamp }
            let last = sorted.last!
            func uniq(_ xs: [String?]) -> [String] {
                var c: [String: Int] = [:]
                for x in xs.compactMap({ $0 }) { c[x, default: 0] += 1 }
                return c.sorted { $0.value == $1.value ? $0.key > $1.key : $0.value > $1.value }.map(\.key)
            }
            return CrashGroup(
                id: sig, title: last.signatureTitle, kind: last.kind, process: last.process, bundleID: last.bundleID,
                count: rs.count, firstSeen: sorted.first!.timestamp, lastSeen: last.timestamp,
                appVersions: uniq(rs.map(\.appVersion)), osVersions: uniq(rs.map { r in r.osVersion.map { "\($0) (\(r.osBuild ?? "?"))" } }),
                devices: uniq(rs.map(\.device)), reportIDs: sorted.reversed().map(\.id), topFrames: last.topFrames,
                exceptionType: last.exceptionType, terminationCode: last.terminationCodeHex,
                duplicates: rs.reduce(0) { $0 + $1.duplicatePaths.count }
            )
        }.sorted { $0.count == $1.count ? $0.lastSeen > $1.lastSeen : $0.count > $1.count }
    }

    public static func countBy(_ reports: [Report], _ key: (Report) -> String?) -> [(String, Int)] {
        var c: [String: Int] = [:]
        for r in reports { if let k = key(r) { c[k, default: 0] += 1 } }
        return c.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
    }

    /// Per-day counts split into a series (e.g. by kind).
    public static func daily(_ reports: [Report], series: (Report) -> String) -> [Bucket] {
        var c: [String: [Date: Int]] = [:]
        for r in reports { c[series(r), default: [:]][r.day, default: 0] += 1 }
        return c.flatMap { s, days in days.map { Bucket(key: s, series: s, date: $0.key, count: $0.value) } }
            .sorted { ($0.date ?? .distantPast) < ($1.date ?? .distantPast) }
    }

    public static func hourly(_ reports: [Report]) -> [Bucket] {
        var c = [Int](repeating: 0, count: 24)
        for r in reports { c[Calendar.current.component(.hour, from: r.timestamp)] += 1 }
        return c.enumerated().map { Bucket(key: String(format: "%02d", $0.offset), series: "hour", date: nil, count: $0.element) }
    }

    // MARK: - Insights

    public static func insights(_ reports: [Report], groups: [CrashGroup]) -> [Insight] {
        var out: [Insight] = []
        guard !reports.isEmpty else { return out }
        let failures = reports.filter { $0.kind.isFailure }
        let crashes = reports.filter { $0.kind == .crash }

        // Kernel panics are always notable.
        let panics = reports.filter { $0.kind == .panic }
        if !panics.isEmpty {
            let titles = Set(panics.map(\.title)).prefix(3).joined(separator: "; ")
            out.append(Insight(severity: .critical, title: "\(panics.count) kernel panic\(panics.count == 1 ? "" : "s"): the device rebooted",
                               detail: "Panics reboot the whole device. \(titles)", signature: panics.count == 1 ? panics[0].signature : nil))
        }

        // Top crasher dominance.
        if let top = groups.first(where: { $0.kind == .crash }), crashes.count >= 5 {
            let share = Double(top.count) / Double(crashes.count)
            if share >= 0.3 {
                out.append(Insight(severity: .warning,
                                   title: "One issue accounts for \(Int(share * 100))% of crashes",
                                   detail: "\(top.process): \(top.title) (\(top.count) of \(crashes.count) crash reports). Fixing it removes most crash volume.",
                                   signature: top.id))
            }
        }

        // System-policy kills vs genuine bugs.
        let kills = crashes.filter { $0.signal == "SIGKILL" && $0.terminationNamespace != nil }
        if crashes.count >= 5, !kills.isEmpty {
            let byCode = countBy(kills) { r in r.terminationCodeHex.map { "\(r.terminationNamespace ?? "") \($0)" } }
            let lines = byCode.prefix(3).map { k, n -> String in
                let parts = k.split(separator: " ")
                let code = parts.count > 1 ? parseHexOrInt(String(parts[1])) : nil
                let d = Knowledge.terminationDescription(namespace: parts.first.map(String.init), code: code)?.short ?? "system kill"
                return "\(k): \(d) (\(n))"
            }
            out.append(Insight(severity: .notice,
                               title: "\(Int(Double(kills.count) / Double(crashes.count) * 100))% of crashes are system terminations, not code faults",
                               detail: lines.joined(separator: "\n")))
        }

        // Watchdog / lock specific advice.
        for (code, label) in [(UInt64(0x8badf00d), "watchdog timeouts"), (0xdead10cc, "file-lock suspensions (0xdead10cc)"), (0xc51bad01, "watchOS background-CPU kills")] {
            let hits = crashes.filter { $0.terminationCode == code }
            guard !hits.isEmpty else { continue }
            let procs = countBy(hits) { $0.process }.prefix(3).map { "\($0.0) (\($0.1))" }.joined(separator: ", ")
            let d = Knowledge.terminationDescription(namespace: nil, code: code)?.detail ?? ""
            out.append(Insight(severity: hits.count >= 10 ? .warning : .notice, title: "\(hits.count) \(label)",
                               detail: "Affected: \(procs). \(d)", process: hits.count == hits.filter { $0.process == hits[0].process }.count ? hits[0].process : nil))
        }

        // Real code faults (non-kill crashes).
        let faults = crashes.filter { $0.signal != "SIGKILL" }
        if !faults.isEmpty {
            let byExc = countBy(faults) { [$0.exceptionType, $0.signal].compactMap { $0 }.joined(separator: "/") }
            out.append(Insight(severity: .warning, title: "\(faults.count) crash\(faults.count == 1 ? "" : "es") caused by code faults",
                               detail: byExc.map { "\($0.0) (\($0.1))" }.joined(separator: ", ") + ". These have actionable stack traces."))
        }

        // Spikes: a day far above the daily mean.
        let perDay = countBy(failures) { r in ISO8601DateFormatter.day.string(from: r.day) }
        if perDay.count >= 4 {
            let vals = perDay.map { Double($0.1) }
            let mean = vals.reduce(0, +) / Double(vals.count)
            let sd = sqrt(vals.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(vals.count))
            if let peak = perDay.first, Double(peak.1) > mean + 2 * sd, peak.1 >= 5 {
                let dayReports = failures.filter { ISO8601DateFormatter.day.string(from: $0.day) == peak.0 }
                let drivers = countBy(dayReports) { $0.process }.prefix(3).map { "\($0.0) (\($0.1))" }.joined(separator: ", ")
                out.append(Insight(severity: .warning, title: "Spike on \(peak.0): \(peak.1) failures (avg \(String(format: "%.1f", mean))/day)",
                                   detail: "Driven by \(drivers)."))
            }
        }

        // New issues in the most recent 48h of data.
        if let latest = reports.map(\.timestamp).max() {
            let cutoff = latest.addingTimeInterval(-48 * 3600)
            let fresh = groups.filter { $0.kind.isFailure && $0.firstSeen >= cutoff && $0.firstSeen > (reports.map(\.timestamp).min() ?? latest) }
            if !fresh.isEmpty {
                out.append(Insight(severity: .notice, title: "\(fresh.count) new issue\(fresh.count == 1 ? "" : "s") first seen in the last 48h of data",
                                   detail: fresh.prefix(4).map { "\($0.process): \($0.title)" }.joined(separator: "\n"),
                                   signature: fresh.count == 1 ? fresh[0].id : nil))
            }
        }

        // Issues persisting across app versions (regression not fixed).
        for g in groups where g.kind == .crash && g.appVersions.count >= 2 && g.count >= 3 {
            out.append(Insight(severity: .notice, title: "\(g.process) issue persists across \(g.appVersions.count) versions",
                               detail: "\(g.title). Seen in \(g.appVersions.prefix(4).joined(separator: ", ")).", signature: g.id))
            if out.count > 12 { break }
        }

        // Jetsam pressure.
        let jet = reports.filter { $0.kind == .jetsam }
        if !jet.isEmpty {
            let reasons = countBy(jet) { $0.terminationReason }
            let victims = countBy(jet.filter { $0.terminationReason != nil }) { $0.process }.prefix(4).map { "\($0.0) (\($0.1))" }.joined(separator: ", ")
            let advice = reasons.first.flatMap { Knowledge.jetsamReasons[$0.0] } ?? ""
            out.append(Insight(severity: jet.count >= 10 ? .warning : .info,
                               title: "\(jet.count) memory-pressure (jetsam) events",
                               detail: "Reasons: \(reasons.prefix(4).map { "\($0.0) (\($0.1))" }.joined(separator: ", ")). Most killed: \(victims). \(advice)"))
        }

        // Resource offenders.
        for kind in [ReportKind.cpuResource, .diskWrites] {
            let rs = reports.filter { $0.kind == kind }
            guard !rs.isEmpty else { continue }
            let top = countBy(rs) { $0.process }.prefix(4).map { "\($0.0) (\($0.1))" }.joined(separator: ", ")
            out.append(Insight(severity: .info, title: "\(rs.count) \(kind.label.lowercased()) violations",
                               detail: "Top offenders: \(top). These are not fatal but indicate battery/storage wear."))
        }

        // Duplicates found while indexing.
        let dup = reports.reduce(0) { $0 + $1.duplicatePaths.count }
        if dup > 0 {
            out.append(Insight(severity: .info, title: "\(dup) duplicate file\(dup == 1 ? "" : "s") merged",
                               detail: "Reports with the same incident identifier found in multiple locations (e.g. Retired folders or repeated device copies) were de-duplicated."))
        }

        // Accessory crashes.
        let acc = reports.filter { $0.kind == .accessory }
        if acc.count >= 3 {
            let models = countBy(acc) { $0.device }.map { "\($0.0) (\($0.1))" }.joined(separator: ", ")
            out.append(Insight(severity: .notice, title: "\(acc.count) accessory firmware crashes", detail: "Models: \(models)."))
        }

        return out.sorted { $0.severity > $1.severity }
    }

    public static func insights(for d: ReportDetail, group: CrashGroup?) -> [Insight] {
        let r = d.report
        var out: [Insight] = []
        if r.terminationNamespace != "SIGNAL" || Knowledge.exceptionExplanation(r) == nil,
           let e = Knowledge.terminationDescription(namespace: r.terminationNamespace, code: r.terminationCode) {
            out.append(Insight(severity: .warning, title: e.short, detail: e.detail))
        }
        if let e = Knowledge.exceptionExplanation(r), !(r.signal == "SIGKILL" && !out.isEmpty) {
            out.append(Insight(severity: r.signal == "SIGKILL" ? .notice : .critical, title: e.short, detail: e.detail))
        }
        if let m = r.exceptionMessage, r.kind == .crash || r.kind == .userFault,
           !m.hasSuffix("abort() called"), !(out.contains { $0.detail.contains(m) }) {
            out.append(Insight(severity: .notice, title: "Message", detail: m))
        }
        if r.kind == .jetsam, let reason = r.terminationReason {
            out.append(Insight(severity: .warning, title: "Jetsam reason: \(reason)", detail: Knowledge.jetsamReasons[reason] ?? "Killed under memory pressure."))
        }
        if r.kind == .cpuResource || r.kind == .diskWrites {
            out.append(Insight(severity: .info, title: "Resource limit exceeded (non-fatal)",
                               detail: "\(r.exceptionMessage ?? ""). Action: \(r.terminationReason ?? "none"). The heaviest stack shows where the process spent its time."))
        }
        if let crashed = d.crashedThreadIndex, crashed < d.threads.count {
            let frames = d.lastExceptionBacktrace.isEmpty ? d.threads[crashed].frames : d.lastExceptionBacktrace
            if let app = frames.first(where: { $0.isAppCode }) {
                let unsym = app.symbol == nil
                out.append(Insight(severity: .notice, title: "First app frame: \(app.imageName)",
                                   detail: unsym ? "Frame #\(app.index) at offset 0x\(String(app.imageOffset, radix: 16)) is not symbolicated. Add the matching dSYM and symbolicate to see the function and line."
                                                 : "Frame #\(app.index): \(app.displaySymbol)"))
            } else if r.signal != "SIGKILL", !frames.isEmpty {
                out.append(Insight(severity: .info, title: "No app code on the crashing stack",
                                   detail: "The crash happened entirely inside system frameworks. Look at how the app called into them (other threads, earlier state)."))
            }
            if d.threads[crashed].frames.count > 500 {
                out.append(Insight(severity: .critical, title: "Very deep stack (\(d.threads[crashed].frames.count) frames)", detail: "Likely infinite recursion / stack overflow."))
            }
        }
        if let g = group, g.count > 1 {
            out.append(Insight(severity: .info, title: "Recurring issue: \(g.count) reports",
                               detail: "First seen \(g.firstSeen.formatted(date: .abbreviated, time: .shortened)), last \(g.lastSeen.formatted(date: .abbreviated, time: .shortened)). Versions: \(g.appVersions.prefix(5).joined(separator: ", "))",
                               signature: g.id))
        }
        if !r.duplicatePaths.isEmpty {
            out.append(Insight(severity: .info, title: "\(r.duplicatePaths.count) duplicate cop\(r.duplicatePaths.count == 1 ? "y" : "ies")",
                               detail: r.duplicatePaths.joined(separator: "\n")))
        }
        return out
    }
}

extension ISO8601DateFormatter {
    static let day: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withFullDate]
        f.timeZone = .current
        return f
    }()
}
