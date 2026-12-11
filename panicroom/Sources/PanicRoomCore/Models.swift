import Foundation

public enum ReportKind: String, Codable, CaseIterable, Sendable, Identifiable {
    case crash
    case userFault
    case jetsam
    case cpuResource
    case diskWrites
    case wakeups
    case hang
    case panic
    case accessory
    case reset
    case diagnostic

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .crash: return "Crash"
        case .userFault: return "User Fault"
        case .jetsam: return "Jetsam"
        case .cpuResource: return "CPU Resource"
        case .diskWrites: return "Disk Writes"
        case .wakeups: return "Wakeups"
        case .hang: return "Hang"
        case .panic: return "Kernel Panic"
        case .accessory: return "Accessory"
        case .reset: return "Reset"
        case .diagnostic: return "Diagnostic"
        }
    }

    public var symbol: String {
        switch self {
        case .crash: return "bolt.trianglebadge.exclamationmark"
        case .userFault: return "exclamationmark.bubble"
        case .jetsam: return "memorychip"
        case .cpuResource: return "cpu"
        case .diskWrites: return "internaldrive"
        case .wakeups: return "alarm"
        case .hang: return "hourglass"
        case .panic: return "flame"
        case .accessory: return "airpodspro"
        case .reset: return "arrow.clockwise.circle"
        case .diagnostic: return "doc.text.magnifyingglass"
        }
    }

    /// Kinds that represent a process or system failure rather than telemetry.
    public var isFailure: Bool {
        switch self {
        case .crash, .jetsam, .panic, .hang, .accessory, .reset: return true
        default: return false
        }
    }

    public static func from(bugType: String, name: String) -> ReportKind {
        switch bugType {
        case "109", "309", "327", "385": return .crash
        case "308": return .userFault
        case "198", "298": return .jetsam
        case "202": return .cpuResource
        case "145": return .diskWrites
        case "142", "206": return .wakeups
        case "209", "409", "228", "188": return .hang
        case "110", "210": return .panic
        case "305": return .accessory
        case "115": return .reset
        default:
            let n = name.lowercased()
            if n.contains("cpu_resource") { return .cpuResource }
            if n.contains("diskwrites") { return .diskWrites }
            if n.contains("jetsam") { return .jetsam }
            if n.hasPrefix("panic") { return .panic }
            if n.hasPrefix("excuserfault") { return .userFault }
            return .diagnostic
        }
    }
}

/// The compact, indexable summary of one crash/diagnostic report.
public struct Report: Identifiable, Codable, Hashable, Sendable {
    public var id: String
    public var path: String
    public var fileName: String
    public var bugType: String
    public var kind: ReportKind
    public var process: String
    public var bundleID: String?
    public var appVersion: String?
    public var osVersion: String?
    public var osBuild: String?
    public var device: String?
    public var timestamp: Date
    public var exceptionType: String?
    public var signal: String?
    public var exceptionSubtype: String?
    public var terminationNamespace: String?
    public var terminationCode: UInt64?
    public var terminationReason: String?
    public var exceptionMessage: String?
    public var title: String
    public var signature: String
    public var signatureTitle: String
    public var topFrames: [String]
    public var isFirstParty: Bool
    public var contentHash: String
    public var duplicatePaths: [String]
    public var searchText: String

    public var terminationCodeHex: String? {
        terminationCode.map { String(format: "0x%llx", $0) }
    }

    public var day: Date { Calendar.current.startOfDay(for: timestamp) }
}

public struct Frame: Hashable, Sendable, Identifiable {
    public var id: Int { index }
    public var index: Int
    public var imageIndex: Int?
    public var imageName: String
    public var imageOffset: UInt64
    public var address: UInt64?
    public var symbol: String?
    public var symbolLocation: UInt64?
    public var sourceFile: String?
    public var sourceLine: Int?
    public var isAppCode: Bool
    public var symbolicated: Bool = false

    public var displaySymbol: String {
        if let symbol {
            var s = symbol
            if let loc = symbolLocation { s += " + \(loc)" }
            if let sourceFile {
                s += " (\(sourceFile)\(sourceLine.map { ":\($0)" } ?? ""))"
            }
            return s
        }
        return "\(imageName) + \(imageOffset)"
    }

    /// A stable token used when computing grouping signatures.
    public var signatureToken: String {
        if let symbol { return "\(imageName)`\(Frame.normalize(symbol))" }
        return "\(imageName)+0x\(String(imageOffset, radix: 16))"
    }

    static func normalize(_ symbol: String) -> String {
        // Closure / specialization suffixes vary between builds; keep the core name.
        var s = symbol
        if let r = s.range(of: " (") { s = String(s[..<r.lowerBound]) }
        return s
    }
}

public struct ThreadInfo: Hashable, Sendable, Identifiable {
    public var id: Int { index }
    public var index: Int
    public var name: String?
    public var queue: String?
    public var triggered: Bool
    public var frames: [Frame]

    public var title: String {
        var s = "Thread \(index)"
        if triggered { s += " (crashed)" }
        if let name, !name.isEmpty { s += ": \(name)" }
        if let queue, !queue.isEmpty { s += ", queue \(queue)" }
        return s
    }
}

public struct BinaryImage: Hashable, Sendable, Identifiable {
    public var id: Int { index }
    public var index: Int
    public var name: String
    public var path: String?
    public var uuid: String?
    public var base: UInt64
    public var size: UInt64
    public var arch: String?
    public var source: String?

    public var isApp: Bool {
        guard let path else { return false }
        return path.contains("/Bundle/Application/") || path.contains(".app/") && !path.hasPrefix("/System") && !path.hasPrefix("/usr")
            && !path.hasPrefix("/Applications/")
    }
}

/// Everything needed to render a single report in detail.
public struct ReportDetail: Sendable {
    public var report: Report
    public var header: [String: String]
    public var facts: [(String, String)]
    public var threads: [ThreadInfo]
    public var images: [BinaryImage]
    public var crashedThreadIndex: Int?
    public var lastExceptionBacktrace: [Frame]
    public var asi: [String]
    public var extraSections: [(String, String)]
    public var killedProcesses: [JetsamProcess]
    public var raw: String
}

public struct JetsamProcess: Hashable, Sendable, Identifiable {
    public var id: String { "\(pid)-\(name)" }
    public var pid: Int
    public var name: String
    public var reason: String?
    public var pages: Int
    public var states: [String]
}
