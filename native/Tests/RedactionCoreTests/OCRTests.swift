import CoreGraphics
import CoreVideo
import ImageIO
import RedactionCore
import RedactionOCR
import Testing
import UniformTypeIdentifiers

struct OCRTests {
    private func line(_ text: String) -> OCRTextBlock {
        let chars = text.enumerated().compactMap { i, ch -> OCRCharPx? in
            guard !ch.isWhitespace else { return nil }
            return OCRCharPx(c: String(ch), x1: 10 * i, y1: 0, x2: 10 * (i + 1), y2: 18)
        }
        return OCRTextBlock(text: text, left: 0, top: 0, right: text.count * 10, bottom: 18,
                            confidence: 1, chars: chars)
    }

    @Test func allOccurrencesWithSupplementaryAndCombiningCharacters() {
        let block = line("𠀀e\u{301}：张三、张三、张三。")
        let entities = Array(repeating: ("PERSON", "张三"), count: 5)
        let regions = OCRGeometry.matchEntitiesToOCR(blocks: [block], entities: entities)
        #expect(regions.map(\.left).sorted() == [30, 60, 90])
        #expect(regions.allSatisfy { $0.width == 20 && $0.height == 18 })
    }

    @Test func whitespaceAndOverlappingMatches() {
        let block = line("甲：A A AA")
        let regions = OCRGeometry.matchEntitiesToOCR(blocks: [block], entities: [("ID", "AAA"), ("ID", " ")])
        #expect(regions.map(\.left).sorted() == [20, 40])
        #expect(regions.map(\.width).sorted() == [40, 50])
        #expect(regions.allSatisfy { $0.text == "AAA" })
    }

    @Test func independentSelectionsKeepTheirOwnRegions() {
        let entities = [("PERSON", "张三丰"), ("PERSON", "张三"), ("AGENT", "张三")]
        let regions = OCRGeometry.matchEntitiesToOCR(blocks: [line("张三丰")], entities: entities)
        #expect(regions.count == 3)
        #expect(Set(regions.map(\.entityType)) == ["PERSON", "AGENT"])
        var nextPage = regions
        for i in nextPage.indices { nextPage[i].page = 2 }
        #expect(OCRGeometry.dedupeRegions(regions + nextPage + regions).count == 6)
        var bound = regions
        for i in bound.indices { bound[i].entityID = "visual-\(i)" }
        #expect(OCRGeometry.dedupeRegions(regions + bound).count == 6)
    }

    @Test func missingEndpointOnRepeatKeepsWholeBlock() {
        var block = line("姓名：张三，张三。")
        block.chars.remove(at: 7)
        let regions = OCRGeometry.matchEntitiesToOCR(blocks: [block], entities: [("PERSON", "张三")])
        #expect(regions.map(\.left) == [0])
        #expect(regions.map(\.width) == [block.right])
    }

    @Test func longNoisyBlockUsesBoundedFallback() {
        var block = line(String(repeating: "甲", count: 2000) + "乙丙")
        block.chars.removeFirst()
        let regions = OCRGeometry.matchEntitiesToOCR(blocks: [block], entities: [("PERSON", "乙丙")])
        #expect(regions.map(\.width) == [block.right])
    }

    @Test func decodeRespectsMaxSideAndInvalidInput() throws {
        let image = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("corpus/image_contract.png")
        let data = try Data(contentsOf: image)
        let (buffer, orientation, _, _, _) = try VisionOCR.decodeToPixelBuffer(data: data, maxSide: 256)
        #expect(max(CVPixelBufferGetWidth(buffer), CVPixelBufferGetHeight(buffer)) == 256)
        #expect(orientation == .up)
        #expect(throws: OCRError.self) {
            _ = try VisionOCR.decodeToPixelBuffer(data: Data(), maxSide: 256)
        }
    }

    @Test(arguments: 1...8)
    func exifRotationsAndMirrorsUseUprightPixelsForExport(orientation: Int) throws {
        let ctx = try #require(CGContext(data: nil, width: 80, height: 48, bitsPerComponent: 8,
                                        bytesPerRow: 320, space: CGColorSpaceCreateDeviceRGB(),
                                        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: 80, height: 48))
        ctx.setFillColor(gray: 0, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 24, width: 40, height: 24))
        let image = try #require(ctx.makeImage())
        let data = NSMutableData()
        let dest = try #require(CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil))
        let properties: [CFString: Any] = [kCGImagePropertyOrientation: orientation]
        CGImageDestinationAddImage(dest, image, properties as CFDictionary)
        try #require(CGImageDestinationFinalize(dest))
        let frame = try #require(ImageRedaction.decodeRGBA(data: data as Data))
        let w = frame.width, h = frame.height
        #expect(w == (orientation <= 4 ? 80 : 48))
        #expect(h == (orientation <= 4 ? 48 : 80))
        let corners = [(w / 4, h / 4), (3 * w / 4, h / 4), (3 * w / 4, 3 * h / 4), (w / 4, 3 * h / 4)]
        for (index, point) in corners.enumerated() {
            let isDark = frame.pixels[4 * (point.1 * w + point.0)] < 128
            #expect(isDark == (index == (orientation - 1) % 4))
        }
    }
}
