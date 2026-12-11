import AppKit
import RecCore
import SwiftUI

/// A badge centered over the target window during the countdown, with a warning when the
/// window could not take the video's aspect ratio and a button to cancel. Only the target
/// app is captured, so the badge never appears in the video.
@MainActor
final class CountdownHUD {
    private var panel: NSPanel?
    private var state: CountdownState?

    /// `frame` is in Quartz (top-left origin) coordinates.
    func show(_ number: Int, warning: String?, over frame: CGRect, onCancel: @escaping () -> Void) {
        if let state {
            state.tick(number)
            return
        }

        let state = CountdownState(number: number, warning: warning)
        let content = FirstMouseHostingView(rootView: CountdownBadge(state: state, onCancel: onCancel))
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        let window = Geometry.flip(frame, primaryScreenHeight: primaryHeight)
        let screen = NSScreen.screens.first { $0.frame.contains(CGPoint(x: window.midX, y: window.midY)) } ?? NSScreen.main
        // Centered on the window, but a small window near a screen edge would push it off screen.
        let target = Geometry.clamp(Geometry.centered(content.fittingSize, in: window),
                                    into: screen?.visibleFrame ?? window, margin: 10)

        let panel = FloatingPanel(contentRect: target, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .screenSaver
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = content
        panel.orderFrontRegardless()
        self.panel = panel
        self.state = state
    }

    func hide() {
        panel?.orderOut(nil)
        panel = nil
        state = nil
    }
}

@MainActor
final class CountdownState: ObservableObject {
    @Published var number: Int
    let warning: String?

    init(number: Int, warning: String?) {
        self.number = number
        self.warning = warning
    }

    func tick(_ number: Int) {
        withAnimation(.spring(response: 0.35, dampingFraction: 0.7)) { self.number = number }
    }
}

struct CountdownBadge: View {
    @ObservedObject var state: CountdownState
    let onCancel: () -> Void

    var body: some View {
        VStack(spacing: 18) {
            Text(verbatim: "\(state.number)")
                .font(.system(size: 72, weight: .semibold).monospacedDigit())
                .foregroundStyle(Theme.text)
                .contentTransition(.numericText(countsDown: true))
                .frame(height: 86)
            if let warning = state.warning {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(Theme.warn)
                    Text(warning)
                        .foregroundStyle(Theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .font(.system(size: 11.5))
            }
            Button("Cancel", action: onCancel)
                .buttonStyle(BigButtonStyle(fill: Theme.cardHover, foreground: Theme.text))
                .keyboardShortcut(.cancelAction)
        }
        .padding(22)
        .frame(width: state.warning == nil ? 180 : 300)
        .background(Theme.background.opacity(0.92), in: RoundedRectangle(cornerRadius: 22))
        .environment(\.colorScheme, .dark)
    }
}
