import CPDFium
import CoreGraphics
import Foundation
import RedactionCore

/// Port of oracle `_redact_pdf` (vision_service.py): rasterize every page
/// (2x scale, i.e. 144 dpi), apply the image effect (mosaic/fill/blackout/blur)
/// to the selected boxes, then rebuild a new PDF with one raster image per page.
///
/// This is the scanned-PDF / bounding-box export path. Text-layer PDF
/// content-level redaction is `PDFContentRedactor`.
public enum PDFRasterRedactor {
    public struct PageBoxes: Sendable {
        public let page: Int   // 1-based
        public let boxes: [(x: Double, y: Double, width: Double, height: Double)]
        public init(page: Int, boxes: [(x: Double, y: Double, width: Double, height: Double)]) {
            self.page = page; self.boxes = boxes
        }
    }

    public struct Result: Sendable {
        public let output: Data
        public let pages: Int
        public let bytesIn: Int
        public let bytesOut: Int
    }

    public static func redact(data: Data,
                             boxesByPage: [PageBoxes],
                             options: ImageRedactionOptions = ImageRedactionOptions(),
                             renderScale: Double = 2.0,
                             watermarkText: String? = nil,
                             deletePages: Set<Int> = []) throws -> Result {
        let byPage: [Int: [(x: Double, y: Double, width: Double, height: Double)]] = Dictionary(
            boxesByPage.map { ($0.page, $0.boxes) }, uniquingKeysWith: { a, b in a + b })
        let output = NSMutableData()
        guard let consumer = CGDataConsumer(data: output),
              let context = CGContext(consumer: consumer, mediaBox: nil, nil) else {
            throw PDFiumError.io("Cannot create PDF output")
        }
        // Keep only one decoded page alive. Quartz compresses the redacted
        // pixels as each page closes. No source PDF objects reach the output.
        let written = try withPDFium {
            try withPDFiumDocument(data: data) { document in
                let count = Int(FPDF_GetPageCount(document))
                var written = 0
                for index in 0..<count where !deletePages.contains(index + 1) {
                    try Task.checkCancellation()
                    try autoreleasepool {
                        guard let page = FPDF_LoadPage(document, Int32(index)) else {
                            throw PDFiumError.pdfium("Cannot load page \(index + 1)")
                        }
                        defer { FPDF_ClosePage(page) }
                        let w = Double(FPDF_GetPageWidthF(page)), h = Double(FPDF_GetPageHeightF(page))
                        let (width, height) = try rasterDimensions(width: w, height: h, scale: renderScale)
                        var pixels = try renderPageBitmap(page: page, width: width, height: height)
                        if let boxes = byPage[index + 1] {
                            ImageRedaction.applyBoxes(pixels: &pixels, width: width, height: height,
                                                      boxes: boxes, options: options)
                        }
                        if let watermarkText {
                            Watermark.apply(to: &pixels, width: width, height: height, text: watermarkText)
                        }
                        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
                              let image = CGImage(width: width, height: height, bitsPerComponent: 8,
                                                  bitsPerPixel: 32, bytesPerRow: width * 4,
                                                  space: CGColorSpaceCreateDeviceRGB(),
                                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                                                  provider: provider, decode: nil, shouldInterpolate: false,
                                                  intent: .defaultIntent) else {
                            throw PDFiumError.io("Cannot encode page \(index + 1)")
                        }
                        var rect = CGRect(x: 0, y: 0, width: w, height: h)
                        let box = Data(bytes: &rect, count: MemoryLayout<CGRect>.size)
                        context.beginPDFPage([kCGPDFContextMediaBox: box] as CFDictionary)
                        context.draw(image, in: rect)
                        context.endPDFPage()
                        written += 1
                    }
                }
                return written
            }
        }
        context.closePDF()
        guard written > 0 else { throw PDFiumError.redaction("No pages to export") }
        return Result(output: output as Data, pages: written, bytesIn: data.count, bytesOut: output.length)
    }

    /// PDFium can write RGBx directly into the redaction buffer.
    static func renderPageBitmap(page: FPDF_PAGE, width: Int, height: Int) throws -> [UInt8] {
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        try pixels.withUnsafeMutableBytes { buffer in
            guard let bitmap = FPDFBitmap_CreateEx(Int32(width), Int32(height), Int32(FPDFBitmap_BGRx),
                                                   buffer.baseAddress, Int32(width * 4)) else {
                throw PDFiumError.pdfium("FPDFBitmap_CreateEx failed")
            }
            defer { FPDFBitmap_Destroy(bitmap) }
            FPDF_RenderPageBitmap(bitmap, page, 0, 0, Int32(width), Int32(height), 0,
                                  Int32(FPDF_ANNOT | FPDF_REVERSE_BYTE_ORDER))
        }
        return pixels
    }
}
