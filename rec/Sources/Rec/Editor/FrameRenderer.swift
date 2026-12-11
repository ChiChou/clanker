import AVFoundation
import AppKit
import CoreImage
import RecCore

/// The system arrow, drawn large enough to stay sharp when scaled up in a zoom.
struct CursorSprite: @unchecked Sendable {
    let image: CIImage
    /// The hot spot as a fraction of the image, from its top-left corner.
    let hotSpot: CGPoint
    /// The cursor's size on screen, in points.
    let pointSize: CGSize

    /// Made on first use, which is on the main thread when an editor opens.
    static let arrow: CursorSprite? = {
        let cursor = NSCursor.arrow
        let size = cursor.image.size
        guard size.width > 0 else { return nil }
        var rect = CGRect(origin: .zero, size: CGSize(width: size.width * 4, height: size.height * 4))
        guard let cg = cursor.image.cgImage(forProposedRect: &rect, context: nil, hints: nil) else { return nil }
        return CursorSprite(image: CIImage(cgImage: cg),
                            hotSpot: CGPoint(x: cursor.hotSpot.x / size.width, y: cursor.hotSpot.y / size.height),
                            pointSize: size)
    }()
}

/// Draws one frame of an edited recording: the framing into the output's shape, the zoom and
/// pan from `Camera`, the spotlight, and a ripple where each click lands. The editor's preview
/// and the render both use it, so what plays in the editor is exactly what gets rendered.
///
/// The source is the video as recorded; the camera, the cursor and a zoom's fixed point are all
/// normalized to it. The base is the part framing keeps, where the camera rests; zooms move the
/// camera anywhere in the source, so a project's raw recording is the canvas and the crop is
/// decided by the animation. The output is the rendered frame, where the camera's view lands
/// in `dest`.
struct FrameRenderer: @unchecked Sendable {
    let project: EditProject
    let sourceSize: CGSize
    let outputSize: CGSize
    let framing: Framing
    /// Source pixels kept by the framing, top-left origin.
    let base: CGRect
    /// Where the base lands in the output, top-left origin.
    let dest: CGRect
    /// Source-normalized, held inside the source and smoothed.
    let cursorTrack: MouseTrack?
    /// Source-normalized: `isInside` tells whether a click is in the recording at all.
    let clicks: [MouseClick]
    /// The base, normalized to the source: where the camera rests.
    let rest: CGRect
    /// Source-normalized path for the rendered cursor, smoothed by `project.cursorSmoothing`.
    private let cursorPath: MouseTrack?
    /// Source pixels per screen point, to draw the cursor at its real size.
    private let pixelsPerPoint: Double
    private let sprite: CursorSprite?

    /// How long a click ripple lasts, in seconds.
    static let rippleDuration = 0.6

    /// `track` is normalized to the recorded area, which sits centered and aspect-fit in the
    /// source (it fills the source unless a quick recording has black bars).
    init(project: EditProject, track: MouseTrack?, sourceSize: CGSize, outputSize: CGSize, framing: Framing) {
        self.project = project
        self.sourceSize = sourceSize
        self.outputSize = outputSize
        self.framing = framing
        base = framing.baseRect(source: sourceSize, outputAspect: outputSize.width / max(outputSize.height, 1))
        dest = framing.destinationRect(base: base.size, output: outputSize)
        rest = sourceSize.width > 0 && sourceSize.height > 0
            ? CGRect(x: base.minX / sourceSize.width, y: base.minY / sourceSize.height,
                     width: base.width / sourceSize.width, height: base.height / sourceSize.height)
            : CGRect(x: 0, y: 0, width: 1, height: 1)
        sprite = project.showCursor ? CursorSprite.arrow : nil
        guard let track, track.regionSize.width > 0, track.regionSize.height > 0, sourceSize.width > 0 else {
            cursorTrack = nil
            cursorPath = nil
            clicks = []
            pixelsPerPoint = 2
            return
        }
        let content = Self.contentRect(region: track.regionSize, in: sourceSize)
        pixelsPerPoint = content.width / track.regionSize.width
        let source = sourceSize
        func map(_ x: Double, _ y: Double) -> (Double, Double) {
            ((content.minX + x * content.width) / source.width, (content.minY + y * content.height) / source.height)
        }
        var mapped = track
        mapped.samples = track.samples.map { s in
            let (x, y) = map(s.x, s.y)
            return MouseSample(t: s.t, x: x, y: y)
        }
        clicks = track.clicks.map { c in
            let (x, y) = map(c.x, c.y)
            return MouseClick(t: c.t, x: x, y: y, button: c.button)
        }
        // Held inside the recording: a quick recording's crop may have cut off where the cursor went.
        cursorTrack = mapped.holdingInside().smoothed()
        // The drawn cursor keeps its real path, only lightly smoothed so it glides instead of jittering.
        let smoothing = min(max(project.cursorSmoothing, 0), 1)
        cursorPath = smoothing > 0 ? mapped.smoothed(timeConstant: 0.015 + 0.12 * smoothing) : mapped
    }

    /// A quick recording: the output is the video itself.
    init(project: EditProject, track: MouseTrack?, videoSize: CGSize) {
        self.init(project: project, track: track, sourceSize: videoSize, outputSize: videoSize, framing: Framing(mode: .fill))
    }

    /// Where the recorded area sits in the source, in pixels from the top-left corner.
    static func contentRect(region: CGSize, in video: CGSize) -> CGRect {
        let r = region.width / region.height
        let v = video.width / video.height
        if r > v {
            let h = video.width / r
            return CGRect(x: 0, y: (video.height - h) / 2, width: video.width, height: h)
        }
        let w = video.height * r
        return CGRect(x: (video.width - w) / 2, y: 0, width: w, height: video.height)
    }

    func camera(at t: Double) -> CameraState {
        Camera.state(at: t, project: project, rest: rest) { cursorTrack?.position(at: $0) }
    }

    /// A point on the output (normalized, top-left) as a source-normalized point, at time `t`.
    func sourcePoint(fromOutput p: CGPoint, at t: Double) -> CGPoint {
        let v = camera(at: t).visibleRect
        let dx = (p.x * outputSize.width - dest.minX) / dest.width
        let dy = (p.y * outputSize.height - dest.minY) / dest.height
        return CGPoint(x: v.minX + dx * v.width, y: v.minY + dy * v.height)
    }

    /// A source-normalized point as a point on the output (normalized, top-left), at time `t`.
    func outputPoint(fromSource p: CGPoint, at t: Double) -> CGPoint {
        let v = camera(at: t).visibleRect
        return CGPoint(x: (dest.minX + (p.x - v.minX) / v.width * dest.width) / outputSize.width,
                       y: (dest.minY + (p.y - v.minY) / v.height * dest.height) / outputSize.height)
    }

    func render(_ source: CIImage, at t: Double) -> CIImage {
        let out = CGRect(origin: .zero, size: outputSize)
        let cam = camera(at: t)
        let s = cam.scale
        let v = cam.visibleRect

        // The visible part of the source in pixels (top-left origin) and its scale into `dest`.
        let vis = CGRect(x: v.minX * sourceSize.width, y: v.minY * sourceSize.height,
                         width: v.width * sourceSize.width, height: v.height * sourceSize.height)
        let k = dest.width / vis.width
        // Core Image's origin is bottom-left.
        let destBottomLeft = CGRect(x: dest.minX, y: outputSize.height - dest.maxY, width: dest.width, height: dest.height)
        let transform = CGAffineTransform(translationX: -vis.minX, y: -(sourceSize.height - vis.maxY))
            .concatenating(CGAffineTransform(scaleX: k, y: k))
            .concatenating(CGAffineTransform(translationX: destBottomLeft.minX, y: destBottomLeft.minY))
        var image = source.clampedToExtent().transformed(by: transform).cropped(to: destBottomLeft)
        if destBottomLeft != out {
            image = image.composited(over: CIImage(color: .black).cropped(to: out))
        }

        /// A source-normalized point in output pixels (bottom-left origin).
        func place(_ p: CGPoint) -> CGPoint {
            CGPoint(x: dest.minX + (p.x * sourceSize.width - vis.minX) * k,
                    y: outputSize.height - (dest.minY + (p.y * sourceSize.height - vis.minY) * k))
        }
        let unit = min(dest.width, dest.height) / 1080

        if cam.spotlight > 0.001 {
            let center = place(cam.focus)
            let radius = 170 * unit * s
            image = radial(center: center, inner: radius, outer: radius * 1.7,
                           innerColor: CIColor(red: 0, green: 0, blue: 0, alpha: 0),
                           outerColor: CIColor(red: 0, green: 0, blue: 0, alpha: 0.55 * cam.spotlight))
                .cropped(to: destBottomLeft)
                .composited(over: image)
        }

        if project.highlightClicks {
            for click in clicks where click.isInside && t >= click.t && t < click.t + Self.rippleDuration {
                let p = (t - click.t) / Self.rippleDuration
                let eased = Easing.snappy.apply(p)
                let center = place(CGPoint(x: click.x, y: click.y))
                let radius = (16 + 44 * eased) * unit * s
                let alpha = 0.5 * (1 - p)
                // A soft disc that grows and fades, with a brighter rim, reads as a ripple.
                let disc = radial(center: center, inner: radius * 0.55, outer: radius,
                                  innerColor: CIColor(red: 1, green: 1, blue: 1, alpha: alpha * 0.35),
                                  outerColor: CIColor(red: 1, green: 1, blue: 1, alpha: 0))
                let rim = radial(center: center, inner: radius * 0.82, outer: radius,
                                 innerColor: CIColor(red: 1, green: 0.42, blue: 0.36, alpha: 0),
                                 outerColor: CIColor(red: 1, green: 0.42, blue: 0.36, alpha: alpha))
                    .cropped(to: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
                    .applyingFilter("CIBlendWithMask", parameters: [
                        kCIInputBackgroundImageKey: CIImage.empty(),
                        kCIInputMaskImageKey: radial(center: center, inner: radius * 0.98, outer: radius * 1.02,
                                                     innerColor: .white, outerColor: CIColor(red: 0, green: 0, blue: 0, alpha: 0)),
                    ])
                image = rim.composited(over: disc.cropped(to: destBottomLeft).composited(over: image)).cropped(to: out)
            }
        }
        if let sprite, let path = cursorPath, let p = path.position(at: t) {
            let lastClick = clicks.last { $0.t <= t }
            let press = lastClick.map { cursorPress(t - $0.t) } ?? 0
            let height = sprite.pointSize.height * pixelsPerPoint * k * project.cursorScale * (1 - 0.16 * press)
            let f = height / sprite.image.extent.height
            let hot = place(p)
            let w = sprite.image.extent.width
            let h = sprite.image.extent.height
            let transform = CGAffineTransform(scaleX: f, y: f)
                .concatenating(CGAffineTransform(translationX: hot.x - sprite.hotSpot.x * w * f,
                                                 y: hot.y - (1 - sprite.hotSpot.y) * h * f))
            // Clipped to the picture, so it never draws over a Fit framing's black bars.
            image = sprite.image.transformed(by: transform).cropped(to: destBottomLeft).composited(over: image)
        }
        return image
    }

    private func radial(center: CGPoint, inner: Double, outer: Double, innerColor: CIColor, outerColor: CIColor) -> CIImage {
        CIFilter(name: "CIRadialGradient", parameters: [
            "inputCenter": CIVector(cgPoint: center),
            "inputRadius0": inner,
            "inputRadius1": outer,
            "inputColor0": innerColor,
            "inputColor1": outerColor,
        ])?.outputImage ?? .empty()
    }

    /// A video composition that runs every frame through this renderer, at the output size.
    func videoComposition(for asset: AVAsset) async throws -> AVVideoComposition {
        let renderer = self
        let composition = try await AVMutableVideoComposition.videoComposition(with: asset) { request in
            let t = request.compositionTime.seconds
            request.finish(with: renderer.render(request.sourceImage, at: t), context: nil)
        }
        composition.renderSize = CGSize(width: (outputSize.width / 2).rounded() * 2, height: (outputSize.height / 2).rounded() * 2)
        return composition
    }
}
