import Foundation

public struct Explanation: Sendable {
    public var short: String
    public var detail: String
}

/// Domain knowledge about Apple crash report fields.
public enum Knowledge {
    public static func terminationDescription(namespace: String?, code: UInt64?) -> Explanation? {
        guard let code else { return nil }
        switch code {
        case 0x8badf00d:
            return .init(short: "Watchdog timeout (ate bad food)",
                         detail: "The system watchdog killed the app because a scene lifecycle event (launch, resume, suspend) or the main thread took too long. Look for synchronous I/O, networking, locks or heavy work on the main thread.")
        case 0xdead10cc:
            return .init(short: "Held a file lock or SQLite database while suspending (dead lock)",
                         detail: "The process was suspended while holding a file lock or an open SQLite transaction in a shared App Group container. Release locks/close transactions before suspension, or wrap work in a background task assertion.")
        case 0xc00010ff:
            return .init(short: "Killed due to thermal event (cool off)",
                         detail: "The system terminated the process because the device was overheating. Usually environmental, but sustained high CPU/GPU use contributes.")
        case 0xbaadca11:
            return .init(short: "Failed to report a CallKit call for a PushKit notification (bad call)",
                         detail: "Apps receiving VoIP pushes must report a new incoming call to CallKit immediately.")
        case 0xbad22222:
            return .init(short: "VoIP app resumed too frequently",
                         detail: "The system terminated a VoIP app that was being resumed too often.")
        case 0xc51bad01:
            return .init(short: "Excessive background CPU on watchOS",
                         detail: "watchOS (Carousel) terminated the app because it used too much CPU time while running in the background. Reduce background work, especially during background refresh or workout sessions.")
        case 0xc51bad02:
            return .init(short: "watchOS background task did not finish in time",
                         detail: "watchOS terminated the app because it failed to complete a background task (e.g. a WKRefreshBackgroundTask or snapshot) within the allotted time. Call setTaskCompletedWithSnapshot promptly.")
        case 0xc51bad03:
            return .init(short: "watchOS background task timed out while the system was busy",
                         detail: "The app did not finish its background task in time and the system was under load.")
        case 0xdeadfa11:
            return .init(short: "Force quit by the user (dead fall)",
                         detail: "The user force-quit the app (e.g. holding the power button). Not a bug unless the app was hung beforehand.")
        case 0x2bad45ec:
            return .init(short: "Security violation",
                         detail: "The system terminated the process due to a security violation, such as an invalid code signature.")
        case 0xbaaaaaad:
            return .init(short: "Stackshot (not a crash)",
                         detail: "This log is a stackshot of the whole system, not an app crash.")
        case 0x7a6b7a6b:
            return .init(short: "Killed for excessive memory", detail: "Killed by memorystatus for memory usage.")
        default:
            break
        }
        switch namespace {
        case "LIBSYSTEM" where code == 5:
            return .init(short: "Application triggered fault",
                         detail: "A simulated crash (user fault) captured for diagnostics; the process was not necessarily terminated. Often emitted by os_fault/ABC reporting from system frameworks.")
        case "SIGNAL":
            let names: [UInt64: String] = [4: "SIGILL", 5: "SIGTRAP", 6: "SIGABRT", 9: "SIGKILL", 10: "SIGBUS", 11: "SIGSEGV", 15: "SIGTERM"]
            return .init(short: "Signal \(code)\(names[code].map { " (\($0))" } ?? "")", detail: "The process terminated due to a signal.")
        case "CODESIGNING":
            return .init(short: "Code signature invalid", detail: "The process was killed due to a code signing violation.")
        case "RUNNINGBOARD":
            return .init(short: "Terminated by RunningBoard", detail: "RunningBoard manages process lifecycles; the code identifies the policy.")
        default:
            return nil
        }
    }

    public static func exceptionExplanation(_ r: Report) -> Explanation? {
        let et = r.exceptionType ?? ""
        let sub = r.exceptionSubtype ?? ""
        switch (et, r.signal ?? "") {
        case ("EXC_BAD_ACCESS", _):
            if sub.contains("KERN_INVALID_ADDRESS"), let addr = firstMatch(#"at (0x[0-9a-fA-F]+)"#, in: sub), let v = parseHexOrInt(addr) {
                if v < 0x10000 {
                    return .init(short: "Null pointer dereference",
                                 detail: "Access to address \(addr), close to zero: typically a nil/NULL pointer with a field offset. Check optional handling and unowned/unsafe references.")
                }
                return .init(short: "Invalid memory access",
                             detail: "Access to unmapped address \(addr). Common causes: use-after-free (zombie objects), dangling unsafe pointers, data races, or stack overflow.")
            }
            if sub.contains("KERN_PROTECTION_FAILURE") {
                return .init(short: "Memory protection failure",
                             detail: "Write to read-only memory or execution of non-executable memory. Can indicate memory corruption or a stack guard hit (stack overflow).")
            }
            return .init(short: "Bad memory access", detail: "The process accessed memory it should not have. Enable Address Sanitizer / Zombies to reproduce.")
        case ("EXC_BREAKPOINT", _), (_, "SIGTRAP"):
            return .init(short: "Trap: Swift runtime error or assertion",
                         detail: "A deliberate trap. In Swift this usually means force-unwrapping nil, an out-of-range index, integer overflow, a failed `as!` cast, fatalError(), or preconditionFailure(). The top app frame is the failing line.")
        case ("EXC_CRASH", "SIGABRT"):
            if let m = r.exceptionMessage, m.contains("Exception") {
                return .init(short: "Uncaught Objective-C exception", detail: "\(m). The Last Exception Backtrace shows where it was raised.")
            }
            return .init(short: "Abort", detail: "The process called abort(), typically from an uncaught C++/ObjC exception, a failed assertion, or a framework detecting an inconsistency.")
        case ("EXC_CRASH", "SIGKILL"):
            return .init(short: "Killed by the system", detail: "The operating system killed the process. The termination reason explains which policy fired; the backtrace is usually not the cause.")
        case ("EXC_GUARD", _):
            if sub == "GUARD_TYPE_USER" {
                return .init(short: "User fault (simulated crash)", detail: "Not a real crash: a framework captured a diagnostic snapshot of an unexpected condition.")
            }
            return .init(short: "Guarded resource violation", detail: "The process misused a guarded resource such as a guarded file descriptor or mach port (\(sub)).")
        case ("EXC_RESOURCE", _):
            return .init(short: "Resource limit exceeded", detail: "The process exceeded a CPU, memory, wakeups, or I/O limit (\(sub)).")
        case ("EXC_BAD_INSTRUCTION", _), (_, "SIGILL"):
            return .init(short: "Illegal instruction", detail: "Often a Swift runtime trap on older toolchains or corrupted code.")
        case (_, "SIGSEGV"), (_, "SIGBUS"):
            return .init(short: "Segmentation fault", detail: "Invalid memory access.")
        default:
            return nil
        }
    }

    public static let jetsamReasons: [String: String] = [
        "per-process-limit": "The process exceeded its own memory limit (footprint). Reduce peak memory: image decoding, caches, large buffers.",
        "vm-pageshortage": "The system ran short of free pages and killed background processes to recover memory.",
        "vnode-limit": "Too many open files system-wide.",
        "highwater": "A background process exceeded its high-water mark while the system was under memory pressure.",
        "fc-thrashing": "File cache thrashing.",
        "jettisoned": "The process was jettisoned to free memory.",
        "idle-exit": "An idle-exit capable daemon was reclaimed.",
        "zone-map-exhaustion": "Kernel zone map exhausted, likely a kernel memory leak.",
        "memorystatus-available": "Available memory dropped below the critical threshold.",
    ]

    public static func deviceName(_ code: String) -> String {
        let map: [String: String] = [
            "iPhone14,2": "iPhone 13 Pro", "iPhone14,3": "iPhone 13 Pro Max", "iPhone14,4": "iPhone 13 mini", "iPhone14,5": "iPhone 13",
            "iPhone14,6": "iPhone SE (3rd gen)", "iPhone14,7": "iPhone 14", "iPhone14,8": "iPhone 14 Plus",
            "iPhone15,2": "iPhone 14 Pro", "iPhone15,3": "iPhone 14 Pro Max", "iPhone15,4": "iPhone 15", "iPhone15,5": "iPhone 15 Plus",
            "iPhone16,1": "iPhone 15 Pro", "iPhone16,2": "iPhone 15 Pro Max", "iPhone17,1": "iPhone 16 Pro", "iPhone17,2": "iPhone 16 Pro Max",
            "iPhone17,3": "iPhone 16", "iPhone17,4": "iPhone 16 Plus", "iPhone17,5": "iPhone 16e",
            "iPhone18,1": "iPhone 17 Pro", "iPhone18,2": "iPhone 17 Pro Max", "iPhone18,3": "iPhone 17", "iPhone18,4": "iPhone Air",
        ]
        if let n = map[code] { return n }
        if code.hasPrefix("Watch") { return "Apple Watch" }
        if code.hasPrefix("iPad") { return "iPad" }
        if code.hasPrefix("A") && code.count == 5 { return "Accessory" }
        return code
    }
}
