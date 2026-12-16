import Foundation
import CoreGraphics
import ImageIO
import RedactionCore
import RedactionOCR
import RedactionPDF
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

/// Abstraction so NativeScannedPipeline doesn't depend on RedactionNER directly.
public protocol HybridNERLike: Sendable {
    /// Run OCR+HaS NER over a page's OCR block texts; returns (type, text) entities.
    func extractScanBlocks(blockTexts: [String]) async -> [(type: String, text: String)]
}


public enum NativeScannedGolden {
    /// Build an oracle-v1 GoldenArtifact for a scanned PDF by running every page
    /// through the native pipeline (PDFium render → Vision OCR → OCR+HaS NER → match).
    public static func build(pdfPath: String, pdfData: Data, ner: HybridNERLike?,
                             dpi: Double = 150) async throws -> GoldenArtifact {
        let pageCount = try pdfiumPageCount(data: pdfData)
        var allOCR: [GoldenOCROne] = []
        var allEntities: [GoldenEntity] = []
        var allRegions: [GoldenRegion] = []
        var sha = SHA256.hash(data: pdfData).map { String(format: "%02x", $0) }.joined()
        for i in 0..<pageCount {
            let res = try await NativeScannedPipeline.processPage(pdfData: pdfData, pageIndex: i, dpi: dpi, ner: ner)
            let W = Double(res.pageWidth), H = Double(res.pageHeight)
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
