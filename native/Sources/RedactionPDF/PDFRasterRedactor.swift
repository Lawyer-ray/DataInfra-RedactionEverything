import CPDFium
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
        let pageCount = try pdfiumPageCount(data: data)
        return try withPDFium {
            // 1) Render + redact each page (from source document)
            var pageImages: [(w: Int, h: Int, wpt: Double, hpt: Double, pixels: [UInt8])] = []
            try withPDFiumDocument(data: data) { srcDoc in
                for i in 0..<pageCount {
                    if deletePages.contains(i + 1) { continue }  // bid mode: drop cover / supervision card
                    guard let page = FPDF_LoadPage(srcDoc, Int32(i)) else {
                        throw PDFiumError.pdfium("FPDF_LoadPage failed page \(i)")
                    }
                    defer { FPDF_ClosePage(page) }
                    let wpt = Double(FPDF_GetPageWidthF(page))
                    let hpt = Double(FPDF_GetPageHeightF(page))
                    let w = max(1, Int((wpt * renderScale).rounded()))
                    let h = max(1, Int((hpt * renderScale).rounded()))
                    let bw = try renderPageBitmap(page: page, width: w, height: h)
                    var pixels = bw  // RGBA (converted from BGRA)
                    if let boxes = byPage[i + 1], !boxes.isEmpty {
                        ImageRedaction.applyBoxes(pixels: &pixels, width: w, height: h,
                                                  boxes: boxes, options: options)
                    }
                    if let wm = watermarkText, !wm.trimmingCharacters(in: .whitespaces).isEmpty {
                        Watermark.apply(to: &pixels, width: w, height: h, text: wm)
                    }
                    pageImages.append((w, h, wpt, hpt, pixels))
                }
            }
            // 2) Build a new document with one image per page
            guard let outDoc = FPDF_CreateNewDocument() else {
                throw PDFiumError.pdfium("FPDF_CreateNewDocument failed")
            }
            defer { FPDF_CloseDocument(outDoc) }
            for (idx, img) in pageImages.enumerated() {
                guard let page = FPDFPage_New(outDoc, Int32(idx), img.wpt, img.hpt) else {
                    throw PDFiumError.pdfium("FPDFPage_New failed \(idx)")
                }
                guard let imgObj = FPDFPageObj_NewImageObj(outDoc) else {
                    throw PDFiumError.pdfium("FPDFPageObj_NewImageObj failed")
                }
                // Build BGRA bitmap from RGBA pixels
                var bgra = [UInt8](repeating: 0, count: img.w * img.h * 4)
                for i in 0..<(img.w * img.h) {
                    bgra[i*4] = img.pixels[i*4+2]
                    bgra[i*4+1] = img.pixels[i*4+1]
                    bgra[i*4+2] = img.pixels[i*4]
                    bgra[i*4+3] = 255
                }
                guard let bitmap = FPDFBitmap_Create(Int32(img.w), Int32(img.h), 0) else {
                    throw PDFiumError.pdfium("FPDFBitmap_Create failed")
                }
                defer { FPDFBitmap_Destroy(bitmap) }
                FPDFBitmap_FillRect(bitmap, 0, 0, Int32(img.w), Int32(img.h), FPDF_DWORD(0xFFFFFFFF))
                guard let buf = FPDFBitmap_GetBuffer(bitmap) else {
                    throw PDFiumError.pdfium("FPDFBitmap_GetBuffer nil")
                }
                memcpy(buf, bgra, bgra.count)
                // SetBitmap needs the page pointer list; pass this single page.
                var pagePtr: FPDF_PAGE? = page
                let ok = withUnsafeMutablePointer(to: &pagePtr) { p in
                    FPDFImageObj_SetBitmap(p, 1, imgObj, bitmap)
                }
                guard ok != 0 else {
                    throw PDFiumError.pdfium("FPDFImageObj_SetBitmap failed page \(idx)")
                }
                _ = FPDFImageObj_SetMatrix(imgObj, Double(img.wpt), 0, 0, Double(img.hpt), 0, 0)
                FPDFPage_InsertObject(page, imgObj)
                _ = FPDFPage_GenerateContent(page)
                FPDF_ClosePage(page)
            }
            let out = try savePDFiumDocument(outDoc, noIncremental: true)
            return Result(output: out, pages: pageCount, bytesIn: data.count, bytesOut: out.count)
        }
    }

    /// Render page to RGBA8888 (convert from PDFium BGRA).
    static func renderPageBitmap(page: FPDF_PAGE, width: Int, height: Int) throws -> [UInt8] {
        guard let bitmap = FPDFBitmap_Create(Int32(width), Int32(height), 0) else {
            throw PDFiumError.pdfium("FPDFBitmap_Create failed")
        }
        defer { FPDFBitmap_Destroy(bitmap) }
        FPDFBitmap_FillRect(bitmap, 0, 0, Int32(width), Int32(height), FPDF_DWORD(0xFFFFFFFF))
        FPDF_RenderPageBitmap(bitmap, page, 0, 0, Int32(width), Int32(height), 0, Int32(FPDF_ANNOT))
        let stride = Int(FPDFBitmap_GetStride(bitmap))
        guard let buffer = FPDFBitmap_GetBuffer(bitmap) else {
            throw PDFiumError.pdfium("FPDFBitmap_GetBuffer nil")
        }
        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        rgba.withUnsafeMutableBytes { dstRaw in
            guard let dst = dstRaw.bindMemory(to: UInt8.self).baseAddress else { return }
            let src = buffer.bindMemory(to: UInt8.self, capacity: stride * height)
            for y in 0..<height {
                let row = src + y * stride
                let drow = dst + y * width * 4
                for x in 0..<width {
                    let b = row[x * 4], g = row[x * 4 + 1], r = row[x * 4 + 2]
                    drow[x * 4] = r; drow[x * 4 + 1] = g; drow[x * 4 + 2] = b; drow[x * 4 + 3] = 255
                }
            }
        }
        return rgba
    }
}
