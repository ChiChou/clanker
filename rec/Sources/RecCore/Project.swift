import CoreGraphics
import Foundation

/// How a raw recording is fitted into the output video's shape.
public struct Framing: Codable, Equatable, Sendable {
    public enum Mode: String, Codable, CaseIterable, Sendable {
        /// Crop the recording to the output's shape.
        case fill
        /// Show all of it, with black bars.
        case fit
    }

    public var mode: Mode
    /// Where the crop sits when filling, 0...1 on each axis: (0.5, 0) keeps the top center,
    /// so a window's title bar and toolbar stay in.
    public var anchor: CGPoint

    public init(mode: Mode = .fill, anchor: CGPoint = CGPoint(x: 0.5, y: 0)) {
        self.mode = mode
        self.anchor = anchor
    }

    /// The part of a `source`-sized frame (pixels, top-left origin) that becomes the output.
    public func baseRect(source: CGSize, outputAspect: CGFloat) -> CGRect {
        let full = CGRect(origin: .zero, size: source)
        guard mode == .fill, source.width > 0, source.height > 0, outputAspect > 0 else { return full }
        let sourceAspect = source.width / source.height
        if sourceAspect > outputAspect {
            let w = source.height * outputAspect
            return CGRect(x: (source.width - w) * min(max(anchor.x, 0), 1), y: 0, width: w, height: source.height)
        }
        let h = source.width / outputAspect
        return CGRect(x: 0, y: (source.height - h) * min(max(anchor.y, 0), 1), width: source.width, height: h)
    }

    /// Where `base` lands in an output of `output` size (top-left origin): all of it when
    /// filling, aspect-fit and centered when fitting.
    public func destinationRect(base: CGSize, output: CGSize) -> CGRect {
        guard mode == .fit, base.width > 0, base.height > 0 else { return CGRect(origin: .zero, size: output) }
        let k = min(output.width / base.width, output.height / base.height)
        let size = CGSize(width: base.width * k, height: base.height * k)
        return CGRect(x: (output.width - size.width) / 2, y: (output.height - size.height) / 2,
                      width: size.width, height: size.height)
    }
}

/// An advanced recording: the raw capture of the whole window, its mouse track, and every
/// choice about the final video (size, framing, zooms), all editable until it is rendered.
/// Saved as `project.json` in a `.recproj` folder next to `raw.mp4` and `mouse.json`.
public struct RecProject: Codable, Equatable, Sendable {
    public static let fileExtension = "recproj"
    public static let rawFile = "raw.mp4"
    public static let mouseFile = "mouse.json"
    public static let projectFile = "project.json"

    public var version = 1
    public var appName: String
    public var created: Date
    /// The recorded window's size in points.
    public var regionSize: CGSize
    public var outputPresetID: String
    public var framing: Framing
    public var edits: EditProject
    /// File name of the last render, in the recordings folder.
    public var lastRender: String?

    public init(appName: String, created: Date = Date(), regionSize: CGSize, outputPresetID: String,
                framing: Framing = Framing(), edits: EditProject = EditProject(), lastRender: String? = nil) {
        self.appName = appName
        self.created = created
        self.regionSize = regionSize
        self.outputPresetID = outputPresetID
        self.framing = framing
        self.edits = edits
        self.lastRender = lastRender
    }

    public var outputPreset: VideoPreset {
        VideoPreset.all.first { $0.id == outputPresetID } ?? .youtubeHD
    }
}
