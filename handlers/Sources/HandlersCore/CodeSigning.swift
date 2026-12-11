import Foundation
import Security

public enum CodeSigning {
    private static let requirements: [(SignatureKind, String)] = [
        (.applePlatform, "anchor apple"),
        (.appStore, "anchor apple generic and certificate leaf[field.1.2.840.113635.100.6.1.9] exists"),
        (.developerID, "anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] exists and certificate leaf[field.1.2.840.113635.100.6.1.13] exists"),
        (.development, "anchor apple generic"),
    ]

    private static let compiled: [(SignatureKind, SecRequirement)] = requirements.compactMap { kind, text in
        var req: SecRequirement?
        guard SecRequirementCreateWithString(text as CFString, [], &req) == errSecSuccess, let req else { return nil }
        return (kind, req)
    }

    public static func inspect(_ url: URL) -> SignatureInfo {
        var staticCode: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &staticCode) == errSecSuccess, let code = staticCode else {
            return .missing
        }
        var infoRef: CFDictionary?
        let flags = SecCSFlags(rawValue: kSecCSSigningInformation | kSecCSRequirementInformation)
        SecCodeCopySigningInformation(code, flags, &infoRef)
        let info = (infoRef as? [String: Any]) ?? [:]

        let signingID = info[kSecCodeInfoIdentifier as String] as? String
        let codeFlags = (info[kSecCodeInfoFlags as String] as? NSNumber)?.uint32Value ?? 0
        let teamID = info[kSecCodeInfoTeamIdentifier as String] as? String
        let certs = (info[kSecCodeInfoCertificates as String] as? [SecCertificate]) ?? []
        let authorities = certs.compactMap { SecCertificateCopySubjectSummary($0) as String? }
        let entitlements = (info[kSecCodeInfoEntitlementsDict as String] as? [String: Any]) ?? [:]

        var kind: SignatureKind
        if signingID == nil {
            kind = .unsigned
        } else if certs.isEmpty || codeFlags & 0x2 != 0 {
            kind = .adHoc
        } else {
            kind = .invalid
            let basic = SecCSFlags(rawValue: kSecCSDoNotValidateExecutable | kSecCSDoNotValidateResources)
            for (k, req) in compiled where SecStaticCodeCheckValidity(code, basic, req) == errSecSuccess {
                kind = k
                break
            }
        }

        let stapled = FileManager.default.fileExists(atPath: url.appendingPathComponent("Contents/CodeResources").path)
        return SignatureInfo(
            kind: kind,
            teamID: teamID,
            authorities: authorities,
            signingID: signingID,
            hardenedRuntime: codeFlags & 0x10000 != 0,
            sandboxed: (entitlements["com.apple.security.app-sandbox"] as? Bool) == true,
            stapledTicket: stapled,
            entitlementKeys: entitlements.keys.sorted())
    }

    /// Full assessment (resources and nested code), as `codesign --verify --deep` would do.
    /// Slow, so it is only run on demand for a single bundle.
    public static func deepVerify(_ url: URL) -> (ok: Bool, message: String) {
        var staticCode: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &staticCode) == errSecSuccess, let code = staticCode else {
            return (false, "Not a code bundle")
        }
        var err: Unmanaged<CFError>?
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate)
        let status = SecStaticCodeCheckValidityWithErrors(code, flags, nil, &err)
        if status == errSecSuccess { return (true, "Signature and sealed resources are valid") }
        let message = err?.takeRetainedValue().localizedDescription
            ?? (SecCopyErrorMessageString(status, nil) as String?) ?? "OSStatus \(status)"
        return (false, message)
    }

    public static func entitlementsXML(_ url: URL) -> String? {
        var staticCode: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &staticCode) == errSecSuccess, let code = staticCode else { return nil }
        var infoRef: CFDictionary?
        SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSRequirementInformation), &infoRef)
        guard let info = infoRef as? [String: Any],
              let dict = info[kSecCodeInfoEntitlementsDict as String] as? [String: Any],
              let data = try? PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0)
        else { return nil }
        return String(decoding: data, as: UTF8.self)
    }
}
