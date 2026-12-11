import Foundation

public struct IndexProgress: Sendable {
    public var phase: String
    public var done: Int
    public var total: Int

    public init(phase: String, done: Int, total: Int) {
        self.phase = phase
        self.done = done
        self.total = total
    }
}

public struct IndexResult: Sendable {
    public var scanned = 0
    public var parsed = 0
    public var unchanged = 0
    public var removed = 0
    public var failures: [String] = []
}

public enum Indexer {
    /// Recursively finds crash/diagnostic logs under `root`. Skips log archives and hidden folders.
    public static func findLogs(in root: String) -> [String] {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: root, isDirectory: &isDir) else { return [] }
        if !isDir.boolValue { return isLog(root) ? [root] : [] }
        let url = URL(fileURLWithPath: root)
        guard let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.isDirectoryKey],
                                                     options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        var out: [String] = []
        for case let u as URL in e {
            let ext = u.pathExtension.lowercased()
            if ext == "logarchive" || ext == "tracev3" { e.skipDescendants(); continue }
            if isLog(u.path) { out.append(u.path) }
        }
        return out
    }

    static func isLog(_ path: String) -> Bool {
        let name = (path as NSString).lastPathComponent
        let ext = (name as NSString).pathExtension.lowercased()
        if IPSParser.supportedExtensions.contains(ext) { return true }
        // Device-synced reports like "Foo-2026-01-01-120000.ips.synced" / ".ips.beta"
        return name.contains(".ips.")
    }

    /// Incrementally indexes the given roots: only new or modified files are parsed, deleted files are dropped.
    public static func index(roots: [String], store: ReportStore,
                             progress: (@Sendable (IndexProgress) -> Void)? = nil) throws -> IndexResult {
        var result = IndexResult()
        progress?(IndexProgress(phase: "Scanning", done: 0, total: 0))
        var files: [String] = []
        for r in roots { files += findLogs(in: r) }
        let fileSet = Set(files)
        result.scanned = files.count

        let stamps = store.fileStamps()
        // Drop files that disappeared from any indexed root.
        let rootPrefixes = roots.map { $0.hasSuffix("/") ? $0 : $0 + "/" }
        let gone = stamps.keys.filter { p in !fileSet.contains(p) && (rootPrefixes.contains { p.hasPrefix($0) } || roots.contains(p)) }
        for p in gone { try store.removeFile(p) }
        result.removed = gone.count

        var todo: [(String, Double, Int64)] = []
        for f in files {
            let attrs = try? FileManager.default.attributesOfItem(atPath: f)
            let mtime = (attrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
            let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
            if let s = stamps[f], s.0 == mtime, s.1 == size { result.unchanged += 1; continue }
            todo.append((f, mtime, size))
        }

        let total = todo.count
        let results = UnsafeMutableBufferPointer<Report?>.allocate(capacity: max(total, 1))
        results.initialize(repeating: nil)
        defer { results.deallocate() }
        let errors = LockedBox<[String]>([])
        let counter = LockedBox<Int>(0)
        DispatchQueue.concurrentPerform(iterations: total) { i in
            let (path, _, _) = todo[i]
            do {
                results[i] = try IPSParser.parse(path: path).report
            } catch {
                errors.mutate { $0.append("\((path as NSString).lastPathComponent): \(error.localizedDescription)") }
            }
            let n = counter.mutate { $0 += 1; return $0 }
            if n % 25 == 0 || n == total { progress?(IndexProgress(phase: "Parsing", done: n, total: total)) }
        }

        progress?(IndexProgress(phase: "Indexing", done: 0, total: total))
        // Insert in a deterministic order so the primary file of a duplicated incident is stable.
        let parsed = (0..<total).compactMap { i in results[i].map { ($0, todo[i].1, todo[i].2) } }
            .sorted { $0.0.path < $1.0.path }
        try store.transaction {
            for (r, m, s) in parsed { try store.upsert(r, mtime: m, size: s) }
        }
        result.parsed = parsed.count
        result.failures = errors.value
        progress?(IndexProgress(phase: "Done", done: total, total: total))
        return result
    }
}

final class LockedBox<T>: @unchecked Sendable {
    private var v: T
    private let lock = NSLock()
    init(_ v: T) { self.v = v }
    var value: T { lock.lock(); defer { lock.unlock() }; return v }
    @discardableResult
    func mutate<R>(_ f: (inout T) -> R) -> R { lock.lock(); defer { lock.unlock() }; return f(&v) }
}
