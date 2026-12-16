// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "VisionOCRSpike",
    platforms: [
        .macOS(.v13),
    ],
    targets: [
        .executableTarget(
            name: "VisionOCRSpike",
            path: "Sources/VisionOCRSpike",
            linkerSettings: [
                .linkedFramework("Vision"),
                .linkedFramework("ImageIO"),
                .linkedFramework("CoreVideo"),
                .linkedFramework("CoreGraphics"),
            ]
        ),
    ]
)
