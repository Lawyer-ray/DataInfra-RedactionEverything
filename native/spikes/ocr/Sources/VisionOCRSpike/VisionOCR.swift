import CoreGraphics
import CoreVideo
import Foundation
import ImageIO
import Vision

let visionOCRModelName = "Apple Vision (VNRecognizeTextRequest)"

enum OCRError: Error, CustomStringConvertible {
    case imageDecode(String)
    case pixelBuffer(String)
    case vision(String)

    var description: String {
        switch self {
        case .imageDecode(let message): return "imageDecode: \(message)"
        case .pixelBuffer(let message): return "pixelBuffer: \(message)"
        case .vision(let message): return "vision: \(message)"
        }
    }
}

struct OCRConfig: Sendable {
    let maxSide: Int
    let languages: [String]
    let usesLanguageCorrection: Bool
    let includeChars: Bool
}

struct CharBox: Codable, Sendable {
    let c: String
    let x: Double
    let y: Double
    let w: Double
    let h: Double
}

struct OCRBox: Codable, Sendable {
    let text: String
    let x: Double
    let y: Double
    let width: Double
    let height: Double
    let confidence: Double
    let label: String
    let chars: [CharBox]
}

struct DecodedImage {
    let pixelBuffer: CVPixelBuffer
    let inputWidth: Int
    let inputHeight: Int
    let pixelWidth: Int
    let pixelHeight: Int
    let usedThumbnail: Bool
    let orientation: CGImagePropertyOrientation
    let iosurfaceBacked: Bool
    let decodeMs: Double
    let blitMs: Double
}

struct PageOCRResult: Sendable {
    let page: String
    let inputWidth: Int
    let inputHeight: Int
    let pixelWidth: Int
    let pixelHeight: Int
    let usedThumbnail: Bool
    let orientation: UInt32
    let pixelFormat: String
    let iosurfaceBacked: Bool
    let decodeMs: Double
    let blitMs: Double
    let visionMs: Double
    let totalMs: Double
    let boxes: [OCRBox]
}

@inline(__always)
func nowMs() -> Double {
    return Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000.0
}

func clamp01(_ value: Double) -> Double {
    return max(0.0, min(1.0, value))
}

/// Convert Apple Vision bottom-left normalized rect to top-left [0, 1] rect,
/// matching backend/scripts/mac_ocr_server.py::vision_rect_to_top_left.
func visionRectToTopLeft(_ rect: CGRect) -> (x: Double, y: Double, width: Double, height: Double) {
    let originX = Double(rect.origin.x)
    let originY = Double(rect.origin.y)
    let width = Double(rect.size.width)
    let height = Double(rect.size.height)
    let x1 = clamp01(originX)
    let x2 = clamp01(originX + width)
    let y1 = clamp01(1.0 - (originY + height))
    let y2 = clamp01(1.0 - originY)
    return (x1, y1, max(0.0, x2 - x1), max(0.0, y2 - y1))
}

func round6(_ value: Double) -> Double {
    return (value * 1_000_000.0).rounded() / 1_000_000.0
}

func round4(_ value: Double) -> Double {
    return (value * 10_000.0).rounded() / 10_000.0
}

func round3(_ value: Double) -> Double {
    return (value * 1_000.0).rounded() / 1_000.0
}

/// Decode encoded image bytes with ImageIO, downscaling via
/// CGImageSourceCreateThumbnailAtIndex when the longest side exceeds maxSide
/// (same branch as mac_ocr_server.py::_cgimage_from_bytes), then blit the
/// CGImage into an IOSurface-backed 32BGRA CVPixelBuffer for Vision.
func decodeImageToPixelBuffer(path: String, maxSide: Int) throws -> DecodedImage {
    let tStart = nowMs()
    let data = try Data(contentsOf: URL(fileURLWithPath: path))
    let options: [CFString: Any] = [kCGImageSourceShouldCache: false]
    guard let source = CGImageSourceCreateWithData(data as CFData, options as CFDictionary) else {
        throw OCRError.imageDecode("CGImageSourceCreateWithData failed for \(path)")
    }

    let properties = (CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]) ?? [:]
    let inputWidth = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
    let inputHeight = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
    let rawOrientation = (properties[kCGImagePropertyOrientation] as? NSNumber)?.uint32Value ?? 1

    var cgImage: CGImage?
    var orientation = CGImagePropertyOrientation(rawValue: rawOrientation) ?? .up
    var usedThumbnail = false
    let longestSide = max(inputWidth, inputHeight)

    if maxSide > 0 && longestSide > maxSide {
        let thumbnailOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxSide,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions as CFDictionary)
        if cgImage != nil {
            orientation = .up
            usedThumbnail = true
        }
    }
    if cgImage == nil {
        let imageOptions: [CFString: Any] = [kCGImageSourceShouldCacheImmediately: true]
        cgImage = CGImageSourceCreateImageAtIndex(source, 0, imageOptions as CFDictionary)
    }
    guard let image = cgImage else {
        throw OCRError.imageDecode("failed to decode CGImage for \(path)")
    }
    let tDecodeDone = nowMs()

    let width = image.width
    let height = image.height
    let attributes: [CFString: Any] = [
        kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary,
        kCVPixelBufferMetalCompatibilityKey: true,
        kCVPixelBufferCGImageCompatibilityKey: true,
        kCVPixelBufferCGBitmapContextCompatibilityKey: true,
    ]
    var createdBuffer: CVPixelBuffer?
    let status = CVPixelBufferCreate(
        kCFAllocatorDefault,
        width,
        height,
        kCVPixelFormatType_32BGRA,
        attributes as CFDictionary,
        &createdBuffer
    )
    guard status == kCVReturnSuccess, let pixelBuffer = createdBuffer else {
        throw OCRError.pixelBuffer("CVPixelBufferCreate failed status=\(status) size=\(width)x\(height)")
    }

    CVPixelBufferLockBaseAddress(pixelBuffer, [])
    defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, []) }
    guard let baseAddress = CVPixelBufferGetBaseAddress(pixelBuffer) else {
        throw OCRError.pixelBuffer("CVPixelBufferGetBaseAddress returned nil")
    }
    let bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)
    // ImageIO decodes these PNGs as 32bpp sRGB; drawing into an sRGB bitmap
    // context keeps the CGImage -> CVPixelBuffer blit to a pure channel reorder.
    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue
        | CGImageAlphaInfo.premultipliedFirst.rawValue
    guard let context = CGContext(
        data: baseAddress,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: bytesPerRow,
        space: colorSpace,
        bitmapInfo: bitmapInfo
    ) else {
        throw OCRError.pixelBuffer("CGContext creation failed for \(width)x\(height)")
    }
    context.interpolationQuality = .none
    context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    let tBlitDone = nowMs()

    let iosurfaceBacked = CVPixelBufferGetIOSurface(pixelBuffer) != nil
    return DecodedImage(
        pixelBuffer: pixelBuffer,
        inputWidth: inputWidth,
        inputHeight: inputHeight,
        pixelWidth: width,
        pixelHeight: height,
        usedThumbnail: usedThumbnail,
        orientation: orientation,
        iosurfaceBacked: iosurfaceBacked,
        decodeMs: tDecodeDone - tStart,
        blitMs: tBlitDone - tDecodeDone
    )
}

/// Run VNRecognizeTextRequest (accurate, multilingual, language correction)
/// directly on an IOSurface-backed CVPixelBuffer.
func recognizeText(
    pixelBuffer: CVPixelBuffer,
    orientation: CGImagePropertyOrientation,
    config: OCRConfig
) throws -> [OCRBox] {
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    if !config.languages.isEmpty {
        request.recognitionLanguages = config.languages
    }
    request.usesLanguageCorrection = config.usesLanguageCorrection

    let handler = VNImageRequestHandler(
        cvPixelBuffer: pixelBuffer,
        orientation: orientation,
        options: [:]
    )
    do {
        try handler.perform([request])
    } catch {
        throw OCRError.vision("VNImageRequestHandler.perform failed: \(error)")
    }

    guard let observations = request.results else {
        return []
    }

    var boxes: [OCRBox] = []
    for observation in observations {
        guard let candidate = observation.topCandidates(1).first else { continue }
        let rawText = candidate.string
        let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { continue }

        let (x, y, width, height) = visionRectToTopLeft(observation.boundingBox)
        if width <= 1e-5 || height <= 1e-5 { continue }

        var chars: [CharBox] = []
        if config.includeChars {
            var utf16Offset = 0
            for scalar in rawText.unicodeScalars {
                let step = scalar.value > 0xFFFF ? 2 : 1
                if !scalar.properties.isWhitespace {
                    let start = String.Index(utf16Offset: utf16Offset, in: rawText)
                    let end = String.Index(utf16Offset: utf16Offset + step, in: rawText)
                    if let charObservation = try? candidate.boundingBox(for: start..<end) {
                        let (cx, cy, cw, ch) = visionRectToTopLeft(charObservation.boundingBox)
                        if cw > 1e-5 && ch > 1e-5 {
                            chars.append(
                                CharBox(
                                    c: String(scalar),
                                    x: round6(cx),
                                    y: round6(cy),
                                    w: round6(cw),
                                    h: round6(ch)
                                )
                            )
                        }
                    }
                }
                utf16Offset += step
            }
            chars.sort { $0.x < $1.x }
        }

        let confidence = round4(clamp01(Double(candidate.confidence)))
        boxes.append(
            OCRBox(
                text: text,
                x: round6(x),
                y: round6(y),
                width: round6(width),
                height: round6(height),
                confidence: confidence,
                label: "text",
                chars: chars
            )
        )
    }

    // Same reading-line bucketing as mac_ocr_server.py::_extract_vision_boxes.
    boxes.sort { lhs, rhs in
        let lhsBucket = (lhs.y / 0.012).rounded()
        let rhsBucket = (rhs.y / 0.012).rounded()
        if lhsBucket != rhsBucket { return lhsBucket < rhsBucket }
        return lhs.x < rhs.x
    }
    return boxes
}

func processPage(path: String, config: OCRConfig) throws -> PageOCRResult {
    let tStart = nowMs()
    let pageName = URL(fileURLWithPath: path).lastPathComponent
    let decoded = try decodeImageToPixelBuffer(path: path, maxSide: config.maxSide)
    let tDecoded = nowMs()
    let boxes = try recognizeText(
        pixelBuffer: decoded.pixelBuffer,
        orientation: decoded.orientation,
        config: config
    )
    let tDone = nowMs()
    return PageOCRResult(
        page: pageName,
        inputWidth: decoded.inputWidth,
        inputHeight: decoded.inputHeight,
        pixelWidth: decoded.pixelWidth,
        pixelHeight: decoded.pixelHeight,
        usedThumbnail: decoded.usedThumbnail,
        orientation: decoded.orientation.rawValue,
        pixelFormat: "32BGRA",
        iosurfaceBacked: decoded.iosurfaceBacked,
        decodeMs: round3(decoded.decodeMs),
        blitMs: round3(decoded.blitMs),
        visionMs: round3(tDone - tDecoded),
        totalMs: round3(tDone - tStart),
        boxes: boxes
    )
}
