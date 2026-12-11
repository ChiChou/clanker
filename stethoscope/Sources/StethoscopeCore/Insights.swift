import Foundation

public enum Insights {
    public static func compute(_ s: Snapshot) -> [Insight] {
        let apps = s.apps
        let byPath = Dictionary(apps.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
        func name(_ p: String) -> String { byPath[p]?.name ?? URL(fileURLWithPath: p).deletingPathExtension().lastPathComponent }
        var out: [Insight] = []

        func add(_ rule: String, _ title: String, _ severity: Severity, _ explanation: String, _ findings: [Finding]) {
            guard !findings.isEmpty else { return }
            out.append(Insight(rule: rule, title: title, explanation: explanation, severity: severity,
                               findings: findings.sorted { $0.subject.localizedStandardCompare($1.subject) == .orderedAscending }))
        }

        add("hijacked-apple-scheme", "Apple URL schemes handled by third-party apps", .notice,
            "A built-in scheme (such as http, mailto or facetime) now opens a third-party app. This is often deliberate, like a different browser, but it is worth confirming.",
            s.schemes.compactMap { e in
                guard e.appleClaims, let h = e.defaultHandler, byPath[h]?.vendor == .thirdParty else { return nil }
                return Finding(rule: "hijacked-apple-scheme", severity: .notice, subject: e.scheme + "://",
                               detail: "Opens in \(name(h))", appPath: h)
            })

        add("contested-scheme", "URL schemes claimed by several third-party apps", .info,
            "When more than one app registers a scheme, Launch Services picks one. Links can open in an app you did not expect.",
            s.schemes.compactMap { e in
                let third = e.claimants.filter { byPath[$0]?.vendor != .apple && byPath[$0]?.exists != false }
                guard Set(third.map(name)).count > 1 else { return nil }
                return Finding(rule: "contested-scheme", severity: .info, subject: e.scheme + "://",
                               detail: Set(third.map(name)).sorted().joined(separator: ", ") + (e.defaultHandler.map { " → \(name($0))" } ?? ""),
                               appPath: e.defaultHandler)
            })

        add("stale-registration", "Registrations for apps that are gone", .notice,
            "Launch Services still knows these bundles, but nothing is at the path. Typical sources are ejected disk images, deleted builds and apps that ran from Downloads.",
            apps.filter { !$0.exists && $0.registration != nil }.map {
                Finding(rule: "stale-registration", severity: .notice, subject: $0.name,
                        detail: $0.path + ($0.registration?.mounted == false ? " (volume not mounted)" : ""), appPath: $0.path)
            })

        add("unusual-location", "Apps registered from unusual places", .notice,
            "Apps that run from a disk image, Downloads, a temporary folder or App Translocation still register their URL schemes and file types.",
            apps.filter { $0.exists && ($0.location == .transient || $0.location == .removable || isDownloadsLike($0.path)) }.map {
                Finding(rule: "unusual-location", severity: .notice, subject: $0.name,
                        detail: $0.isTranslocated ? "App Translocation: \($0.path)" : $0.path, appPath: $0.path)
            })

        add("untrusted-handler", "Unsigned or ad-hoc apps that handle URLs or files", .warning,
            "These apps are not signed by Apple, the App Store or a Developer ID, yet they can receive URLs or documents.",
            apps.filter { $0.exists && $0.vendor == .thirdParty && !$0.signature.kind.isTrusted && $0.location != .developer
                && (!$0.urlSchemes.isEmpty || !$0.documentTypes.isEmpty) }.map {
                Finding(rule: "untrusted-handler", severity: .warning, subject: $0.name,
                        detail: "\($0.signature.kind.rawValue); \($0.urlSchemes.count) schemes, \($0.documentTypes.count) document types",
                        appPath: $0.path)
            })

        add("silent-handler", "Background apps that register URL schemes", .info,
            "Agents (LSUIElement) and background-only apps have no Dock icon, so a link can open them without any visible window.",
            apps.filter { $0.exists && $0.vendor == .thirdParty && ($0.isAgent || $0.isBackgroundOnly) && !$0.urlSchemes.isEmpty }.map {
                Finding(rule: "silent-handler", severity: .info, subject: $0.name,
                        detail: $0.urlSchemes.map { $0.scheme + "://" }.joined(separator: ", "), appPath: $0.path)
            })

        add("catch-all", "Apps that claim every file", .info,
            "These apps register a wildcard such as public.data or *, so they appear in Open With for almost any file.",
            apps.filter { $0.exists && $0.vendor == .thirdParty }.compactMap { app in
                let wild = Set(app.documentTypes.flatMap { $0.contentTypes + $0.extensions.map { $0 == "*" ? "*" : "" } })
                    .intersection(Scanner.wildcards).sorted()
                guard !wild.isEmpty else { return nil }
                return Finding(rule: "catch-all", severity: .info, subject: app.name, detail: wild.joined(separator: ", "), appPath: app.path)
            })

        add("type-squatting", "Third-party apps exporting system type identifiers", .notice,
            "Only the owner of a type should export it. Exporting public.* or com.apple.* types can change how the system identifies files.",
            apps.filter { $0.exists && $0.vendor == .thirdParty }.flatMap { app in
                app.declaredTypes.filter { $0.exported && ($0.identifier.hasPrefix("public.") || $0.identifier.hasPrefix("com.apple.")) }.map {
                    Finding(rule: "type-squatting", severity: .notice, subject: "\(app.name): \($0.identifier)",
                            detail: $0.description ?? "", appPath: app.path)
                }
            })

        add("conflicting-export", "Type identifiers exported by more than one app", .info,
            "When several apps export the same identifier, whichever was registered first wins, and file kinds can change after an install.",
            s.contentTypes.compactMap { t in
                let names = Set(t.declaredBy.map(name))
                guard names.count > 1 else { return nil }
                return Finding(rule: "conflicting-export", severity: .info, subject: t.identifier,
                               detail: names.sorted().joined(separator: ", "), appPath: t.declaredBy.first)
            })

        add("dangling-override", "Default-app choices pointing to missing apps", .notice,
            "These choices from System Settings or Finder's Get Info refer to bundle IDs that no longer resolve to an installed app.",
            s.overrides.filter { $0.resolvedPath == nil }.map {
                Finding(rule: "dangling-override", severity: .notice, subject: "\($0.kind.rawValue): \($0.target)",
                        detail: "\($0.bundleID) (\($0.role))", appPath: nil)
            })

        add("privileged-helper", "Apps that bundle privileged helpers or system extensions", .info,
            "Helpers in Contents/Library/LaunchServices or LaunchDaemons run as root once approved. System extensions run as drivers, network filters or endpoint security clients.",
            apps.filter { $0.exists && $0.vendor == .thirdParty && (!$0.privilegedHelpers.isEmpty || !$0.systemExtensions.isEmpty) }.map {
                Finding(rule: "privileged-helper", severity: .info, subject: $0.name,
                        detail: ($0.privilegedHelpers + $0.systemExtensions).map { URL(fileURLWithPath: $0).lastPathComponent }.joined(separator: ", "),
                        appPath: $0.path)
            })

        add("login-items", "Apps that bundle login items or launch agents", .info,
            "Embedded login items and agents can start at login. System Settings lists them by name only, without the app that installed them.",
            apps.filter { $0.exists && $0.vendor == .thirdParty && !$0.loginItems.isEmpty }.map {
                Finding(rule: "login-items", severity: .info, subject: $0.name,
                        detail: $0.loginItems.map { URL(fileURLWithPath: $0).lastPathComponent }.joined(separator: ", "), appPath: $0.path)
            })

        add("disabled-extension", "App extensions turned off", .info,
            "These extensions are disabled through pluginkit or System Settings.",
            s.extensions.filter { $0.election == .disabled }.map {
                Finding(rule: "disabled-extension", severity: .info, subject: $0.name,
                        detail: "\($0.point) in \($0.parentName ?? "?")", appPath: $0.parentPath)
            })

        add("rosetta", "Intel-only apps", .info,
            "These apps need Rosetta 2 on Apple silicon.",
            apps.filter { $0.exists && $0.needsRosetta }.map {
                Finding(rule: "rosetta", severity: .info, subject: $0.name, detail: $0.archs.joined(separator: ", "), appPath: $0.path)
            })

        add("no-hardened-runtime", "Third-party apps without the hardened runtime", .info,
            "Without the hardened runtime, other code can be injected into the app (for example through DYLD environment variables).",
            apps.filter { $0.exists && $0.vendor == .thirdParty && $0.signature.kind.isTrusted && !$0.signature.hardenedRuntime && !$0.signature.sandboxed && $0.location != .developer }.map {
                Finding(rule: "no-hardened-runtime", severity: .info, subject: $0.name, detail: $0.signature.kind.rawValue, appPath: $0.path)
            })

        add("orphaned-launch-item", "Launch agents and daemons whose program is gone", .warning,
            "launchd tries to start these at every login or boot and fails, because the program they point to was deleted. System Settings may still list them.",
            s.launchItems.filter(\.isOrphaned).map {
                Finding(rule: "orphaned-launch-item", severity: .warning, subject: $0.label,
                        detail: "\($0.scope.rawValue): \($0.program ?? "?")", appPath: nil)
            })

        add("untrusted-launch-item", "Launch items running unsigned or ad-hoc programs", .warning,
            "These start automatically, but their program is not signed by Apple, the App Store or a Developer ID.",
            s.launchItems.filter { $0.programExists && $0.vendor == .thirdParty && !$0.signature.kind.isTrusted }.map {
                Finding(rule: "untrusted-launch-item", severity: .warning, subject: $0.label,
                        detail: "\($0.signature.kind.rawValue): \($0.program ?? "")", appPath: $0.ownerApp)
            })

        add("root-daemons", "Third-party daemons running as root", .info,
            "Daemons in /Library/LaunchDaemons run as root for every user. System Settings shows only a name for them.",
            s.launchItems.filter { $0.scope == .daemon && $0.vendor == .thirdParty && $0.programExists }.map {
                Finding(rule: "root-daemons", severity: .info, subject: $0.label,
                        detail: ($0.program ?? "") + ($0.signature.teamID.map { " (team \($0))" } ?? ""), appPath: $0.ownerApp)
            })

        add("btm-missing", "Background items allowed for programs that are gone", .notice,
            "The background task database still records these items as allowed, but nothing is at their path.",
            s.btm.filter { !$0.isGroup && $0.targetPath.map { !FileManager.default.fileExists(atPath: $0) } ?? false }.map {
                Finding(rule: "btm-missing", severity: .notice, subject: $0.name,
                        detail: "\($0.type): \($0.targetPath ?? "")", appPath: nil)
            })

        let leftoverGroups = Dictionary(grouping: s.leftovers, by: \.identifier)
        add("leftovers", "Files left behind by removed apps", .info,
            "Containers, caches, preferences and support files in ~/Library whose app is no longer installed. Review them in Cleanup › Orphaned App Data.",
            leftoverGroups.map { id, items in
                let size = items.compactMap(\.sizeBytes).reduce(0, +)
                return Finding(rule: "leftovers", severity: .info, subject: id,
                               detail: items.map(\.location).sorted().joined(separator: ", ")
                                   + (size > 0 ? " — " + ByteCountFormatter.string(fromByteCount: size, countStyle: .file) : ""),
                               appPath: nil)
            })

        add("trusted-root", "Certificates you or an admin marked as trusted", .warning,
            "These certificates were trusted by hand, outside the system root store. A trusted root can sign certificates for any website, which is how traffic inspection proxies work. Development CAs are common; unknown ones are not.",
            s.certificates.map {
                Finding(rule: "trusted-root", severity: .warning, subject: $0.subject,
                        detail: "\($0.domain) trust: \($0.trustSummary)" + ($0.expired ? " (expired)" : ""), appPath: nil)
            })

        add("system-plugins", "Third-party plug-ins loaded by system processes", .notice,
            "These are loaded into macOS processes such as the audio server, Spotlight, the login window or every app with text input, so they run with that process's access. System Settings does not list them.",
            s.plugins.filter { $0.vendor == .thirdParty && $0.kind.runsInSystemProcess }.map {
                Finding(rule: "system-plugins", severity: .notice, subject: $0.name,
                        detail: "\($0.kind.rawValue) in \($0.kind.host) — \($0.signature.kind.rawValue)", appPath: nil)
            })

        add("untrusted-plugin", "Unsigned or ad-hoc plug-ins", .warning,
            "Plug-ins that are not signed by Apple or a Developer ID. Anything could have modified them.",
            s.plugins.filter { $0.kind != .font && $0.vendor == .thirdParty && !$0.signature.kind.isTrusted }.map {
                Finding(rule: "untrusted-plugin", severity: .warning, subject: $0.name,
                        detail: "\($0.kind.rawValue), \($0.signature.kind.rawValue): \($0.path)", appPath: nil)
            })

        add("legacy-autorun", "Commands that run from cron, hooks or Folder Actions", .notice,
            "Older mechanisms that still run commands automatically, and that neither System Settings nor the background task database shows.",
            s.config.filter { [.cron, .periodic, .loginHook, .logoutHook, .folderAction, .emond].contains($0.category) && $0.noteworthy }.map {
                Finding(rule: "legacy-autorun", severity: .notice, subject: $0.name, detail: "\($0.category.rawValue): \($0.detail)", appPath: nil)
            })

        add("network-overrides", "Hosts, DNS and proxy overrides", .notice,
            "Entries that change where names resolve or where traffic goes. Developer setups add these on purpose; adware and some VPNs add them too.",
            s.config.filter { [.hosts, .resolver, .proxy].contains($0.category) }.map {
                Finding(rule: "network-overrides", severity: .notice, subject: $0.name, detail: "\($0.category.rawValue) \($0.detail)", appPath: nil)
            })

        add("managed", "Configuration profiles and management", .info,
            "Profiles and managed preferences can enforce settings, install certificates and restrict the Mac.",
            s.config.filter { $0.category.isManagement && $0.noteworthy }.map {
                Finding(rule: "managed", severity: .info, subject: $0.name, detail: "\($0.category.rawValue): \($0.detail)", appPath: nil)
            })

        add("removed-packages", "Installer receipts for software that is gone", .info,
            "The installer database still lists these packages, but the apps, bundles and tools they installed are no longer on disk. Leftover files from the same package may remain.",
            s.packages.filter { !$0.isApple && $0.status == .removed }.map {
                Finding(rule: "removed-packages", severity: .info, subject: $0.id,
                        detail: "\($0.missing.count) item\($0.missing.count == 1 ? "" : "s") gone, e.g. \($0.missing[0])", appPath: nil)
            })

        return out.sorted { ($0.severity, $0.findings.count) > ($1.severity, $1.findings.count) }
    }

    static func isDownloadsLike(_ path: String) -> Bool {
        let home = NSHomeDirectory()
        return path.hasPrefix(home + "/Downloads/") || path.hasPrefix(home + "/Desktop/")
    }
}
