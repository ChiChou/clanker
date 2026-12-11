import CoreGraphics

public enum Geometry {
    /// Window size in points so the captured window maps to `pixelSize` as closely as possible.
    /// Uses the exact pixel match when it fits in `available`, otherwise the largest size
    /// with the same aspect ratio that does.
    public static func fit(pixelSize: CGSize, backingScale: CGFloat, available: CGSize) -> CGSize {
        let scale = max(backingScale, 1)
        let ideal = CGSize(width: pixelSize.width / scale, height: pixelSize.height / scale)
        if ideal.width <= available.width && ideal.height <= available.height {
            return ideal
        }
        let factor = min(available.width / ideal.width, available.height / ideal.height)
        let ratio = pixelSize.width / pixelSize.height
        if ratio >= 1 {
            let w = floor(ideal.width * factor)
            return CGSize(width: w, height: (w / ratio).rounded())
        } else {
            let h = floor(ideal.height * factor)
            return CGSize(width: (h * ratio).rounded(), height: h)
        }
    }

    /// Frame of `size` centered in `container`, with an integral origin.
    public static func centered(_ size: CGSize, in container: CGRect) -> CGRect {
        CGRect(
            x: (container.midX - size.width / 2).rounded(.down),
            y: (container.midY - size.height / 2).rounded(.down),
            width: size.width,
            height: size.height
        )
    }

    /// Converts an AppKit (bottom-left origin) rect to Quartz/AX (top-left origin) coordinates.
    public static func flip(_ rect: CGRect, primaryScreenHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: primaryScreenHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    /// Smallest size at least as large as `size` in both dimensions with the given aspect ratio.
    public static func grow(_ size: CGSize, toAspect ratio: CGFloat) -> CGSize {
        if size.width / size.height > ratio {
            return CGSize(width: size.width, height: (size.width / ratio).rounded(.up))
        }
        return CGSize(width: (size.height * ratio).rounded(.up), height: size.height)
    }

    /// Largest rect with the given aspect ratio inside a box of `size`, in the box's own coordinates
    /// (top-left origin). It is centered horizontally but kept at the top, because a window's title
    /// bar and toolbar matter more in a demo than whatever is at its bottom edge.
    public static func crop(_ size: CGSize, toAspect ratio: CGFloat) -> CGRect {
        if size.width / size.height > ratio {
            let width = (size.height * ratio).rounded(.down)
            return CGRect(x: ((size.width - width) / 2).rounded(.down), y: 0, width: width, height: size.height)
        }
        return CGRect(x: 0, y: 0, width: size.width, height: (size.width / ratio).rounded(.down))
    }

    /// `rect` moved, not resized, so it lies inside `bounds` with `margin` to spare where it fits.
    public static func clamp(_ rect: CGRect, into bounds: CGRect, margin: CGFloat = 0) -> CGRect {
        let inner = bounds.insetBy(dx: margin, dy: margin)
        var r = rect
        r.origin.x = max(inner.minX, min(r.minX, inner.maxX - r.width))
        r.origin.y = max(inner.minY, min(r.minY, inner.maxY - r.height))
        return r
    }

    public static func aspectMatches(_ size: CGSize, _ target: CGSize, tolerance: CGFloat = 0.01) -> Bool {
        guard size.height > 0, target.height > 0 else { return false }
        let a = size.width / size.height
        let b = target.width / target.height
        return abs(a - b) / b <= tolerance
    }
}
