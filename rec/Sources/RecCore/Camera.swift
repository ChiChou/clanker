import CoreGraphics
import Foundation

/// How a zoom eases in and out.
public enum Easing: String, Codable, CaseIterable, Sendable {
    /// Cubic ease in and out: even and calm.
    case smooth
    /// Fast start, long settle: lands on the point quickly.
    case snappy
    /// Sine ease in and out: the softest start and finish.
    case gentle

    public var title: String {
        switch self {
        case .smooth: "Smooth"
        case .snappy: "Snappy"
        case .gentle: "Gentle"
        }
    }

    /// Maps progress 0...1 to eased progress 0...1.
    public func apply(_ x: Double) -> Double {
        let x = min(max(x, 0), 1)
        switch self {
        case .smooth:
            return x < 0.5 ? 4 * x * x * x : 1 - pow(-2 * x + 2, 3) / 2
        case .snappy:
            return x == 1 ? 1 : (1 - pow(2, -10 * x)) / (1 - pow(2, -10))
        case .gentle:
            return -(cos(.pi * x) - 1) / 2
        }
    }
}

public enum Focus: Codable, Equatable, Sendable {
    /// Keep the cursor in view, following its smoothed path.
    case cursor
    /// A fixed point, normalized to the video frame from its top-left corner.
    case point(x: Double, y: Double)
}

/// A stretch of the video shown zoomed in. The camera eases in over `ramp` seconds after
/// `start` and back out over `ramp` seconds before `end`: four keyframes per segment.
public struct ZoomSegment: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var start: Double
    public var end: Double
    public var scale: Double
    public var focus: Focus
    /// Dims everything but a circle around the focus while zoomed in.
    public var spotlight: Bool
    public var ramp: Double
    public var easing: Easing

    public init(id: UUID = UUID(), start: Double, end: Double, scale: Double = 1.8, focus: Focus = .cursor,
                spotlight: Bool = false, ramp: Double = 0.6, easing: Easing = .smooth) {
        self.id = id
        self.start = start
        self.end = end
        self.scale = scale
        self.focus = focus
        self.spotlight = spotlight
        self.ramp = ramp
        self.easing = easing
    }

    public var duration: Double { end - start }

    /// The ramp actually used: a segment shorter than two ramps eases for half its length each way.
    public var effectiveRamp: Double { max(0.001, min(ramp, duration / 2)) }

    /// How far zoomed in the segment is at `t`, from 0 (not at all) to 1 (fully).
    public func weight(at t: Double) -> Double {
        guard t > start, t < end else { return 0 }
        let r = effectiveRamp
        return min(easing.apply((t - start) / r), easing.apply((end - t) / r))
    }
}

/// The edits made to one recording in the editor.
public struct EditProject: Codable, Equatable, Sendable {
    public var segments: [ZoomSegment]
    /// Draws a soft ripple where each click lands.
    public var highlightClicks: Bool
    /// Draws a cursor from the mouse track. Projects record without the system cursor and use
    /// this; a quick recording already has the real one in it.
    public var showCursor: Bool
    /// Rendered cursor size relative to the system cursor.
    public var cursorScale: Double
    /// How much the rendered cursor's path is smoothed, 0 (as recorded) to 1 (glides).
    public var cursorSmoothing: Double

    public init(segments: [ZoomSegment] = [], highlightClicks: Bool = true, showCursor: Bool = false,
                cursorScale: Double = 1.2, cursorSmoothing: Double = 0.5) {
        self.segments = segments
        self.highlightClicks = highlightClicks
        self.showCursor = showCursor
        self.cursorScale = cursorScale
        self.cursorSmoothing = cursorSmoothing
    }

    private enum CodingKeys: String, CodingKey {
        case segments, highlightClicks, showCursor, cursorScale, cursorSmoothing
    }

    /// Edits saved before the cursor settings existed decode with their defaults.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            segments: try c.decodeIfPresent([ZoomSegment].self, forKey: .segments) ?? [],
            highlightClicks: try c.decodeIfPresent(Bool.self, forKey: .highlightClicks) ?? true,
            showCursor: try c.decodeIfPresent(Bool.self, forKey: .showCursor) ?? false,
            cursorScale: try c.decodeIfPresent(Double.self, forKey: .cursorScale) ?? 1.2,
            cursorSmoothing: try c.decodeIfPresent(Double.self, forKey: .cursorSmoothing) ?? 0.5
        )
    }
}

/// How hard a click presses the rendered cursor at `dt` seconds after it, 0...1: a quick press
/// and a softer release.
public func cursorPress(_ dt: Double) -> Double {
    guard dt >= 0 else { return 0 }
    if dt < 0.07 { return Easing.smooth.apply(dt / 0.07) }
    return 1 - Easing.smooth.apply(min((dt - 0.07) / 0.28, 1))
}

/// Where the virtual camera points at a moment of the video.
public struct CameraState: Equatable, Sendable {
    public var scale: Double
    /// Center of the visible part, normalized to the recorded frame from its top-left corner.
    public var center: CGPoint
    /// Size of the visible part, normalized like `center`.
    public var size: CGSize
    /// How strong the spotlight is, 0...1.
    public var spotlight: Double
    /// The point the camera is drawn to, for the spotlight.
    public var focus: CGPoint

    public static let identity = rest(CGRect(x: 0, y: 0, width: 1, height: 1))

    /// The camera at rest, showing `rect`.
    public static func rest(_ rect: CGRect) -> CameraState {
        let mid = CGPoint(x: rect.midX, y: rect.midY)
        return CameraState(scale: 1, center: mid, size: rect.size, spotlight: 0, focus: mid)
    }

    /// Origin of the visible part, normalized like `center`.
    public var visibleOrigin: CGPoint {
        CGPoint(x: center.x - size.width / 2, y: center.y - size.height / 2)
    }

    public var visibleRect: CGRect { CGRect(origin: visibleOrigin, size: size) }
}

public enum Camera {
    /// The camera at `t`, in coordinates normalized to the recorded frame. Outside zooms it shows
    /// `rest`, the part framing keeps (all of it for a quick recording). A zoom shrinks the view
    /// by its scale and moves it toward its focus, anywhere in the frame: for a project the raw
    /// recording is the canvas, so following the cursor can pan past what `rest` shows.
    /// `cursor` gives the smoothed cursor position, normalized like the result.
    public static func state(at t: Double, project: EditProject, rest: CGRect = CGRect(x: 0, y: 0, width: 1, height: 1),
                             cursor: (Double) -> CGPoint?) -> CameraState {
        var best: (weight: Double, segment: ZoomSegment)?
        for segment in project.segments {
            let w = segment.weight(at: t)
            if w > (best?.weight ?? 0) { best = (w, segment) }
        }
        guard let (w, segment) = best else { return .rest(rest) }

        let mid = CGPoint(x: rest.midX, y: rest.midY)
        let target: CGPoint
        switch segment.focus {
        case .cursor: target = cursor(t) ?? mid
        case .point(let x, let y): target = CGPoint(x: x, y: y)
        }
        let scale = 1 + (segment.scale - 1) * w
        let size = CGSize(width: rest.width / scale, height: rest.height / scale)
        let center = CGPoint(
            x: min(max(mid.x + (target.x - mid.x) * w, size.width / 2), 1 - size.width / 2),
            y: min(max(mid.y + (target.y - mid.y) * w, size.height / 2), 1 - size.height / 2)
        )
        return CameraState(scale: scale, center: center, size: size, spotlight: segment.spotlight ? w : 0, focus: target)
    }

    /// Zoom segments around what the mouse does: bursts of clicks, and stretches where the cursor
    /// travels (a pause, a twitch or a slow drift doesn't count). Moments less than `gap` seconds
    /// apart share a segment, which starts a little before and holds a little after. Clicks get
    /// `scale`; a stretch with movement only gets the gentler `moveScale`. Clicks outside the
    /// recorded area aren't in the video, so they get no zoom.
    /// `cursor` gives the cursor position at a time, normalized like the clicks; nil uses clicks only.
    public static func autoSegments(clicks: [MouseClick], cursor: ((Double) -> CGPoint?)? = nil, duration: Double,
                                    gap: Double = 2.0, lead: Double = 0.7, hold: Double = 1.5,
                                    scale: Double = 1.8, moveScale: Double = 1.5) -> [ZoomSegment] {
        var events: [(t: Double, click: Bool)] = clicks
            .filter { $0.isInside && $0.t >= 0 && $0.t <= duration }
            .map { ($0.t, true) }

        if let cursor {
            // Moving at t: the cursor covers more than 4% of the frame in the next half second.
            let step = 0.1
            var moving: [Double] = []
            var t = 0.0
            while t + 0.5 <= duration {
                if let a = cursor(t), let b = cursor(t + 0.5), hypot(b.x - a.x, b.y - a.y) > 0.04 {
                    moving.append(t)
                }
                t += step
            }
            // Keep runs of movement that last; drop twitches.
            var run: [Double] = []
            func flush() {
                if let first = run.first, let last = run.last, last - first >= 0.5 {
                    events += run.map { ($0, false) }
                }
                run = []
            }
            for m in moving {
                if let last = run.last, m - last > step * 1.5 { flush() }
                run.append(m)
            }
            flush()
        }

        events.sort { $0.t < $1.t }
        var groups: [(first: Double, last: Double, clicks: Bool)] = []
        for event in events {
            if let last = groups.last, event.t - last.last < gap {
                groups[groups.count - 1].last = event.t
                groups[groups.count - 1].clicks = last.clicks || event.click
            } else {
                groups.append((event.t, event.t, event.click))
            }
        }
        var segments: [ZoomSegment] = []
        for group in groups {
            let start = max(0, group.first - lead)
            let end = min(duration, max(group.last + hold, start + 1.6))
            let groupScale = group.clicks ? scale : moveScale
            if let previous = segments.last, start < previous.end {
                segments[segments.count - 1].end = end
                segments[segments.count - 1].scale = max(previous.scale, groupScale)
            } else {
                segments.append(ZoomSegment(start: start, end: end, scale: groupScale))
            }
        }
        return segments
    }
}
