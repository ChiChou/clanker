import XCTest
@testable import PanicRoomCore

final class ParserTests: XCTestCase {
    func ips(_ header: [String: Any], _ body: Any) -> Data {
        let h = try! JSONSerialization.data(withJSONObject: header)
        let b = try! JSONSerialization.data(withJSONObject: body)
        return h + Data("\n".utf8) + b
    }

    func crash(frames: [[String: Any]], termination: [String: Any]? = nil, signal: String = "SIGSEGV") -> Data {
        var body: [String: Any] = [
            "procName": "Demo",
            "captureTime": "2026-12-01 10:00:00.1234 +0100",
            "exception": ["type": signal == "SIGKILL" ? "EXC_CRASH" : "EXC_BAD_ACCESS", "signal": signal,
                          "subtype": "KERN_INVALID_ADDRESS at 0x0000000000000010"],
            "faultingThread": 0,
            "threads": [["triggered": true, "frames": frames]],
            "usedImages": [
                ["source": "P", "arch": "arm64", "base": 4_294_967_296, "size": 16384, "uuid": "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee",
                 "path": "/private/var/containers/Bundle/Application/X/Demo.app/Demo", "name": "Demo"],
                ["source": "P", "arch": "arm64e", "base": 6_000_000_000, "size": 16384, "uuid": "11111111-2222-3333-4444-555555555555",
                 "path": "/usr/lib/system/libsystem_kernel.dylib", "name": "libsystem_kernel.dylib"],
            ],
        ]
        if let termination { body["termination"] = termination }
        return ips(["bug_type": "309", "incident_id": UUID().uuidString, "name": "Demo", "app_version": "1.0", "build_version": "7",
                    "os_version": "iPhone OS 27.2.1 (24B156)", "timestamp": "2026-12-01 10:00:00.00 +0100"], body)
    }

    func testCrashParsing() throws {
        let d = try IPSParser.parse(data: crash(frames: [
            ["imageOffset": 8, "imageIndex": 1, "symbol": "__pthread_kill", "symbolLocation": 8],
            ["imageOffset": 0x468, "imageIndex": 0],
        ]), path: "/tmp/Demo-2026-12-01-100000.ips")
        XCTAssertEqual(d.report.kind, .crash)
        XCTAssertEqual(d.report.process, "Demo")
        XCTAssertEqual(d.report.appVersion, "1.0 (7)")
        XCTAssertEqual(d.report.osBuild, "24B156")
        XCTAssertEqual(d.threads.first?.frames[1].address, 4_294_967_296 + 0x468)
        XCTAssertTrue(d.threads[0].frames[1].isAppCode)
        // Leading kernel frame is skipped; the app frame identifies the crash.
        XCTAssertEqual(d.report.topFrames.first, "Demo+0x468")
        XCTAssertEqual(Knowledge.exceptionExplanation(d.report)?.short, "Null pointer dereference")
    }

    func testPolicyKillsGroupIgnoringStack() throws {
        let term: [String: Any] = ["namespace": "RUNNINGBOARD", "code": 0xdead10cc]
        let a = try IPSParser.parse(data: crash(frames: [["imageOffset": 1, "imageIndex": 0]], termination: term, signal: "SIGKILL"), path: "/tmp/a.ips")
        let b = try IPSParser.parse(data: crash(frames: [["imageOffset": 2, "imageIndex": 0]], termination: term, signal: "SIGKILL"), path: "/tmp/b.ips")
        XCTAssertEqual(a.report.signature, b.report.signature)
        XCTAssertTrue(a.report.title.contains("0xdead10cc"))
        XCTAssertEqual(Analytics.groups([a.report, b.report]).count, 1)
    }

    func testResourceTextReport() throws {
        let text = """
        {"bug_type":"202","name":"searchd","incident_id":"X1","timestamp":"2026-11-21 02:47:32.00 +0100","os_version":"iPhone OS 27.2.1 (24B156)"}
        Date/Time:        2026-11-21 02:45:03.638 +0100
        Command:          searchd
        Event:            cpu usage
        Action taken:     none
        CPU:              90 seconds cpu time over 134 seconds

        Heaviest stack for the target process:
          26  ??? (libsystem_pthread.dylib + 2320) [0x1846f7910]
          25  ??? (libdispatch.dylib + 86244) [0x1b31410e4]

        """
        let d = try IPSParser.parse(data: Data(text.utf8), path: "/tmp/searchd.cpu_resource-2026-11-21-024732.ips")
        XCTAssertEqual(d.report.kind, .cpuResource)
        XCTAssertEqual(d.report.process, "searchd")
        XCTAssertEqual(d.report.title, "cpu usage: 90 seconds cpu time over 134 seconds")
        XCTAssertEqual(d.threads.first?.frames.count, 2)
        XCTAssertEqual(d.threads.first?.frames[1].imageOffset, 86244)
    }

    func testStoreDedupAndSearch() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("Retired"), withIntermediateDirectories: true)
        let data = crash(frames: [["imageOffset": 0x468, "imageIndex": 0, "symbol": "-[CameraSession setExposure:]", "symbolLocation": 4]])
        try data.write(to: dir.appendingPathComponent("Demo-2026-12-01-100000.ips"))
        try data.write(to: dir.appendingPathComponent("Retired/Demo-2026-12-01-100000.ips"))
        let store = try ReportStore(path: dir.appendingPathComponent("idx.sqlite").path)
        let res = try Indexer.index(roots: [dir.path], store: store)
        XCTAssertEqual(res.scanned, 2)
        let all = store.allReports()
        XCTAssertEqual(all.count, 1, "same incident must be de-duplicated")
        XCTAssertEqual(all[0].duplicatePaths.count, 1)
        XCTAssertEqual(store.search("Exposure").count, 1)
        XCTAssertEqual(store.search("camerasession demo").count, 1)
        XCTAssertEqual(store.search("nonexistent").count, 0)
        // Incremental: nothing changes on a second pass.
        XCTAssertEqual(try Indexer.index(roots: [dir.path], store: store).unchanged, 2)
    }

    func testAtosParsing() {
        let f = Symbolicator.parseAtos("compute (in crashy) (crashy.c:2)")
        XCTAssertEqual(f?.symbol, "compute")
        XCTAssertEqual(f?.sourceFile, "crashy.c")
        XCTAssertEqual(f?.sourceLine, 2)
        let g = Symbolicator.parseAtos("-[Foo bar:] (in Foo) + 40")
        XCTAssertEqual(g?.symbol, "-[Foo bar:]")
        XCTAssertEqual(g?.symbolLocation, 40)
        XCTAssertNil(Symbolicator.parseAtos("0x0000000100000468"))
    }

    func testSampleLogsIfPresent() throws {
        let logs = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("logs").path
        let files = Indexer.findLogs(in: logs)
        try XCTSkipIf(files.isEmpty, "no sample logs")
        var failures = 0
        for f in files { if (try? IPSParser.parse(path: f)) == nil { failures += 1 } }
        XCTAssertEqual(failures, 0)
    }

    func testIncludeExcludeRules() throws {
        let kill = try IPSParser.parse(data: crash(frames: [["imageOffset": 1, "imageIndex": 0]],
                                                   termination: ["namespace": "RUNNINGBOARD", "code": 0xdead10cc], signal: "SIGKILL"), path: "/tmp/k.ips").report
        let fault = try IPSParser.parse(data: crash(frames: [["imageOffset": 2, "imageIndex": 0]]), path: "/tmp/f.ips").report
        var other = fault
        other.process = "Other"
        let all = [kill, fault, other]
        XCTAssertTrue(FilterRule.isSystemKill(kill))
        XCTAssertFalse(FilterRule.isSystemKill(fault))
        XCTAssertEqual(RuleEngine.apply(FilterRule.defaults, to: all).count, 2, "system kills hidden by default")
        XCTAssertEqual(RuleEngine.apply([FilterRule(.include, .process, "Demo")], to: all).count, 2)
        let both = [FilterRule(.include, .process, "Demo"), FilterRule(.exclude, .systemKill)]
        XCTAssertEqual(RuleEngine.apply(both, to: all).map(\.process), ["Demo"])
        XCTAssertEqual(RuleEngine.apply([FilterRule(.exclude, .terminationNamespace, "RUNNINGBOARD", enabled: false)], to: all).count, 3)
    }
}
