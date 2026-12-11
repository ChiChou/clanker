import AppKit
import RecCore
import SwiftUI

/// The editor's right-hand pane: the selected zoom's settings, or the recording's when none is selected.
struct EditorInspector: View {
    @ObservedObject var editor: EditorModel

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let segment = editor.selectedSegment {
                        SegmentSettings(editor: editor, segment: segment)
                    } else {
                        ProjectSettings(editor: editor)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 16)
                .padding(.bottom, 20)
            }
            .scrollIndicators(.never)
            ExportStatus(editor: editor).padding(16)
        }
        .background(Theme.background)
    }
}

private struct ProjectSettings: View {
    @ObservedObject var editor: EditorModel

    var body: some View {
        if editor.isProject {
            OutputSettings(editor: editor)
        }
        if !editor.project.segments.isEmpty || outsideClicks > 0 {
            InspectorSection(title: "Zooms", padding: 0) {
                if !editor.project.segments.isEmpty {
                    HStack {
                        Text("\(editor.project.segments.count) zoom\(editor.project.segments.count == 1 ? "" : "s")")
                            .font(.system(size: 12))
                        Spacer()
                        Button("Remove All", role: .destructive) { editor.project.segments = [] }
                            .buttonStyle(.link)
                            .font(.system(size: 11))
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                }
                if outsideClicks > 0 {
                    if !editor.project.segments.isEmpty { RowDivider() }
                    Label("\(outsideClicks) click\(outsideClicks == 1 ? "" : "s") outside the frame", systemImage: "circle.dashed")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.warn)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .help("Hollow on the timeline. Auto Zoom skips them.")
                }
            }
        }
        InspectorSection(title: "Effects", padding: 0) {
            effectToggle("Highlight clicks", isOn: $editor.project.highlightClicks,
                         help: "Draw a ripple where each click lands")
            if editor.track != nil {
                RowDivider()
                effectToggle("Draw cursor", isOn: $editor.project.showCursor,
                             help: editor.isProject
                                ? "Draw the cursor from the mouse track; projects are recorded without it"
                                : "This recording already shows the real cursor")
                if editor.project.showCursor {
                    RowDivider()
                    labeledSlider("Cursor size", value: $editor.project.cursorScale, in: 0.8...2.5,
                                  label: String(format: "%.1f×", editor.project.cursorScale))
                    RowDivider()
                    labeledSlider("Cursor smoothing", value: $editor.project.cursorSmoothing, in: 0...1,
                                  label: editor.project.cursorSmoothing < 0.05 ? "Off" : String(format: "%.0f%%", editor.project.cursorSmoothing * 100))
                }
            }
        }
    }

    private var outsideClicks: Int { editor.clicks.filter { !$0.isInside }.count }

    private func effectToggle(_ title: String, isOn: Binding<Bool>, help: String) -> some View {
        HStack {
            Text(title).font(.system(size: 12))
            Spacer()
            Toggle(title, isOn: isOn)
                .toggleStyle(.switch)
                .controlSize(.mini)
                .labelsHidden()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .help(help)
    }

    private func labeledSlider(_ title: String, value: Binding<Double>, in range: ClosedRange<Double>, label: String) -> some View {
        VStack(spacing: 4) {
            HStack {
                Text(title).font(.system(size: 12))
                Spacer()
                Text(label).font(.system(size: 12, weight: .semibold).monospacedDigit())
            }
            Slider(value: value, in: range)
                .controlSize(.small)
                .tint(Theme.accent)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}

/// A project's output: its size, and how the raw recording is fitted into that shape.
private struct OutputSettings: View {
    @ObservedObject var editor: EditorModel

    /// Which way the recording is cropped when filling: true when its top and bottom are cut.
    private var cropsVertically: Bool {
        let source = editor.videoSize
        return source.width / max(source.height, 1) < editor.output.aspectRatio
    }

    private var cropsAnything: Bool {
        let source = editor.videoSize
        return abs(source.width / max(source.height, 1) - editor.output.aspectRatio) > 0.01
    }

    var body: some View {
        InspectorSection(title: "Output", padding: 4) {
            ForEach(VideoPreset.all) { preset in
                let selected = editor.output == preset
                Button {
                    editor.output = preset
                } label: {
                    HStack(spacing: 10) {
                        RoundedRectangle(cornerRadius: 2)
                            .strokeBorder(selected ? Theme.accent : Theme.muted.opacity(0.6), lineWidth: 1.2)
                            .aspectRatio(preset.aspectRatio, contentMode: .fit)
                            .frame(width: 16, height: 16)
                        Text(preset.name).font(.system(size: 12, weight: selected ? .semibold : .regular))
                        Spacer()
                        Text(preset.sizeLabel)
                            .font(.system(size: 11).monospacedDigit())
                            .foregroundStyle(Theme.muted)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(selected ? Theme.accent.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 7))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        InspectorSection(title: "Framing", padding: 12) {
            VStack(alignment: .leading, spacing: 10) {
                Picker("Framing", selection: $editor.framing.mode) {
                    Text("Fill").tag(Framing.Mode.fill)
                    Text("Fit").tag(Framing.Mode.fit)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                if cropsAnything && editor.framing.mode == .fill {
                    VStack(spacing: 4) {
                        Slider(value: cropsVertically ? $editor.framing.anchor.y : $editor.framing.anchor.x, in: 0...1)
                            .controlSize(.small)
                            .tint(Theme.accent)
                        HStack {
                            Text(cropsVertically ? "Top" : "Left")
                            Spacer()
                            Text(cropsVertically ? "Bottom" : "Right")
                        }
                        .font(.system(size: 10))
                        .foregroundStyle(Theme.muted)
                    }
                }
            }
        }
    }
}

private struct SegmentSettings: View {
    @ObservedObject var editor: EditorModel
    let segment: ZoomSegment

    private var index: Int { (editor.project.segments.firstIndex { $0.id == segment.id } ?? 0) + 1 }

    private func binding<T>(_ key: WritableKeyPath<ZoomSegment, T>) -> Binding<T> {
        Binding(get: { segment[keyPath: key] }, set: { value in editor.update(segment.id) { $0[keyPath: key] = value } })
    }

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("Zoom \(index) of \(editor.project.segments.count)")
                    .font(.system(size: 14, weight: .semibold))
                Text("\(clock(segment.start)) – \(clock(segment.end)) · \(String(format: "%.1fs", segment.duration))")
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(Theme.muted)
            }
            Spacer()
            IconButton(symbol: "trash", help: "Remove this zoom (Delete)") { editor.deleteSelected() }
            IconButton(symbol: "xmark", help: "Done") { editor.selectedSegmentID = nil }
        }
        .padding(.horizontal, 4)

        InspectorSection(title: "Zoom", padding: 12) {
            VStack(spacing: 6) {
                HStack {
                    Text("Scale").font(.system(size: 12))
                    Spacer()
                    Text(String(format: "%.1f×", segment.scale))
                        .font(.system(size: 12, weight: .semibold).monospacedDigit())
                }
                Slider(value: binding(\.scale), in: 1...3, step: 0.1)
                    .controlSize(.small)
                    .tint(Theme.accent)
            }
        }

        InspectorSection(title: "Focus", padding: 12) {
            VStack(alignment: .leading, spacing: 10) {
                Picker("Focus", selection: Binding(
                    get: { segment.focus == .cursor ? 0 : 1 },
                    set: { value in
                        editor.update(segment.id) { $0.focus = value == 0 ? .cursor : .point(x: 0.5, y: 0.5) }
                        editor.pickingFocus = value == 1
                    }
                )) {
                    Text("Follow Cursor").tag(0)
                    Text("Fixed Point").tag(1)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .disabled(editor.track == nil && segment.focus != .cursor)

                if case .point(let x, let y) = segment.focus {
                    HStack {
                        Text(String(format: "%.0f%%, %.0f%% of the frame", x * 100, y * 100))
                            .font(.system(size: 11).monospacedDigit())
                            .foregroundStyle(Theme.muted)
                        Spacer()
                        Button(editor.pickingFocus ? "Cancel" : "Pick on Video") { editor.pickingFocus.toggle() }
                            .buttonStyle(PillButtonStyle(fill: editor.pickingFocus ? Theme.cardHover : Theme.accent))
                    }
                }
                Divider().overlay(Theme.separator)
                HStack {
                    Text("Spotlight").font(.system(size: 12))
                    Spacer()
                    Toggle("Spotlight", isOn: binding(\.spotlight))
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                        .labelsHidden()
                }
                .help("Dim everything outside a circle around the focus while zoomed in")
            }
        }

        InspectorSection(title: "Motion", padding: 12) {
            VStack(alignment: .leading, spacing: 10) {
                MotionPreview(segment: segment)
                    .frame(height: 70)
                Picker("Easing", selection: binding(\.easing)) {
                    ForEach(Easing.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                VStack(spacing: 6) {
                    HStack {
                        Text("Ease in and out").font(.system(size: 12))
                        Spacer()
                        Text(String(format: "%.1fs", segment.ramp))
                            .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    }
                    Slider(value: binding(\.ramp), in: 0.2...1.5, step: 0.05)
                        .controlSize(.small)
                        .tint(Theme.accent)
                }
            }
        }
    }
}

/// The zoom's motion over its length, with its four keyframes: start, fully in, leaving, end.
private struct MotionPreview: View {
    let segment: ZoomSegment

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let rampX = segment.effectiveRamp / max(segment.duration, 0.001) * w
            ZStack(alignment: .topLeading) {
                Path { p in
                    p.move(to: CGPoint(x: 0, y: h - 0.5))
                    p.addLine(to: CGPoint(x: w, y: h - 0.5))
                }
                .stroke(Theme.separator, lineWidth: 1)
                WeightCurve(segment: segment)
                    .fill(LinearGradient(colors: [Theme.accent.opacity(0.35), Theme.accent.opacity(0.02)], startPoint: .top, endPoint: .bottom))
                WeightCurve(segment: segment, closed: false)
                    .stroke(Theme.accent, style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
                ForEach(Array([0, rampX, w - rampX, w].enumerated()), id: \.offset) { i, x in
                    Rectangle()
                        .fill(i == 0 || i == 3 ? Theme.background : Theme.accent)
                        .overlay(Rectangle().strokeBorder(Theme.accent, lineWidth: 1.2))
                        .frame(width: 7, height: 7)
                        .rotationEffect(.degrees(45))
                        .position(x: min(max(x, 5), w - 5), y: i == 0 || i == 3 ? h - 1 : h - h * 0.62)
                }
            }
        }
        .animation(.easeInOut(duration: 0.25), value: segment.ramp)
        .accessibilityHidden(true)
    }
}

private struct ExportStatus: View {
    @ObservedObject var editor: EditorModel

    var body: some View {
        switch editor.exportState {
        case .idle:
            EmptyView()
        case .exporting(let progress):
            VStack(alignment: .leading, spacing: 6) {
                Text("Exporting… \(Int(progress * 100))%")
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                ProgressView(value: progress).tint(Theme.accent)
            }
        case .done(let url):
            VStack(alignment: .leading, spacing: 8) {
                Callout(text: "Exported \(url.lastPathComponent).")
                HStack(spacing: 6) {
                    Button("Play") { NSWorkspace.shared.open(url) }
                        .buttonStyle(PillButtonStyle(fill: Theme.accent))
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                        .buttonStyle(PillButtonStyle(fill: Theme.cardHover))
                }
            }
        case .failed(let message):
            Callout(text: message)
        }
    }
}
