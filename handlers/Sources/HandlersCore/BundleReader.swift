import Foundation

public enum BundleReader {
    public static func infoDictionary(_ url: URL) -> [String: Any]? {
        CFBundleCopyInfoDictionaryForURL(url as CFURL) as? [String: Any]
    }

    public static func readApp(path: String, registration: LSRegistration?) -> AppRecord {
        let url = URL(fileURLWithPath: path)
        let fm = FileManager.default
        let exists = fm.fileExists(atPath: path)
        let info = exists ? (infoDictionary(url) ?? [:]) : [:]
        let bundleID = (info["CFBundleIdentifier"] as? String) ?? registration?.identifier
        let fallbackName = url.deletingPathExtension().lastPathComponent
        let name: String = {
            if exists {
                let dn = fm.displayName(atPath: path)
                return dn.hasSuffix(".app") ? String(dn.dropLast(4)) : dn
            }
            return (info["CFBundleDisplayName"] as? String) ?? (info["CFBundleName"] as? String) ?? fallbackName
        }()

        let signature = exists ? CodeSigning.inspect(url) : .missing
        let location = classify(path: path)
        let vendor = vendorFor(bundleID: bundleID, signature: signature, location: location)

        var archs: [String] = []
        var executable: String?
        if exists, let bundle = Bundle(url: url), let exe = bundle.executableURL {
            executable = exe.path
            archs = MachO.architectures(of: exe)
        }

        let contents = url.appendingPathComponent("Contents")
        let modified = (try? fm.attributesOfItem(atPath: path)[.modificationDate]) as? Date

        var usage: [String: String] = [:]
        for (k, v) in info where k.hasSuffix("UsageDescription") {
            usage[k] = (v as? String) ?? ""
        }

        return AppRecord(
            path: path,
            exists: exists,
            name: name,
            bundleID: bundleID,
            version: info["CFBundleShortVersionString"] as? String,
            build: info["CFBundleVersion"] as? String,
            minOS: (info["LSMinimumSystemVersion"] as? String) ?? (info["MinimumOSVersion"] as? String),
            category: info["LSApplicationCategoryType"] as? String,
            copyright: info["NSHumanReadableCopyright"] as? String,
            executable: executable,
            archs: archs,
            isAgent: bool(info["LSUIElement"]),
            isBackgroundOnly: bool(info["LSBackgroundOnly"]),
            isCatalyst: info["UIDeviceFamily"] != nil && !bool(info["LSRequiresIPhoneOS"]),
            isiOSApp: bool(info["LSRequiresIPhoneOS"]) || path.contains("/Wrapper/"),
            vendor: vendor,
            signature: signature,
            location: location,
            urlSchemes: schemes(info),
            documentTypes: documentTypes(info),
            declaredTypes: declaredTypes(info),
            services: services(info),
            embeddedExtensions: children(contents, ["PlugIns", "Extensions"], ext: "appex"),
            loginItems: children(contents, ["Library/LoginItems"], ext: "app")
                + children(contents, ["Library/LaunchAgents"], ext: "plist"),
            privilegedHelpers: children(contents, ["Library/LaunchServices"], ext: nil)
                + children(contents, ["Library/LaunchDaemons"], ext: "plist"),
            systemExtensions: children(contents, ["Library/SystemExtensions"], ext: "systemextension"),
            xpcServices: children(contents, ["XPCServices"], ext: "xpc"),
            frameworks: children(contents, ["Frameworks"], ext: nil).map { URL(fileURLWithPath: $0).lastPathComponent },
            quarantine: exists ? quarantine(path) : nil,
            registration: registration,
            sizeBytes: nil,
            modified: modified,
            usageDescriptions: usage)
    }

    public static func vendorFor(bundleID: String?, signature: SignatureInfo, location: LocationKind) -> Vendor {
        if signature.kind == .applePlatform { return .apple }
        let appleID = bundleID?.lowercased().hasPrefix("com.apple.") == true
        if appleID && (signature.kind == .appStore || location == .system) { return .apple }
        if signature.kind == .missing && appleID && (location == .system || location == .developer || location == .applications) { return .apple }
        if location == .system && signature.kind == .missing { return .apple }
        return .thirdParty
    }

    public static func classify(path: String) -> LocationKind {
        let home = NSHomeDirectory()
        if path.contains("/AppTranslocation/") || path.hasPrefix("/private/var/folders/") || path.hasPrefix("/var/folders/")
            || path.hasPrefix("/tmp/") || path.hasPrefix("/private/tmp/") || path.contains("/.Trash/") {
            return .transient
        }
        if path.hasPrefix("/Volumes/") { return .removable }
        if path.contains("/Xcode.app/") || path.contains("/Xcode-beta.app/") || path.contains("/DerivedData/")
            || path.contains("/Library/Developer/") {
            return .developer
        }
        if path.hasPrefix("/System/") || path.hasPrefix("/Library/Apple/") { return .system }
        if path.hasPrefix("/Applications/") { return .applications }
        if path.hasPrefix(home + "/Applications/") { return .user }
        return .other
    }

    static func bool(_ v: Any?) -> Bool {
        if let b = v as? Bool { return b }
        if let n = v as? NSNumber { return n.boolValue }
        if let s = v as? String { return ["1", "yes", "true"].contains(s.lowercased()) }
        return false
    }

    static func strings(_ v: Any?) -> [String] {
        if let s = v as? String { return [s] }
        if let a = v as? [Any] { return a.compactMap { $0 as? String } }
        return []
    }

    static func schemes(_ info: [String: Any]) -> [SchemeClaim] {
        guard let types = info["CFBundleURLTypes"] as? [[String: Any]] else { return [] }
        var seen = Set<String>()
        var result: [SchemeClaim] = []
        for t in types {
            for s in strings(t["CFBundleURLSchemes"]) {
                let scheme = s.lowercased()
                guard !scheme.isEmpty, seen.insert(scheme).inserted else { continue }
                result.append(SchemeClaim(scheme: scheme, name: t["CFBundleURLName"] as? String, role: t["CFBundleTypeRole"] as? String))
            }
        }
        return result
    }

    static func documentTypes(_ info: [String: Any]) -> [DocumentClaim] {
        guard let types = info["CFBundleDocumentTypes"] as? [[String: Any]] else { return [] }
        return types.map { t in
            DocumentClaim(
                name: t["CFBundleTypeName"] as? String,
                contentTypes: strings(t["LSItemContentTypes"]),
                extensions: strings(t["CFBundleTypeExtensions"]).map { $0.lowercased() },
                role: t["CFBundleTypeRole"] as? String,
                rank: t["LSHandlerRank"] as? String,
                isPackage: bool(t["LSTypeIsPackage"]))
        }
    }

    static func declaredTypes(_ info: [String: Any]) -> [TypeDeclaration] {
        var result: [TypeDeclaration] = []
        for (key, exported) in [("UTExportedTypeDeclarations", true), ("UTImportedTypeDeclarations", false)] {
            guard let decls = info[key] as? [[String: Any]] else { continue }
            for d in decls {
                guard let ident = d["UTTypeIdentifier"] as? String else { continue }
                let tags = d["UTTypeTagSpecification"] as? [String: Any] ?? [:]
                result.append(TypeDeclaration(
                    identifier: ident,
                    description: d["UTTypeDescription"] as? String,
                    conformsTo: strings(d["UTTypeConformsTo"]),
                    extensions: strings(tags["public.filename-extension"]).map { $0.lowercased() },
                    mimeTypes: strings(tags["public.mime-type"]),
                    exported: exported))
            }
        }
        return result
    }

    static func services(_ info: [String: Any]) -> [ServiceItem] {
        guard let items = info["NSServices"] as? [[String: Any]] else { return [] }
        return items.compactMap { s in
            let menu = s["NSMenuItem"] as? [String: Any]
            guard let title = menu?["default"] as? String else { return nil }
            return ServiceItem(title: title, message: s["NSMessage"] as? String, sendTypes: strings(s["NSSendTypes"]))
        }
    }

    static func children(_ base: URL, _ subdirs: [String], ext: String?) -> [String] {
        var result: [String] = []
        for sub in subdirs {
            let dir = base.appendingPathComponent(sub)
            guard let items = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else { continue }
            for item in items.sorted() where !item.hasPrefix(".") {
                if let ext, (item as NSString).pathExtension != ext { continue }
                result.append(dir.appendingPathComponent(item).path)
            }
        }
        return result
    }

    static func xattr(_ path: String, _ name: String) -> Data? {
        let size = getxattr(path, name, nil, 0, 0, 0)
        guard size > 0 else { return nil }
        var data = Data(count: size)
        let read = data.withUnsafeMutableBytes { getxattr(path, name, $0.baseAddress, size, 0, 0) }
        return read > 0 ? data.prefix(read) : nil
    }

    static func quarantine(_ path: String) -> QuarantineInfo? {
        guard let raw = xattr(path, "com.apple.quarantine") else { return nil }
        let parts = String(decoding: raw, as: UTF8.self).components(separatedBy: ";")
        var date: Date?
        if parts.count > 1, let t = UInt64(parts[1], radix: 16) { date = Date(timeIntervalSince1970: TimeInterval(t)) }
        var froms: [String] = []
        if let d = xattr(path, "com.apple.metadata:kMDItemWhereFroms"),
           let arr = try? PropertyListSerialization.propertyList(from: d, format: nil) as? [String] {
            froms = arr.filter { !$0.isEmpty }
        }
        return QuarantineInfo(flags: parts.first ?? "",
                              date: date,
                              agent: parts.count > 2 && !parts[2].isEmpty ? parts[2] : nil,
                              whereFroms: froms)
    }

    public static func readExtension(path: String, election: ExtensionRecord.Election, version: String?, fallbackID: String) -> ExtensionRecord {
        let url = URL(fileURLWithPath: path)
        let info = infoDictionary(url) ?? [:]
        let ns = info["NSExtension"] as? [String: Any]
        let ex = info["EXAppExtensionAttributes"] as? [String: Any]
        let point = (ns?["NSExtensionPointIdentifier"] as? String) ?? (ex?["EXExtensionPointIdentifier"] as? String) ?? "unknown"
        let bundleID = (info["CFBundleIdentifier"] as? String) ?? fallbackID
        let name = (info["CFBundleDisplayName"] as? String) ?? (info["CFBundleName"] as? String) ?? url.deletingPathExtension().lastPathComponent
        var parent: String?
        if let r = path.range(of: ".app/", options: .backwards) {
            parent = String(path[..<r.lowerBound]) + ".app"
        }
        let location = classify(path: path)
        var vendor: Vendor = .thirdParty
        if location == .system || bundleID.hasPrefix("com.apple.") && (parent.map { classify(path: $0) == .system } ?? true) {
            vendor = .apple
        }
        return ExtensionRecord(path: path, bundleID: bundleID, name: name,
                               version: version ?? (info["CFBundleShortVersionString"] as? String),
                               point: point, parentPath: parent,
                               parentName: parent.map { FileManager.default.displayName(atPath: $0).replacingOccurrences(of: ".app", with: "") },
                               election: election, vendor: vendor)
    }
}
