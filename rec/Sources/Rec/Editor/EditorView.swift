import AVKit
import RecCore
import SwiftUI

/// The post editor: the recording with its zooms applied, a timeline to place and shape them,
/// and an inspector for the selected zoom.
struct EditorView: View {
    @EnvironmentObject var model: AppModel
    @StateObject private var editor: EditorModel

    init(document: EditorDocument) {
        _editor = StateObject(wrappedValue: EditorModel(document: document))
    }

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 14) {
                EditorCanvas(editor: editor)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                Transport(editor: editor)
                EditorTimeline(editor: editor)
            }
            .padding(.horizontal, 20)
            .padding(.top, 16)
            .padding(.bottom, 18)
            EditorInspector(editor: editor)
                .frame(width: 300)
        }
        .background(Theme.background.ignoresSafeArea())
        .foregroundStyle(Theme.text)
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button {
                    model.closeEditor()
                } label: {
                    Label("Library", systemImage: "chevron.left")
                        .labelStyle(.titleAndIcon)
                }
                .help("Back to the library")
                .keyboardShortcut(.escape, modifiers: [])
            }
            ToolbarItem(placement: .principal) {
                Text(editor.name)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: 360)
            }
            ToolbarItem(placement: .primaryAction) {
                Button {
                    Task { await editor.export() }
                } label: {
                    Label(editor.isProject ? "Render" : "Export", systemImage: "square.and.arrow.up")
                        .labelStyle(.titleAndIcon)
                }
                .help(editor.isProject
                      ? "Render the final video at the chosen size, framing and zooms; the raw recording is kept"
                      : "Export a new video with the zooms applied")
                .disabled(!editor.ready || editor.exportState.isExporting)
            }
        }
        .onDeleteCommand { editor.deleteSelected() }
        .onDisappear { editor.close() }
        .onChange(of: editor.exportState) {
            if case .done = editor.exportState { model.loadRecordings() }
        }
    }
}

extension EditorModel.ExportState {
    var isExporting: Bool {
        if case .exporting = self { return true }
        return false
    }
}

/// The video, aspect-fit, with a marker for a fixed focus point and click-to-pick while picking one.
private struct EditorCanvas: View {
    @ObservedObject var editor: EditorModel

    var body: some View {
        PlayerSurface(player: editor.player)
            .aspectRatio(editor.outputSize, contentMode: .fit)
            .background(Color.black)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.separator))
            .overlay {
                GeometryReader { geo in
                    ZStack {
                        if let marker = focusMarker {
                            FocusMarker()
                                .position(x: marker.x * geo.size.width, y: marker.y * geo.size.height)
                        }
                        if editor.pickingFocus {
                            Color.black.opacity(0.001)
                                .contentShape(Rectangle())
                                .onTapGesture { location in
                                    editor.pickFocus(at: CGPoint(x: location.x / geo.size.width, y: location.y / geo.size.height))
                                }
                                .onHover { inside in
                                    if inside { NSCursor.crosshair.push() } else { NSCursor.pop() }
                                }
                            Text("Click the video to set the focus point")
                                .font(.system(size: 12, weight: .medium))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(.black.opacity(0.7), in: Capsule())
                                .frame(maxHeight: .infinity, alignment: .top)
                                .padding(.top, 12)
                                .allowsHitTesting(false)
                        }
                    }
                }
            }
            .overlay {
                if !editor.ready {
                    ProgressView().controlSize(.small)
                }
            }
    }

    /// Where the selected zoom's fixed point is in the preview, which shows the camera's view.
    private var focusMarker: CGPoint? {
        guard let segment = editor.selectedSegment, case .point(let x, let y) = segment.focus else { return nil }
        let p = editor.renderer.outputPoint(fromSource: CGPoint(x: x, y: y), at: editor.time)
        guard (0...1).contains(p.x), (0...1).contains(p.y) else { return nil }
        return p
    }
}

private struct FocusMarker: View {
    var body: some View {
        ZStack {
            Circle().strokeBorder(.white, lineWidth: 1.5).frame(width: 22, height: 22)
            Circle().fill(Theme.accent).frame(width: 6, height: 6)
        }
        .shadow(color: .black.opacity(0.6), radius: 3)
        .allowsHitTesting(false)
    }
}

/// AppKit's player view without controls. SwiftUI's `VideoPlayer` crashes on load in a SwiftPM
/// build, because its AVKit overlay can't find the superclass metadata it needs.
private struct PlayerSurface: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .none
        view.videoGravity = .resizeAspect
        view.player = player
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        if view.player !== player { view.player = player }
    }
}

private struct Transport: View {
    @ObservedObject var editor: EditorModel

    var body: some View {
        HStack(spacing: 6) {
            IconButton(symbol: "backward.frame.fill", help: "Previous frame (←)") { editor.step(by: -1) }
                .keyboardShortcut(.leftArrow, modifiers: [])
            Button {
                editor.togglePlay()
            } label: {
                Image(systemName: editor.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .frame(width: 34, height: 34)
                    .background(Theme.card, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.space, modifiers: [])
            .help(editor.isPlaying ? "Pause (Space)" : "Play (Space)")
            .accessibilityLabel(editor.isPlaying ? "Pause" : "Play")
            IconButton(symbol: "forward.frame.fill", help: "Next frame (→)") { editor.step(by: 1) }
                .keyboardShortcut(.rightArrow, modifiers: [])

            Text("\(clock(editor.time)) / \(clock(editor.duration))")
                .font(.system(size: 12).monospacedDigit())
                .foregroundStyle(Theme.muted)
                .padding(.leading, 6)

            Spacer()

            Button {
                editor.autoZoom()
            } label: {
                Label("Auto Zoom", systemImage: "wand.and.sparkles")
            }
            .buttonStyle(BigButtonStyle(fill: Theme.card, foreground: Theme.text))
            .disabled(editor.track == nil || editor.clicks.isEmpty)
            .help(editor.track == nil ? "This recording has no mouse data" : "Zoom in around each burst of clicks, replacing the current zooms")

            Button {
                editor.addSegment()
            } label: {
                Label("Add Zoom", systemImage: "plus.magnifyingglass")
            }
            .buttonStyle(BigButtonStyle(fill: Theme.accent, foreground: .white))
            .disabled(!editor.ready)
            .help("Add a zoom at the playhead")
        }
    }
}

func clock(_ seconds: Double) -> String {
    let s = max(0, seconds)
    return String(format: "%d:%05.2f", Int(s) / 60, s.truncatingRemainder(dividingBy: 60))
}
