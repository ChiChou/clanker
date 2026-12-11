import SwiftUI
import AppKit
import PanicRoomCore

extension ReportKind {
    var color: Color {
        switch self {
        case .crash: return .red
        case .userFault: return .orange
        case .jetsam: return .purple
        case .cpuResource: return .blue
        case .diskWrites: return .teal
        case .wakeups: return .cyan
        case .hang: return .yellow
        case .panic: return .pink
        case .accessory: return .indigo
        case .reset: return .mint
        case .diagnostic: return .gray
        }
    }
}

extension Severity {
    var color: Color {
        switch self {
        case .critical: return .red
        case .warning: return .orange
        case .notice: return .blue
        case .info: return .secondary
        }
    }
    var symbol: String {
        switch self {
        case .critical: return "exclamationmark.octagon.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .notice: return "lightbulb.fill"
        case .info: return "info.circle.fill"
        }
    }
}

extension CrashGroup {
    var versionCount: Int { appVersions.count }
}

extension Report {
    var versionText: String { appVersion ?? "" }
    var osText: String { [osVersion, osBuild.map { "(\($0))" }].compactMap { $0 }.joined(separator: " ") }
    var exceptionText: String {
        if let c = terminationCodeHex, signal == "SIGKILL" { return "\(terminationNamespace ?? "") \(c)" }
        return [exceptionType, signal].compactMap { $0 }.joined(separator: " ")
    }
    var deviceText: String { device ?? "" }
}

struct KindBadge: View {
    var kind: ReportKind
    var compact = false
    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: kind.symbol)
            if !compact { Text(kind.label).lineLimit(1) }
        }
        .fixedSize()
        .font(.subheadline.weight(.medium))
        .padding(.horizontal, 6).padding(.vertical, 2)
        .background(kind.color.opacity(0.15), in: Capsule())
        .foregroundStyle(kind.color)
    }
}

struct StatTile: View {
    var title: String
    var value: String
    var subtitle: String? = nil
    var tint: Color = .accentColor

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(value)
                .font(.system(size: 28, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .foregroundStyle(tint)
            if let subtitle {
                Text(subtitle).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10))
    }
}

struct Card<Content: View>: View {
    var title: String
    var subtitle: String? = nil
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                if let subtitle { Text(subtitle).font(.subheadline).foregroundStyle(.secondary) }
            }
            content
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10))
    }
}

struct InsightRow: View {
    var insight: Insight
    var action: (() -> Void)? = nil

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: insight.severity.symbol)
                .foregroundStyle(insight.severity.color)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 3) {
                Text(insight.title).font(.callout.weight(.semibold))
                Text(insight.detail).font(.callout).foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if let action {
                Button("Show", action: action).controlSize(.small)
            }
        }
        .padding(10)
        .background(insight.severity.color.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
    }
}

/// A fast, selectable, monospaced text view for large raw reports.
struct RawTextView: NSViewRepresentable {
    var text: String

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        if let tv = scroll.documentView as? NSTextView {
            tv.isEditable = false
            tv.isSelectable = true
            tv.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
            tv.textContainerInset = NSSize(width: 8, height: 8)
            tv.isAutomaticLinkDetectionEnabled = false
            tv.usesFindBar = true
            tv.isIncrementalSearchingEnabled = true
        }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let tv = scroll.documentView as? NSTextView, tv.string != text else { return }
        tv.string = text
        tv.textColor = .labelColor
    }
}

func copyToPasteboard(_ s: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(s, forType: .string)
}

/// "10 Dec 15:49" — compact enough for table columns; the full date is in the tooltip.
let compactDate: DateFormatter = {
    let f = DateFormatter()
    f.setLocalizedDateFormatFromTemplate("dMMMHHmm")
    return f
}()

let shortDate: DateFormatter = {
    let f = DateFormatter()
    f.dateStyle = .short
    f.timeStyle = .short
    return f
}()
