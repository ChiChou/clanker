// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Handlers",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Handlers", targets: ["Handlers"]),
        .executable(name: "HandlersHelper", targets: ["HandlersHelper"]),
        .library(name: "HandlersCore", targets: ["HandlersCore"]),
    ],
    targets: [
        .target(name: "HandlersShared"),
        .target(name: "HandlersCore", dependencies: ["HandlersShared"]),
        .executableTarget(name: "Handlers", dependencies: ["HandlersCore", "HandlersShared"]),
        .executableTarget(name: "HandlersHelper", dependencies: ["HandlersShared"]),
        .testTarget(name: "HandlersCoreTests", dependencies: ["HandlersCore"]),
    ],
    swiftLanguageModes: [.v5]
)
