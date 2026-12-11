import Foundation

public enum Shell {
    static let extraPaths = ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin"]

    /// Resolves a command-line tool, including Homebrew locations that GUI apps do not have on PATH.
    public static func which(_ tool: String) -> String? {
        let env = ProcessInfo.processInfo.environment["PATH"]?.split(separator: ":").map(String.init) ?? []
        for dir in extraPaths + env {
            let p = (dir as NSString).appendingPathComponent(tool)
            if FileManager.default.isExecutableFile(atPath: p) { return p }
        }
        return nil
    }

    public struct Output: Sendable {
        public var status: Int32
        public var stdout: String
        public var stderr: String
    }

    /// Runs a tool synchronously and captures its output.
    @discardableResult
    public static func run(_ exe: String, _ args: [String], timeout: TimeInterval = 120) throws -> Output {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        let out = Pipe(), err = Pipe()
        p.standardOutput = out
        p.standardError = err
        p.standardInput = FileHandle.nullDevice
        try p.run()
        // Drain pipes concurrently so large outputs do not deadlock.
        let outBox = LockedBox(Data()), errBox = LockedBox(Data())
        let g = DispatchGroup()
        g.enter(); DispatchQueue.global().async { outBox.mutate { $0 = out.fileHandleForReading.readDataToEndOfFile() }; g.leave() }
        g.enter(); DispatchQueue.global().async { errBox.mutate { $0 = err.fileHandleForReading.readDataToEndOfFile() }; g.leave() }
        if g.wait(timeout: .now() + timeout) == .timedOut { p.terminate() }
        p.waitUntilExit()
        return Output(status: p.terminationStatus, stdout: String(decoding: outBox.value, as: UTF8.self),
                      stderr: String(decoding: errBox.value, as: UTF8.self))
    }

    /// Runs a tool, delivering each output line (stdout and stderr) as it arrives.
    public static func stream(_ exe: String, _ args: [String], onLine: @escaping @Sendable (String) -> Void) async throws -> Int32 {
        try await withCheckedThrowingContinuation { cont in
            let p = Process()
            p.executableURL = URL(fileURLWithPath: exe)
            p.arguments = args
            let pipe = Pipe()
            p.standardOutput = pipe
            p.standardError = pipe
            p.standardInput = FileHandle.nullDevice
            let buffer = LockedBox(Data())
            pipe.fileHandleForReading.readabilityHandler = { h in
                let d = h.availableData
                if d.isEmpty { return }
                let lines: [String] = buffer.mutate { buf in
                    buf.append(d)
                    var out: [String] = []
                    while let nl = buf.firstIndex(of: 0x0A) {
                        out.append(String(decoding: buf[buf.startIndex..<nl], as: UTF8.self))
                        buf.removeSubrange(buf.startIndex...nl)
                    }
                    return out
                }
                lines.forEach(onLine)
            }
            p.terminationHandler = { proc in
                pipe.fileHandleForReading.readabilityHandler = nil
                let rest = pipe.fileHandleForReading.readDataToEndOfFile()
                let tail = buffer.mutate { b -> Data in b.append(rest); return b }
                String(decoding: tail, as: UTF8.self).split(separator: "\n").forEach { onLine(String($0)) }
                cont.resume(returning: proc.terminationStatus)
            }
            do { try p.run() } catch { cont.resume(throwing: error) }
        }
    }
}
