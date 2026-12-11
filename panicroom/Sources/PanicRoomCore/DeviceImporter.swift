import Foundation

public struct DeviceInfo: Identifiable, Hashable, Sendable {
    public var id: String { udid }
    public var udid: String
    public var name: String
    public var productType: String?
    public var productVersion: String?
    public var buildVersion: String?
    public var isNetwork: Bool
    public var error: String?

    public init(udid: String, name: String, productType: String? = nil, productVersion: String? = nil,
                buildVersion: String? = nil, isNetwork: Bool, error: String? = nil) {
        self.udid = udid
        self.name = name
        self.productType = productType
        self.productVersion = productVersion
        self.buildVersion = buildVersion
        self.isNetwork = isNetwork
        self.error = error
    }

    public var displayName: String {
        var s = name
        if let p = productType { s += ", \(Knowledge.deviceName(p))" }
        if let v = productVersion { s += ", iOS \(v)" }
        return s
    }
}

public enum DeviceImportError: Error, LocalizedError {
    case toolMissing
    case failed(String)

    public var errorDescription: String? {
        switch self {
        case .toolMissing:
            return "libimobiledevice is not installed. Install it with `brew install libimobiledevice` and reconnect the device."
        case .failed(let m):
            return m
        }
    }
}

/// Copies crash logs off a connected, unlocked and trusted iOS device using libimobiledevice.
public enum DeviceImporter {
    public static var isAvailable: Bool { Shell.which("idevicecrashreport") != nil && Shell.which("idevice_id") != nil }

    /// Logs synced by Finder/iTunes, if present.
    public static var finderSyncedLogsPath: String? {
        let p = (NSHomeDirectory() as NSString).appendingPathComponent("Library/Logs/CrashReporter/MobileDevice")
        return FileManager.default.fileExists(atPath: p) ? p : nil
    }

    public static var devicesDirectory: URL {
        let d = ReportStore.defaultDirectory.appendingPathComponent("Devices", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    public static func listDevices() -> [DeviceInfo] {
        guard let idevice_id = Shell.which("idevice_id") else { return [] }
        var out: [DeviceInfo] = []
        var seen = Set<String>()
        for (flag, network) in [("-l", false), ("-n", true)] {
            guard let r = try? Shell.run(idevice_id, [flag], timeout: 10) else { continue }
            for line in r.stdout.split(separator: "\n") {
                let udid = line.trimmingCharacters(in: .whitespaces).components(separatedBy: " ").first ?? ""
                guard !udid.isEmpty, seen.insert(udid).inserted else { continue }
                out.append(info(udid: udid, network: network))
            }
        }
        return out
    }

    static func info(udid: String, network: Bool) -> DeviceInfo {
        var d = DeviceInfo(udid: udid, name: udid, isNetwork: network)
        guard let ideviceinfo = Shell.which("ideviceinfo") else { return d }
        var args = ["-u", udid]
        if network { args.append("-n") }
        guard let r = try? Shell.run(ideviceinfo, args, timeout: 15) else { return d }
        if r.status != 0 {
            d.error = friendly(r.stderr + r.stdout)
            return d
        }
        for line in r.stdout.split(separator: "\n") {
            let parts = line.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2 else { continue }
            switch parts[0] {
            case "DeviceName": d.name = parts[1]
            case "ProductType": d.productType = parts[1]
            case "ProductVersion": d.productVersion = parts[1]
            case "BuildVersion": d.buildVersion = parts[1]
            default: break
            }
        }
        return d
    }

    public static func destination(for d: DeviceInfo) -> URL {
        let safe = d.name.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) || $0 == "-" || $0 == "_" ? String($0) : "_" }.joined()
        let dir = devicesDirectory.appendingPathComponent("\(safe)-\(d.udid.prefix(8))", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Copies (without deleting from the device) every crash report into `dest`.
    /// Returns the number of files copied.
    public static func copyLogs(from d: DeviceInfo, to dest: URL, filter: String? = nil,
                                onLine: @escaping @Sendable (String) -> Void) async throws -> Int {
        guard let tool = Shell.which("idevicecrashreport") else { throw DeviceImportError.toolMissing }
        var args = ["-k", "-u", d.udid]
        if d.isNetwork { args.append("-n") }
        if let filter, !filter.isEmpty { args += ["-f", filter] }
        args.append(dest.path)
        let count = LockedBox(0)
        let transcript = LockedBox([String]())
        let status = try await Shell.stream(tool, args) { line in
            if line.hasPrefix("Copy:") || line.hasPrefix("Link:") { count.mutate { $0 += 1 } }
            transcript.mutate { $0.append(line) }
            onLine(line)
        }
        if status != 0 {
            throw DeviceImportError.failed(friendly(transcript.value.suffix(8).joined(separator: "\n")))
        }
        return count.value
    }

    static func friendly(_ msg: String) -> String {
        let m = msg.lowercased()
        if m.contains("pairing dialog") || m.contains("pairing_dialog") {
            return "Tap “Trust” on the device and enter the passcode, then try again."
        }
        if m.contains("passwordprotected") || m.contains("password protected") || m.contains("-17") {
            return "The device is locked. Unlock it and try again."
        }
        if m.contains("invalid hostid") || m.contains("not paired") || m.contains("-18") || m.contains("pairing") {
            return "The device is not paired with this Mac. Unlock it, connect via USB and accept the Trust prompt (or run `idevicepair pair`)."
        }
        if m.contains("no device found") || m.contains("device not found") {
            return "No device found. Connect the device via USB and unlock it."
        }
        return msg.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
