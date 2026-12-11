import CoreGraphics

/// Cursor position at time `t` (seconds from the start of the video). `x` and `y` are normalized to
/// the recorded area, from its top-left corner; they go outside 0...1 when the cursor leaves it.
public struct MouseSample: Codable, Equatable, Sendable {
    public var t: Double
    public var x: Double
    public var y: Double

    public init(t: Double, x: Double, y: Double) {
        self.t = t
        self.x = x
        self.y = y
    }
}

public struct MouseClick: Codable, Equatable, Sendable {
    public var t: Double
    public var x: Double
    public var y: Double
    /// 0 for the left button, 1 for the right.
    public var button: Int

    public init(t: Double, x: Double, y: Double, button: Int = 0) {
        self.t = t
        self.x = x
        self.y = y
        self.button = button
    }

    /// Whether the click landed inside the recorded area, and so in the video.
    public var isInside: Bool { (0...1).contains(x) && (0...1).contains(y) }
}

/// What the mouse did during a recording, saved next to the video so the editor can zoom to it.
public struct MouseTrack: Codable, Equatable, Sendable {
    /// Size of the recorded area in points, to map it into the video frame.
    public var regionSize: CGSize
    public var samples: [MouseSample]
    public var clicks: [MouseClick]

    public init(regionSize: CGSize, samples: [MouseSample] = [], clicks: [MouseClick] = []) {
        self.regionSize = regionSize
        self.samples = samples
        self.clicks = clicks
    }

    /// Position at `t`, interpolated between samples and held at either end.
    public func position(at t: Double) -> CGPoint? {
        guard let first = samples.first, let last = samples.last else { return nil }
        if t <= first.t { return CGPoint(x: first.x, y: first.y) }
        if t >= last.t { return CGPoint(x: last.x, y: last.y) }
        var lo = 0
        var hi = samples.count - 1
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if samples[mid].t <= t { lo = mid } else { hi = mid }
        }
        let a = samples[lo]
        let b = samples[hi]
        let f = b.t > a.t ? (t - a.t) / (b.t - a.t) : 0
        return CGPoint(x: a.x + (b.x - a.x) * f, y: a.y + (b.y - a.y) * f)
    }

    /// The track with every position outside the recorded area replaced by the last one inside it
    /// (or the first one, before the cursor first enters). When a window can't take the video's
    /// shape and is cropped, the cursor often works in the part cut off; following it there
    /// would zoom into an edge of the frame that shows nothing it does.
    public func holdingInside() -> MouseTrack {
        func inside(_ s: MouseSample) -> Bool { (0...1).contains(s.x) && (0...1).contains(s.y) }
        guard var held = samples.first(where: inside) else {
            var copy = self
            copy.samples = samples.map { MouseSample(t: $0.t, x: 0.5, y: 0.5) }
            return copy
        }
        var copy = self
        copy.samples = samples.map { s in
            if inside(s) { held = s }
            return MouseSample(t: s.t, x: held.x, y: held.y)
        }
        return copy
    }

    /// The path a camera following the cursor should take: two passes of exponential smoothing,
    /// which behaves like a critically damped spring, so the camera eases into moves instead of
    /// jittering with every twitch of the hand. `timeConstant` is in seconds.
    public func smoothed(timeConstant: Double = 0.25) -> MouseTrack {
        guard samples.count > 1, timeConstant > 0 else { return self }
        func pass(_ input: [MouseSample]) -> [MouseSample] {
            var out = input
            for i in 1..<out.count {
                let dt = max(0, out[i].t - out[i - 1].t)
                let k = 1 - exp(-dt / timeConstant)
                out[i].x = out[i - 1].x + (input[i].x - out[i - 1].x) * k
                out[i].y = out[i - 1].y + (input[i].y - out[i - 1].y) * k
            }
            return out
        }
        var copy = self
        copy.samples = pass(pass(samples))
        return copy
    }
}
