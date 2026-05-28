// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "PinlineCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "PinlineCore", targets: ["PinlineCore"])
    ],
    targets: [
        .target(
            name: "PinlineCore",
            path: "Sources/PinlineCore"
        ),
        .testTarget(
            name: "PinlineCoreTests",
            dependencies: ["PinlineCore"],
            path: "Tests/PinlineCoreTests"
        )
    ]
)
