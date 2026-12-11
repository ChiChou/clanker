import XCTest
@testable import StethoscopeCore

final class ParserTests: XCTestCase {
    func testLSDumpRecords() {
        let text = """
        Status:                     Preferences are loaded.
        Seeded System Version:      27.2.1 (26B131)
        --------------------------------------------------------------------------------
        bundle id:                  Sample (0x8ac)
        container:                  / (0x4)
        mount state:                not mounted
        isSystemManaged:            false
        path:                       /Volumes/Sample/Sample.app (0x18b0)
        identifier:                 com.example.sample
        reg date:                   2026-10-30 12:59 (POSIX 1793361546, 𝛥 6wks)
        infoDictionary:             1 values
                                    {
                                        path = nested;
                                    }
        --------------------------------------------------------------------------------
        plugin id:                  Ext (0x14c0)
        path:                       /Applications/A.app/Contents/PlugIns/Ext.appex (0x1)
        """
        let (records, header) = LSDumpParser.parse(text)
        XCTAssertEqual(header["Seeded System Version"], "27.2.1 (26B131)")
        XCTAssertEqual(records.count, 2)
        XCTAssertEqual(records[0].path, "/Volumes/Sample/Sample.app")
        XCTAssertEqual(records[0].identifier, "com.example.sample")
        XCTAssertFalse(records[0].mounted)
        XCTAssertEqual(records[0].registered, Date(timeIntervalSince1970: 1793361546))
        XCTAssertEqual(records[1].kind, "plugin")
    }

    func testPluginKit() {
        let text = "-    com.example.Sync(26.2)\tUUID\t2026-12-10 22:32:08 +0000\t/Applications/A.app/Contents/PlugIns/Sync.appex\n"
            + "     com.apple.thing((null))\tUUID\t2026-11-17 02:06:16 +0000\t/System/Library/ExtensionKit/Extensions/T.appex\n"
        let e = PluginKitParser.parse(text)
        XCTAssertEqual(e.count, 2)
        XCTAssertEqual(e[0].bundleID, "com.example.Sync")
        XCTAssertEqual(e[0].version, "26.2")
        XCTAssertEqual(e[0].election, .disabled)
        XCTAssertNil(e[1].version)
        XCTAssertEqual(e[1].election, .defaultState)
    }

    func testMachOFat() {
        var d = Data([0xCA, 0xFE, 0xBA, 0xBE, 0, 0, 0, 2])
        d += Data([0x01, 0, 0, 0x07, 0, 0, 0, 0x03]) + Data(count: 12)
        d += Data([0x01, 0, 0, 0x0C, 0x80, 0, 0, 0x02]) + Data(count: 12)
        XCTAssertEqual(MachO.architectures(header: d), ["x86_64", "arm64e"])
        XCTAssertEqual(MachO.architectures(header: Data([0xCF, 0xFA, 0xED, 0xFE, 0x0C, 0, 0, 0x01, 0, 0, 0, 0])), ["arm64"])
    }

    func testLocation() {
        XCTAssertEqual(BundleReader.classify(path: "/System/Applications/Mail.app"), .system)
        XCTAssertEqual(BundleReader.classify(path: "/Volumes/X/X.app"), .removable)
        XCTAssertEqual(BundleReader.classify(path: "/private/var/folders/a/AppTranslocation/B/d/X.app"), .transient)
        XCTAssertEqual(BundleReader.classify(path: "/Applications/Xcode.app/Contents/Applications/Instruments.app"), .developer)
    }

    func testLiveScan() throws {
        let snap = Scanner().scan()
        XCTAssertGreaterThan(snap.apps.count, 20)
        let safari = try XCTUnwrap(snap.apps.first { $0.bundleID == "com.apple.Safari" })
        XCTAssertEqual(safari.vendor, .apple)
        XCTAssertTrue(snap.schemes.contains { $0.scheme == "http" && $0.defaultHandler != nil })
        print("apps", snap.apps.count, "schemes", snap.schemes.count, "types", snap.contentTypes.count,
              "exts", snap.extensions.count, "overrides", snap.overrides.count, "time", snap.duration)
        for k in SignatureKind.allCases { print(k.rawValue, snap.apps.filter { $0.signature.kind == k }.count) }
        print("third-party", snap.apps.filter { $0.vendor == .thirdParty }.count)
        for i in snap.insights { print("[\(i.severity.label)] \(i.title): \(i.findings.count) — e.g. \(i.findings.prefix(3).map { $0.subject })") }
    }
}
