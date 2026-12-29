import CoreGraphics
import Foundation
import Testing
import RedactionCore
import RedactionOCR
import RedactionPipeline
@testable import RedactionPDF

struct PipelineTests {
    private func document() throws -> Data {
        let bytes = NSMutableData()
        let consumer = try #require(CGDataConsumer(data: bytes))
        let pdf = try #require(CGContext(consumer: consumer, mediaBox: nil, nil))
        for (w, h) in [(100, 200), (200, 100)] {
            var frame = CGRect(x: 0, y: 0, width: w, height: h)
            let box = Data(bytes: &frame, count: MemoryLayout<CGRect>.size)
            pdf.beginPDFPage([kCGPDFContextMediaBox: box] as CFDictionary)
            pdf.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
            pdf.fill(frame)
            pdf.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
            pdf.fill(CGRect(x: 0, y: h - 10, width: 10, height: 10))
            pdf.endPDFPage()
        }
        pdf.closePDF()
        return bytes as Data
    }

    @Test func mixedPageGeometryAndBidExport() throws {
        let data = try document()
        let entity = Entity(id: "r", text: "sample", type: "PERSON", start: 0, end: 0, page: 2)
        let region = SensitiveRegion(text: "sample", entityType: "PERSON", left: 300, top: 100,
                                     width: 40, height: 40, confidence: 1, source: "ocr", page: 2)
        var scan = Inspection(kind: "pdf_scanned", content: "", pageCount: 2, entities: [entity],
                              regions: [region], pageSize: (200, 400), pageSizes: [1: (200, 400), 2: (400, 200)])
        for bid in [false, true] {
            let config = RedactionConfig(bidMode: bid, imageRedactionMethod: "blackout")
            let out = try FileProcessor.redact(name: "sample.pdf", data: data, inspection: scan, config: config)
            #expect(out.sourcePages == (bid ? [2] : [1, 2]))
            #expect(try pdfiumPageCount(data: out.outputData) == out.sourcePages.count)
            let page = try pdfiumRenderPageScaled(data: out.outputData, pageIndex: bid ? 0 : 1, scale: 2)
            #expect(page.width == 400 && page.height == 200)
            func rgb(_ x: Int, _ y: Int) -> [UInt8] {
                let offset = y * page.bytesPerRow + x * 4
                return [page.bgra[offset + 2], page.bgra[offset + 1], page.bgra[offset]]
            }
            #expect(rgb(310, 120) == [0, 0, 0])
            #expect(rgb(310, 60) == [255, 255, 255])
            #expect(rgb(5, 5) == [255, 0, 0])
        }
        scan.pageSizes = [:]
        #expect(throws: PDFiumError.self) {
            try FileProcessor.redact(name: "mixed.pdf", data: data, inspection: scan, config: RedactionConfig())
        }
    }

    @Test func independentSealsAndPageScopedMatches() {
        var first = SensitiveRegion(text: "公章", entityType: "official_seal", left: 10, top: 5, width: 22,
                                    height: 20, confidence: 1, source: "visual_features", page: 1)
        first.entityID = "v1"
        var second = first
        second.left = 50
        second.entityID = "v2"
        let selected = Entity(id: "v2", text: "公章", type: "official_seal", start: 0, end: 0, page: 1)
        #expect(Inspection.selectedRegions([first, second], for: [selected]) == [second])
        first.entityID = nil
        second.entityID = nil
        second.page = 2
        #expect(Inspection.selectedRegions([first, second], for: [selected]) == [first])
    }

    @Test func imageExportHonorsBidExemptionAndNamesPNG() throws {
        let name = Entity(id: "1", text: "测试律师事务所", type: "INSTITUTION_NAME", start: 0, end: 0, page: 1)
        let missing = Entity(id: "2", text: "未定位", type: "PERSON", start: 0, end: 0, page: 1)
        let box = SensitiveRegion(text: name.text, entityType: name.type, left: 2, top: 2,
                                  width: 10, height: 8, confidence: 1, source: "text_match", page: 1)
        let scan = Inspection(kind: "image", content: "", pageCount: 1, entities: [name, missing],
                              regions: [box], pageSize: (24, 24))
        #expect(scan.unlocatedEntityIDs == ["2"])
        let data = try #require(ImageRedaction.encodeRGBA([UInt8](repeating: 255, count: 24 * 24 * 4),
                                                         width: 24, height: 24, type: .png))
        for bid in [false, true] {
            let config = RedactionConfig(bidMode: bid, bidKeepNames: [name.text], imageRedactionMethod: "blackout")
            let selected = Inspection.effectiveEntities(scan.entities, config: config)
            let preview = Inspection.selectedRegions(scan.regions, for: selected)
            let out = try FileProcessor.redact(name: "a.b.jpg", data: data, inspection: scan, config: config)
            #expect(preview.count == (bid ? 0 : 1))
            #expect(out.redactedCount == preview.count)
            #expect(out.outputName == "redacted_a.b.png")
            #expect(out.outputData.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]))
        }
    }

    @Test func manualMasksSurviveBidExemptionsButRespectUndo() {
        let mark = Entity(id: "drawn", text: "框选区域 #1", type: "manual_region",
                          start: 0, end: 0, page: 1, source: .manual)
        var box = SensitiveRegion(text: mark.text, entityType: mark.type, left: 10, top: 20,
                                  width: 80, height: 30, confidence: 1, source: "manual")
        box.entityID = mark.id
        let config = RedactionConfig(bidMode: true, bidKeepNames: ["框选区域"])
        let selected = Inspection.effectiveEntities([mark], config: config)
        #expect(Inspection.selectedRegions([box], for: selected) == [box])
        #expect(Inspection.selectedRegions([box], for: []).isEmpty)
    }

    @Test func pdfiumWriterAndLimits() throws {
        let data = try document()
        let copy = try withPDFium {
            try withPDFiumDocument(data: data) { try savePDFiumDocument($0) }
        }
        #expect(try pdfiumPageCount(data: copy) == 2)
        for scale in [0.0, -1, .infinity, .nan, 1e10] {
            #expect(throws: PDFiumError.self) {
                try pdfiumRenderPageScaled(data: data, pageIndex: 0, scale: scale)
            }
        }
        #expect(throws: PDFiumError.self) {
            try PDFRasterRedactor.redact(data: data, boxesByPage: [], deletePages: [1, 2])
        }
    }

    @Test func blurMatchesReplicatedEdgeReference() {
        let w = 15, h = 9
        let original = (0..<(w * h * 4)).map { UInt8(truncatingIfNeeded: $0 * 37) }
        for strength in [1, 75, 100] {
            let radius = Int(1.0 + Double(strength) / 100 * 24)
            var actual = original, reference = original
            ImageRedaction.applyRegion(pixels: &actual, width: w, height: h, channels: 4,
                                       x1: 2, y1: 1, x2: 11, y2: 8,
                                       options: ImageRedactionOptions(method: .blur, strength: strength), bgra: false)
            for y in 1..<8 { for x in 2..<11 { for c in 0..<4 {
                var sum = 0
                for j in (y-radius)...(y+radius) { for i in (x-radius)...(x+radius) {
                    let pixel = min(7, max(1, j)) * w + min(10, max(2, i))
                    sum += Int(original[pixel * 4 + c])
                }}
                reference[(y * w + x) * 4 + c] = UInt8(sum / ((radius * 2 + 1) * (radius * 2 + 1)))
            }}}
            #expect(actual == reference)
        }
    }
}
