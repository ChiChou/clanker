import Foundation

public struct SymbolicationResult: Sendable {
    public var detail: ReportDetail
    public var resolvedFrames = 0
    public var unresolvedImages: [String] = []
    public var usedBinaries: [String: String] = [:]
    public var log: [String] = []
}

/// Symbolicates frames with `atos`, locating binaries by UUID in dSYM folders, Spotlight and Xcode DeviceSupport.
public final class Symbolicator: @unchecked Sendable {
    public var searchPaths: [String] {
        didSet { lock.lock(); uuidIndex = nil; lock.unlock() }
    }
    private var uuidIndex: [String: String]?
    private var cache: [String: Frame] = [:]
    private let lock = NSLock()

    public init(searchPaths: [String] = []) {
        self.searchPaths = searchPaths
    }

    public static var deviceSupportRoots: [String] {
        let base = (NSHomeDirectory() as NSString).appendingPathComponent("Library/Developer/Xcode")
        return ["iOS DeviceSupport", "watchOS DeviceSupport", "tvOS DeviceSupport", "visionOS DeviceSupport"]
            .map { (base as NSString).appendingPathComponent($0) }
    }

    static func normUUID(_ s: String) -> String { s.uppercased().replacingOccurrences(of: "-", with: "") }

    // MARK: Locating binaries

    /// Scans configured folders for dSYMs and Mach-O files and maps their UUIDs to paths.
    public func buildIndex() -> [String: String] {
        lock.lock()
        if let idx = uuidIndex { lock.unlock(); return idx }
        let paths = searchPaths
        lock.unlock()
        var idx: [String: String] = [:]
        guard let dwarfdump = Shell.which("dwarfdump") else { return idx }
        var candidates: [String] = []
        for root in paths {
            guard let e = FileManager.default.enumerator(atPath: root) else { continue }
            while let rel = e.nextObject() as? String {
                let full = (root as NSString).appendingPathComponent(rel)
                if rel.contains(".dSYM/Contents/Resources/DWARF/") { candidates.append(full); continue }
                if rel.hasSuffix(".dSYM") || rel.contains(".dSYM/") { continue }
                if candidates.count > 20000 { break }
                if isMachO(full) { candidates.append(full) }
            }
        }
        for chunk in stride(from: 0, to: candidates.count, by: 64).map({ Array(candidates[$0..<min($0 + 64, candidates.count)]) }) {
            guard let out = try? Shell.run(dwarfdump, ["--uuid"] + chunk) else { continue }
            for line in out.stdout.split(separator: "\n") {
                // UUID: 4DF91682-F733-37BC-9B4F-E3BE9C612D7B (arm64) /path/to/file
                guard let m = matches(#"UUID: ([0-9A-Fa-f\-]+) \([^)]+\) (.+)$"#, in: String(line)) else { continue }
                idx[Self.normUUID(m[1])] = m[2]
            }
        }
        lock.lock(); uuidIndex = idx; lock.unlock()
        return idx
    }

    private func isMachO(_ path: String) -> Bool {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir), !isDir.boolValue,
              let h = FileHandle(forReadingAtPath: path) else { return false }
        defer { try? h.close() }
        guard let d = try? h.read(upToCount: 4), d.count == 4 else { return false }
        let magic = d.withUnsafeBytes { $0.load(as: UInt32.self) }
        return [0xfeedfacf, 0xcffaedfe, 0xcafebabe, 0xbebafeca, 0xfeedface, 0xcefaedfe].contains(magic)
    }

    public func locate(_ image: BinaryImage, osBuild: String?) -> String? {
        guard let uuid = image.uuid else { return nil }
        let key = Self.normUUID(uuid)
        if let p = buildIndex()[key] { return p }
        // Spotlight indexes dSYM UUIDs.
        if let mdfind = Shell.which("mdfind"),
           let out = try? Shell.run(mdfind, ["com_apple_xcode_dsym_uuids == \(dashed(key))"], timeout: 10),
           let dsym = out.stdout.split(separator: "\n").first.map(String.init) {
            let dwarf = (dsym as NSString).appendingPathComponent("Contents/Resources/DWARF")
            if let files = try? FileManager.default.contentsOfDirectory(atPath: dwarf), let f = files.first {
                let p = (dwarf as NSString).appendingPathComponent(f)
                lock.lock(); uuidIndex?[key] = p; lock.unlock()
                return p
            }
        }
        // Xcode DeviceSupport (system libraries extracted from a device with the same build).
        if let path = image.path, let build = osBuild {
            for root in Self.deviceSupportRoots {
                guard let dirs = try? FileManager.default.contentsOfDirectory(atPath: root) else { continue }
                for d in dirs where d.contains("(\(build))") || d.hasSuffix(build) || d.contains(" \(build)") {
                    let p = ((root as NSString).appendingPathComponent(d) as NSString).appendingPathComponent("Symbols" + path)
                    if FileManager.default.fileExists(atPath: p) { return p }
                }
            }
        }
        return nil
    }

    private func dashed(_ k: String) -> String {
        guard k.count == 32 else { return k }
        let c = Array(k)
        return [String(c[0..<8]), String(c[8..<12]), String(c[12..<16]), String(c[16..<20]), String(c[20..<32])].joined(separator: "-")
    }

    // MARK: Symbolication

    public func symbolicate(_ detail: ReportDetail, onlyApp: Bool = false) -> SymbolicationResult {
        var res = SymbolicationResult(detail: detail)
        guard let atos = Shell.which("atos") else {
            res.log.append("atos not found. Install the Xcode command line tools.")
            return res
        }
        // Collect unsymbolicated addresses per image.
        var wanted: [Int: Set<UInt64>] = [:]
        let allFrames = detail.threads.flatMap(\.frames) + detail.lastExceptionBacktrace
        for f in allFrames where f.symbol == nil || f.isAppCode {
            guard let ii = f.imageIndex, ii < detail.images.count else { continue }
            if onlyApp && !f.isAppCode { continue }
            wanted[ii, default: []].insert(f.imageOffset)
        }
        var resolved: [String: Frame] = [:]  // "\(imageIndex):\(offset)"
        for (ii, offsets) in wanted.sorted(by: { $0.key < $1.key }) {
            let img = detail.images[ii]
            guard let uuid = img.uuid else { continue }
            let cacheKeys = offsets.map { "\(Self.normUUID(uuid)):\($0)" }
            lock.lock()
            let cached = cacheKeys.compactMap { cache[$0] }
            lock.unlock()
            if cached.count == offsets.count {
                for (o, f) in zip(offsets, cacheKeys.map { cache[$0]! }) { resolved["\(ii):\(o)"] = f }
                continue
            }
            guard let bin = locate(img, osBuild: detail.report.osBuild) else {
                res.unresolvedImages.append("\(img.name) <\(uuid)>")
                continue
            }
            res.usedBinaries[img.name] = bin
            let sorted = offsets.sorted()
            let load = img.base == 0 ? 0x100000000 : img.base
            let addrs = sorted.map { "0x" + String(load &+ $0, radix: 16) }
            let arch = img.arch ?? "arm64"
            guard let out = try? Shell.run(atos, ["-arch", arch, "-o", bin, "-l", "0x" + String(load, radix: 16)] + addrs, timeout: 60) else { continue }
            if out.status != 0 { res.log.append("atos \(img.name): \(out.stderr.prefix(300))") }
            let lines = out.stdout.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            for (i, off) in sorted.enumerated() where i < lines.count {
                guard let f = Self.parseAtos(lines[i]) else { continue }
                resolved["\(ii):\(off)"] = f
                lock.lock(); cache["\(Self.normUUID(uuid)):\(off)"] = f; lock.unlock()
            }
        }

        func apply(_ frames: [Frame]) -> [Frame] {
            frames.map { f in
                guard let ii = f.imageIndex, let s = resolved["\(ii):\(f.imageOffset)"] else { return f }
                var n = f
                n.symbol = s.symbol
                n.symbolLocation = s.symbolLocation
                n.sourceFile = s.sourceFile ?? f.sourceFile
                n.sourceLine = s.sourceLine ?? f.sourceLine
                n.symbolicated = true
                res.resolvedFrames += 1
                return n
            }
        }
        res.detail.threads = detail.threads.map { t in var t = t; t.frames = apply(t.frames); return t }
        res.detail.lastExceptionBacktrace = apply(detail.lastExceptionBacktrace)
        if res.resolvedFrames > 0 {
            res.log.append("Resolved \(res.resolvedFrames) frames using \(res.usedBinaries.count) binaries")
        }
        return res
    }

    /// Parses `symbol (in Image) (File.swift:12)` / `symbol (in Image) + 40` / bare address.
    static func parseAtos(_ line: String) -> Frame? {
        let t = line.trimmingCharacters(in: .whitespaces)
        if t.isEmpty || t.hasPrefix("0x") { return nil }
        guard let m = matches(#"^(.+?) \(in ([^)]+)\)(?: \(([^:()]+):(\d+)\))?(?: \+ (\d+))?$"#, in: t) else { return nil }
        return Frame(index: 0, imageIndex: nil, imageName: m[2], imageOffset: 0, address: nil, symbol: m[1],
                     symbolLocation: m[5].isEmpty ? nil : UInt64(m[5]), sourceFile: m[3].isEmpty ? nil : m[3],
                     sourceLine: m[4].isEmpty ? nil : Int(m[4]), isAppCode: false)
    }
}
