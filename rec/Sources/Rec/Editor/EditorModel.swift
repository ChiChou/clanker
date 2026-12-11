import AVFoundation
import AppKit
import RecCore

/// What the editor opens: a quick recording (a finished video, with edits kept beside it),
/// or a project (a raw recording whose output size, framing and zooms are all still open).
enum EditorDocument: Hashable {
    case video(URL)
    case project(URL)

    var mediaURL: URL {
        switch self {
        case .video(let url): url
        case .project(let folder): folder.appendingPathComponent(RecProject.rawFile)
        }
    }

    var name: String {
        switch self {
        case .video(let url), .project(let url): url.deletingPathExtension().lastPathComponent
        }
    }
}

@MainActor
final class EditorModel: ObservableObject {
    enum ExportState: Equatable {
        case idle
        case exporting(Double)
        case done(URL)
        case failed(String)
    }

    let document: EditorDocument
    let name: String
    let player = AVPlayer()
    /// Raw track as recorded, normalized to the recorded area; nil for recordings made before
    /// mouse tracking, which can still be zoomed on fixed points.
    let track: MouseTrack?

    @Published private(set) var duration: Double = 0
    @Published private(set) var videoSize = CGSize(width: 16, height: 9)
    @Published private(set) var time: Double = 0
    @Published private(set) var isPlaying = false
    @Published private(set) var ready = false
    @Published var project: EditProject { didSet { if project != oldValue { changed() } } }
    /// Projects only: the output's size and how the raw recording is fitted into it.
    @Published var output: VideoPreset { didSet { if output != oldValue { changed() } } }
    @Published var framing: Framing { didSet { if framing != oldValue { changed() } } }
    @Published var selectedSegmentID: UUID?
    @Published var exportState: ExportState = .idle
    /// Set while a fixed focus point is being picked by clicking the preview.
    @Published var pickingFocus = false

    private(set) var renderer: FrameRenderer
    private var recProject: RecProject?
    private var asset: AVURLAsset
    private var timeObserver: Any?
    private var compositionTask: Task<Void, Never>?

    var isProject: Bool { recProject != nil }
    /// The rendered frame's size: the chosen preset for a project, the video itself otherwise.
    var outputSize: CGSize { isProject ? output.pixelSize : videoSize }

    init(document: EditorDocument) {
        self.document = document
        name = document.name
        asset = AVURLAsset(url: document.mediaURL)
        switch document {
        case .video(let url):
            track = Sidecar.load(MouseTrack.self, for: url, kind: .mouse)
            project = Sidecar.load(EditProject.self, for: url, kind: .edits) ?? EditProject()
            recProject = nil
            output = .youtubeHD
            framing = Framing()
        case .project(let folder):
            track = Self.read(MouseTrack.self, folder.appendingPathComponent(RecProject.mouseFile))
            let rec = Self.read(RecProject.self, folder.appendingPathComponent(RecProject.projectFile))
                ?? RecProject(appName: document.name, regionSize: .zero, outputPresetID: VideoPreset.youtubeHD.id)
            recProject = rec
            project = rec.edits
            output = rec.outputPreset
            framing = rec.framing
        }
        renderer = FrameRenderer(project: EditProject(), track: nil, videoSize: CGSize(width: 16, height: 9))
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 60), queue: .main) { [weak self] t in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.time = t.seconds.isFinite ? t.seconds : 0
                let playing = self.player.rate != 0
                if playing != self.isPlaying { self.isPlaying = playing }
            }
        }
        Task { await load() }
    }

    private static func read<T: Decodable>(_ type: T.Type, _ url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    func close() {
        player.pause()
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
        compositionTask?.cancel()
    }

    private func makeRenderer() -> FrameRenderer {
        FrameRenderer(project: project, track: track, sourceSize: videoSize, outputSize: outputSize,
                      framing: isProject ? framing : Framing(mode: .fill))
    }

    private func load() async {
        do {
            duration = try await asset.load(.duration).seconds
            if let track = try await asset.loadTracks(withMediaType: .video).first {
                videoSize = try await track.load(.naturalSize)
            }
            renderer = makeRenderer()
            let item = AVPlayerItem(asset: asset)
            item.videoComposition = try await renderer.videoComposition(for: asset)
            player.replaceCurrentItem(with: item)
            ready = true
        } catch {
            exportState = .failed("Couldn't open \(name): \(error.localizedDescription)")
        }
    }

    private func changed() {
        save()
        renderer = makeRenderer()
        scheduleComposition()
    }

    private func save() {
        switch document {
        case .video(let url):
            Sidecar.save(project, for: url, kind: .edits)
        case .project(let folder):
            guard var rec = recProject else { return }
            rec.edits = project
            rec.outputPresetID = output.id
            rec.framing = framing
            recProject = rec
            do {
                try JSONEncoder().encode(rec).write(to: folder.appendingPathComponent(RecProject.projectFile), options: .atomic)
            } catch {
                Log.error("save project \(name): \(Log.describe(error))")
            }
        }
    }

    /// Edits come in bursts while a slider or handle is dragged, so the composition is rebuilt
    /// once they settle, then the paused frame is redrawn.
    private func scheduleComposition() {
        compositionTask?.cancel()
        compositionTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(30))
            guard let self, !Task.isCancelled, let item = self.player.currentItem else { return }
            guard let composition = try? await self.renderer.videoComposition(for: self.asset), !Task.isCancelled else { return }
            item.videoComposition = composition
            if self.player.rate == 0 { self.seek(to: self.time) }
        }
    }

    // MARK: Playback

    func togglePlay() {
        if player.rate != 0 {
            player.pause()
        } else {
            if time >= duration - 0.05 { seek(to: 0) }
            player.play()
        }
    }

    func seek(to t: Double) {
        let clamped = min(max(t, 0), duration)
        time = clamped
        player.seek(to: CMTime(seconds: clamped, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func step(by frames: Int) {
        player.pause()
        seek(to: time + Double(frames) / 60)
    }

    // MARK: Segments

    var selectedSegment: ZoomSegment? {
        project.segments.first { $0.id == selectedSegmentID }
    }

    /// Clicks relative to what the output shows; `isInside` is false for ones it crops off.
    var clicks: [MouseClick] { renderer.clicks }

    /// Adds a zoom at the playhead, three seconds long or up to the next zoom, and selects it.
    func addSegment() {
        let next = project.segments.map(\.start).filter { $0 > time + 0.1 }.min() ?? duration
        let start = min(time, max(0, duration - 1))
        let end = min(max(start + 1, min(start + 3, next)), duration)
        let focus: Focus = track == nil ? .point(x: 0.5, y: 0.5) : .cursor
        let segment = ZoomSegment(start: start, end: end, focus: focus)
        project.segments.append(segment)
        project.segments.sort { $0.start < $1.start }
        selectedSegmentID = segment.id
    }

    func update(_ id: UUID, _ change: (inout ZoomSegment) -> Void) {
        guard let i = project.segments.firstIndex(where: { $0.id == id }) else { return }
        var segment = project.segments[i]
        change(&segment)
        segment.start = min(max(segment.start, 0), duration)
        segment.end = min(max(segment.end, segment.start + 0.3), duration)
        project.segments[i] = segment
    }

    func deleteSelected() {
        guard let id = selectedSegmentID else { return }
        project.segments.removeAll { $0.id == id }
        selectedSegmentID = nil
    }

    /// Replaces the zooms with ones made from bursts of clicks the output shows.
    func autoZoom() {
        guard track != nil else { return }
        let cursor = renderer.cursorTrack
        project.segments = Camera.autoSegments(clicks: clicks, cursor: { cursor?.position(at: $0) }, duration: duration)
        // Left unselected, so a project's Output and Framing stay in view.
        selectedSegmentID = nil
    }

    /// Sets the selected segment's fixed focus from a click on the preview at `p`, normalized
    /// to the preview, which shows the output rather than the whole recording.
    func pickFocus(at p: CGPoint) {
        guard let id = selectedSegmentID else { return }
        let point = renderer.sourcePoint(fromOutput: p, at: time)
        update(id) { $0.focus = .point(x: min(max(point.x, 0), 1), y: min(max(point.y, 0), 1)) }
        pickingFocus = false
    }

    // MARK: Render

    var exportURL: URL {
        switch document {
        case .video(let url):
            return url.deletingLastPathComponent().appendingPathComponent("\(name) (edited).mp4")
        case .project(let folder):
            let preset = output.name.replacingOccurrences(of: " / ", with: " - ").replacingOccurrences(of: "/", with: "-")
            return folder.deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("\(name) - \(preset).mp4")
        }
    }

    func export() async {
        player.pause()
        let out = exportURL
        exportState = .exporting(0)
        do {
            if FileManager.default.fileExists(atPath: out.path) {
                try FileManager.default.trashItem(at: out, resultingItemURL: nil)
            }
            let composition = try await makeRenderer().videoComposition(for: asset)
            let size = outputSize
            let preset = size.width * size.height > 1920 * 1080
                ? AVAssetExportPresetHEVCHighestQuality : AVAssetExportPresetHighestQuality
            guard let session = AVAssetExportSession(asset: asset, presetName: preset) else {
                throw CocoaError(.featureUnsupported)
            }
            session.videoComposition = composition
            let progress = Task { [weak self] in
                for await state in session.states(updateInterval: 0.1) {
                    if case .exporting(let p) = state { self?.exportState = .exporting(p.fractionCompleted) }
                }
            }
            defer { progress.cancel() }
            try await session.export(to: out, as: .mp4)
            if var rec = recProject {
                rec.lastRender = out.lastPathComponent
                recProject = rec
                save()
            }
            exportState = .done(out)
            Log.info("rendered \(out.lastPathComponent)")
        } catch {
            Log.error("render \(name): \(Log.describe(error))")
            exportState = .failed("Render failed: \(error.localizedDescription)")
        }
    }
}
