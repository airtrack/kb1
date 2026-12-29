// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "kb1",
    platforms: [
        .macOS(.v14),
    ],
    products: [
        .library(name: "KB1Core", targets: ["KB1Core"]),
        .executable(name: "kb1", targets: ["kb1"]),
    ],
    targets: [
        .target(
            name: "KB1Core",
            path: "Sources/KB1Core"
        ),
        .executableTarget(
            name: "kb1",
            dependencies: ["KB1Core"],
            path: "Sources/kb1",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("Carbon"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("IOKit"),
                .linkedFramework("SwiftUI"),
            ]
        ),
        .testTarget(
            name: "KB1CoreTests",
            dependencies: ["KB1Core"],
            path: "Tests/KB1CoreTests"
        ),
    ]
)
