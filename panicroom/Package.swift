// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PanicRoom",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "PanicRoom", targets: ["PanicRoom"]),
        .executable(name: "panicroom-cli", targets: ["PanicRoomCLI"]),
        .library(name: "PanicRoomCore", targets: ["PanicRoomCore"]),
    ],
    targets: [
        .target(
            name: "PanicRoomCore",
            linkerSettings: [.linkedLibrary("sqlite3")]
        ),
        .executableTarget(
            name: "PanicRoom",
            dependencies: ["PanicRoomCore"]
        ),
        .executableTarget(
            name: "PanicRoomCLI",
            dependencies: ["PanicRoomCore"]
        ),
        .testTarget(
            name: "PanicRoomCoreTests",
            dependencies: ["PanicRoomCore"]
        ),
    ],
    swiftLanguageModes: [.v5]
)
