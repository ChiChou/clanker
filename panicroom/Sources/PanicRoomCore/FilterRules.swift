import Foundation

/// A persistent include/exclude rule. Visible reports must match at least one enabled include rule
/// per field that has include rules, and no enabled exclude rule.
public struct FilterRule: Codable, Hashable, Identifiable, Sendable {
    public enum Mode: String, Codable, CaseIterable, Sendable {
        case include, exclude
    }

    public enum Field: String, Codable, CaseIterable, Sendable, Identifiable {
        case systemKill
        case telemetry
        case appleProcess
        case kind
        case process
        case bundle
        case terminationNamespace
        case terminationCode
        case exception
        case signature
        case text

        public var id: String { rawValue }

        public var label: String {
            switch self {
            case .systemKill: return "System terminations"
            case .telemetry: return "Telemetry (non-failures)"
            case .appleProcess: return "Apple processes"
            case .kind: return "Kind"
            case .process: return "Process"
            case .bundle: return "Bundle ID"
            case .terminationNamespace: return "Termination namespace"
            case .terminationCode: return "Termination code"
            case .exception: return "Exception / signal"
            case .signature: return "Issue"
            case .text: return "Title contains"
            }
        }

        /// Fields that need no value.
        public var isFlag: Bool { self == .systemKill || self == .telemetry || self == .appleProcess }
    }

    public var id: UUID
    public var mode: Mode
    public var field: Field
    public var value: String
    public var enabled: Bool
    public var label: String?

    public init(_ mode: Mode, _ field: Field, _ value: String = "", label: String? = nil, enabled: Bool = true) {
        self.id = UUID()
        self.mode = mode
        self.field = field
        self.value = value
        self.enabled = enabled
        self.label = label
    }

    public var title: String {
        if let label { return label }
        if field.isFlag { return field.label }
        if field == .kind, let k = ReportKind(rawValue: value) { return k.label }
        return "\(field.label): \(value)"
    }

    /// Compact chip text; `title` holds the full description.
    public var shortTitle: String {
        switch field {
        case .systemKill: return "System kills"
        case .telemetry: return "Telemetry"
        case .appleProcess: return "Apple processes"
        case .kind: return ReportKind(rawValue: value)?.label ?? value
        case .signature:
            let t = label ?? value
            return t.count > 28 ? String(t.prefix(27)) + "…" : t
        case .process, .terminationNamespace, .terminationCode: return value
        default:
            let t = "\(field.label): \(value)"
            return t.count > 28 ? String(t.prefix(27)) + "…" : t
        }
    }

    public func matches(_ r: Report) -> Bool {
        let v = value.lowercased()
        func has(_ s: String?) -> Bool { s?.lowercased().contains(v) ?? false }
        switch field {
        case .systemKill: return Self.isSystemKill(r)
        case .telemetry: return !r.kind.isFailure
        case .appleProcess: return Self.isApple(r)
        case .kind: return r.kind.rawValue == value
        case .process: return r.process.lowercased() == v
        case .bundle: return has(r.bundleID)
        case .terminationNamespace: return r.terminationNamespace?.lowercased() == v
        case .terminationCode: return r.terminationCodeHex?.lowercased() == v
        case .exception: return has(r.exceptionType) || has(r.signal) || has(r.exceptionSubtype)
        case .signature: return r.signature == value
        case .text: return has(r.title) || has(r.exceptionMessage)
        }
    }

    /// The OS killed the process for a policy reason (lifecycle, watchdog, background budget…),
    /// not because of a fault in the code.
    public static func isSystemKill(_ r: Report) -> Bool {
        guard r.kind == .crash, r.signal == "SIGKILL" else { return false }
        if let ns = r.terminationNamespace, Signature.policyNamespaces.contains(ns) { return true }
        return false
    }

    public static func isApple(_ r: Report) -> Bool {
        if let b = r.bundleID { return b.hasPrefix("com.apple.") }
        return r.isFirstParty
    }

    public static let defaults: [FilterRule] = [
        FilterRule(.exclude, .systemKill, label: "System terminations (RunningBoard, Carousel, FrontBoard…)"),
        FilterRule(.exclude, .telemetry, label: "Telemetry (CPU, disk writes, diagnostics)", enabled: false),
        FilterRule(.exclude, .appleProcess, label: "Apple processes", enabled: false),
    ]
}

public enum RuleEngine {
    public static func apply(_ rules: [FilterRule], to reports: [Report]) -> [Report] {
        let active = rules.filter(\.enabled)
        guard !active.isEmpty else { return reports }
        let excludes = active.filter { $0.mode == .exclude }
        let includesByField = Dictionary(grouping: active.filter { $0.mode == .include }, by: \.field)
        return reports.filter { r in
            if excludes.contains(where: { $0.matches(r) }) { return false }
            for (_, rs) in includesByField where !rs.contains(where: { $0.matches(r) }) { return false }
            return true
        }
    }
}
