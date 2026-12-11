import SwiftUI

enum Theme {
    static let background = Color(red: 0.07, green: 0.07, blue: 0.08)
    static let panel = Color(red: 0.10, green: 0.10, blue: 0.11)
    static let card = Color(red: 0.14, green: 0.14, blue: 0.155)
    static let cardHover = Color(red: 0.18, green: 0.18, blue: 0.20)
    static let separator = Color.white.opacity(0.07)
    static let text = Color(red: 0.95, green: 0.94, blue: 0.92)
    static let muted = Color(red: 0.58, green: 0.58, blue: 0.61)
    static let accent = Color(red: 1.0, green: 0.30, blue: 0.24)
    static let ok = Color(red: 0.35, green: 0.85, blue: 0.55)
    static let warn = Color(red: 1.0, green: 0.78, blue: 0.28)
}

struct SectionTitle: View {
    let title: String
    var body: some View {
        Text(title)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(Theme.muted)
    }
}

/// A titled group in the right-hand pane: a small heading over a rounded card.
struct InspectorSection<Content: View>: View {
    let title: String
    var padding: CGFloat = 4
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionTitle(title: title).padding(.leading, 4)
            VStack(spacing: 0) { content }
                .padding(padding)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.panel, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.separator))
        }
    }
}

/// A hairline between rows of an `InspectorSection`.
struct RowDivider: View {
    var body: some View {
        Theme.separator.frame(height: 1).padding(.horizontal, 8)
    }
}

/// A short message under the panel's buttons: a warning, or what the last action did.
struct Callout: View {
    let text: String

    var body: some View {
        Label {
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        } icon: {
            Image(systemName: "info.circle.fill").foregroundStyle(Theme.muted)
        }
        .font(.system(size: 11))
        .foregroundStyle(Theme.text.opacity(0.85))
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 8))
    }
}

struct AppIcon: View {
    let item: WindowItem
    let size: CGFloat

    var body: some View {
        if let icon = item.icon {
            Image(nsImage: icon).resizable().frame(width: size, height: size)
        } else {
            Image(systemName: "macwindow").frame(width: size, height: size)
        }
    }
}

struct Placeholder: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(Theme.muted)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct IconButton: View {
    let symbol: String
    let help: String
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .medium))
                .frame(width: 28, height: 28)
                .foregroundStyle(hover ? Theme.text : Theme.muted)
                .background(hover ? Theme.card : .clear, in: RoundedRectangle(cornerRadius: 7))
                .contentShape(Rectangle())
        }
        .onHover { hover = $0 }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
        .opacity(isEnabled ? 1 : 0.4)
    }
}

struct BigButtonStyle: ButtonStyle {
    let fill: Color
    let foreground: Color
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(foreground)
            .padding(.vertical, 9)
            .padding(.horizontal, 14)
            .background(fill.opacity(configuration.isPressed ? 0.75 : 1), in: RoundedRectangle(cornerRadius: 8))
            .opacity(isEnabled ? 1 : 0.4)
            .contentShape(RoundedRectangle(cornerRadius: 8))
    }
}

struct PillButtonStyle: ButtonStyle {
    let fill: Color
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(fill.opacity(configuration.isPressed ? 0.75 : 1), in: Capsule())
            .opacity(isEnabled ? 1 : 0.4)
            .contentShape(Capsule())
    }
}
