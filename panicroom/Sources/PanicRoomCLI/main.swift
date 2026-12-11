import Foundation
import PanicRoomCore

func usage() -> Never {
    print("""
    usage:
      panicroom-cli index <folder>... [--db path]     index folders and print a summary
      panicroom-cli search <query> [--db path]        full-text search the index
      panicroom-cli show <file.ips> [--dsym dir]      parse (and symbolicate) a single report
      panicroom-cli devices                           list connected iOS devices
      panicroom-cli pull <udid> <dest>                copy crash logs off a device (kept on device)
    """)
    exit(2)
}

var args = Array(CommandLine.arguments.dropFirst())
func option(_ name: String) -> String? {
    guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
    let v = args[i + 1]
    args.removeSubrange(i...(i + 1))
    return v
}
let dbPath = option("--db")
let dsym = option("--dsym")
guard let cmd = args.first else { usage() }
let rest = Array(args.dropFirst())

func openStore() throws -> ReportStore {
    if let dbPath { return try ReportStore(path: dbPath) }
    return try ReportStore()
}

switch cmd {
case "index":
    guard !rest.isEmpty else { usage() }
    let store = try openStore()
    let roots = rest.map { URL(fileURLWithPath: $0).standardizedFileURL.path }
    for r in roots where !store.sources().contains(where: { $0.path == r }) {
        try store.addSource(Source(path: r, label: (r as NSString).lastPathComponent, isDevice: false, added: Date()))
    }
    let t0 = Date()
    let res = try Indexer.index(roots: roots, store: store)
    print("scanned \(res.scanned) parsed \(res.parsed) unchanged \(res.unchanged) removed \(res.removed) failures \(res.failures.count) in \(String(format: "%.2fs", Date().timeIntervalSince(t0)))")
    res.failures.prefix(10).forEach { print("  ! \($0)") }
    let reports = store.allReports()
    let groups = Analytics.groups(reports)
    print("\(reports.count) unique reports, \(groups.count) groups")
    for (k, n) in Analytics.countBy(reports, { $0.kind.label }) { print(String(format: "  %-14@ %d", k as NSString, n)) }
    print("\nTop groups:")
    for g in groups.prefix(15) { print(String(format: "  %4d  %-28@ %@", g.count, String(g.process.prefix(28)) as NSString, g.title as NSString)) }
    print("\nInsights:")
    for i in Analytics.insights(reports, groups: groups) { print("  [\(i.severity)] \(i.title)\n      \(i.detail.replacingOccurrences(of: "\n", with: "\n      "))") }
case "search":
    let store = try openStore()
    let q = rest.joined(separator: " ")
    let ids = store.search(q)
    let byID = Dictionary(store.allReports().map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    print("\(ids.count) hits for \(q)")
    for id in ids.prefix(20) { if let r = byID[id] { print("  \(r.timestamp)  \(r.process)  \(r.title)") } }
case "show":
    guard let f = rest.first else { usage() }
    var d = try IPSParser.parse(path: f)
    if let dsym {
        let s = Symbolicator(searchPaths: [dsym])
        let res = s.symbolicate(d)
        d = res.detail
        print("symbolication: \(res.resolvedFrames) frames; unresolved: \(res.unresolvedImages.prefix(5)); \(res.log)")
    }
    let r = d.report
    print("\(r.kind.label), \(r.process), \(r.timestamp)\n\(r.title)\nsignature \(r.signature): \(r.signatureTitle)")
    for (k, v) in d.facts { print("  \(k): \(v)") }
    for i in Analytics.insights(for: d, group: nil) { print("  * \(i.title): \(i.detail)") }
    if let c = d.crashedThreadIndex, c < d.threads.count {
        print("\(d.threads[c].title)")
        for fr in d.threads[c].frames.prefix(25) { print(String(format: "  %3d  %-30@ %@", fr.index, fr.imageName as NSString, fr.displaySymbol as NSString)) }
    }
case "devices":
    if !DeviceImporter.isAvailable { print("libimobiledevice not installed"); exit(1) }
    for d in DeviceImporter.listDevices() { print("\(d.udid)  \(d.displayName)\(d.error.map { "  (\($0))" } ?? "")") }
case "pull":
    guard rest.count == 2 else { usage() }
    let dev = DeviceImporter.listDevices().first { $0.udid == rest[0] } ?? DeviceInfo(udid: rest[0], name: rest[0], isNetwork: false)
    do {
        let n = try await DeviceImporter.copyLogs(from: dev, to: URL(fileURLWithPath: rest[1])) { print($0) }
        print("copied \(n) files")
    } catch {
        print("error: \(error.localizedDescription)")
        exit(1)
    }
default:
    usage()
}
