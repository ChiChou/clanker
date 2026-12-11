import XCTest
@testable import StethoscopeCore

final class SystemTests: XCTestCase {
    func testVPNParser() {
        let text = """
        Available network connection services in the current set (*=enabled):
        * (Disconnected)   6653065A-6EDF-4F5C-988F-E7A49AAC055B VPN (io.tailscale.ipn.macos) "Tailscale"                      [VPN:io.tailscale.ipn.macos]
          (Connected)      892B8DB5-7818-48A1-83E6-3776F5225CAF VPN (com.wireguard.macos) "work"                      [VPN:com.wireguard.macos]
        """
        let e = ConfigScanner.parseVPN(text)
        XCTAssertEqual(e.map(\.name), ["Tailscale", "work"])
        XCTAssertEqual(e[0].detail, "VPN:io.tailscale.ipn.macos — Disconnected")
        XCTAssertTrue(e[1].detail.hasSuffix("disabled"))
    }

    func testSystemExtensionParser() {
        let text = """
        1 extension(s)
        --- com.apple.system_extension.network_extension
        enabled\tactive\tteamID\tbundleID (version)\tname\t[state]
        *\t*\tW5364U7YZB\tio.tailscale.ipn.macos.network-extension (1.76.1/1.76.1)\tTailscale Network Extension\t[activated enabled]
        """
        let e = ConfigScanner.parseSystemExtensions(text)
        XCTAssertEqual(e.count, 1)
        XCTAssertEqual(e[0].name, "io.tailscale.ipn.macos.network-extension (1.76.1/1.76.1)")
        XCTAssertTrue(e[0].detail.contains("W5364U7YZB"))
        XCTAssertTrue(e[0].detail.contains("[activated enabled]"))
    }

    func testNotablePackagePaths() {
        let files = ["Applications", "Applications/Foo.app", "Applications/Foo.app/Contents", "Applications/Foo.app/Contents/Info.plist",
                     "Library/LaunchDaemons/com.foo.helper.plist", "usr/local/bin/foo", "usr/local/share/man/foo.1"]
        XCTAssertEqual(PackageScanner.notablePaths(files, root: "/"),
                       ["/Applications/Foo.app", "/Library/LaunchDaemons/com.foo.helper.plist", "/usr/local/bin/foo"])
    }

    func testLiveSystemScan() {
        let start = Date()
        let packages = PackageScanner.scan()
        let plugins = PluginScanner.scan()
        let certs = CertificateScanner.scan()
        let config = ConfigScanner.scan()
        print("packages \(packages.count) (\(packages.filter { $0.status == .removed }.count) removed), plugins \(plugins.count), certs \(certs.map(\.subject)), config \(config.count) in \(Date().timeIntervalSince(start))s")
        for c in certs { print("cert", c.subject, c.domain, c.trustSummary, c.selfSigned, c.notAfter as Any) }
        for p in plugins where p.kind != .font { print("plugin", p.kind.rawValue, p.name, p.signature.kind.rawValue, p.vendor.rawValue) }
        for e in config { print("config", e.category.rawValue, "|", e.name, "|", e.detail) }
        for p in packages where !p.isApple { print("pkg", p.id, p.status.rawValue, p.notable.count, p.missing.count) }
        XCTAssertFalse(packages.isEmpty)
    }
}
