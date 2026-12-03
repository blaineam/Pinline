// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "PinlineCore",
    defaultLocalization: "en",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "PinlineCore", targets: ["PinlineCore"])
    ],
    targets: [
        .target(
            name: "PinlineCore",
            path: "Sources/PinlineCore",
            resources: [.process("Resources")]
        ),
        .testTarget(
            name: "PinlineCoreTests",
            dependencies: ["PinlineCore"],
            path: "Tests/PinlineCoreTests",
            resources: [.copy("Resources/shooter-golden-pinline.json")]
        )
    ]
)
