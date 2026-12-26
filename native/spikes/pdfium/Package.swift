// swift-tools-version: 6.0
import Foundation
import PackageDescription

let packageDir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().path

let package = Package(
    name: "pdfium-spike",
    platforms: [
        .macOS(.v14),
    ],
    targets: [
        .systemLibrary(
            name: "CPDFium",
            path: "Sources/CPDFium"
        ),
        .executableTarget(
            name: "pdfium-spike",
            dependencies: ["CPDFium"],
            path: "Sources/pdfium-spike",
            linkerSettings: [
                .unsafeFlags([
                    "-L\(packageDir)/vendor/lib",
                    // SwiftPM 6 places products at .build/out/Products/<Config>/.
                    "-Xlinker", "-rpath", "-Xlinker", "@loader_path/../../../../vendor/lib",
                    // Fallback for the classic .build/<triple>/<Config>/ layout.
                    "-Xlinker", "-rpath", "-Xlinker", "@loader_path/../../../vendor/lib",
                    // Local spike convenience; a shipped app should embed the dylib.
                    "-Xlinker", "-rpath", "-Xlinker", "\(packageDir)/vendor/lib",
                ])
            ]
        ),
    ]
)
