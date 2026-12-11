// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Stethoscope",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Stethoscope", targets: ["Stethoscope"]),
        .executable(name: "StethoscopeHelper", targets: ["StethoscopeHelper"]),
        .library(name: "StethoscopeCore", targets: ["StethoscopeCore"]),
    ],
    targets: [
        .target(name: "StethoscopeShared"),
        .target(name: "StethoscopeCore", dependencies: ["StethoscopeShared"]),
        .executableTarget(name: "Stethoscope", dependencies: ["StethoscopeCore", "StethoscopeShared"]),
        .executableTarget(name: "StethoscopeHelper", dependencies: ["StethoscopeShared"]),
        .testTarget(name: "StethoscopeCoreTests", dependencies: ["StethoscopeCore"]),
    ],
    swiftLanguageModes: [.v5]
)
