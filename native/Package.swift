// swift-tools-version:5.9
import Foundation
import PackageDescription

let packageDir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().path

let package = Package(
    name: "RedactionEverything",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "RedactionCore", targets: ["RedactionCore"]),
        .library(name: "RedactionDocIO", targets: ["RedactionDocIO"]),
        .library(name: "RedactionOCR", targets: ["RedactionOCR"]),
        .library(name: "RedactionVision", targets: ["RedactionVision"]),
        .library(name: "RedactionNER", targets: ["RedactionNER"]),
        .library(name: "RedactionPDF", targets: ["RedactionPDF"]),
        .library(name: "RedactionPipeline", targets: ["RedactionPipeline"]),
        .executable(name: "redactctl", targets: ["redactctl"]),
        .executable(name: "RedactionApp", targets: ["RedactionApp"]),
    ],
    targets: [
        .systemLibrary(name: "CPDFium", path: "Sources/CPDFium"),
        .target(
            name: "CORT",
            path: "Sources/CORT",
            publicHeadersPath: "include",
            cSettings: [
                .headerSearchPath("../../ThirdParty/ort/include"),
            ],
            linkerSettings: [
                .unsafeFlags([
                    "-L\(packageDir)/ThirdParty/ort/lib",
                    "-Xlinker", "-rpath", "-Xlinker", "@loader_path/../../../../ThirdParty/ort/lib",
                    "-Xlinker", "-rpath", "-Xlinker", "@loader_path/../../../ThirdParty/ort/lib",
                    "-Xlinker", "-rpath", "-Xlinker", "\(packageDir)/ThirdParty/ort/lib",
                    "-lonnxruntime",
                ])
            ]
        ),
        .target(
            name: "RedactionCore",
            resources: [.copy("Resources/type_registry.json")],
            linkerSettings: [.linkedLibrary("sqlite3")]
        ),
        .target(name: "RedactionDocIO", dependencies: ["RedactionCore"]),
        .target(
            name: "CNER",
            path: "Sources/CNER",
            publicHeadersPath: "include",
            cxxSettings: [
                .headerSearchPath("../../ThirdParty/llama/include"),
            ],
            linkerSettings: [
                .unsafeFlags([
                    "-L\(packageDir)/ThirdParty/llama/lib",
                    "-lggml-metal", "-lggml-cpu", "-lggml-blas", "-lggml-base", "-lggml",
                    "-lllama", "-lvendor-hash", "-lvendor-wuffs",
                    "-framework", "Accelerate",
                    "-framework", "Metal",
                    "-framework", "MetalKit",
                    "-framework", "Foundation",
                    "-framework", "CoreGraphics",
                ])
            ]
        ),
        .target(name: "RedactionOCR", dependencies: ["RedactionCore"]),
        .target(name: "RedactionVision", dependencies: ["RedactionCore", "CORT", "RedactionOCR"],
                linkerSettings: [.linkedFramework("CoreML"), .linkedFramework("Vision")]),
        .target(name: "RedactionNER", dependencies: ["RedactionCore", "CNER"]),
        .target(
            name: "RedactionPDF",
            dependencies: ["RedactionCore", "CPDFium"],
            linkerSettings: [
                .unsafeFlags([
                    "-L\(packageDir)/ThirdParty/pdfium/lib",
                    "-Xlinker", "-rpath", "-Xlinker", "@loader_path/../../../../ThirdParty/pdfium/lib",
                    "-Xlinker", "-rpath", "-Xlinker", "@loader_path/../../../ThirdParty/pdfium/lib",
                    "-Xlinker", "-rpath", "-Xlinker", "\(packageDir)/ThirdParty/pdfium/lib",
                ])
            ]
        ),
        .target(name: "RedactionPipeline", dependencies: [
            "RedactionCore", "RedactionDocIO", "RedactionOCR", "RedactionVision",
            "RedactionNER", "RedactionPDF",
        ]),
        .executableTarget(name: "redactctl", dependencies: [
            "RedactionCore", "RedactionDocIO", "RedactionOCR", "RedactionVision",
            "RedactionNER", "RedactionPDF", "RedactionPipeline",
        ]),
        .executableTarget(name: "RedactionApp", dependencies: [
            "RedactionCore", "RedactionDocIO", "RedactionOCR", "RedactionVision",
            "RedactionNER", "RedactionPDF", "RedactionPipeline",
        ]),
        .testTarget(name: "RedactionCoreTests", dependencies: [
            "RedactionCore", "RedactionDocIO", "RedactionOCR", "RedactionVision",
            "RedactionPDF", "RedactionPipeline",
        ]),
    ]
)
