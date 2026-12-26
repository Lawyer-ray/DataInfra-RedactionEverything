import Foundation
import CoreGraphics
import ImageIO
import RedactionCore
import RedactionOCR
import RedactionPDF
import RedactionVision
import CryptoKit

/// Native scanned-page pipeline (M2/M4): PDFium render → Vision OCR (CGImage)
/// → OCR text blocks → HaS hybrid NER over OCR text → entity→OCR box matching
/// → normalized bounding boxes (matching oracle `detect_and_draw` semantics).
public struct ScannedPageResult: Sendable {
    public let page: Int
    public let boxes: [OCRBox]
    public let ocrText: String
    public let entities: [(type: String, text: String)]
    public let regions: [SensitiveRegion]
    public let pageWidth: Int
    public let pageHeight: Int
    public let renderMs: Double
    public let ocrMs: Double
    public let nerMs: Double
    public let matchMs: Double
}

public enum NativeScannedPipeline {
    public static func cgImagePub(from bmp: RenderedBitmap) -> CGImage? { cgImage(from: bmp) }

    /// Convert PDFium BGRA bitmap → CGImage (for Vision CGImage handler).
    static func cgImage(from bmp: RenderedBitmap) -> CGImage? {
        let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        // PDFium FPDFBitmap_BGRA: 32bpp, byte order B,G,R,A (alpha unused, filled 0xFF).
        // CGBitmapInfo byteOrder32Little + premultipliedFirst ⇒ little-endian ARGB = BGRA in memory.
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        guard let provider = CGDataProvider(data: bmp.bgra as CFData) else { return nil }
        return CGImage(width: bmp.width, height: bmp.height, bitsPerComponent: 8,
                       bitsPerPixel: 32, bytesPerRow: bmp.bytesPerRow, space: cs,
                       bitmapInfo: CGBitmapInfo(rawValue: bitmapInfo), provider: provider, decode: nil,
                       shouldInterpolate: false, intent: .defaultIntent)
    }

    /// Render one PDF page via PDFium, OCR via Vision (CGImage handler, oracle parity),
    /// then NER + match. `ner` is the in-process hybrid NER service (optional; if nil
    /// only OCR boxes are produced).
    public static func processPage(pdfData: Data, pageIndex: Int, dpi: Double = 150,
                                   ocrConfig: OCRConfig = OCRConfig(),
                                   ner: HybridNERLike? = nil) async throws -> ScannedPageResult {
        let t0 = Date()
        let bmp = try pdfiumRenderPage(data: pdfData, pageIndex: pageIndex, dpi: dpi)
        let renderMs = Date().timeIntervalSince(t0) * 1000
        guard let cg = cgImage(from: bmp) else {
            throw NSError(domain: "NativeScannedPipeline", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "CGImage from bitmap failed"])
        }
        let t1 = Date()
        var cfg = ocrConfig
        cfg.includeChars = true
        let ocr = try VisionOCR.recognize(cgImage: cg, config: cfg)
        let ocrMs = Date().timeIntervalSince(t1) * 1000
        let ocrText = ocr.boxes.map { $0.text }.joined(separator: "\n")
        var entities: [(type: String, text: String)] = []
        var nerMs = 0.0
        var matchMs = 0.0
        var regions: [SensitiveRegion] = []
        if let ner {
            let t2 = Date()
            let nerEntities = await ner.extractScanBlocks(blockTexts: ocr.boxes.map { $0.text })
            nerMs = Date().timeIntervalSince(t2) * 1000
            entities = nerEntities.map { ($0.type, $0.text) }
            let t3 = Date()
            let blocks = OCRGeometry.blocks(from: ocr.boxes, pageWidth: bmp.width, pageHeight: bmp.height)
            regions = OCRGeometry.matchEntitiesToOCR(blocks: blocks, entities: entities)
            matchMs = Date().timeIntervalSince(t3) * 1000
        }
        return ScannedPageResult(page: pageIndex + 1, boxes: ocr.boxes, ocrText: ocrText,
                                 entities: entities, regions: regions,
                                 pageWidth: bmp.width, pageHeight: bmp.height,
                                 renderMs: renderMs, ocrMs: ocrMs, nerMs: nerMs, matchMs: matchMs)
    }
}

public enum NativeScannedGolden {
    /// Build an oracle-v1 GoldenArtifact for a scanned PDF by running every page
    /// through the native pipeline (PDFium render → Vision OCR → OCR+HaS NER → match).
    public static func build(pdfPath: String, pdfData: Data, ner: HybridNERLike?,
                             dpi: Double = 150,
                             sealModelPath: String? = nil,
                             visual: VisualPipeline? = nil) async throws -> GoldenArtifact {
        let pageCount = try pdfiumPageCount(data: pdfData)
        var allOCR: [GoldenOCROne] = []
        var allEntities: [GoldenEntity] = []
        var allRegions: [GoldenRegion] = []
        var sha = SHA256.hash(data: pdfData).map { String(format: "%02x", $0) }.joined()
        let sealDetector: DocLayoutSealDetector? = sealModelPath.map { try! DocLayoutSealDetector(modelPath: $0) }
        for i in 0..<pageCount {
            let res = try await NativeScannedPipeline.processPage(pdfData: pdfData, pageIndex: i, dpi: dpi, ner: ner)
            let W = Double(res.pageWidth), H = Double(res.pageHeight)
            if let vp = visual {
                // Full native visual pipeline: orientation + Vision faces/barcodes +
                // signature CoreML + DocLayout ORT + red-seal + YOLOWorld CoreML.
                let bmp = try pdfiumRenderPage(data: pdfData, pageIndex: i, dpi: dpi)
                let boxes = vp.detect(pixels: NativeVisualPipeline.rgba(from: bmp),
                                      width: bmp.width, height: bmp.height,
                                      categories: ["official_seal", "signature"])
                for d in boxes {
                    allRegions.append(GoldenRegion(page: i + 1, id: nil, type: d.category,
                                                   x: d.x, y: d.y, width: d.width, height: d.height,
                                                   confidence: d.confidence, source: "visual_features",
                                                   sourceDetail: d.category == "official_seal" ? "pp_doclayout" : "signature_yolo",
                                                   text: d.category == "official_seal" ? "公章" : "签字"))
                }
            } else if let sd = sealDetector {
                // reuse the rendered bitmap for seal detection (RGB888 RGBA plane)
                let bmp = try pdfiumRenderPage(data: pdfData, pageIndex: i, dpi: dpi)
                let dets = try sd.detectSeals(pixels: NativeVisualPipeline.rgba(from: bmp), width: bmp.width, height: bmp.height)
                for d in dets {
                    allRegions.append(GoldenRegion(page: i + 1, id: nil, type: "official_seal",
                                                   x: d.x, y: d.y, width: d.width, height: d.height,
                                                   confidence: d.confidence, source: "visual_features",
                                                   sourceDetail: "pp_doclayout", text: "公章"))
                }
            }
            for b in res.boxes {
                let chars: [[String: AnyCodableValue]]? = b.chars.isEmpty ? nil : b.chars.map { ch in
                    ["c": .string(ch.c), "x": .double(ch.x), "y": .double(ch.y),
                     "w": .double(ch.w), "h": .double(ch.h)]
                }
                allOCR.append(GoldenOCROne(page: i + 1, text: b.text, x: b.x, y: b.y,
                                           width: b.width, height: b.height,
                                           confidence: b.confidence, chars: chars))
            }
            // entity boxes come from matched regions
            var boxByEntity: [String: GoldenBox] = [:]
            for r in res.regions {
                boxByEntity[r.entityType + "\u{1}" + r.text] = GoldenBox(
                    x: Double(r.left) / W, y: Double(r.top) / H,
                    width: Double(r.width) / W, height: Double(r.height) / H)
            }
            for (et, txt) in res.entities {
                let box = boxByEntity[et + "\u{1}" + txt]
                allEntities.append(GoldenEntity(page: i + 1, id: nil, type: et, text: txt,
                                                start: 0, end: 0, confidence: 1.0, source: "has",
                                                corefId: nil, box: box))
            }
            for r in res.regions {
                allRegions.append(GoldenRegion(page: i + 1, id: nil, type: r.entityType,
                                               x: Double(r.left) / W, y: Double(r.top) / H,
                                               width: Double(r.width) / W, height: Double(r.height) / H,
                                               confidence: 1.0, source: "ocr_has",
                                               sourceDetail: "text_match", text: r.text))
            }
            _ = sha
        }
        let fmt = ISO8601DateFormatter()
        let name = (pdfPath as NSString).lastPathComponent
        return GoldenArtifact(
            schemaVersion: "oracle-v1", producer: "swift-native",
            generatedAt: fmt.string(from: Date()),
            artifact: GoldenArtifactMeta(name: name, kind: "pdf_scanned", sha256: sha,
                                         bytes: pdfData.count, pages: pageCount, pageSizePx: nil),
            parse: GoldenParse(fileType: "pdf_scanned", isScanned: true, pageCount: pageCount, pagesText: nil),
            ocrBoxes: allOCR, entities: allEntities, regions: allRegions,
            redaction: nil, export: nil)
    }
}


public enum NativeVisualPipeline {
    /// Convert PDFium BGRA bitmap to RGBA8888 top-left pixels for Core ML / ORT inputs.
    public static func rgba(from bmp: RenderedBitmap) -> [UInt8] {
        let w = bmp.width, h = bmp.height, stride = bmp.bytesPerRow
        var out = [UInt8](repeating: 0, count: w * h * 4)
        bmp.bgra.withUnsafeBytes { (buf: UnsafeRawBufferPointer) in
            guard let base = buf.bindMemory(to: UInt8.self).baseAddress else { return }
            for y in 0..<h {
                let row = base + y * stride
                let dst = y * w * 4
                for x in 0..<w {
                    let b = row[x * 4], g = row[x * 4 + 1], r = row[x * 4 + 2]
                    out[dst + x * 4] = r
                    out[dst + x * 4 + 1] = g
                    out[dst + x * 4 + 2] = b
                    out[dst + x * 4 + 3] = 255
                }
            }
        }
        return out
    }
}


public enum NativeImageGolden {
    /// Build oracle-v1 golden for a raster image: Vision OCR → OCR+HaS NER → match.
    public static func build(imagePath: String, imageData: Data, ner: HybridNERLike?,
                             withExport: Bool) async throws -> GoldenArtifact {
        let t0 = Date()
        let ocr = try VisionOCR.recognizeImageCG(data: imageData, config: { var c = OCRConfig(); c.includeChars = true; return c }())
        var entities: [(type: String, text: String)] = []
        var regions: [SensitiveRegion] = []
        if let ner {
            entities = await ner.extractScanBlocks(blockTexts: ocr.boxes.map { $0.text })
        }
        // page pixel size from ImageIO
        let (pix, w, h) = try imageDimensions(data: imageData)
        if let ner, !entities.isEmpty {
            let blocks = OCRGeometry.blocks(from: ocr.boxes, pageWidth: w, pageHeight: h)
            regions = OCRGeometry.matchEntitiesToOCR(blocks: blocks, entities: entities)
        }
        let W = Double(w), H = Double(h)
        var allOCR: [GoldenOCROne] = []
        for b in ocr.boxes {
            let chars: [[String: AnyCodableValue]]? = b.chars.isEmpty ? nil : b.chars.map { ch in
                ["c": .string(ch.c), "x": .double(ch.x), "y": .double(ch.y), "w": .double(ch.w), "h": .double(ch.h)]
            }
            allOCR.append(GoldenOCROne(page: 1, text: b.text, x: b.x, y: b.y, width: b.width, height: b.height,
                                       confidence: b.confidence, chars: chars))
        }
        var boxByEntity: [String: GoldenBox] = [:]
        for r in regions {
            boxByEntity[r.entityType + "\u{1}" + r.text] = GoldenBox(x: Double(r.left) / W, y: Double(r.top) / H,
                                                                      width: Double(r.width) / W, height: Double(r.height) / H)
        }
        let goldenEntities = entities.map { et, txt in
            GoldenEntity(page: 1, id: nil, type: et, text: txt, start: 0, end: 0, confidence: 1.0,
                         source: "has", corefId: nil, box: boxByEntity[et + "\u{1}" + txt])
        }
        let goldenRegions = regions.map { r in
            GoldenRegion(page: 1, id: nil, type: r.entityType, x: Double(r.left) / W, y: Double(r.top) / H,
                         width: Double(r.width) / W, height: Double(r.height) / H,
                         confidence: 1.0, source: "ocr_has", sourceDetail: "text_match", text: r.text)
        }
        var export: GoldenExport? = nil
        var redaction: GoldenRedaction? = nil
        if withExport {
            let opts = ImageRedactionOptions(method: .mosaic)
            let boxes = goldenRegions.map { ($0.x, $0.y, $0.width, $0.height) }
            if var decoded = ImageRedaction.decodeRGBA(data: imageData) {
                ImageRedaction.applyBoxes(pixels: &decoded.pixels, width: decoded.width, height: decoded.height,
                                          boxes: boxes, options: opts)
                let outURL = URL(fileURLWithPath: imagePath).deletingLastPathComponent().appendingPathComponent("redacted_" + URL(fileURLWithPath: imagePath).lastPathComponent)
                if let encoded = ImageRedaction.encodeRGBA(decoded.pixels, width: decoded.width, height: decoded.height, type: .png) {
                    try encoded.write(to: outURL)
                    // residual check: re-OCR the redacted image
                    let re = try VisionOCR.recognizeImageCG(data: encoded, config: OCRConfig())
                    let hay = re.boxes.map { $0.text }.joined(separator: "\n").lowercased()
                    let strings = Array(Set(entities.map { $0.text })).sorted()
                    let leaks = strings.filter { !$0.isEmpty && hay.contains($0.lowercased()) }
                    export = GoldenExport(outputName: outURL.lastPathComponent, sha256: hexSHA(encoded),
                                          bytes: encoded.count,
                                          residualCheck: GoldenResidualCheck(checkedStrings: strings, leaks: leaks))
                    redaction = GoldenRedaction(replacementMode: "smart",
                                                entityTypes: Array(Set(entities.map { $0.type })).sorted(),
                                                entityMap: [:], redactedCount: regions.count,
                                                deletedPages: [], outputPageCount: nil)
                }
            }
        }
        let fmt = ISO8601DateFormatter()
        return GoldenArtifact(
            schemaVersion: "oracle-v1", producer: "swift-native",
            generatedAt: fmt.string(from: Date()),
            artifact: GoldenArtifactMeta(name: (imagePath as NSString).lastPathComponent, kind: "image",
                                         sha256: hexSHA(imageData), bytes: imageData.count, pages: 1,
                                         pageSizePx: [w, h]),
            parse: GoldenParse(fileType: "image", isScanned: true, pageCount: 1, pagesText: nil),
            ocrBoxes: allOCR, entities: goldenEntities, regions: goldenRegions,
            redaction: redaction, export: export)
    }

    static func imageDimensions(data: Data) throws -> ([UInt8], Int, Int) {
        guard let decoded = ImageRedaction.decodeRGBA(data: data) else {
            throw NSError(domain: "NativeImageGolden", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "image decode failed"])
        }
        return decoded
    }

    static func hexSHA(_ data: Data) -> String {
        importSHA(data)
    }
}

func importSHA(_ data: Data) -> String {
    // CryptoKit SHA256 without import in this file? CryptoKit is imported at top.
    return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
}
