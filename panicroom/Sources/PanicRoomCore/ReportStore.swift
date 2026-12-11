import Foundation
import SQLite3

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

public struct Source: Codable, Hashable, Identifiable, Sendable {
    public var id: String { path }
    public var path: String
    public var label: String
    public var isDevice: Bool
    public var added: Date

    public init(path: String, label: String, isDevice: Bool, added: Date) {
        self.path = path
        self.label = label
        self.isDevice = isDevice
        self.added = added
    }
}

/// SQLite-backed persistent index with FTS5 (trigram) full-text search and incident-level de-duplication.
public final class ReportStore: @unchecked Sendable {
    private var db: OpaquePointer?
    private let lock = NSRecursiveLock()
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()
    public let path: String

    public static var defaultDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        var dir = base.appendingPathComponent("PanicRoom", isDirectory: true)
        if let custom = ProcessInfo.processInfo.environment["PANICROOM_DATA_DIR"], !custom.isEmpty {
            dir = URL(fileURLWithPath: custom, isDirectory: true)
        }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    public init(path: String = ReportStore.defaultDirectory.appendingPathComponent("index.sqlite").path) throws {
        self.path = path
        if sqlite3_open_v2(path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) != SQLITE_OK {
            throw StoreError.sqlite(String(cString: sqlite3_errmsg(db)))
        }
        try exec("""
        PRAGMA journal_mode=WAL;
        PRAGMA synchronous=NORMAL;
        CREATE TABLE IF NOT EXISTS meta(key TEXT PRIMARY KEY, value TEXT);
        CREATE TABLE IF NOT EXISTS reports(id TEXT PRIMARY KEY, json BLOB NOT NULL);
        CREATE TABLE IF NOT EXISTS files(path TEXT PRIMARY KEY, report_id TEXT NOT NULL, mtime REAL, size INTEGER);
        CREATE INDEX IF NOT EXISTS files_report ON files(report_id);
        CREATE TABLE IF NOT EXISTS sources(path TEXT PRIMARY KEY, label TEXT, is_device INTEGER, added REAL);
        CREATE VIRTUAL TABLE IF NOT EXISTS fts USING fts5(id UNINDEXED, process, title, body, tokenize='trigram case_sensitive 0');
        """)
        let version = scalar("SELECT value FROM meta WHERE key='schema'")
        if version != Self.schemaVersion {
            try exec("DELETE FROM reports; DELETE FROM files; DELETE FROM fts;")
            try run("INSERT OR REPLACE INTO meta(key, value) VALUES('schema', ?)", [Self.schemaVersion])
        }
    }

    /// Bump to force a re-parse of everything when parsing/signature logic changes.
    public static let schemaVersion = "5"

    deinit { sqlite3_close(db) }

    public enum StoreError: Error, LocalizedError {
        case sqlite(String)
        public var errorDescription: String? { if case .sqlite(let m) = self { return "SQLite: \(m)" }; return nil }
    }

    // MARK: Sources

    public func sources() -> [Source] {
        query("SELECT path, label, is_device, added FROM sources ORDER BY added") { st in
            Source(path: col(st, 0) ?? "", label: col(st, 1) ?? "", isDevice: sqlite3_column_int(st, 2) != 0,
                   added: Date(timeIntervalSince1970: sqlite3_column_double(st, 3)))
        }
    }

    public func addSource(_ s: Source) throws {
        try run("INSERT OR REPLACE INTO sources(path, label, is_device, added) VALUES(?,?,?,?)",
                [s.path, s.label, s.isDevice ? 1 : 0, s.added.timeIntervalSince1970])
    }

    public func removeSource(_ path: String) throws {
        lock.lock(); defer { lock.unlock() }
        try run("DELETE FROM sources WHERE path=?", [path])
        let prefix = path.hasSuffix("/") ? path : path + "/"
        let paths: [String] = query("SELECT path FROM files WHERE path LIKE ? ESCAPE '\\'", [escapeLike(prefix) + "%"]) { col($0, 0) ?? "" }
        try transaction { for p in paths { try self.removeFileLocked(p) } }
    }

    // MARK: Files

    public func fileStamps() -> [String: (Double, Int64)] {
        var out: [String: (Double, Int64)] = [:]
        _ = query("SELECT path, mtime, size FROM files") { st -> Int in
            out[col(st, 0) ?? ""] = (sqlite3_column_double(st, 1), sqlite3_column_int64(st, 2))
            return 0
        }
        return out
    }

    public func removeFile(_ path: String) throws {
        lock.lock(); defer { lock.unlock() }
        try removeFileLocked(path)
    }

    private func removeFileLocked(_ path: String) throws {
        guard let rid = scalar("SELECT report_id FROM files WHERE path=?", [path]) else { return }
        try run("DELETE FROM files WHERE path=?", [path])
        if scalar("SELECT count(*) FROM files WHERE report_id=?", [rid]) == "0" {
            try run("DELETE FROM reports WHERE id=?", [rid])
            try run("DELETE FROM fts WHERE id=?", [rid])
        }
    }

    /// Inserts a parsed report. When another file already provided the same incident, the file is
    /// recorded as a duplicate of the existing report instead of creating a new one.
    public func upsert(_ report: Report, mtime: Double, size: Int64) throws {
        lock.lock(); defer { lock.unlock() }
        if let prev = scalar("SELECT report_id FROM files WHERE path=?", [report.path]), prev != report.id {
            try removeFileLocked(report.path)
        }
        try run("INSERT OR REPLACE INTO files(path, report_id, mtime, size) VALUES(?,?,?,?)", [report.path, report.id, mtime, size])
        let exists = scalar("SELECT 1 FROM reports WHERE id=?", [report.id]) != nil
        if exists {
            // Keep the first-seen file as primary unless it vanished.
            if let primaryJSON = blob("SELECT json FROM reports WHERE id=?", [report.id]),
               let primary = try? decoder.decode(Report.self, from: primaryJSON),
               primary.path != report.path, FileManager.default.fileExists(atPath: primary.path) {
                return
            }
        }
        let data = try encoder.encode(report)
        try run("INSERT OR REPLACE INTO reports(id, json) VALUES(?,?)", [report.id, data])
        try run("DELETE FROM fts WHERE id=?", [report.id])
        try run("INSERT INTO fts(id, process, title, body) VALUES(?,?,?,?)", [report.id, report.process, report.title, report.searchText])
    }

    public func transaction(_ body: () throws -> Void) throws {
        lock.lock(); defer { lock.unlock() }
        try exec("BEGIN")
        do { try body(); try exec("COMMIT") } catch { try? exec("ROLLBACK"); throw error }
    }

    // MARK: Reads

    public func allReports() -> [Report] {
        lock.lock(); defer { lock.unlock() }
        var dupes: [String: [String]] = [:]
        _ = query("SELECT report_id, path FROM files") { st -> Int in
            dupes[col(st, 0) ?? "", default: []].append(col(st, 1) ?? "")
            return 0
        }
        return query("SELECT json FROM reports") { st -> Report? in
            guard let p = sqlite3_column_blob(st, 0) else { return nil }
            let d = Data(bytes: p, count: Int(sqlite3_column_bytes(st, 0)))
            guard var r = try? self.decoder.decode(Report.self, from: d) else { return nil }
            r.duplicatePaths = (dupes[r.id] ?? []).filter { $0 != r.path }.sorted()
            r.searchText = ""
            return r
        }.compactMap { $0 }
    }

    /// Full-text search. Every whitespace-separated term must match (substring, case-insensitive).
    /// Returns ids ordered by relevance.
    public func search(_ text: String) -> [String] {
        let terms = Self.tokenize(text)
        guard !terms.isEmpty else { return [] }
        let long = terms.filter { $0.count >= 3 }
        let short = terms.filter { $0.count < 3 }
        var sql: String
        var args: [Any] = []
        if !long.isEmpty {
            let match = long.map { "\"\($0.replacingOccurrences(of: "\"", with: "\"\""))\"" }.joined(separator: " AND ")
            sql = "SELECT id FROM fts WHERE fts MATCH ?"
            args.append(match)
        } else {
            sql = "SELECT id FROM fts WHERE 1"
        }
        for s in short {
            sql += " AND (process LIKE ? OR title LIKE ? OR body LIKE ?)"
            let p = "%\(s)%"
            args += [p, p, p]
        }
        sql += long.isEmpty ? "" : " ORDER BY bm25(fts, 0, 10.0, 5.0, 1.0)"
        return query(sql, args) { col($0, 0) ?? "" }
    }

    /// Splits on whitespace while honouring "quoted phrases".
    public static func tokenize(_ text: String) -> [String] {
        var out: [String] = []
        var cur = ""
        var inQuote = false
        for ch in text {
            if ch == "\"" { inQuote.toggle(); if !inQuote, !cur.isEmpty { out.append(cur); cur = "" }; continue }
            if ch.isWhitespace && !inQuote { if !cur.isEmpty { out.append(cur); cur = "" }; continue }
            cur.append(ch)
        }
        if !cur.isEmpty { out.append(cur) }
        return out
    }

    public func reportCount() -> Int { Int(scalar("SELECT count(*) FROM reports") ?? "0") ?? 0 }

    // MARK: SQLite plumbing

    private func exec(_ sql: String) throws {
        var err: UnsafeMutablePointer<CChar>?
        if sqlite3_exec(db, sql, nil, nil, &err) != SQLITE_OK {
            let m = err.map { String(cString: $0) } ?? "unknown"
            sqlite3_free(err)
            throw StoreError.sqlite(m)
        }
    }

    private func prepare(_ sql: String, _ args: [Any]) -> OpaquePointer? {
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK else { return nil }
        for (i, a) in args.enumerated() {
            let idx = Int32(i + 1)
            switch a {
            case let s as String: sqlite3_bind_text(st, idx, s, -1, SQLITE_TRANSIENT)
            case let d as Data: _ = d.withUnsafeBytes { sqlite3_bind_blob(st, idx, $0.baseAddress, Int32(d.count), SQLITE_TRANSIENT) }
            case let n as Int: sqlite3_bind_int64(st, idx, Int64(n))
            case let n as Int64: sqlite3_bind_int64(st, idx, n)
            case let n as Double: sqlite3_bind_double(st, idx, n)
            default: sqlite3_bind_null(st, idx)
            }
        }
        return st
    }

    private func run(_ sql: String, _ args: [Any]) throws {
        lock.lock(); defer { lock.unlock() }
        guard let st = prepare(sql, args) else { throw StoreError.sqlite(String(cString: sqlite3_errmsg(db))) }
        defer { sqlite3_finalize(st) }
        let rc = sqlite3_step(st)
        if rc != SQLITE_DONE && rc != SQLITE_ROW { throw StoreError.sqlite(String(cString: sqlite3_errmsg(db))) }
    }

    private func query<T>(_ sql: String, _ args: [Any] = [], _ row: (OpaquePointer) -> T) -> [T] {
        lock.lock(); defer { lock.unlock() }
        guard let st = prepare(sql, args) else { return [] }
        defer { sqlite3_finalize(st) }
        var out: [T] = []
        while sqlite3_step(st) == SQLITE_ROW { out.append(row(st)) }
        return out
    }

    private func scalar(_ sql: String, _ args: [Any] = []) -> String? {
        query(sql, args) { col($0, 0) }.first ?? nil
    }

    private func blob(_ sql: String, _ args: [Any]) -> Data? {
        query(sql, args) { st -> Data? in
            guard let p = sqlite3_column_blob(st, 0) else { return nil }
            return Data(bytes: p, count: Int(sqlite3_column_bytes(st, 0)))
        }.first ?? nil
    }

    private func escapeLike(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "%", with: "\\%").replacingOccurrences(of: "_", with: "\\_")
    }
}

private func col(_ st: OpaquePointer, _ i: Int32) -> String? {
    guard let c = sqlite3_column_text(st, i) else { return nil }
    return String(cString: c)
}
