import XCTest
@testable import StethoscopeCore

final class LaunchTests: XCTestCase {
    func testBTMParse() {
        let text = """
        ========================
         Records for UID 501 : 1234
        ========================

         Items:

         #1:
                         UUID: B17E0105
                         Name: com.example.daemon
               Developer Name: Example
              Team Identifier: ABCDE12345
                         Type: legacy daemon (0x10010)
                        Flags: [ legacy, curated ] (0x5)
                  Disposition: [enabled, allowed, notified] (0xb)
                   Identifier: 16.com.example.daemon
                          URL: /Library/LaunchDaemons/com.example.daemon.plist
              Executable Path: /Library/PrivilegedHelperTools/com.example.daemon
                     Last Use: 2026-12-11 17:39:18+01:00
            Assoc. Bundle IDs: [ com.example.app ]
            Parent Identifier: Example

         #2:
                         UUID: 52D99781
                         Name: Example
                         Type: developer (0x20)
                  Disposition: [disabled, allowed, not notified] (0x2)
                          URL: (null)
        """
        let r = BTMParser.parse(text)
        XCTAssertEqual(r.count, 2)
        XCTAssertEqual(r[0].uid, 501)
        XCTAssertEqual(r[0].type, "legacy daemon")
        XCTAssertTrue(r[0].enabled)
        XCTAssertEqual(r[0].bundleIDs, ["com.example.app"])
        XCTAssertEqual(r[0].targetPath, "/Library/PrivilegedHelperTools/com.example.daemon")
        XCTAssertTrue(r[1].isGroup)
        XCTAssertFalse(r[1].enabled)
        XCTAssertNil(r[1].urlPath)
    }

    func testLaunchctlParsers() {
        let list = LaunchItemScanner.parseList("PID\tStatus\tLabel\n-\t0\tcom.a\n123\t0\tcom.b\n")
        XCTAssertEqual(list.count, 2)
        XCTAssertEqual(list["com.b"], .some(123))
        XCTAssertEqual(list["com.a"], .some(nil))
        let dis = LaunchItemScanner.parseDisabled("\tdisabled services = {\n\t\t\"com.x\" => disabled\n\t\t\"com.y\" => enabled\n\t}\n")
        XCTAssertEqual(dis["com.x"], true)
        XCTAssertEqual(dis["com.y"], false)
    }

    func testLiveLaunchAndLeftovers() {
        let snap = Scanner().scan()
        print("LAUNCH", snap.launchItems.count, "orphaned", snap.launchItems.filter(\.isOrphaned).map(\.label))
        for l in snap.launchItems { print("  ", l.scope.rawValue, l.label, l.loaded, l.pid as Any, l.ownerApp.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "-", l.signature.kind.rawValue) }
        let groups = Dictionary(grouping: snap.leftovers, by: \.identifier)
        print("LEFTOVERS", snap.leftovers.count, "ids", groups.count, "bytes", snap.leftovers.compactMap(\.sizeBytes).reduce(0, +))
        for (id, items) in groups.sorted(by: { $0.key < $1.key }).prefix(60) { print("  ", id, items.map(\.location)) }
    }
}

extension LaunchTests {
    func testLaunchdLabel() {
        var r = BTMParser.parse(" #1:\n UUID: A\n Name: x\n Type: legacy agent (0x10008)\n Identifier: 8.dev.example.agent\n")[0]
        XCTAssertEqual(r.launchdLabel, "dev.example.agent")
        r.identifier = "Adobe Creative Cloud"
        XCTAssertNil(r.launchdLabel)
    }
}
