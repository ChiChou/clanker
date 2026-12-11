import CoreGraphics

public struct VideoPreset: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let width: Int
    public let height: Int

    public init(id: String, name: String, width: Int, height: Int) {
        self.id = id
        self.name = name
        self.width = width
        self.height = height
    }

    public var pixelSize: CGSize { CGSize(width: width, height: height) }
    public var aspectRatio: CGFloat { CGFloat(width) / CGFloat(height) }

    public var ratioLabel: String {
        let d = gcd(width, height)
        return "\(width / d):\(height / d)"
    }

    public var sizeLabel: String { "\(width)×\(height)" }

    /// A name short enough for a compact picker.
    public var shortName: String {
        switch id {
        case "youtube-4k": "4K"
        case "youtube-hd": "HD"
        case "twitter": "X"
        case "reels-hd": "Reels"
        default: name
        }
    }

    public static let youtube4K = VideoPreset(id: "youtube-4k", name: "YouTube 4K", width: 3840, height: 2160)
    public static let youtubeHD = VideoPreset(id: "youtube-hd", name: "YouTube HD", width: 1920, height: 1080)
    public static let twitter = VideoPreset(id: "twitter", name: "X / Twitter", width: 1280, height: 720)
    public static let reelsHD = VideoPreset(id: "reels-hd", name: "Reels HD", width: 1080, height: 1920)

    public static let all: [VideoPreset] = [youtube4K, youtubeHD, twitter, reelsHD]
}

private func gcd(_ a: Int, _ b: Int) -> Int {
    b == 0 ? a : gcd(b, a % b)
}
