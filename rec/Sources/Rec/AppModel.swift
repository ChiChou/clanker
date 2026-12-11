import AppKit
import RecCore
import ScreenCaptureKit

/// Quick records a finished video at the chosen size. Project records the raw window and keeps
/// the size, framing and zooms open in the editor until the video is rendered.
enum RecordingMode: String {
    case quick
    case project
}

struct WindowItem: Identifiable {
    let window: SCWindow
    let appName: String
    let icon: NSImage?

    var id: CGWindowID { window.windowID }
    var title: String { window.title.flatMap { $0.isEmpty ? nil : $0 } ?? appName }
}

@MainActor
final class AppModel: ObservableObject {
    enum Phase: Equatable {
        case idle
        case countdown(Int)
        case recording(since: Date)
        case saving
    }

    @Published var preset: VideoPreset { didSet { defaults.set(preset.id, forKey: "preset") } }
    @Published var windows: [WindowItem] = []
    @Published var selection: CGWindowID? { didSet { selectionChanged() } }
    @Published var screenGranted = Permissions.screenRecording
    @Published var accessibilityGranted = Permissions.accessibility
    @Published var phase: Phase = .idle
    @Published var status: String?
    /// While recording: none of the app's windows overlaps the recorded area, so the video is black.
    @Published var outOfFrame = false
    /// The recording shown in the right-hand pane of the Recordings tab; a new recording selects itself.
    @Published var selectedRecording: URL?
    @Published var recordings: [Recording] = []
    @Published var recordingInfo: [URL: RecordingInfo] = [:]
    /// The recording open in the editor, which then fills the window.
    @Published var editing: EditorDocument?
    @Published var browserTab: BrowserTab = .windows {
        didSet { if browserTab == .recordings { loadRecordings() } }
    }
    @Published var thumbnails: [CGWindowID: NSImage] = [:]
    /// Live frame of the selected window in Quartz coordinates.
    @Published var selectedFrame: CGRect?
    /// Window and preset pairs that a resize already failed to fit, so the preview stops promising one.
    @Published private var unfittable: Set<String> = []

    /// Seconds of countdown before recording starts; 0 turns it off.
    @Published var countdownSeconds: Int { didSet { defaults.set(countdownSeconds, forKey: "countdownSeconds") } }
    @Published var captureAudio: Bool { didSet { defaults.set(captureAudio, forKey: "captureAudio") } }
    @Published var showsCursor: Bool { didSet { defaults.set(showsCursor, forKey: "showsCursor") } }
    @Published var fitBeforeRecording: Bool { didSet { defaults.set(fitBeforeRecording, forKey: "fitBeforeRecording") } }
    @Published var useRetina2x: Bool { didSet { defaults.set(useRetina2x, forKey: "useRetina2x") } }
    @Published var cropToFill: Bool { didSet { defaults.set(cropToFill, forKey: "cropToFill") } }
    @Published var recordingMode: RecordingMode { didSet { defaults.set(recordingMode.rawValue, forKey: "recordingMode") } }

    private let defaults = UserDefaults.standard
    private let recorder = Recorder()
    private let mouseTracker = MouseTracker()
    private let countdownHUD = CountdownHUD()
    private lazy var recordingBar = RecordingBar(model: self)
    private lazy var menuBarStop = MenuBarStop(model: self)
    /// Rec's windows ordered out while recording, to bring back afterwards.
    private var steppedAside: [NSWindow] = []
    private var pollTimer: Timer?
    private var listTimer: Timer?
    private var previewTimer: Timer?
    private var countdownTask: Task<Void, Never>?
    private var areaTimer: Timer?
    private var refreshing = false
    /// The project being recorded, written to its folder when the recording ends.
    private var pendingProject: (folder: URL, project: RecProject)?

    var selectedItem: WindowItem? { windows.first { $0.id == selection } }
    var isBusy: Bool { phase != .idle }

    init() {
        defaults.register(defaults: [
            "countdownSeconds": 3,
            "captureAudio": false,
            "showsCursor": true,
            "fitBeforeRecording": true,
            "useRetina2x": true,
            "cropToFill": true,
        ])
        let presetID = defaults.string(forKey: "preset")
        preset = VideoPreset.all.first { $0.id == presetID } ?? .youtubeHD
        countdownSeconds = defaults.integer(forKey: "countdownSeconds")
        captureAudio = defaults.bool(forKey: "captureAudio")
        showsCursor = defaults.bool(forKey: "showsCursor")
        fitBeforeRecording = defaults.bool(forKey: "fitBeforeRecording")
        useRetina2x = defaults.bool(forKey: "useRetina2x")
        cropToFill = defaults.bool(forKey: "cropToFill")
        recordingMode = RecordingMode(rawValue: defaults.string(forKey: "recordingMode") ?? "") ?? .quick

        recorder.onStreamError = { [weak self] error in
            Task { @MainActor in self?.recordingFailed(error) }
        }
        pollTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.pollPermissions() }
        }
        // Picks up windows opened or closed while Rec stays in front or in the background;
        // only new windows get a thumbnail, so this stays cheap.
        listTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, !self.isBusy, self.browserTab == .windows,
                      NSApp.windows.contains(where: { $0.canBecomeMain && $0.isVisible }) else { return }
                await self.refreshWindows(allThumbnails: false)
            }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, !self.isBusy else { return }
                self.loadRecordings()
                await self.refreshWindows()
            }
        }
        loadRecordings()
        Task { await refreshWindows() }
    }

    // MARK: Permissions

    private func pollPermissions() {
        let screen = Permissions.screenRecording
        let ax = Permissions.accessibility
        if screen != screenGranted {
            screenGranted = screen
            if screen { Task { await refreshWindows() } }
        }
        if ax != accessibilityGranted { accessibilityGranted = ax }
    }

    func requestScreenRecording() {
        if !Permissions.requestScreenRecording() {
            Permissions.openScreenRecordingSettings()
        }
    }

    func requestAccessibility() {
        if !Permissions.requestAccessibility() {
            Permissions.openAccessibilitySettings()
        }
    }

    // MARK: Windows

    func refreshWindows(allThumbnails: Bool = true) async {
        guard Permissions.screenRecording, !refreshing else { return }
        refreshing = true
        defer { refreshing = false }
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
            let ownPID = ProcessInfo.processInfo.processIdentifier
            windows = content.windows
                .filter { w in
                    guard let app = w.owningApplication else { return false }
                    return w.windowLayer == 0 && w.isOnScreen
                        && app.processID != ownPID
                        && w.frame.width >= 120 && w.frame.height >= 80
                }
                .map { w in
                    let app = w.owningApplication!
                    let running = NSRunningApplication(processIdentifier: app.processID)
                    return WindowItem(window: w, appName: app.applicationName, icon: running?.icon)
                }
                .sorted { ($0.appName, $0.title) < ($1.appName, $1.title) }
            if let selection, !windows.contains(where: { $0.id == selection }) {
                self.selection = nil
            }
            let ids = Set(windows.map(\.id))
            thumbnails = thumbnails.filter { ids.contains($0.key) }
            await withTaskGroup(of: Void.self) { group in
                for item in windows where allThumbnails || thumbnails[item.id] == nil {
                    group.addTask { await self.captureThumbnail(item) }
                }
            }
        } catch {
            status = error.localizedDescription
        }
    }

    private func captureThumbnail(_ item: WindowItem) async {
        let frame = item.id == selection ? (selectedFrame ?? item.window.frame) : item.window.frame
        // The selected window fills the larger preview, so it gets a sharper capture than a grid card.
        let longSide: CGFloat = item.id == selection ? 1600 : 480
        let scale = min(1, longSide / max(frame.width, frame.height))
        let config = SCStreamConfiguration()
        config.width = max(1, Int(frame.width * scale * 2))
        config.height = max(1, Int(frame.height * scale * 2))
        config.showsCursor = false
        config.ignoreShadowsSingleWindow = true
        let filter = SCContentFilter(desktopIndependentWindow: item.window)
        if let image = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config) {
            thumbnails[item.id] = NSImage(cgImage: image, size: NSSize(width: image.width / 2, height: image.height / 2))
        }
    }

    /// Keeps the selected window's frame and thumbnail live for the output preview.
    private func selectionChanged() {
        previewTimer?.invalidate()
        previewTimer = nil
        selectedFrame = selection.flatMap(Self.liveFrame)
        guard selection != nil else { return }
        previewTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.updatePreview() }
        }
        Task { await updatePreview() }
    }

    private func updatePreview() async {
        guard !isBusy, let item = selectedItem else { return }
        selectedFrame = Self.liveFrame(item.id) ?? item.window.frame
        await captureThumbnail(item)
    }

    private static func liveFrame(_ id: CGWindowID) -> CGRect? {
        guard let info = CGWindowListCopyWindowInfo(.optionIncludingWindow, id) as? [[String: Any]],
              let bounds = info.first?[kCGWindowBounds as String] as? NSDictionary
        else { return nil }
        return CGRect(dictionaryRepresentation: bounds as CFDictionary)
    }

    // MARK: Fit

    /// Whether the selected window, as it is now, already has the preset's aspect ratio.
    var selectionMatchesPreset: Bool {
        selectedFrame.map { Geometry.aspectMatches($0.size, preset.pixelSize) } ?? false
    }

    /// Whether resizing the selected window to the preset was tried and fell short.
    var selectionWontFit: Bool {
        selection.map { unfittable.contains(fitKey($0)) } ?? false
    }

    private func fitKey(_ id: CGWindowID) -> String {
        "\(id) \(preset.id) \(useRetina2x)"
    }

    private func noteFit(_ id: CGWindowID, fits: Bool) {
        if fits { unfittable.remove(fitKey(id)) } else { unfittable.insert(fitKey(id)) }
    }

    func fitWindow() {
        guard let item = selectedItem else { return }
        if !Permissions.accessibility {
            requestAccessibility()
            return
        }
        do {
            let result = try WindowResizer.fit(item.window, to: preset, retina: useRetina2x)
            selectedFrame = result.actual
            noteFit(item.id, fits: result.matchesAspect)
            let size = "\(Int(result.actual.width))×\(Int(result.actual.height)) pt"
            status = result.matchesAspect
                ? "Resized to \(size)."
                : mismatchMessage(app: item.appName, size: result.actual.size)
            Task { await updatePreview() }
        } catch {
            noteFit(item.id, fits: false)
            status = error.localizedDescription
        }
    }

    private func mismatchMessage(app: String, size: CGSize) -> String {
        let limit = "\(app) won't resize to \(preset.ratioLabel) on this screen (stays \(Int(size.width))×\(Int(size.height)) pt)"
        return cropToFill ? "\(limit); the video will be cropped to fill." : "\(limit); the video will have black bars."
    }

    // MARK: Recording

    func startRecording() {
        guard phase == .idle, let item = selectedItem else { return }
        var frame = Self.liveFrame(item.id) ?? item.window.frame
        if fitBeforeRecording && Permissions.accessibility {
            do {
                let result = try WindowResizer.fit(item.window, to: preset, retina: useRetina2x)
                frame = result.actual
                noteFit(item.id, fits: result.matchesAspect)
            } catch {
                noteFit(item.id, fits: false)
                Log.error("fit before recording: \(Log.describe(error))")
            }
        }
        let mismatched = !Geometry.aspectMatches(frame.size, preset.pixelSize)
        let project = recordingMode == .project
        // A project records the whole window as it is; framing it into the output's shape
        // happens in the editor, so nothing is cropped away for good.
        let crop = !project && cropToFill && mismatched ? Geometry.crop(frame.size, toAspect: preset.aspectRatio) : nil
        let warning = mismatched && !project ? mismatchMessage(app: item.appName, size: frame.size) : nil
        let outputPreset = preset
        let preset = project ? Self.rawPreset(for: frame) : preset
        let captureAudio = captureAudio
        // A project draws its own cursor from the mouse track, so the real one stays out of the raw footage.
        let showsCursor = project ? false : showsCursor

        status = nil
        phase = .countdown(countdownSeconds)
        hideMainWindow()
        WindowResizer.raise(item.window)

        countdownTask = Task {
            for n in stride(from: countdownSeconds, through: 1, by: -1) {
                phase = .countdown(n)
                countdownHUD.show(n, warning: warning, over: frame) {
                    self.cancelCountdown()
                }
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { return }
            }
            countdownHUD.hide()
            let url: URL
            if project {
                let folder = Self.makeProjectURL(app: item.appName)
                do {
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                } catch {
                    recordingFailed(error)
                    return
                }
                pendingProject = (folder, RecProject(
                    appName: item.appName, regionSize: frame.size, outputPresetID: outputPreset.id,
                    framing: Framing(mode: cropToFill ? .fill : .fit),
                    edits: EditProject(showCursor: true)
                ))
                url = folder.appendingPathComponent(RecProject.rawFile)
            } else {
                url = Self.makeOutputURL(preset: preset, app: item.appName)
            }
            do {
                try await recorder.start(window: item.window, frame: frame, preset: preset, crop: crop, captureAudio: captureAudio, showsCursor: showsCursor, to: url)
                phase = .recording(since: Date())
                let area = crop.map { $0.offsetBy(dx: frame.minX, dy: frame.minY) } ?? frame
                mouseTracker.start(region: area)
                watchRecordedArea(area, pid: item.window.owningApplication?.processID)
                recordingBar.show(near: frame)
                menuBarStop.show()
                status = warning
            } catch {
                recordingFailed(error)
            }
        }
    }

    /// The area is fixed when recording starts, so a window the app opens elsewhere, or a window
    /// moved away, leaves a black video. Checked once a second to warn on the floating bar.
    private func watchRecordedArea(_ area: CGRect, pid: pid_t?) {
        guard let pid else { return }
        areaTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, case .recording = self.phase else { return }
                let out = !Self.appShows(pid: pid, in: area)
                if out && !self.outOfFrame { Log.info("no window of pid \(pid) in the recorded area") }
                self.outOfFrame = out
            }
        }
    }

    private func stopWatchingRecordedArea() {
        areaTimer?.invalidate()
        areaTimer = nil
        outOfFrame = false
    }

    private static func appShows(pid: pid_t, in area: CGRect) -> Bool {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
        else { return true }
        return list.contains { info in
            guard (info[kCGWindowOwnerPID as String] as? pid_t) == pid,
                  (info[kCGWindowLayer as String] as? Int) == 0,
                  let bounds = info[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary)
            else { return false }
            let overlap = frame.intersection(area)
            return !overlap.isNull && overlap.width * overlap.height > area.width * area.height * 0.05
        }
    }

    func cancelCountdown() {
        guard case .countdown = phase else { return }
        countdownTask?.cancel()
        countdownTask = nil
        phase = .idle
        countdownHUD.hide()
        showMainWindow()
    }

    func stopRecording() {
        guard case .recording = phase else { return }
        phase = .saving
        stopWatchingRecordedArea()
        let track = mouseTracker.stop()
        Task {
            do {
                let url = try await recorder.stop()
                let folder = url.flatMap { finishRecording($0, track: track) }
                phase = .idle
                selectedRecording = url
                status = nil
                if let folder {
                    // A project is recorded to be edited, so it opens straight in the editor.
                    loadRecordings()
                    editing = .project(folder)
                } else {
                    showRecordings()
                }
            } catch {
                recordingFailed(error)
            }
            showMainWindow()
            recordingBar.hide()
            menuBarStop.hide()
            await refreshWindows()
        }
    }

    private func recordingFailed(_ error: Error) {
        guard phase != .idle else { return }
        phase = .idle
        stopWatchingRecordedArea()
        let track = mouseTracker.stop()
        Log.error("recording failed: \(Log.describe(error))")
        if let partial = recorder.outputURL.flatMap(Recorder.existing) {
            _ = finishRecording(partial, track: track)
            selectedRecording = partial
            status = "Recording stopped early: \(error.localizedDescription) What was recorded so far was saved."
        } else {
            status = "Recording failed: \(error.localizedDescription) Details are in \(Log.fileURL.path)."
            // Nothing was recorded, so the project folder made for it is still empty.
            if let folder = pendingProject?.folder,
               (try? FileManager.default.contentsOfDirectory(atPath: folder.path))?.isEmpty == true {
                try? FileManager.default.removeItem(at: folder)
            }
            pendingProject = nil
        }
        showRecordings()
        showMainWindow()
        countdownHUD.hide()
        recordingBar.hide()
        menuBarStop.hide()
    }

    // The main window steps aside while recording; the floating bar and the
    // countdown badge are panels, which `canBecomeMain` leaves alone.
    private func hideMainWindow() {
        steppedAside = NSApp.windows.filter { $0.canBecomeMain && $0.isVisible }
        steppedAside.forEach { $0.orderOut(nil) }
    }

    private func showMainWindow() {
        NSApp.activate()
        // `activate()` is only a request since macOS 14, so a failure while another app is
        // in front would otherwise leave rec's window, and its error, behind that app.
        // A hidden window reports `canBecomeMain == false`, hence the list kept on hiding.
        let windows = steppedAside.isEmpty ? NSApp.windows.filter(\.canBecomeMain) : steppedAside
        steppedAside = []
        for window in windows {
            window.orderFrontRegardless()
            window.makeKey()
        }
    }

    // MARK: Files

    static var recordingsFolder: URL {
        FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask)[0].appendingPathComponent("Rec", isDirectory: true)
    }

    /// Where project-mode recordings live, each in its own `.recproj` folder.
    static var projectsFolder: URL {
        recordingsFolder.appendingPathComponent("Projects", isDirectory: true)
    }

    func openRecordingsFolder() {
        let dir = Self.recordingsFolder
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        NSWorkspace.shared.open(dir)
    }

    func openEditor(_ recording: Recording) {
        selectedRecording = recording.url
        editing = recording.projectURL.map { .project($0) } ?? .video(recording.url)
    }

    func closeEditor() {
        editing = nil
        loadRecordings()
        browserTab = .recordings
    }

    private func showRecordings() {
        if browserTab == .recordings { loadRecordings() } else { browserTab = .recordings }
    }

    /// Saves what goes with a finished recording: its mouse track, and for a project its
    /// `project.json`. Returns the project's folder for a project.
    private func finishRecording(_ url: URL, track: MouseTrack?) -> URL? {
        guard let (folder, project) = pendingProject else {
            if let track { Sidecar.save(track, for: url, kind: .mouse) }
            return nil
        }
        pendingProject = nil
        let encoder = JSONEncoder()
        do {
            if let track {
                try encoder.encode(track).write(to: folder.appendingPathComponent(RecProject.mouseFile), options: .atomic)
            }
            try encoder.encode(project).write(to: folder.appendingPathComponent(RecProject.projectFile), options: .atomic)
        } catch {
            Log.error("save project \(folder.lastPathComponent): \(Log.describe(error))")
        }
        return folder
    }

    /// The window as it is on screen, at the display's full pixel density, for a project's raw recording.
    private static func rawPreset(for frame: CGRect) -> VideoPreset {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        let center = CGPoint(x: frame.midX, y: primaryHeight - frame.midY)
        let scale = (NSScreen.screens.first { $0.frame.contains(center) } ?? NSScreen.main)?.backingScaleFactor ?? 2
        func even(_ v: CGFloat) -> Int { max(2, Int((v * scale / 2).rounded()) * 2) }
        return VideoPreset(id: "raw", name: "Raw", width: even(frame.width), height: even(frame.height))
    }

    private static func makeProjectURL(app: String) -> URL {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        let name = "\(app) - \(formatter.string(from: Date()))".replacingOccurrences(of: "/", with: "-")
        return projectsFolder.appendingPathComponent(name).appendingPathExtension(RecProject.fileExtension)
    }

    private static func makeOutputURL(preset: VideoPreset, app: String) -> URL {
        let dir = recordingsFolder
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        // "/" can't be in a file name, so "X / Twitter" becomes "X - Twitter".
        let name = "\(app) - \(preset.name) - \(formatter.string(from: Date()))"
            .replacingOccurrences(of: " / ", with: " - ")
            .replacingOccurrences(of: "/", with: "-")
        return dir.appendingPathComponent("\(name).mp4")
    }
}
