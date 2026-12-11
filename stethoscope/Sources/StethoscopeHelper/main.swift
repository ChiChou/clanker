import Foundation
import Security
import StethoscopeShared

final class Helper: NSObject, StethoscopeHelperProtocol {
    func version(reply: @escaping (String) -> Void) {
        reply(HelperConstants.version)
    }

    func dumpBackgroundTasks(reply: @escaping (String?, String?) -> Void) {
        let (status, out, err) = run("/usr/bin/sfltool", ["dumpbtm"])
        status == 0 ? reply(out, nil) : reply(nil, err.isEmpty ? "sfltool exited with \(status)" : err)
    }

    func removeOrphanedLaunchItem(_ plistPath: String, reply: @escaping (String?, String?) -> Void) {
        let allowedDirs = ["/Library/LaunchAgents", "/Library/LaunchDaemons"]
        let url = URL(fileURLWithPath: plistPath).standardizedFileURL
        let dir = url.deletingLastPathComponent().path
        guard allowedDirs.contains(dir), url.pathExtension == "plist",
              url.resolvingSymlinksInPath().path == url.path else {
            return reply(nil, "Only plists directly inside /Library/LaunchAgents or /Library/LaunchDaemons can be removed.")
        }
        var st = stat()
        guard lstat(url.path, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else {
            return reply(nil, "Not a regular file.")
        }
        guard let plist = LaunchPlist.read(url.path) else {
            return reply(nil, "The plist could not be read.")
        }
        if let program = LaunchPlist.program(plist), FileManager.default.fileExists(atPath: program) {
            return reply(nil, "Its program still exists at \(program), so it is not orphaned.")
        }
        if dir == "/Library/LaunchDaemons" {
            _ = run("/bin/launchctl", ["bootout", "system", url.path])
        }
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let backupDir = URL(fileURLWithPath: HelperConstants.backupRoot).appendingPathComponent(stamp)
        do {
            try FileManager.default.createDirectory(at: backupDir, withIntermediateDirectories: true)
            let dest = backupDir.appendingPathComponent(url.lastPathComponent)
            try FileManager.default.moveItem(at: url, to: dest)
            reply(dest.path, nil)
        } catch {
            reply(nil, error.localizedDescription)
        }
    }

    private func run(_ path: String, _ args: [String]) -> (Int32, String, String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        let out = Pipe(), err = Pipe()
        p.standardOutput = out
        p.standardError = err
        do { try p.run() } catch { return (-1, "", error.localizedDescription) }
        let o = out.fileHandleForReading.readDataToEndOfFile()
        let e = err.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, String(decoding: o, as: UTF8.self), String(decoding: e, as: UTF8.self))
    }
}

/// Clients must be the Stethoscope app. With a Developer ID build the requirement pins the team;
/// an ad-hoc development build can only pin the identifier.
func clientRequirement() -> String {
    var code: SecCode?
    var team: String?
    if SecCodeCopySelf([], &code) == errSecSuccess, let code {
        var staticCode: SecStaticCode?
        if SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode {
            var info: CFDictionary?
            SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &info)
            team = (info as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] as? String
        }
    }
    if let team {
        return "anchor apple generic and certificate leaf[subject.OU] = \"\(team)\" and identifier \"\(HelperConstants.appIdentifier)\""
    }
    return "identifier \"\(HelperConstants.appIdentifier)\""
}

final class Listener: NSObject, NSXPCListenerDelegate {
    let requirement = clientRequirement()

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        connection.setCodeSigningRequirement(requirement)
        connection.exportedInterface = NSXPCInterface(with: StethoscopeHelperProtocol.self)
        connection.exportedObject = Helper()
        connection.resume()
        return true
    }
}

let delegate = Listener()
let listener = NSXPCListener(machServiceName: HelperConstants.machService)
listener.delegate = delegate
listener.resume()
dispatchMain()
