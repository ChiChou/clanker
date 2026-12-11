import AppKit
import RecCore

/// Records where the cursor is and where it clicks while a recording runs. Clicks come from a
/// global event monitor, which only sees events sent to other apps, so clicks on Rec's own
/// floating bar and menu bar item are left out.
@MainActor
final class MouseTracker {
    private var timer: Timer?
    private var monitor: Any?
    private var started = Date()
    private var region = CGRect.zero
    private var samples: [MouseSample] = []
    private var clicks: [MouseClick] = []

    /// `region` is the recorded area in Quartz (top-left origin) global coordinates.
    func start(region: CGRect) {
        stopMonitoring()
        self.region = region
        started = Date()
        samples = []
        clicks = []
        sample()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.sample() }
        }
        RunLoop.main.add(timer!, forMode: .common)
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            let button = event.type == .rightMouseDown ? 1 : 0
            MainActor.assumeIsolated { self?.click(button: button) }
        }
    }

    /// Stops tracking and returns what was recorded, or nil if tracking never started.
    func stop() -> MouseTrack? {
        guard timer != nil else { return nil }
        stopMonitoring()
        return MouseTrack(regionSize: region.size, samples: samples, clicks: clicks)
    }

    private func stopMonitoring() {
        timer?.invalidate()
        timer = nil
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    private func normalizedCursor() -> CGPoint {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        let p = NSEvent.mouseLocation
        let quartz = CGPoint(x: p.x, y: primaryHeight - p.y)
        return CGPoint(
            x: (quartz.x - region.minX) / max(region.width, 1),
            y: (quartz.y - region.minY) / max(region.height, 1)
        )
    }

    private func sample() {
        let p = normalizedCursor()
        samples.append(MouseSample(t: Date().timeIntervalSince(started), x: p.x, y: p.y))
    }

    private func click(button: Int) {
        let p = normalizedCursor()
        clicks.append(MouseClick(t: Date().timeIntervalSince(started), x: p.x, y: p.y, button: button))
    }
}

/// Files kept about a recording: its mouse track and its edits, in a hidden `.rec` folder
/// next to the videos so the recordings folder stays tidy in Finder.
enum Sidecar {
    enum Kind: String {
        case mouse
        case edits
    }

    static func url(for video: URL, kind: Kind) -> URL {
        video.deletingLastPathComponent()
            .appendingPathComponent(".rec", isDirectory: true)
            .appendingPathComponent("\(video.lastPathComponent).\(kind.rawValue).json")
    }

    static func save<T: Encodable>(_ value: T, for video: URL, kind: Kind) {
        let url = url(for: video, kind: kind)
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(value).write(to: url, options: .atomic)
        } catch {
            Log.error("save \(kind.rawValue) for \(video.lastPathComponent): \(Log.describe(error))")
        }
    }

    static func load<T: Decodable>(_ type: T.Type, for video: URL, kind: Kind) -> T? {
        guard let data = try? Data(contentsOf: url(for: video, kind: kind)) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    static func exists(for video: URL, kind: Kind) -> Bool {
        FileManager.default.fileExists(atPath: url(for: video, kind: kind).path)
    }

    /// Moves a recording's sidecars to the Trash with it, so restoring the video can restore its edits.
    static func trash(for video: URL) {
        for kind in [Kind.mouse, .edits] {
            let url = url(for: video, kind: kind)
            if FileManager.default.fileExists(atPath: url.path) {
                try? FileManager.default.trashItem(at: url, resultingItemURL: nil)
            }
        }
    }
}
