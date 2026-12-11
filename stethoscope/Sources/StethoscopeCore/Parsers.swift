import Foundation

enum Shell {
    static func run(_ path: String, _ args: [String]) -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return "" }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }
}

/// Parses the text printed by `lsregister -dump`. The format is undocumented, so only
/// the stable top-level `key: value` lines of each record are read.
public enum LSDumpParser {
    public static let lsregister = "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"

    public static func parse(_ text: String) -> (records: [LSRegistration], header: [String: String]) {
        var records: [LSRegistration] = []
        var header: [String: String] = [:]
        var current: [String: String]?
        var kind = ""
        var inHeader = true

        func flush() {
            guard let c = current, let raw = c["path"] else { return }
            let path = stripHandle(raw)
            records.append(LSRegistration(
                path: path,
                identifier: c["identifier"].map(stripHandle),
                mounted: c["mount state"].map { $0 == "mounted" } ?? true,
                isSystemManaged: c["isSystemManaged"]?.trimmingCharacters(in: .whitespaces) == "true",
                registered: c["reg date"].flatMap(parsePOSIX),
                container: c["container"].map(stripHandle),
                kind: kind))
        }

        for sub in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(sub)
            if line.hasPrefix("----------") {
                flush()
                current = nil
                inHeader = false
                continue
            }
            guard let colon = line.firstIndex(of: ":"), !line.hasPrefix(" "), !line.hasPrefix("\t") else { continue }
            let key = String(line[..<colon])
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if inHeader {
                header[key] = value
                continue
            }
            if key == "bundle id" || key == "plugin id" {
                flush()
                current = [:]
                kind = key == "bundle id" ? "bundle" : "plugin"
                continue
            }
            if current != nil, current?[key] == nil {
                current?[key] = value
            }
        }
        flush()
        return (records, header)
    }

    static func stripHandle(_ s: String) -> String {
        if s.hasSuffix(")"), let r = s.range(of: " (0x", options: .backwards) {
            return String(s[..<r.lowerBound])
        }
        return s
    }

    static func parsePOSIX(_ s: String) -> Date? {
        guard let r = s.range(of: "POSIX ") else { return nil }
        let digits = s[r.upperBound...].prefix { $0.isNumber }
        guard let n = TimeInterval(digits) else { return nil }
        return Date(timeIntervalSince1970: n)
    }
}

/// Parses `pluginkit -mAv` output: a 4-column election prefix, then
/// `identifier(version)\tUUID\ttimestamp\tpath`.
public enum PluginKitParser {
    public struct Entry: Hashable, Sendable {
        public var bundleID: String
        public var version: String?
        public var path: String
        public var election: ExtensionRecord.Election
    }

    public static func parse(_ text: String) -> [Entry] {
        var result: [Entry] = []
        for sub in text.split(separator: "\n") {
            let line = String(sub)
            let fields = line.components(separatedBy: "\t")
            guard fields.count >= 4 else { continue }
            let head = fields[0]
            let prefix = head.prefix(4)
            var election = ExtensionRecord.Election.defaultState
            if prefix.contains("+") { election = .enabled }
            else if prefix.contains("-") { election = .disabled }
            let ident = head.dropFirst(min(4, head.count)).trimmingCharacters(in: .whitespaces)
            var bundleID = ident
            var version: String?
            if ident.hasSuffix(")"), let open = ident.firstIndex(of: "(") {
                bundleID = String(ident[..<open])
                let v = String(ident[ident.index(after: open)..<ident.index(before: ident.endIndex)])
                version = v == "(null)" || v == "null" ? nil : v
            }
            result.append(Entry(bundleID: bundleID, version: version, path: fields[fields.count - 1], election: election))
        }
        return result
    }
}

/// Reads CPU architectures from a Mach-O or fat binary header.
public enum MachO {
    public static func architectures(of url: URL) -> [String] {
        guard let fh = try? FileHandle(forReadingFrom: url) else { return [] }
        defer { try? fh.close() }
        guard let data = try? fh.read(upToCount: 4096) else { return [] }
        return architectures(header: data)
    }

    public static func architectures(header data: Data) -> [String] {
        guard data.count >= 8 else { return [] }
        let bytes = [UInt8](data)
        func be32(_ o: Int) -> UInt32 {
            guard o + 4 <= bytes.count else { return 0 }
            return UInt32(bytes[o]) << 24 | UInt32(bytes[o + 1]) << 16 | UInt32(bytes[o + 2]) << 8 | UInt32(bytes[o + 3])
        }
        func le32(_ o: Int) -> UInt32 {
            guard o + 4 <= bytes.count else { return 0 }
            return UInt32(bytes[o + 3]) << 24 | UInt32(bytes[o + 2]) << 16 | UInt32(bytes[o + 1]) << 8 | UInt32(bytes[o])
        }
        let magic = be32(0)
        switch magic {
        case 0xCAFEBABE, 0xCAFEBABF:
            let n = Int(be32(4))
            let stride = magic == 0xCAFEBABF ? 32 : 20
            guard n > 0, n < 32 else { return [] }
            return (0..<n).map { name(cpu: be32(8 + $0 * stride), sub: be32(12 + $0 * stride)) }
        case 0xCFFAEDFE, 0xCEFAEDFE:
            return [name(cpu: le32(4), sub: le32(8))]
        case 0xFEEDFACF, 0xFEEDFACE:
            return [name(cpu: be32(4), sub: be32(8))]
        default:
            return []
        }
    }

    static func name(cpu: UInt32, sub: UInt32) -> String {
        switch cpu {
        case 0x0100000C: return (sub & 0xFF) == 2 ? "arm64e" : "arm64"
        case 0x01000007: return (sub & 0xFF) == 8 ? "x86_64h" : "x86_64"
        case 0x0000000C: return "arm"
        case 0x00000007: return "i386"
        case 0x02000000 | 0x0C: return "arm64_32"
        default: return String(format: "cpu 0x%x", cpu)
        }
    }
}

public enum Registration {
    private typealias UnregisterFn = @convention(c) (CFURL) -> OSStatus

    /// Private LaunchServices call (`_LSUnregisterURL`), the in-process equivalent of `lsregister -u`.
    private static let spiUnregister: UnregisterFn? = {
        guard let handle = dlopen("/System/Library/Frameworks/CoreServices.framework/CoreServices", RTLD_NOW),
              let sym = dlsym(handle, "_LSUnregisterURL") else { return nil }
        return unsafeBitCast(sym, to: UnregisterFn.self)
    }()

    /// Removes one bundle path from the current user's Launch Services database.
    /// Works for paths that no longer exist. Returns the paths that are still registered afterwards.
    public static func unregister(_ paths: [String]) -> [String] {
        for p in paths {
            let status = spiUnregister.map { $0(URL(fileURLWithPath: p) as CFURL) } ?? -1
            if status != 0 {
                _ = Shell.run(LSDumpParser.lsregister, ["-u", p])
            }
        }
        let remaining = Set(LSDumpParser.parse(Shell.run(LSDumpParser.lsregister, ["-dump", "Bundle"])).records.map(\.path))
        return paths.filter { remaining.contains($0) }
    }
}
