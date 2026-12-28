// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PurrCore",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "PurrCore", targets: ["PurrCore"]),
        .library(name: "PurrMacOS", targets: ["PurrMacOS"]),
        .library(name: "CTinyASR", targets: ["CTinyASR"])
    ],
    targets: [
        .target(
            name: "CTinyASR",
            path: "Sources/CTinyASR",
            publicHeadersPath: "include",
            linkerSettings: [
                .unsafeFlags([
                    "-L../../third_party/prebuilt/lib",
                    "-ltinyasr"
                ])
            ]
        ),
        .target(
            name: "PurrCore",
            dependencies: ["CTinyASR"],
            path: "Sources/PurrCore",
            linkerSettings: [
                .linkedLibrary("z")
            ]
        ),
        .target(
            name: "PurrMacOS",
            dependencies: ["PurrCore"],
            path: "Sources/PurrMacOS",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("Carbon"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("ApplicationServices")
            ]
        ),
        .testTarget(
            name: "PurrCoreTests",
            dependencies: ["PurrCore", "PurrMacOS", "CTinyASR"],
            path: "Tests/PurrCoreTests"
        )
    ]
)
