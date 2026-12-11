import RecCore
import SwiftUI

/// The editor's timeline: a ruler, a lane of clicks, and a lane of zoom segments whose eased
/// ramps and four keyframes are drawn on each bar. Drag the background to scrub, a bar to move
/// it, and its edges to change where it starts and ends.
struct EditorTimeline: View {
    @ObservedObject var editor: EditorModel

    private let rulerHeight: CGFloat = 22
    private let clickLane: CGFloat = 18
    private let zoomLane: CGFloat = 44
    private let inset: CGFloat = 12

    var body: some View {
        GeometryReader { geo in
            let width = max(geo.size.width - inset * 2, 1)
            let scale = width / max(editor.duration, 0.001)
            ZStack(alignment: .topLeading) {
                Ruler(duration: editor.duration, scale: scale)
                    .frame(height: rulerHeight)
                    .offset(x: inset)

                laneBackground(y: rulerHeight + 6, height: clickLane, width: width)
                ForEach(Array(editor.clicks.enumerated()), id: \.offset) { _, click in
                    let color = click.button == 0 ? Theme.text.opacity(0.7) : Theme.warn
                    // Hollow: the click landed outside the recorded area, so it isn't in the video.
                    Circle()
                        .fill(click.isInside ? color : .clear)
                        .overlay(Circle().strokeBorder(click.isInside ? .clear : Theme.muted, lineWidth: 1))
                        .frame(width: 6, height: 6)
                        .offset(x: inset + click.t * scale - 3, y: rulerHeight + 6 + clickLane / 2 - 3)
                        .allowsHitTesting(false)
                }

                laneBackground(y: rulerHeight + 6 + clickLane + 6, height: zoomLane, width: width)
                ForEach(editor.project.segments) { segment in
                    SegmentBar(editor: editor, segment: segment, scale: scale)
                        .frame(width: max(segment.duration * scale, 8), height: zoomLane)
                        .offset(x: inset + segment.start * scale, y: rulerHeight + 6 + clickLane + 6)
                }

                Playhead()
                    .frame(width: 11, height: geo.size.height)
                    .offset(x: inset + editor.time * scale - 5.5)
                    .allowsHitTesting(false)
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        editor.player.pause()
                        editor.seek(to: (value.location.x - inset) / scale)
                    }
            )
            .simultaneousGesture(TapGesture().onEnded { editor.selectedSegmentID = nil })
        }
        .frame(height: rulerHeight + 6 + clickLane + 6 + zoomLane + 8)
    }

    private func laneBackground(y: CGFloat, height: CGFloat, width: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 6)
            .fill(Theme.panel)
            .frame(width: width, height: height)
            .offset(x: inset, y: y)
            .allowsHitTesting(false)
    }
}

private struct Ruler: View {
    let duration: Double
    let scale: CGFloat

    var body: some View {
        let steps: [Double] = [0.5, 1, 2, 5, 10, 15, 30, 60]
        let step: Double = steps.first { CGFloat($0) * scale >= 56 } ?? 120
        Canvas { context, size in
            let height: CGFloat = size.height
            var t: Double = 0
            while t <= duration + 0.0001 {
                let x: CGFloat = CGFloat(t) * scale
                context.fill(Path(CGRect(x: x, y: height - 6, width: 1, height: 6)), with: .color(Theme.muted.opacity(0.6)))
                let labelPoint = CGPoint(x: x + 3, y: height / 2 - 2)
                context.draw(
                    Text(rulerLabel(t)).font(.system(size: 10).monospacedDigit()).foregroundStyle(Theme.muted),
                    at: labelPoint, anchor: .leading
                )
                let minor: Double = step / 2
                if CGFloat(minor) * scale >= 14, t + minor <= duration {
                    context.fill(Path(CGRect(x: CGFloat(t + minor) * scale, y: height - 3, width: 1, height: 3)),
                                 with: .color(Theme.muted.opacity(0.35)))
                }
                t += step
            }
        }
        .allowsHitTesting(false)
    }

    private func rulerLabel(_ t: Double) -> String {
        t.truncatingRemainder(dividingBy: 1) == 0 ? "\(Int(t) / 60):" + String(format: "%02d", Int(t) % 60) : String(format: "%.1fs", t)
    }
}

private struct Playhead: View {
    var body: some View {
        VStack(spacing: 0) {
            Path { p in
                p.move(to: .zero)
                p.addLine(to: CGPoint(x: 11, y: 0))
                p.addLine(to: CGPoint(x: 5.5, y: 7))
                p.closeSubpath()
            }
            .fill(Theme.accent)
            .frame(width: 11, height: 7)
            Rectangle().fill(Theme.accent).frame(width: 1.5)
        }
    }
}

/// One zoom segment: its eased weight drawn as a filled curve, keyframe diamonds where the
/// zoom starts, arrives, leaves and ends, and handles to drag its edges.
private struct SegmentBar: View {
    @ObservedObject var editor: EditorModel
    let segment: ZoomSegment
    let scale: CGFloat
    @State private var dragStart: ZoomSegment?
    @State private var hover = false

    private var selected: Bool { editor.selectedSegmentID == segment.id }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 7)
                    .fill(Theme.accent.opacity(selected ? 0.22 : (hover ? 0.16 : 0.12)))
                WeightCurve(segment: segment)
                    .fill(LinearGradient(colors: [Theme.accent.opacity(selected ? 0.55 : 0.4), Theme.accent.opacity(0.08)],
                                         startPoint: .top, endPoint: .bottom))
                    .padding(.vertical, 4)
                WeightCurve(segment: segment, closed: false)
                    .stroke(Theme.accent.opacity(0.9), lineWidth: 1.2)
                    .padding(.vertical, 4)
                RoundedRectangle(cornerRadius: 7)
                    .strokeBorder(Theme.accent.opacity(selected ? 1 : 0.5), lineWidth: selected ? 1.5 : 1)

                let ramp = segment.effectiveRamp / max(segment.duration, 0.001) * w
                ForEach([0, ramp, w - ramp, w], id: \.self) { x in
                    Keyframe(filled: x != 0 && x != w)
                        .offset(x: min(max(x, 5), w - 5) - 5, y: h - 12)
                }

                if w > 70 {
                    HStack(spacing: 4) {
                        Text(String(format: "%.1f×", segment.scale)).monospacedDigit()
                        Image(systemName: segment.focus == .cursor ? "cursorarrow" : "scope")
                        if segment.spotlight { Image(systemName: "light.max") }
                    }
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Theme.text)
                    .padding(.horizontal, 8)
                    .padding(.top, 5)
                }

                edgeHandle(leading: true).frame(width: 8, height: h)
                edgeHandle(leading: false).frame(width: 8, height: h).offset(x: w - 8)
            }
        }
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .onTapGesture { editor.selectedSegmentID = segment.id }
        .gesture(
            DragGesture(minimumDistance: 2)
                .onChanged { value in
                    let base = dragStart ?? segment
                    dragStart = base
                    editor.selectedSegmentID = segment.id
                    let dt = value.translation.width / scale
                    let shift = min(max(dt, -base.start), editor.duration - base.end)
                    editor.update(segment.id) {
                        $0.start = base.start + shift
                        $0.end = base.end + shift
                    }
                }
                .onEnded { _ in dragStart = nil }
        )
        .help("Drag to move, drag an edge to trim, click to edit")
    }

    private func edgeHandle(leading: Bool) -> some View {
        Rectangle()
            .fill(Color.white.opacity(0.001))
            .overlay(alignment: leading ? .leading : .trailing) {
                Capsule()
                    .fill(Theme.accent)
                    .frame(width: 3, height: 16)
                    .padding(.horizontal, 2)
                    .opacity(selected || hover ? 1 : 0)
            }
            .onHover { inside in
                if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
            }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let base = dragStart ?? segment
                        dragStart = base
                        editor.selectedSegmentID = segment.id
                        let dt = value.translation.width / scale
                        editor.update(segment.id) {
                            if leading {
                                $0.start = min(base.start + dt, base.end - 0.3)
                            } else {
                                $0.end = max(base.end + dt, base.start + 0.3)
                            }
                        }
                    }
                    .onEnded { _ in dragStart = nil }
            )
    }
}

/// A keyframe marker: hollow where the zoom starts and ends, filled where it is fully in.
private struct Keyframe: View {
    let filled: Bool

    var body: some View {
        Rectangle()
            .fill(filled ? Theme.accent : Theme.background)
            .overlay(Rectangle().strokeBorder(Theme.accent, lineWidth: 1.2))
            .frame(width: 7, height: 7)
            .rotationEffect(.degrees(45))
            .frame(width: 10, height: 10)
            .allowsHitTesting(false)
    }
}

/// The segment's zoom weight over its length: eased ramps up and down with a plateau between.
struct WeightCurve: Shape {
    let segment: ZoomSegment
    var closed = true

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let steps = 80
        for i in 0...steps {
            let f = Double(i) / Double(steps)
            let t = segment.start + f * segment.duration
            let w = i == 0 || i == steps ? 0 : segment.weight(at: t)
            let p = CGPoint(x: rect.minX + f * rect.width, y: rect.maxY - w * rect.height * 0.62)
            if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
        }
        if closed { path.closeSubpath() }
        return path
    }
}
