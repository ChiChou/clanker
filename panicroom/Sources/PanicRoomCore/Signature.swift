import Foundation
import CryptoKit

public enum Signature {
    /// Images whose leading frames are plumbing (raising, aborting, trapping) rather than the cause.
    static let boilerplateImages: Set<String> = [
        "libsystem_kernel.dylib", "libsystem_pthread.dylib", "libsystem_c.dylib", "libc++abi.dylib",
        "libc++abi.1.dylib", "libobjc.A.dylib", "libdyld.dylib", "libsystem_platform.dylib", "libsystem_malloc.dylib",
        "libdispatch.dylib", "libsystem_trace.dylib",
    ]
    static let boilerplateSymbols: [String] = [
        "__exceptionPreprocess", "objc_exception_throw", "-[NSException raise", "+[NSException raise",
        "_assertionFailure", "_fatalErrorMessage", "swift_unexpectedError", "abort", "__abort_message",
        "demangling_terminate_handler", "_objc_terminate", "std::__terminate", "__cxa_throw", "__cxa_rethrow",
        "_CFThrowFormattedException", "__CFRunLoop", "CFRunLoopRun", "_dispatch_", "mach_msg",
        "-[NSAssertionHandler handleFailure", "os_crash", "_os_crash", "__NSArrayM", "swift_runtime",
    ]

    /// SIGKILL terminations triggered by the system on behalf of a policy; the stack is irrelevant.
    public static let policyNamespaces: Set<String> = [
        "RUNNINGBOARD", "CAROUSEL", "FRONTBOARD", "SPRINGBOARD", "WATCHDOG", "BACKBOARD", "JETSAM", "MEMORYSTATUS",
        "PORT_SPACE", "THERMAL", "ASSERTIOND",
    ]

    public static func hash(_ key: String) -> String {
        SHA256.hash(data: Data(key.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    public static func normalizeMessage(_ s: String) -> String {
        var t = s
        for (pattern, rep) in [
            (#"0x[0-9a-fA-F]+"#, "0x…"),
            (#"\b[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}\b"#, "<uuid>"),
            (#"\b\d{3,}\b"#, "N"),
        ] {
            t = t.replacingOccurrences(of: pattern, with: rep, options: .regularExpression)
        }
        return String(t.prefix(160))
    }

    /// Picks the frames that identify a crash: skip leading plumbing, then prefer the first frame in app code.
    public static func meaningfulFrames(_ frames: [Frame], count: Int = 3) -> [Frame] {
        guard !frames.isEmpty else { return [] }
        var start = 0
        while start < frames.count - 1 && isBoilerplate(frames[start]) { start += 1 }
        let rest = Array(frames[start...])
        if let appIdx = rest.prefix(12).firstIndex(where: { $0.isAppCode }) {
            return Array(rest[appIdx...].prefix(count))
        }
        return Array(rest.prefix(count))
    }

    static func isBoilerplate(_ f: Frame) -> Bool {
        if boilerplateImages.contains(f.imageName) { return true }
        guard let s = f.symbol else { return false }
        return boilerplateSymbols.contains(where: { s.hasPrefix($0) })
    }

    public struct Result {
        public var id: String
        public var title: String
        public var frames: [String]
    }

    public static func forCrash(_ r: Report, stack: [Frame]) -> Result {
        let exc = [r.exceptionType, r.signal].compactMap { $0 }.joined(separator: "/")
        if r.signal == "SIGKILL", let ns = r.terminationNamespace, policyNamespaces.contains(ns) {
            let code = r.terminationCodeHex ?? "?"
            let desc = Knowledge.terminationDescription(namespace: ns, code: r.terminationCode)?.short ?? r.terminationReason ?? "killed"
            return Result(id: hash("kill|\(r.process)|\(ns)|\(code)"),
                          title: "\(ns) \(code): \(desc)", frames: [])
        }
        let frames = meaningfulFrames(stack)
        let tokens = frames.map(\.signatureToken)
        var key = "\(r.kind.rawValue)|\(r.process)|\(exc)|\(r.exceptionSubtype.map(normalizeMessage) ?? "")"
        if r.kind == .userFault, let msg = r.exceptionMessage { key += "|\(normalizeMessage(msg))" }
        if tokens.isEmpty, let msg = r.exceptionMessage { key += "|\(normalizeMessage(msg))" }
        key += "|" + tokens.joined(separator: ">")
        let top = frames.first.map { f in f.symbol.map { Frame.normalize($0) } ?? "\(f.imageName) + \(f.imageOffset)" }
        let excTitle = r.exceptionType.map { t in r.signal.map { "\(t) (\($0))" } ?? t } ?? r.signal ?? "Crash"
        var title = excTitle
        if r.kind == .userFault, let msg = r.exceptionMessage { title = "Fault: \(msg)" }
        else if let top { title += " in \(top)" }
        else if let m = r.exceptionMessage { title += ": \(m)" }
        return Result(id: hash(key), title: String(title.prefix(200)), frames: tokens)
    }
}
