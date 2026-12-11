import AVFoundation
import AVKit
import AppKit
import RecCore
import SwiftUI

enum BrowserTab: Hashable {
    case windows
    case recordings
}

/// A quick recording (a finished video) or a project (a raw recording in a `.recproj` folder).
struct Recording: Identifiable, Hashable {
    /// The video: the recording itself, or a project's raw capture.
    let url: URL
    let date: Date
    let bytes: Int64
    /// The mouse was tracked while recording, so zooms can follow the cursor.
    var hasMouseData = false
    var hasEdits = false
    /// The `.recproj` folder, for a project.
    var projectURL: URL?
    /// A project's output size, for the list.
    var outputName: String?
    var id: URL { url }
    var name: String { (projectURL ?? url).deletingPathExtension().lastPathComponent }
    var isProject: Bool { projectURL != nil }
}

/// Read from the file after listing; `unreadable` marks a file AVFoundation can't open,
/// such as one left behind by a failed recording.
struct RecordingInfo {
    var duration: Double?
    var pixelSize: CGSize?
    var thumbnail: NSImage?
    var unreadable = false
}

extension AppModel {
    func loadRecordings() {
        let keys: [URLResourceKey] = [.creationDateKey, .fileSizeKey]
        let files = (try? FileManager.default.contentsOfDirectory(
            at: Self.recordingsFolder, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]
        )) ?? []
        recordings = files
            .filter { ["mp4", "mov"].contains($0.pathExtension.lowercased()) }
            .map { url in
                let values = try? url.resourceValues(forKeys: Set(keys))
                return Recording(url: url, date: values?.creationDate ?? .distantPast, bytes: Int64(values?.fileSize ?? 0),
                                 hasMouseData: Sidecar.exists(for: url, kind: .mouse),
                                 hasEdits: Sidecar.exists(for: url, kind: .edits))
            }
        recordings = (recordings + loadProjects()).sorted { $0.date > $1.date }
        let urls = Set(recordings.map(\.url))
        if selectedRecording.map({ !urls.contains($0) }) ?? true {
            selectedRecording = recordings.first?.url
        }
        recordingInfo = recordingInfo.filter { urls.contains($0.key) }
        for recording in recordings where recordingInfo[recording.url] == nil {
            recordingInfo[recording.url] = RecordingInfo()
            Task { recordingInfo[recording.url] = await Self.readInfo(recording.url) }
        }
    }

    private func loadProjects() -> [Recording] {
        let folders = (try? FileManager.default.contentsOfDirectory(
            at: Self.projectsFolder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
        )) ?? []
        return folders.filter { $0.pathExtension == RecProject.fileExtension }.compactMap { folder in
            let raw = folder.appendingPathComponent(RecProject.rawFile)
            guard let size = (try? raw.resourceValues(forKeys: [.fileSizeKey]))?.fileSize else { return nil }
            let project = (try? Data(contentsOf: folder.appendingPathComponent(RecProject.projectFile)))
                .flatMap { try? JSONDecoder().decode(RecProject.self, from: $0) }
            return Recording(
                url: raw,
                date: project?.created ?? (try? folder.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? .distantPast,
                bytes: Int64(size),
                hasMouseData: FileManager.default.fileExists(atPath: folder.appendingPathComponent(RecProject.mouseFile).path),
                hasEdits: !(project?.edits.segments.isEmpty ?? true),
                projectURL: folder,
                outputName: project?.outputPreset.name
            )
        }
    }

    func play(_ recording: Recording) {
        NSWorkspace.shared.open(recording.url)
    }

    func reveal(_ recording: Recording) {
        NSWorkspace.shared.activateFileViewerSelecting([recording.projectURL ?? recording.url])
    }

    var selectedRecordingItem: Recording? {
        recordings.first { $0.url == selectedRecording }
    }

    func moveToTrash(_ recording: Recording) {
        do {
            if let folder = recording.projectURL {
                try FileManager.default.trashItem(at: folder, resultingItemURL: nil)
            } else {
                try FileManager.default.trashItem(at: recording.url, resultingItemURL: nil)
                Sidecar.trash(for: recording.url)
            }
            // Select the next one down, so clearing out a run of failed takes is one click each.
            if selectedRecording == recording.url, let index = recordings.firstIndex(of: recording) {
                let rest = recordings.filter { $0 != recording }
                selectedRecording = rest.isEmpty ? nil : rest[min(index, rest.count - 1)].url
            }
        } catch {
            status = "Couldn't move \(recording.name) to the Trash: \(error.localizedDescription)"
        }
        loadRecordings()
    }

    private nonisolated static func readInfo(_ url: URL) async -> RecordingInfo {
        let asset = AVURLAsset(url: url)
        guard let duration = try? await asset.load(.duration).seconds, duration.isFinite, duration > 0,
              let track = try? await asset.loadTracks(withMediaType: .video).first
        else { return RecordingInfo(unreadable: true) }
        var info = RecordingInfo(duration: duration)
        info.pixelSize = try? await track.load(.naturalSize)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.maximumSize = CGSize(width: 320, height: 320)
        generator.appliesPreferredTrackTransform = true
        let time = CMTime(seconds: min(1, duration / 2), preferredTimescale: 600)
        if let (image, _) = try? await generator.image(at: time) {
            info.thumbnail = NSImage(cgImage: image, size: .zero)
        }
        return info
    }
}

struct RecordingsList: View {
    @EnvironmentObject var model: AppModel
    let query: String

    private var filtered: [Recording] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return model.recordings }
        return model.recordings.filter { $0.name.localizedCaseInsensitiveContains(q) }
    }

    var body: some View {
        if model.recordings.isEmpty {
            Placeholder(text: "No recordings yet")
        } else if filtered.isEmpty {
            Placeholder(text: "No recordings match “\(query)”")
        } else {
            ScrollView {
                LazyVStack(spacing: 4) {
                    ForEach(filtered) { recording in
                        RecordingRow(
                            recording: recording,
                            info: model.recordingInfo[recording.url],
                            selected: recording.url == model.selectedRecording
                        )
                    }
                }
                .padding(20)
            }
        }
    }
}

private struct RecordingRow: View {
    @EnvironmentObject var model: AppModel
    let recording: Recording
    let info: RecordingInfo?
    let selected: Bool
    @State private var hover = false

    var body: some View {
        HStack(spacing: 12) {
            thumbnail
                .frame(width: 128, height: 72)
                .background(Color.black)
                .clipShape(RoundedRectangle(cornerRadius: 6))
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(recording.name)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if recording.isProject { Tag(text: "Studio") }
                    if recording.hasEdits { Tag(text: "Edited") }
                    if recording.hasMouseData {
                        Image(systemName: "cursorarrow.motionlines")
                            .font(.system(size: 10))
                            .foregroundStyle(Theme.muted)
                            .help("Mouse tracked: zooms can follow the cursor")
                    }
                }
                Text(details)
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(info?.unreadable == true ? Theme.warn : Theme.muted)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            HStack(spacing: 2) {
                IconButton(symbol: "wand.and.sparkles", help: "Edit zooms") { model.openEditor(recording) }
                    .disabled(info?.unreadable == true)
                IconButton(symbol: "play.fill", help: "Play in your video player") { model.play(recording) }
                    .disabled(info?.unreadable == true)
                IconButton(symbol: "folder", help: "Show in Finder") { model.reveal(recording) }
                IconButton(symbol: "trash", help: "Move to Trash") { model.moveToTrash(recording) }
            }
        }
        .padding(8)
        .contentShape(Rectangle())
        .background(
            selected ? Theme.accent.opacity(0.14) : (hover ? Theme.card : .clear),
            in: RoundedRectangle(cornerRadius: 10)
        )
        .onHover { hover = $0 }
        .onTapGesture(count: 2) { if info?.unreadable != true { model.openEditor(recording) } }
        .onTapGesture { model.selectedRecording = recording.url }
        .contextMenu {
            Button("Edit…") { model.openEditor(recording) }
                .disabled(info?.unreadable == true)
            Button("Play") { model.play(recording) }
                .disabled(info?.unreadable == true)
            Button("Show in Finder") { model.reveal(recording) }
            Divider()
            Button("Move to Trash", role: .destructive) { model.moveToTrash(recording) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(recording.name)
    }

    @ViewBuilder private var thumbnail: some View {
        if let image = info?.thumbnail {
            Image(nsImage: image).resizable().aspectRatio(contentMode: .fit)
        } else if info?.unreadable == true {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.warn)
        } else {
            ProgressView().controlSize(.small)
        }
    }

    private var details: String {
        var parts: [String] = []
        if info?.unreadable == true {
            parts.append("Can't be played")
        } else {
            if let size = info?.pixelSize { parts.append(sizeText(size)) }
            if let duration = info?.duration { parts.append(durationText(duration)) }
        }
        parts.append(ByteCountFormatter.string(fromByteCount: recording.bytes, countStyle: .file))
        parts.append(recording.date.formatted(date: .abbreviated, time: .shortened))
        return parts.joined(separator: " · ")
    }
}

/// The right-hand pane of the Recordings tab: the selected recording, playable in place.
struct RecordingDetail: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        let recording = model.selectedRecordingItem
        VStack(spacing: 0) {
            ScrollView {
                if let recording {
                    RecordingSummary(recording: recording, info: model.recordingInfo[recording.url])
                        .padding(.horizontal, 16)
                        .padding(.top, 16)
                        .padding(.bottom, 20)
                } else {
                    VStack(spacing: 6) {
                        Image(systemName: "film.stack")
                            .font(.system(size: 22, weight: .light))
                        if !model.recordings.isEmpty {
                            Text("Pick a recording").font(.system(size: 11))
                        }
                    }
                    .foregroundStyle(Theme.muted)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 120)
                }
            }
            .scrollIndicators(.never)
            HStack(spacing: 8) {
                if let recording {
                    Button {
                        model.moveToTrash(recording)
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(BigButtonStyle(fill: Theme.card, foreground: Theme.text))
                    .help("Move to Trash")
                    .accessibilityLabel("Move to Trash")
                    Button {
                        model.reveal(recording)
                    } label: {
                        Image(systemName: "folder")
                    }
                    .buttonStyle(BigButtonStyle(fill: Theme.card, foreground: Theme.text))
                    .help("Show in Finder")
                    .accessibilityLabel("Show in Finder")
                }
                if let recording, model.recordingInfo[recording.url]?.unreadable != true {
                    Button {
                        model.openEditor(recording)
                    } label: {
                        Label("Edit", systemImage: "wand.and.sparkles")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(BigButtonStyle(fill: Theme.accent, foreground: .white))
                    .help("Add zoom, focus and click effects (double-click a recording)")
                } else {
                    Button {
                        model.browserTab = .windows
                    } label: {
                        HStack(spacing: 6) {
                            Circle().fill(.white).frame(width: 8, height: 8)
                            Text("New Recording")
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(BigButtonStyle(fill: Theme.accent, foreground: .white))
                    .help("Pick a window to record")
                }
            }
            .padding(16)
        }
        .background(Theme.background.ignoresSafeArea())
    }
}

private struct RecordingSummary: View {
    @EnvironmentObject var model: AppModel
    let recording: Recording
    let info: RecordingInfo?

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 8) {
                if info?.unreadable == true {
                    Theme.panel
                        .aspectRatio(16 / 9, contentMode: .fit)
                        .overlay {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 20))
                                .foregroundStyle(Theme.warn)
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                } else {
                    RecordingPlayer(url: recording.url, aspect: info?.pixelSize.map { $0.width / $0.height } ?? 16 / 9)
                }
                Text(recording.name)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(3)
                    .textSelection(.enabled)
                    .padding(.horizontal, 4)
            }
            if info?.unreadable == true {
                Callout(text: "Can't be played. Probably left by a failed recording.")
            }
            InspectorSection(title: "Details", padding: 0) {
                if let size = info?.pixelSize {
                    InfoRow(label: "Video", value: sizeText(size))
                    RowDivider()
                }
                if let duration = info?.duration {
                    InfoRow(label: "Length", value: durationText(duration))
                    RowDivider()
                }
                InfoRow(label: "File size", value: ByteCountFormatter.string(fromByteCount: recording.bytes, countStyle: .file))
                RowDivider()
                InfoRow(label: "Recorded", value: recording.date.formatted(date: .abbreviated, time: .shortened))
                RowDivider()
                InfoRow(label: "Mouse", value: recording.hasMouseData ? "Tracked" : "Not tracked")
                if let output = recording.outputName {
                    RowDivider()
                    InfoRow(label: "Renders to", value: output)
                }
            }
            if info?.unreadable != true {
                Button("Open in Default Player") { model.play(recording) }
                    .buttonStyle(.link)
                    .font(.system(size: 11))
                    .padding(.horizontal, 4)
            }
        }
    }
}

private struct InfoRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack {
            Text(label).foregroundStyle(Theme.muted)
            Spacer()
            Text(value).monospacedDigit()
        }
        .font(.system(size: 12))
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}

private struct RecordingPlayer: View {
    let url: URL
    let aspect: CGFloat

    var body: some View {
        PlayerView(url: url)
            .aspectRatio(aspect, contentMode: .fit)
            .frame(maxWidth: .infinity, maxHeight: 380)
            .background(Color.black)
            .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}

/// AppKit's player view. SwiftUI's `VideoPlayer` crashes on load in a SwiftPM build, because
/// its AVKit overlay can't find the superclass metadata it needs.
private struct PlayerView: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .inline
        view.showsFullScreenToggleButton = true
        view.player = AVPlayer(url: url)
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        guard (view.player?.currentItem?.asset as? AVURLAsset)?.url != url else { return }
        view.player?.pause()
        view.player = AVPlayer(url: url)
    }

    static func dismantleNSView(_ view: AVPlayerView, coordinator: ()) {
        view.player?.pause()
    }
}

func durationText(_ seconds: Double) -> String {
    let total = Int(seconds.rounded())
    return total >= 3600
        ? String(format: "%d:%02d:%02d", total / 3600, total / 60 % 60, total % 60)
        : String(format: "%d:%02d", total / 60, total % 60)
}

private struct Tag: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 9.5, weight: .semibold))
            .foregroundStyle(Theme.accent)
            .padding(.horizontal, 5)
            .padding(.vertical, 1.5)
            .background(Theme.accent.opacity(0.15), in: Capsule())
    }
}
