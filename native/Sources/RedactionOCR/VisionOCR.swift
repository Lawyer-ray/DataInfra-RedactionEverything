import CoreGraphics
import CoreVideo
import Foundation
import ImageIO
import Vision
import RedactionCore

/// Apple Vision OCR — direct Swift port of backend/scripts/mac_ocr_server.py
/// (VNRecognizeTextRequest accurate, zh-Hans/zh-Hant/en-US, language correction,
/// 2048 max side thumbnail via ImageIO, IOSurface-backed CVPixelBuffer handoff).
/// The pixel path is: ImageIO decode → CGImage → blit into IOSurface-backed
/// 32BGRA CVPixelBuffer → VNImageRequestHandler(cvPixelBuffer:) (no PNG/base64
/// re-encode; the only copy is the CGContext blit into the pixel buffer).
public struct OCRConfig: Sendable {
    public var maxSide: Int = 2048
    public var languages: [String] = ["zh-Hans", "zh-Hant", "en-US"]
    public var usesLanguageCorrection: Bool = true
    public var includeChars: Bool = false
    public init() {}
}

public struct OCRCharBox: Codable, Equatable, Sendable {
    public let c: String
    public let x: Double
    public let y: Double
    public let w: Double
    public let h: Double
}

public struct OCRBox: Codable, Equatable, Sendable {
    public let text: String
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double
    public let confidence: Double
    public let label: String
    public let chars: [OCRCharBox]

    public init(text: String, x: Double, y: Double, width: Double, height: Double,
                confidence: Double, label: String = "text", chars: [OCRCharBox] = []) {
        self.text = text; self.x = x; self.y = y; self.width = width; self.height = height
        self.confidence = confidence; self.label = label; self.chars = chars
    }
}

public struct OCRPageResult: Sendable {
    public let boxes: [OCRBox]
    public let decodeMs: Double
    public let blitMs: Double
    public let visionMs: Double
    public let totalMs: Double
    public let iosurfaceBacked: Bool
}

public enum OCRError: Error, CustomStringConvertible {
    case imageDecode(String)
    case pixelBuffer(String)
    case vision(String)
    public var description: String {
        switch self {
        case .imageDecode(let m): return "imageDecode: \(m)"
        case .pixelBuffer(let m): return "pixelBuffer: \(m)"
        case .vision(let m): return "vision: \(m)"
        }
    }
}

public enum VisionOCR {
    @inline(__always) public static func nowMs() -> Double {
        Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000.0
    }
    static func clamp01(_ v: Double) -> Double { max(0, min(1, v)) }
    static func round6(_ v: Double) -> Double { (v * 1_000_000).rounded() / 1_000_000 }
    static func round4(_ v: Double) -> Double { (v * 10_000).rounded() / 10_000 }

    /// Vision bottom-left normalized rect → top-left [0,1] rect (same as oracle helper).
    public static func visionRectToTopLeft(_ rect: CGRect) -> (Double, Double, Double, Double) {
        let ox = Double(rect.origin.x), oy = Double(rect.origin.y)
        let w = Double(rect.size.width), h = Double(rect.size.height)
        let x1 = clamp01(ox), x2 = clamp01(ox + w)
        let y1 = clamp01(1.0 - (oy + h)), y2 = clamp01(1.0 - oy)
        return (x1, y1, max(0, x2 - x1), max(0, y2 - y1))
    }

    /// Decode encoded image bytes with ImageIO → CGImage → IOSurface-backed CVPixelBuffer.
    public static func decodeToPixelBuffer(data: Data, maxSide: Int) throws -> (CVPixelBuffer, CGImagePropertyOrientation, Bool, Double, Double) {
        let t0 = nowMs()
        let options: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithData(data as CFData, options as CFDictionary) else {
            throw OCRError.imageDecode("CGImageSourceCreateWithData failed")
        }
        let props = (CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]) ?? [:]
        let iw = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
        let ih = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
        let rawOrientation = (props[kCGImagePropertyOrientation] as? NSNumber)?.uint32Value ?? 1

        var cgImage: CGImage?
        var orientation = CGImagePropertyOrientation(rawValue: rawOrientation) ?? .up
        let longest = max(iw, ih)
        if maxSide > 0 && longest > maxSide {
            let thumbOpts: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: maxSide,
                kCGImageSourceCreateThumbnailWithTransform: true,
            ]
            cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOpts as CFDictionary)
            if cgImage != nil { orientation = .up }
        }
        if cgImage == nil {
            cgImage = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
        }
        guard let image = cgImage else { throw OCRError.imageDecode("decode CGImage failed") }
        let tDecode = nowMs()

        let width = image.width, height = image.height
        let attrs: [CFString: Any] = [
            kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary,
            kCVPixelBufferMetalCompatibilityKey: true,
            kCVPixelBufferCGImageCompatibilityKey: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey: true,
        ]
        var created: CVPixelBuffer?
        let status = CVPixelBufferCreate(kCFAllocatorDefault, width, height,
                                         kCVPixelFormatType_32BGRA, attrs as CFDictionary, &created)
        guard status == kCVReturnSuccess, let pb = created else {
            throw OCRError.pixelBuffer("CVPixelBufferCreate failed status=\(status)")
        }
        CVPixelBufferLockBaseAddress(pb, [])
        defer { CVPixelBufferUnlockBaseAddress(pb, []) }
        guard let base = CVPixelBufferGetBaseAddress(pb) else {
            throw OCRError.pixelBuffer("base address nil")
        }
        let bpr = CVPixelBufferGetBytesPerRow(pb)
        let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        guard let ctx = CGContext(data: base, width: width, height: height, bitsPerComponent: 8,
                                  bytesPerRow: bpr, space: cs, bitmapInfo: bitmapInfo) else {
            throw OCRError.pixelBuffer("CGContext failed")
        }
        ctx.interpolationQuality = .none
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        // Attach sRGB color space so Vision treats the pixel buffer like a CGImage
        let csName = cs.name
        if let csName {
            CVBufferSetAttachment(pb, kCVImageBufferCGColorSpaceKey, csName, .shouldPropagate)
        }
        let tBlit = nowMs()
        return (pb, orientation, true, tDecode - t0, tBlit - tDecode)
    }

    /// Run VNRecognizeTextRequest on a CVPixelBuffer. Mirrors `_extract_vision_boxes`.
    public static func recognize(pixelBuffer: CVPixelBuffer,
                                 orientation: CGImagePropertyOrientation,
                                 config: OCRConfig) throws -> [OCRBox] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        if !config.languages.isEmpty { request.recognitionLanguages = config.languages }
        request.usesLanguageCorrection = config.usesLanguageCorrection
        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: orientation, options: [:])
        do { try handler.perform([request]) } catch {
            throw OCRError.vision("perform failed: \(error)")
        }
        guard let observations = request.results else { return [] }
        var boxes: [OCRBox] = []
        for obs in observations {
            guard let cand = obs.topCandidates(1).first else { continue }
            let rawText = cand.string
            let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty { continue }
            let (x, y, w, h) = visionRectToTopLeft(obs.boundingBox)
            if w <= 1e-5 || h <= 1e-5 { continue }
            var chars: [OCRCharBox] = []
            if config.includeChars {
                var utf16Offset = 0
                for scalar in rawText.unicodeScalars {
                    let step = scalar.value > 0xFFFF ? 2 : 1
                    if !scalar.properties.isWhitespace {
                        let start = String.Index(utf16Offset: utf16Offset, in: rawText)
                        let end = String.Index(utf16Offset: utf16Offset + step, in: rawText)
                        if let charObs = try? cand.boundingBox(for: start..<end) {
                            let (cx, cy, cw, ch) = visionRectToTopLeft(charObs.boundingBox)
                            if cw > 1e-5 && ch > 1e-5 {
                                chars.append(OCRCharBox(c: String(scalar), x: round6(cx), y: round6(cy),
                                                        w: round6(cw), h: round6(ch)))
                            }
                        }
                    }
                    utf16Offset += step
                }
                chars.sort { $0.x < $1.x }
            }
            let conf = round4(clamp01(Double(cand.confidence)))
            boxes.append(OCRBox(text: text, x: round6(x), y: round6(y),
                                width: round6(w), height: round6(h),
                                confidence: conf, label: "text", chars: chars))
        }
        // Same reading-line bucketing as mac_ocr_server.py
        boxes.sort { lhs, rhs in
            let lb = (lhs.y / 0.012).rounded(), rb = (rhs.y / 0.012).rounded()
            if lb != rb { return lb < rb }
            return lhs.x < rhs.x
        }
        return boxes
    }

    /// Oracle-parity OCR path: ImageIO decode → VNImageRequestHandler(cgImage:).
    /// Verified 10/10 pages text-identical to the Python sidecar (docs/native/spikes/swift-vision-ocr.md §7).
    public static func recognizeImageCG(data: Data, config: OCRConfig = OCRConfig()) throws -> OCRPageResult {
        let t0 = nowMs()
        let options: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithData(data as CFData, options as CFDictionary) else {
            throw OCRError.imageDecode("CGImageSourceCreateWithData failed")
        }
        let props = (CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]) ?? [:]
        let iw = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
        let ih = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
        let rawOrientation = (props[kCGImagePropertyOrientation] as? NSNumber)?.uint32Value ?? 1
        var cgImage: CGImage?
        var orientation = CGImagePropertyOrientation(rawValue: rawOrientation) ?? .up
        if config.maxSide > 0 && max(iw, ih) > config.maxSide {
            let opts: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: config.maxSide,
                kCGImageSourceCreateThumbnailWithTransform: true,
            ]
            cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, opts as CFDictionary)
            if cgImage != nil { orientation = .up }
        }
        if cgImage == nil {
            cgImage = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
        }
        guard let image = cgImage else { throw OCRError.imageDecode("CGImage decode failed") }
        let tDecode = nowMs()
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        if !config.languages.isEmpty { request.recognitionLanguages = config.languages }
        request.usesLanguageCorrection = config.usesLanguageCorrection
        let handler = VNImageRequestHandler(cgImage: image, orientation: orientation, options: [:])
        do { try handler.perform([request]) } catch { throw OCRError.vision("perform failed: \(error)") }
        let obs = request.results ?? []
        var boxes: [OCRBox] = []
        for o in obs {
            guard let cand = o.topCandidates(1).first else { continue }
            let rawText = cand.string
            let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty { continue }
            let (x, y, w, h) = visionRectToTopLeft(o.boundingBox)
            if w <= 1e-5 || h <= 1e-5 { continue }
            var chars: [OCRCharBox] = []
            if config.includeChars {
                var utf16Offset = 0
                for scalar in rawText.unicodeScalars {
                    let step = scalar.value > 0xFFFF ? 2 : 1
                    if !scalar.properties.isWhitespace {
                        let start = String.Index(utf16Offset: utf16Offset, in: rawText)
                        let end = String.Index(utf16Offset: utf16Offset + step, in: rawText)
                        if let charObs = try? cand.boundingBox(for: start..<end) {
                            let (cx, cy, cw, ch) = visionRectToTopLeft(charObs.boundingBox)
                            if cw > 1e-5 && ch > 1e-5 {
                                chars.append(OCRCharBox(c: String(scalar), x: round6(cx), y: round6(cy),
                                                        w: round6(cw), h: round6(ch)))
                            }
                        }
                    }
                    utf16Offset += step
                }
                chars.sort { $0.x < $1.x }
            }
            boxes.append(OCRBox(text: text, x: round6(x), y: round6(y), width: round6(w), height: round6(h),
                                confidence: round4(clamp01(Double(cand.confidence))), label: "text", chars: chars))
        }
        boxes.sort { lhs, rhs in
            let lb = (lhs.y / 0.012).rounded(), rb = (rhs.y / 0.012).rounded()
            if lb != rb { return lb < rb }
            return lhs.x < rhs.x
        }
        let tEnd = nowMs()
        return OCRPageResult(boxes: boxes, decodeMs: tDecode - t0, blitMs: 0,
                             visionMs: tEnd - tDecode, totalMs: tEnd - t0, iosurfaceBacked: false)
    }

    public static func recognizeImage(data: Data, config: OCRConfig = OCRConfig()) throws -> OCRPageResult {
        let t0 = nowMs()
        let (pb, orientation, ioSurface, decodeMs, blitMs) = try decodeToPixelBuffer(data: data, maxSide: config.maxSide)
        let t1 = nowMs()
        let boxes = try recognize(pixelBuffer: pb, orientation: orientation, config: config)
        let t2 = nowMs()
        return OCRPageResult(boxes: boxes, decodeMs: decodeMs, blitMs: blitMs,
                             visionMs: t2 - t1, totalMs: t2 - t0, iosurfaceBacked: ioSurface)
    }

    /// OCR a CGImage already in memory (used by PDF rendering path, avoiding re-encode).
    public static func recognize(cgImage: CGImage, config: OCRConfig = OCRConfig()) throws -> OCRPageResult {
        let t0 = nowMs()
        let width = cgImage.width, height = cgImage.height
        var scaled = cgImage
        if config.maxSide > 0 && max(width, height) > config.maxSide {
            let scale = Double(config.maxSide) / Double(max(width, height))
            let w = max(1, Int(Double(width) * scale)), h = max(1, Int(Double(height) * scale))
            let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
            guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: cs,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
                throw OCRError.imageDecode("scale CGContext failed")
            }
            ctx.interpolationQuality = .high
            ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))
            if let s = ctx.makeImage() { scaled = s }
        }
        let attrs: [CFString: Any] = [
            kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary,
            kCVPixelBufferMetalCompatibilityKey: true,
            kCVPixelBufferCGImageCompatibilityKey: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey: true,
        ]
        var created: CVPixelBuffer?
        let status = CVPixelBufferCreate(kCFAllocatorDefault, scaled.width, scaled.height,
                                         kCVPixelFormatType_32BGRA, attrs as CFDictionary, &created)
        guard status == kCVReturnSuccess, let pb = created else {
            throw OCRError.pixelBuffer("CVPixelBufferCreate failed")
        }
        CVPixelBufferLockBaseAddress(pb, [])
        defer { CVPixelBufferUnlockBaseAddress(pb, []) }
        guard let base = CVPixelBufferGetBaseAddress(pb) else { throw OCRError.pixelBuffer("base nil") }
        let bpr = CVPixelBufferGetBytesPerRow(pb)
        let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        guard let ctx = CGContext(data: base, width: scaled.width, height: scaled.height,
                                  bitsPerComponent: 8, bytesPerRow: bpr, space: cs, bitmapInfo: bitmapInfo) else {
            throw OCRError.pixelBuffer("CGContext failed")
        }
        ctx.interpolationQuality = .none
        ctx.draw(scaled, in: CGRect(x: 0, y: 0, width: scaled.width, height: scaled.height))
        let tBlit = nowMs()
        let boxes = try recognize(pixelBuffer: pb, orientation: .up, config: config)
        let tEnd = nowMs()
        return OCRPageResult(boxes: boxes, decodeMs: 0, blitMs: tBlit - t0,
                             visionMs: tEnd - tBlit, totalMs: tEnd - t0, iosurfaceBacked: true)
    }
}
