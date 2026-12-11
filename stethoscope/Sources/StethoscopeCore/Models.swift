import Foundation

public enum Vendor: String, CaseIterable, Codable, Sendable {
    case apple = "Apple"
    case thirdParty = "Third-party"
}

public enum SignatureKind: String, CaseIterable, Codable, Sendable {
    case applePlatform = "Apple (platform)"
    case appStore = "Mac App Store"
    case developerID = "Developer ID"
    case development = "Apple Development"
    case adHoc = "Ad-hoc"
    case unsigned = "Unsigned"
    case invalid = "Invalid"
    case missing = "Missing"

    public var isTrusted: Bool {
        switch self {
        case .applePlatform, .appStore, .developerID: return true
        default: return false
        }
    }
}

public struct SignatureInfo: Hashable, Codable, Sendable {
    public var kind: SignatureKind
    public var teamID: String?
    public var authorities: [String]
    public var signingID: String?
    public var hardenedRuntime: Bool
    public var sandboxed: Bool
    public var stapledTicket: Bool
    public var entitlementKeys: [String]

    public static let missing = SignatureInfo(kind: .missing, teamID: nil, authorities: [], signingID: nil,
                                              hardenedRuntime: false, sandboxed: false, stapledTicket: false,
                                              entitlementKeys: [])
}

public enum LocationKind: String, CaseIterable, Codable, Sendable {
    case system = "System"
    case applications = "Applications"
    case user = "User"
    case developer = "Developer"
    case removable = "External volume"
    case transient = "Transient"
    case other = "Other"
}

public struct SchemeClaim: Hashable, Codable, Sendable {
    public var scheme: String
    public var name: String?
    public var role: String?
}

public struct DocumentClaim: Hashable, Codable, Sendable {
    public var name: String?
    public var contentTypes: [String]
    public var extensions: [String]
    public var role: String?
    public var rank: String?
    public var isPackage: Bool
}

public struct TypeDeclaration: Hashable, Codable, Sendable {
    public var identifier: String
    public var description: String?
    public var conformsTo: [String]
    public var extensions: [String]
    public var mimeTypes: [String]
    public var exported: Bool
}

public struct ServiceItem: Hashable, Codable, Sendable {
    public var title: String
    public var message: String?
    public var sendTypes: [String]
}

public struct QuarantineInfo: Hashable, Codable, Sendable {
    public var flags: String
    public var date: Date?
    public var agent: String?
    public var whereFroms: [String]
}

public struct LSRegistration: Hashable, Codable, Sendable {
    public var path: String
    public var identifier: String?
    public var mounted: Bool
    public var isSystemManaged: Bool
    public var registered: Date?
    public var container: String?
    public var kind: String
}

public struct ExtensionRecord: Identifiable, Hashable, Codable, Sendable {
    public var id: String { path }
    public var path: String
    public var bundleID: String
    public var name: String
    public var version: String?
    public var point: String
    public var parentPath: String?
    public var parentName: String?
    public var election: Election
    public var vendor: Vendor

    public enum Election: String, Codable, Sendable {
        case enabled = "Enabled"
        case disabled = "Disabled"
        case defaultState = "Default"
        case unknown = "Unknown"
    }
}

public struct AppRecord: Identifiable, Hashable, Codable, Sendable {
    public var id: String { path }
    public var path: String
    public var exists: Bool
    public var name: String
    public var bundleID: String?
    public var version: String?
    public var build: String?
    public var minOS: String?
    public var category: String?
    public var copyright: String?
    public var executable: String?
    public var archs: [String]
    public var isAgent: Bool
    public var isBackgroundOnly: Bool
    public var isCatalyst: Bool
    public var isiOSApp: Bool
    public var vendor: Vendor
    public var signature: SignatureInfo
    public var location: LocationKind
    public var urlSchemes: [SchemeClaim]
    public var documentTypes: [DocumentClaim]
    public var declaredTypes: [TypeDeclaration]
    public var services: [ServiceItem]
    public var embeddedExtensions: [String]
    public var loginItems: [String]
    public var privilegedHelpers: [String]
    public var systemExtensions: [String]
    public var xpcServices: [String]
    public var frameworks: [String]
    public var quarantine: QuarantineInfo?
    public var registration: LSRegistration?
    public var sizeBytes: Int64?
    public var modified: Date?
    public var usageDescriptions: [String: String]

    public var isTranslocated: Bool { path.contains("/AppTranslocation/") }
    public var needsRosetta: Bool { !archs.isEmpty && !archs.contains(where: { $0.hasPrefix("arm64") }) }
    public var archSummary: String {
        if archs.isEmpty { return "—" }
        let hasArm = archs.contains { $0.hasPrefix("arm64") }
        let hasIntel = archs.contains { $0.hasPrefix("x86_64") || $0 == "i386" }
        if hasArm && hasIntel { return "Universal" }
        if hasArm { return "Apple silicon" }
        if hasIntel { return "Intel" }
        return archs.joined(separator: ", ")
    }
}

public struct SchemeEntry: Identifiable, Hashable, Codable, Sendable {
    public var id: String { scheme }
    public var scheme: String
    public var claimants: [String]
    public var defaultHandler: String?
    public var userOverride: String?
    public var appleClaims: Bool
    public var thirdPartyClaims: Bool
}

public struct ContentTypeEntry: Identifiable, Hashable, Codable, Sendable {
    public var id: String { identifier }
    public var identifier: String
    public var description: String?
    public var extensions: [String]
    public var claims: [TypeClaim]
    public var defaultHandler: String?
    public var userOverride: String?
    public var declaredBy: [String]

    public struct TypeClaim: Hashable, Codable, Sendable {
        public var appPath: String
        public var role: String?
        public var rank: String?
    }
}

public struct HandlerOverride: Identifiable, Hashable, Codable, Sendable {
    public var id: String { kind.rawValue + ":" + target + ":" + role }
    public var kind: Kind
    public var target: String
    public var role: String
    public var bundleID: String
    public var modified: Date?
    public var resolvedPath: String?

    public enum Kind: String, Codable, Sendable {
        case scheme = "URL scheme"
        case contentType = "Content type"
        case tag = "Tag"
    }
}

public enum Severity: Int, Comparable, Codable, Sendable, CaseIterable {
    case info = 0, notice = 1, warning = 2

    public static func < (a: Severity, b: Severity) -> Bool { a.rawValue < b.rawValue }

    public var label: String {
        switch self {
        case .info: return "Info"
        case .notice: return "Notice"
        case .warning: return "Warning"
        }
    }
}

public struct Finding: Identifiable, Hashable, Codable, Sendable {
    public var id: String { rule + ":" + subject + ":" + detail + ":" + (appPath ?? "") }
    public var rule: String
    public var severity: Severity
    public var subject: String
    public var detail: String
    public var appPath: String?
}

public struct Insight: Identifiable, Hashable, Codable, Sendable {
    public var id: String { rule }
    public var rule: String
    public var title: String
    public var explanation: String
    public var severity: Severity
    public var findings: [Finding]
}

public struct Snapshot: Codable, Sendable {
    public var apps: [AppRecord]
    public var schemes: [SchemeEntry]
    public var contentTypes: [ContentTypeEntry]
    public var extensions: [ExtensionRecord]
    public var overrides: [HandlerOverride]
    public var launchItems: [LaunchItem] = []
    public var btm: [BTMRecord] = []
    public var leftovers: [Leftover] = []
    public var packages: [PackageReceipt] = []
    public var certificates: [TrustedCertificate] = []
    public var plugins: [SystemPlugin] = []
    public var config: [ConfigEntry] = []
    public var insights: [Insight]
    public var scannedAt: Date
    public var duration: TimeInterval
    public var databaseInfo: [String: String]

    public static let empty = Snapshot(apps: [], schemes: [], contentTypes: [], extensions: [], overrides: [],
                                       insights: [], scannedAt: .distantPast, duration: 0, databaseInfo: [:])
}
