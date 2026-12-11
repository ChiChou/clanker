import CryptoKit
import Foundation
import Security
import SystemConfiguration

// MARK: Models

public struct PackageReceipt: Codable, Hashable, Sendable, Identifiable {
    public enum Status: String, Codable, Sendable {
        case installed = "Installed"
        case partial = "Partly removed"
        case removed = "Removed"
        case unknown = "—"
    }

    public var id: String
    public var version: String?
    public var installDate: Date?
    public var root: String
    public var fileCount: Int
    /// Apps, bundles, launchd plists and tools this package put on disk.
    public var notable: [String]
    public var missing: [String]
    public var isApple: Bool

    public var status: Status {
        if notable.isEmpty { return .unknown }
        if missing.isEmpty { return .installed }
        return missing.count == notable.count ? .removed : .partial
    }
}

public struct TrustedCertificate: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var subject: String
    public var issuer: String
    public var domain: String
    public var notAfter: Date?
    public var selfSigned: Bool
    /// Empty means trusted for everything.
    public var trust: [String]

    public var trustSummary: String { trust.isEmpty ? "Always trust (all uses)" : trust.joined(separator: ", ") }
    public var expired: Bool { notAfter.map { $0 < Date() } ?? false }
}

public struct SystemPlugin: Codable, Hashable, Sendable, Identifiable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        case audioDriver = "Audio driver"
        case audioUnit = "Audio unit"
        case vst = "VST plug-in"
        case midiDriver = "MIDI driver"
        case cameraDAL = "Camera plug-in"
        case spotlight = "Spotlight importer"
        case quickLook = "Quick Look generator"
        case inputMethod = "Input method"
        case screenSaver = "Screen saver"
        case preferencePane = "Settings pane"
        case authorization = "Authorization plug-in"
        case directoryService = "Directory service plug-in"
        case kext = "Kernel extension"
        case internetPlugin = "Internet plug-in"
        case colorPicker = "Color picker"
        case contextualMenu = "Contextual menu item"
        case mailBundle = "Mail bundle"
        case service = "Service"
        case font = "Font"

        /// The process that loads this kind of plug-in.
        public var host: String {
            switch self {
            case .audioDriver: return "coreaudiod (system audio)"
            case .audioUnit, .vst: return "Audio apps"
            case .midiDriver: return "MIDIServer"
            case .cameraDAL: return "Apps that use the camera"
            case .spotlight: return "mds (Spotlight)"
            case .quickLook: return "Quick Look"
            case .inputMethod: return "Every app with text input"
            case .screenSaver: return "legacyScreenSaver"
            case .preferencePane: return "System Settings"
            case .authorization: return "authorizationhost (login window, admin prompts)"
            case .directoryService: return "opendirectoryd"
            case .kext: return "Kernel"
            case .internetPlugin: return "Browsers (legacy)"
            case .colorPicker: return "Apps that show the color panel"
            case .contextualMenu: return "Finder (legacy)"
            case .mailBundle: return "Mail"
            case .service: return "Services menu"
            case .font: return "Every app"
            }
        }

        /// Loaded into a system process rather than into the app that installed it.
        public var runsInSystemProcess: Bool {
            [.audioDriver, .midiDriver, .spotlight, .quickLook, .inputMethod, .authorization, .directoryService, .kext, .cameraDAL].contains(self)
        }
    }

    public var path: String
    public var name: String
    public var kind: Kind
    public var allUsers: Bool
    public var bundleID: String?
    public var version: String?
    public var signature: SignatureInfo
    public var vendor: Vendor
    public var modified: Date?
    public var id: String { path }
}

public struct ConfigEntry: Codable, Hashable, Sendable, Identifiable {
    public enum Category: String, Codable, Sendable, CaseIterable {
        case cron = "Cron job"
        case periodic = "Periodic script"
        case loginHook = "Login hook"
        case logoutHook = "Logout hook"
        case shell = "Shell startup file"
        case paths = "PATH entry"
        case folderAction = "Folder Action"
        case emond = "Event monitor rule"
        case hosts = "Hosts entry"
        case resolver = "DNS resolver"
        case dns = "DNS server"
        case proxy = "Proxy"
        case vpn = "VPN"
        case systemExtension = "System extension"
        case profile = "Configuration profile"
        case enrollment = "Device management"
        case managedPreferences = "Managed preferences"

        public var isAutorun: Bool { [.cron, .periodic, .loginHook, .logoutHook, .shell, .paths, .folderAction, .emond].contains(self) }
        public var isNetwork: Bool { [.hosts, .resolver, .dns, .proxy, .vpn, .systemExtension].contains(self) }
        public var isManagement: Bool { [.profile, .enrollment, .managedPreferences].contains(self) }
    }

    public var category: Category
    public var name: String
    public var detail: String
    public var path: String?
    public var modified: Date?
    /// Something a default macOS install does not have.
    public var noteworthy: Bool
    public var id: String { category.rawValue + "\u{1}" + name + "\u{1}" + (path ?? "") + "\u{1}" + detail }
}

// MARK: Packages

public enum PackageScanner {
    static let bundleExtensions: Set<String> = ["app", "kext", "plugin", "component", "driver", "bundle", "appex", "systemextension",
                                                "prefPane", "qlgenerator", "mdimporter", "saver", "vst", "vst3", "framework", "dext"]

    public static func scan() -> [PackageReceipt] {
        let ids = Shell.run("/usr/sbin/pkgutil", ["--pkgs"]).split(separator: "\n").map(String.init)
        var results = [PackageReceipt?](repeating: nil, count: ids.count)
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: ids.count) { i in
            let r = read(ids[i])
            lock.lock(); results[i] = r; lock.unlock()
        }
        return results.compactMap { $0 }.sorted { $0.id.localizedStandardCompare($1.id) == .orderedAscending }
    }

    static func read(_ id: String) -> PackageReceipt? {
        let info = Shell.run("/usr/sbin/pkgutil", ["--pkg-info-plist", id])
        guard let data = info.data(using: .utf8),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return nil }
        let volume = plist["volume"] as? String ?? "/"
        let location = plist["install-location"] as? String ?? "/"
        let root = URL(fileURLWithPath: volume).appendingPathComponent(location).standardized.path
        let date = (plist["install-time"] as? Int).map { Date(timeIntervalSince1970: TimeInterval($0)) }
        let version = (plist["pkg-version"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let isApple = id.lowercased().hasPrefix("com.apple.")

        let files = Shell.run("/usr/sbin/pkgutil", ["--files", id]).split(separator: "\n").map(String.init)
        let notable = notablePaths(files, root: root)
        let fm = FileManager.default
        let missing = notable.filter { !fm.fileExists(atPath: $0) }
        return PackageReceipt(id: id, version: version, installDate: date, root: root, fileCount: files.count,
                              notable: notable, missing: missing, isApple: isApple)
    }

    /// The outermost bundles, plus launchd plists and command-line tools.
    static func notablePaths(_ files: [String], root: String) -> [String] {
        var out: [String] = []
        var seen = Set<String>()
        for f in files {
            let parts = f.split(separator: "/").map(String.init)
            if let i = parts.firstIndex(where: { bundleExtensions.contains(($0 as NSString).pathExtension) }) {
                let rel = parts[...i].joined(separator: "/")
                if seen.insert(rel).inserted { out.append(rel) }
                continue
            }
            let isPlist = f.hasSuffix(".plist") && (f.contains("LaunchAgents/") || f.contains("LaunchDaemons/"))
            let isTool = (f.hasPrefix("usr/local/bin/") || f.hasPrefix("usr/local/sbin/") || f.hasPrefix("opt/")) && parts.count >= 3
                && !(parts.last ?? "").contains(".")
            if (isPlist || isTool) && seen.insert(f).inserted { out.append(f) }
        }
        return out.map { URL(fileURLWithPath: root).appendingPathComponent($0).path }
    }
}

// MARK: Certificates

public enum CertificateScanner {
    public static func scan() -> [TrustedCertificate] {
        var out: [TrustedCertificate] = []
        for (domain, name) in [(SecTrustSettingsDomain.user, "User"), (.admin, "Admin")] {
            var certs: CFArray?
            guard SecTrustSettingsCopyCertificates(domain, &certs) == errSecSuccess,
                  let list = certs as? [SecCertificate] else { continue }
            for c in list {
                let der = SecCertificateCopyData(c) as Data
                let hash = Insecure.SHA1.hash(data: der).map { String(format: "%02X", $0) }.joined()
                var settings: CFArray?
                SecTrustSettingsCopyTrustSettings(c, domain, &settings)
                let trust = (settings as? [[String: Any]] ?? []).map(describe)
                let values = SecCertificateCopyValues(c, [kSecOIDX509V1ValidityNotAfter, kSecOIDX509V1IssuerName] as CFArray, nil) as? [String: Any]
                let notAfter = ((values?[kSecOIDX509V1ValidityNotAfter as String] as? [String: Any])?[kSecPropertyKeyValue as String] as? NSNumber)
                    .map { Date(timeIntervalSinceReferenceDate: $0.doubleValue) }
                let subjectSeq = SecCertificateCopyNormalizedSubjectSequence(c) as Data?
                let issuerSeq = SecCertificateCopyNormalizedIssuerSequence(c) as Data?
                out.append(TrustedCertificate(id: name + ":" + hash,
                                              subject: SecCertificateCopySubjectSummary(c) as String? ?? "(no name)",
                                              issuer: issuerName(values) ?? "",
                                              domain: name, notAfter: notAfter,
                                              selfSigned: subjectSeq != nil && subjectSeq == issuerSeq,
                                              trust: trust))
            }
        }
        return out.sorted { $0.subject.localizedStandardCompare($1.subject) == .orderedAscending }
    }

    static func issuerName(_ values: [String: Any]?) -> String? {
        guard let issuer = values?[kSecOIDX509V1IssuerName as String] as? [String: Any],
              let parts = issuer[kSecPropertyKeyValue as String] as? [[String: Any]] else { return nil }
        let cn = parts.first { ($0[kSecPropertyKeyLabel as String] as? String) == (kSecOIDCommonName as String) }
        let org = parts.first { ($0[kSecPropertyKeyLabel as String] as? String) == (kSecOIDOrganizationName as String) }
        return (cn ?? org)?[kSecPropertyKeyValue as String] as? String
    }

    static func describe(_ s: [String: Any]) -> String {
        var policy = "All uses"
        if let p = s[kSecTrustSettingsPolicy as String], CFGetTypeID(p as CFTypeRef) == SecPolicyGetTypeID(),
           let props = SecPolicyCopyProperties(p as! SecPolicy) as? [String: Any],
           let oid = props[kSecPolicyOid as String] as? String {
            policy = policyName(oid)
        }
        if let host = s[kSecTrustSettingsPolicyString as String] as? String { policy += " (\(host))" }
        let result = (s[kSecTrustSettingsResult as String] as? NSNumber)?.uint32Value ?? SecTrustSettingsResult.trustRoot.rawValue
        let verdict: String
        switch SecTrustSettingsResult(rawValue: result) {
        case .deny: verdict = "never"
        case .unspecified: verdict = "system default"
        case .trustAsRoot: verdict = "trust as root"
        default: verdict = "always"
        }
        return "\(policy): \(verdict)"
    }

    static func policyName(_ oid: String) -> String {
        let names: [CFString: String] = [kSecPolicyAppleSSL: "SSL", kSecPolicyAppleSMIME: "S/MIME", kSecPolicyAppleCodeSigning: "Code signing",
                                         kSecPolicyAppleEAP: "EAP", kSecPolicyAppleIPsec: "IPsec", kSecPolicyAppleX509Basic: "X.509 basic",
                                         kSecPolicyAppleTimeStamping: "Time stamping"]
        return names.first { ($0.key as String) == oid }?.value ?? oid
    }
}

// MARK: Plug-ins

public enum PluginScanner {
    static let folders: [(String, SystemPlugin.Kind, Bool)] = [
        ("Audio/Plug-Ins/HAL", .audioDriver, true),
        ("Audio/Plug-Ins/Components", .audioUnit, true),
        ("Audio/Plug-Ins/VST", .vst, true),
        ("Audio/Plug-Ins/VST3", .vst, true),
        ("Audio/MIDI Drivers", .midiDriver, true),
        ("CoreMediaIO/Plug-Ins/DAL", .cameraDAL, true),
        ("Spotlight", .spotlight, true),
        ("QuickLook", .quickLook, true),
        ("Input Methods", .inputMethod, true),
        ("Screen Savers", .screenSaver, true),
        ("PreferencePanes", .preferencePane, true),
        ("Security/SecurityAgentPlugins", .authorization, false),
        ("DirectoryServices/PlugIns", .directoryService, false),
        ("Extensions", .kext, false),
        ("Internet Plug-Ins", .internetPlugin, true),
        ("ColorPickers", .colorPicker, true),
        ("Contextual Menu Items", .contextualMenu, true),
        ("Mail/Bundles", .mailBundle, true),
        ("Services", .service, true),
        ("Fonts", .font, true),
    ]

    public static func scan() -> [SystemPlugin] {
        let home = NSHomeDirectory() + "/Library"
        var jobs: [(String, SystemPlugin.Kind, Bool)] = []
        for (sub, kind, perUser) in folders {
            jobs.append(("/Library/" + sub, kind, true))
            if perUser { jobs.append((home + "/" + sub, kind, false)) }
        }
        let fm = FileManager.default
        var paths: [(String, SystemPlugin.Kind, Bool)] = []
        for (dir, kind, allUsers) in jobs {
            guard let items = try? fm.contentsOfDirectory(atPath: dir) else { continue }
            for name in items where !name.hasPrefix(".") && !["Icons", "PPDs", "ExtensionsCache"].contains(name) {
                if kind == .font {
                    if !["ttf", "otf", "ttc", "dfont", "otc"].contains((name as NSString).pathExtension.lowercased()) { continue }
                } else {
                    var isDir: ObjCBool = false
                    if !fm.fileExists(atPath: dir + "/" + name, isDirectory: &isDir) || !isDir.boolValue { continue }
                }
                paths.append((dir + "/" + name, kind, allUsers))
            }
        }
        var results = [SystemPlugin?](repeating: nil, count: paths.count)
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: paths.count) { i in
            let (p, kind, allUsers) = paths[i]
            let r = read(p, kind: kind, allUsers: allUsers)
            lock.lock(); results[i] = r; lock.unlock()
        }
        return results.compactMap { $0 }
    }

    static func read(_ path: String, kind: SystemPlugin.Kind, allUsers: Bool) -> SystemPlugin {
        let url = URL(fileURLWithPath: path)
        let info = Bundle(url: url)?.infoDictionary
        let bundleID = info?["CFBundleIdentifier"] as? String
        let name = (info?["CFBundleDisplayName"] as? String) ?? (info?["CFBundleName"] as? String)
            ?? url.deletingPathExtension().lastPathComponent
        let version = (info?["CFBundleShortVersionString"] as? String) ?? (info?["CFBundleVersion"] as? String)
        let sig = kind == .font ? SignatureInfo.missing : CodeSigning.inspect(url)
        let vendor: Vendor = sig.kind == .applePlatform || (bundleID?.hasPrefix("com.apple.") == true && sig.kind != .missing && sig.teamID == nil)
            ? .apple : .thirdParty
        let modified = (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date
        return SystemPlugin(path: path, name: name, kind: kind, allUsers: allUsers, bundleID: bundleID, version: version,
                            signature: sig, vendor: vendor, modified: modified)
    }
}

// MARK: Autoruns, network and management

public enum ConfigScanner {
    public static func scan() -> [ConfigEntry] {
        autoruns() + network() + management()
    }

    static func modified(_ path: String) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date
    }

    static func activeLines(_ text: String) -> [String] {
        text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && !$0.hasPrefix("#") }
    }

    // Autoruns

    public static func autoruns() -> [ConfigEntry] {
        var out: [ConfigEntry] = []
        let fm = FileManager.default
        let home = NSHomeDirectory()

        for line in activeLines(Shell.run("/usr/bin/crontab", ["-l"])) where !line.contains("=") || line.contains(" ") {
            let fields = line.split(separator: " ", maxSplits: line.hasPrefix("@") ? 1 : 5).map(String.init)
            let schedule = line.hasPrefix("@") ? fields.first ?? "" : fields.prefix(5).joined(separator: " ")
            out.append(ConfigEntry(category: .cron, name: fields.last ?? line, detail: schedule, path: nil, modified: nil, noteworthy: true))
        }

        for base in ["/etc/periodic", "/usr/local/etc/periodic"] {
            for period in ["daily", "weekly", "monthly"] {
                let dir = base + "/" + period
                for f in (try? fm.contentsOfDirectory(atPath: dir)) ?? [] where !f.hasPrefix(".") {
                    let p = dir + "/" + f
                    out.append(ConfigEntry(category: .periodic, name: f, detail: period.capitalized, path: p, modified: modified(p),
                                           noteworthy: base != "/etc/periodic"))
                }
            }
        }
        if fm.fileExists(atPath: "/etc/periodic.conf.local") {
            out.append(ConfigEntry(category: .periodic, name: "periodic.conf.local", detail: "Local periodic settings",
                                   path: "/etc/periodic.conf.local", modified: modified("/etc/periodic.conf.local"), noteworthy: true))
        }

        for (key, cat) in [("LoginHook", ConfigEntry.Category.loginHook), ("LogoutHook", .logoutHook)] {
            for user in [kCFPreferencesCurrentUser, kCFPreferencesAnyUser] {
                if let v = CFPreferencesCopyValue(key as CFString, "com.apple.loginwindow" as CFString, user, kCFPreferencesAnyHost) as? String {
                    out.append(ConfigEntry(category: cat, name: URL(fileURLWithPath: v).lastPathComponent, detail: v, path: v,
                                           modified: modified(v), noteworthy: true))
                }
            }
        }

        let userShell = [".zshenv", ".zprofile", ".zshrc", ".zlogin", ".zlogout", ".bash_profile", ".bashrc", ".bash_login", ".profile", ".config/fish/config.fish"]
        for f in userShell {
            let p = home + "/" + f
            guard let text = try? String(contentsOfFile: p, encoding: .utf8) else { continue }
            let lines = activeLines(text)
            out.append(ConfigEntry(category: .shell, name: "~/" + f, detail: summarize(lines), path: p, modified: modified(p), noteworthy: false))
        }
        for f in ["/etc/zshenv", "/etc/zlogin", "/etc/bashrc_local", "/etc/zshrc_local"] where fm.fileExists(atPath: f) {
            let lines = activeLines((try? String(contentsOfFile: f, encoding: .utf8)) ?? "")
            out.append(ConfigEntry(category: .shell, name: f, detail: summarize(lines), path: f, modified: modified(f), noteworthy: true))
        }

        let defaultPaths: Set<String> = ["10-cryptex", "10-pmk-global", "100-rvictl"]
        for dir in ["/etc/paths.d", "/etc/manpaths.d"] {
            for f in ((try? fm.contentsOfDirectory(atPath: dir)) ?? []).sorted() where !f.hasPrefix(".") {
                let p = dir + "/" + f
                let lines = activeLines((try? String(contentsOfFile: p, encoding: .utf8)) ?? "")
                out.append(ConfigEntry(category: .paths, name: f, detail: (dir.hasSuffix("manpaths.d") ? "MANPATH: " : "PATH: ") + lines.joined(separator: ", "),
                                       path: p, modified: modified(p), noteworthy: !defaultPaths.contains(f)))
            }
        }

        // Scripts in "Folder Action Scripts" are only a library; attached actions live in the dispatcher's preferences.
        let dispatcher = CFPreferencesCopyAppValue("folderActionsEnabled" as CFString, "com.apple.FolderActionsDispatcher" as CFString) as? Bool
        if dispatcher == true {
            out.append(ConfigEntry(category: .folderAction, name: "Folder Actions", detail: "Enabled", path: nil, modified: nil, noteworthy: true))
        }
        let automator = home + "/Library/Workflows/Applications/Folder Actions"
        for f in (try? fm.contentsOfDirectory(atPath: automator)) ?? [] where !f.hasPrefix(".") {
            let p = automator + "/" + f
            out.append(ConfigEntry(category: .folderAction, name: f, detail: "Automator folder action", path: p, modified: modified(p), noteworthy: true))
        }

        for f in (try? fm.contentsOfDirectory(atPath: "/etc/emond.d/rules")) ?? [] where !f.hasPrefix(".") && f != "SampleRules.plist" {
            let p = "/etc/emond.d/rules/" + f
            out.append(ConfigEntry(category: .emond, name: f, detail: "emond rule", path: p, modified: modified(p), noteworthy: true))
        }
        return out
    }

    static func summarize(_ lines: [String]) -> String {
        let n = lines.count
        let notes = [("source", "sources files"), ("eval", "eval"), ("curl", "downloads"), ("export PATH", "changes PATH"), ("alias ", "aliases")]
            .filter { pair in lines.contains { $0.contains(pair.0) } }.map(\.1)
        return "\(n) active line\(n == 1 ? "" : "s")" + (notes.isEmpty ? "" : ": " + notes.joined(separator: ", "))
    }

    // Network

    public static func network() -> [ConfigEntry] {
        var out: [ConfigEntry] = []
        let fm = FileManager.default

        let hosts = (try? String(contentsOfFile: "/etc/hosts", encoding: .utf8)) ?? ""
        let defaults: Set<String> = ["127.0.0.1 localhost", "255.255.255.255 broadcasthost", "::1 localhost", "fe80::1%lo0 localhost"]
        for line in activeLines(hosts) {
            let fields = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            guard fields.count >= 2 else { continue }
            let normalized = fields.joined(separator: " ")
            if defaults.contains(normalized) { continue }
            out.append(ConfigEntry(category: .hosts, name: fields.dropFirst().joined(separator: " "), detail: "→ " + fields[0],
                                   path: "/etc/hosts", modified: modified("/etc/hosts"), noteworthy: true))
        }

        for f in (try? fm.contentsOfDirectory(atPath: "/etc/resolver")) ?? [] where !f.hasPrefix(".") {
            let p = "/etc/resolver/" + f
            let lines = activeLines((try? String(contentsOfFile: p, encoding: .utf8)) ?? "")
            out.append(ConfigEntry(category: .resolver, name: f, detail: lines.joined(separator: "; "), path: p, modified: modified(p), noteworthy: true))
        }

        if let store = SCDynamicStoreCreate(nil, "Stethoscope" as CFString, nil, nil),
           let dns = SCDynamicStoreCopyValue(store, "State:/Network/Global/DNS" as CFString) as? [String: Any] {
            for s in dns["ServerAddresses"] as? [String] ?? [] {
                out.append(ConfigEntry(category: .dns, name: s, detail: (dns["SearchDomains"] as? [String]).map { "Search: " + $0.joined(separator: ", ") } ?? "Global",
                                       path: nil, modified: nil, noteworthy: false))
            }
        }

        if let proxies = CFNetworkCopySystemProxySettings()?.takeRetainedValue() as? [String: Any] {
            func on(_ k: String) -> Bool { (proxies[k] as? NSNumber)?.boolValue == true }
            for (kind, enable, host, port) in [("HTTP", "HTTPEnable", "HTTPProxy", "HTTPPort"), ("HTTPS", "HTTPSEnable", "HTTPSProxy", "HTTPSPort"),
                                               ("SOCKS", "SOCKSEnable", "SOCKSProxy", "SOCKSPort")] where on(enable) {
                out.append(ConfigEntry(category: .proxy, name: kind, detail: "\(proxies[host] ?? ""):\(proxies[port] ?? "")", path: nil, modified: nil, noteworthy: true))
            }
            if on("ProxyAutoConfigEnable") {
                out.append(ConfigEntry(category: .proxy, name: "Automatic proxy (PAC)", detail: proxies["ProxyAutoConfigURLString"] as? String ?? "",
                                       path: nil, modified: nil, noteworthy: true))
            }
            if on("ProxyAutoDiscoveryEnable") {
                out.append(ConfigEntry(category: .proxy, name: "Proxy auto-discovery (WPAD)", detail: "On", path: nil, modified: nil, noteworthy: true))
            }
        }

        out += parseVPN(Shell.run("/usr/sbin/scutil", ["--nc", "list"]))
        out += parseSystemExtensions(Shell.run("/usr/bin/systemextensionsctl", ["list"]))
        return out
    }

    /// `* (Disconnected)   UUID VPN (io.tailscale.ipn.macos) "Tailscale"   [VPN:io.tailscale.ipn.macos]`
    public static func parseVPN(_ text: String) -> [ConfigEntry] {
        text.split(separator: "\n").compactMap { raw in
            let line = String(raw)
            guard line.hasPrefix("*") || line.hasPrefix(" "), let open = line.firstIndex(of: "\""),
                  let close = line[line.index(after: open)...].firstIndex(of: "\"") else { return nil }
            let name = String(line[line.index(after: open)..<close])
            let state = line.firstIndex(of: "(").flatMap { o in line[o...].firstIndex(of: ")").map { String(line[line.index(after: o)..<$0]) } } ?? ""
            let type = line.range(of: "[").flatMap { r in line[r.upperBound...].firstIndex(of: "]").map { String(line[r.upperBound..<$0]) } } ?? ""
            return ConfigEntry(category: .vpn, name: name, detail: "\(type) — \(state)\(line.hasPrefix("*") ? "" : ", disabled")",
                               path: nil, modified: nil, noteworthy: false)
        }
    }

    /// Rows after the `enabled active teamID bundleID (version) name [state]` header.
    public static func parseSystemExtensions(_ text: String) -> [ConfigEntry] {
        text.split(separator: "\n").compactMap { raw in
            let line = String(raw)
            guard line.hasPrefix("*") || line.hasPrefix("\t") || line.hasPrefix(" "), line.contains("["), !line.contains("enabled\tactive") else { return nil }
            let cols = line.split(separator: "\t", omittingEmptySubsequences: true).map { $0.trimmingCharacters(in: .whitespaces) }
            guard cols.count >= 4 else { return nil }
            let rest = cols.dropFirst(2).joined(separator: " ")
            let state = rest.range(of: "[").map { String(rest[$0.lowerBound...]) } ?? ""
            return ConfigEntry(category: .systemExtension, name: cols.count > 3 ? cols[3] : rest,
                               detail: "Team \(cols[2]) \(state)", path: nil, modified: nil, noteworthy: true)
        }
    }

    // Management

    public static func management() -> [ConfigEntry] {
        var out: [ConfigEntry] = []
        let list = Shell.run("/usr/bin/profiles", ["list"])
        for line in list.split(separator: "\n") where line.contains("profileIdentifier:") {
            let id = line.components(separatedBy: "profileIdentifier:").last?.trimmingCharacters(in: .whitespaces) ?? ""
            let scope = line.contains("_computerlevel") ? "Computer" : "User"
            out.append(ConfigEntry(category: .profile, name: id, detail: scope + " profile", path: nil, modified: nil, noteworthy: true))
        }
        let status = Shell.run("/usr/bin/profiles", ["status", "-type", "enrollment"])
        for line in status.split(separator: "\n") where line.contains(":") {
            let parts = line.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2 else { continue }
            let yes = parts[1].lowercased().hasPrefix("yes")
            out.append(ConfigEntry(category: .enrollment, name: parts[0], detail: parts[1], path: nil, modified: nil, noteworthy: yes))
        }
        let fm = FileManager.default
        let managed = "/Library/Managed Preferences"
        for item in (try? fm.subpathsOfDirectory(atPath: managed)) ?? [] where item.hasSuffix(".plist") {
            let p = managed + "/" + item
            let domain = URL(fileURLWithPath: item).deletingPathExtension().lastPathComponent
            let keys = (NSDictionary(contentsOfFile: p) as? [String: Any])?.keys.sorted() ?? []
            out.append(ConfigEntry(category: .managedPreferences, name: domain,
                                   detail: (item.contains("/") ? "User \(item.split(separator: "/")[0]): " : "") + "\(keys.count) keys: " + keys.prefix(6).joined(separator: ", "),
                                   path: p, modified: modified(p), noteworthy: true))
        }
        return out
    }
}
