import AppKit
import RecCore
import SwiftUI

/// Floating timer and Stop button shown above the target window while recording.
/// Only the target app is captured, so it never appears in the video.
@MainActor
final class RecordingBar {
    private unowned let model: AppModel
    private var panel: NSPanel?

    init(model: AppModel) {
        self.model = model
    }

    /// `frame` is the target window in Quartz (top-left origin) coordinates.
    func show(near frame: CGRect) {
        let size = CGSize(width: 300, height: 44)
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        let window = Geometry.flip(frame, primaryScreenHeight: primaryHeight)
        let screen = NSScreen.screens.first { $0.frame.contains(CGPoint(x: window.midX, y: window.midY)) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? window

        // Just above the window, else just below it. A window that fills the screen leaves no
        // room for either, so the bar goes to the bottom edge, over the part a crop drops first,
        // rather than over the window's toolbar.
        var origin = CGPoint(x: window.midX - size.width / 2, y: window.maxY + 10)
        if origin.y + size.height > visible.maxY - 10 {
            origin.y = window.minY - size.height - 10
            if origin.y < visible.minY + 10 {
                origin.y = visible.minY + 10
            }
        }
        let rect = Geometry.clamp(CGRect(origin: origin, size: size), into: visible, margin: 10)

        let panel = panel ?? makePanel()
        panel.setFrame(rect, display: true)
        panel.orderFrontRegardless()
        self.panel = panel
    }

    func hide() {
        panel?.orderOut(nil)
    }

    private func makePanel() -> NSPanel {
        let panel = FloatingPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isMovableByWindowBackground = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = FirstMouseHostingView(rootView: RecordingBarView().environmentObject(model))
        return panel
    }
}

final class FloatingPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// Lets buttons in floating panels work on the first click without activating Rec.
final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private struct RecordingBarView: View {
    @EnvironmentObject var model: AppModel
    @State private var pulse = false

    var body: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(Theme.accent)
                .frame(width: 10, height: 10)
                .opacity(pulse ? 0.35 : 1)
                .animation(.easeInOut(duration: 0.8).repeatForever(), value: pulse)
                .onAppear { pulse = true }

            switch model.phase {
            case .recording(let since):
                TimelineView(.periodic(from: since, by: 1)) { context in
                    Text(elapsed(from: since, to: context.date))
                        .font(.system(size: 14, weight: .semibold).monospacedDigit())
                }
                if model.outOfFrame {
                    Label("Out of frame", systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.warn)
                        .lineLimit(1)
                        .help("None of the app's windows is in the recorded area, so the video is black. Move the window back, or stop and record again.")
                } else {
                    Text(model.preset.name)
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.muted)
                        .lineLimit(1)
                }
                Spacer()
                Button {
                    model.stopRecording()
                } label: {
                    HStack(spacing: 5) {
                        RoundedRectangle(cornerRadius: 2).fill(.white).frame(width: 8, height: 8)
                        Text("Stop")
                    }
                }
                .buttonStyle(PillButtonStyle(fill: Theme.accent))
            case .saving:
                Text("Saving…").font(.system(size: 13, weight: .semibold))
                Spacer()
                ProgressView().controlSize(.small)
            case .idle, .countdown:
                Spacer()
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background.opacity(0.94), in: Capsule())
        .foregroundStyle(Theme.text)
        .environment(\.colorScheme, .dark)
    }
}

func elapsed(from start: Date, to now: Date) -> String {
    let s = max(0, Int(now.timeIntervalSince(start)))
    return String(format: "%02d:%02d", s / 60, s % 60)
}
