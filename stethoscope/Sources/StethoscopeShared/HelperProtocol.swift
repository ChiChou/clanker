import Foundation

public enum HelperConstants {
    public static let machService = "me.chichou.Stethoscope.helper"
    public static let plistName = "me.chichou.Stethoscope.helper.plist"
    public static let appIdentifier = "me.chichou.Stethoscope"
    public static let version = "1"
    public static let backupRoot = "/Library/Application Support/Stethoscope/Removed"
}

/// The privileged helper only does three narrow things, so a compromised client
/// can at most read the background task list or move orphaned launchd plists into a backup folder.
@objc public protocol StethoscopeHelperProtocol {
    func version(reply: @escaping (String) -> Void)
    /// Output of `sfltool dumpbtm`, run as root.
    func dumpBackgroundTasks(reply: @escaping (String?, String?) -> Void)
    /// Moves a plist from /Library/LaunchAgents or /Library/LaunchDaemons whose program no longer exists
    /// into a dated backup folder, after booting it out of launchd. Replies with the backup path or an error.
    func removeOrphanedLaunchItem(_ plistPath: String, reply: @escaping (String?, String?) -> Void)
}

public enum LaunchPlist {
    /// The program a launchd plist runs: `Program`, else the first of `ProgramArguments`.
    public static func program(_ plist: [String: Any]) -> String? {
        if let p = plist["Program"] as? String, !p.isEmpty { return p }
        if let args = plist["ProgramArguments"] as? [String], let first = args.first, !first.isEmpty { return first }
        return nil
    }

    public static func read(_ path: String) -> [String: Any]? {
        guard let data = FileManager.default.contents(atPath: path) else { return nil }
        return (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any]
    }
}
