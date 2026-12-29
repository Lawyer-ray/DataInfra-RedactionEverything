import Testing
@testable import RedactionVision

struct VisionTests {
    @Test func layoutSealCoversNearbyRedLetteringOnly() {
        let side = 200
        var pixels = [UInt8](repeating: 255, count: side * side * 4)
        let box = VisionBox(x: 0.25, y: 0.25, width: 0.5, height: 0.5, confidence: 0.9, category: "official_seal")
        func result() -> VisionBox {
            RedSealDetector.enclosingInk(box, pixels: pixels, width: side, height: side)
        }
        func ink(_ x: Int, _ y: Int) {
            let i = (y * side + x) * 4
            pixels[i + 1] = 30
            pixels[i + 2] = 30
        }
        ink(12, 100)
        #expect(result() == box)
        ink(45, 100)
        ink(153, 100)
        let extended = result()
        #expect(extended.x < 0.225 && extended.x > 0.2)
        #expect(extended.x + extended.width > 0.765)
        #expect(extended.y == box.y && extended.height == box.height)
    }

    @Test func testBindingSealsAtBothEdgesOfPartialWord() {
        // 1240 mod 64 = 24. A wrong complement mask silently dropped the rightmost sliver.
        let w = 1240, h = 1753
        var pixels = [UInt8](repeating: 255, count: w * h * 4)
        for y in 700..<880 {
            for offset in 0..<22 where offset >= 16 || y < 712 || y >= 868 {
                for x in [offset, w - 1 - offset] {
                    let i = (y * w + x) * 4
                    pixels[i] = 220
                    pixels[i + 1] = 30
                    pixels[i + 2] = 30
                }
            }
        }
        for edgesOnly in [true, false] {
            let boxes = RedSealDetector.detect(pixels: pixels, width: w, height: h, edgeStripsOnly: edgesOnly)
            #expect(boxes.count == 2)
            #expect(boxes.contains { $0.x == 0 })
            #expect(boxes.contains { $0.x + $0.width > 0.9999 })
            #expect(boxes.allSatisfy { VisualPipeline.isEdgeBindingSeal($0, w, h) })
        }
    }

    @Test func testPackedEllipseIncludesEveryShiftAcrossWordBoundaries() {
        // One isolated pixel and its inverse should expand/erode by the complete ellipse.
        let h = 19, radius = 8
        for w in [64, 65, 93, 128] {
            let words = (w + 63) / 64
            for erode in [false, true] {
                var bits = [UInt64](repeating: erode ? UInt64.max : 0, count: h * words)
                bits[9 * words] ^= 1 << 63
                let actual = RedSealDetector.morphology(bits, width: w, height: h, radius: radius, erode: erode)
                var expected = [UInt64](repeating: 0, count: h * words)
                for y in 0..<h {
                    let dy = y - 9
                    let half = abs(dy) > radius ? -1 : Int(Double(radius * radius - dy * dy).squareRoot().rounded())
                    for x in 0..<w where (abs(x - 63) <= half) != erode {
                        expected[y * words + x / 64] |= 1 << (x % 64)
                    }
                }
                #expect(actual == expected)
            }
        }
    }

    @Test func testRotationPreservesChannelsAndMapsDetectionsToSource() throws {
        let w = 11, h = 7
        var pixels = [UInt8](repeating: 255, count: w * h * 4)
        for y in 1..<4 {
            for x in 3..<5 {
                let i = (y * w + x) * 4
                pixels[i..<(i + 4)] = [11, 22, 33, 44]
            }
        }
        for angle in [90, 180, 270] {
            let rotated = try #require(VisualPipeline.rotateRGBA(pixels, width: w, height: h, ccwDegrees: angle))
            var xs: [Int] = [], ys: [Int] = []
            for i in 0..<(w * h) where rotated.pixels[i * 4] == 11 {
                #expect(Array(rotated.pixels[(4 * i)..<(4 * i + 4)]) == [11, 22, 33, 44])
                xs.append(i % rotated.width)
                ys.append(i / rotated.width)
            }
            #expect(xs.count == 6)
            let rw = Double(rotated.width), rh = Double(rotated.height)
            let b = VisionBox(x: Double(try #require(xs.min())) / rw, y: Double(try #require(ys.min())) / rh,
                              width: Double(Set(xs).count) / rw, height: Double(Set(ys).count) / rh,
                              confidence: 0.91, category: "signature")
            let unrotated = VisualPipeline.originalBox(b, ccwDegrees: angle)
            #expect(abs(unrotated.x * Double(w) - 3) < 1e-8)
            #expect(abs(unrotated.y * Double(h) - 1) < 1e-8)
            #expect(abs(unrotated.width * Double(w) - 2) < 1e-8)
            #expect(abs(unrotated.height * Double(h) - 3) < 1e-8)
            #expect(unrotated.category == b.category)
            #expect(unrotated.confidence == b.confidence)
        }
    }

    @Test func testDedicatedRequestsIgnoreUnrelatedDetectorsAndMalformedImages() {
        let pipeline = VisualPipeline(orientationModel: nil, signatureModel: nil, yoloworldModel: nil,
                                      yoloworldPrompts: nil, docLayoutModel: nil)
        #expect(pipeline.detect(pixels: [], width: 240, height: 320, categories: ["face"]).isEmpty)
        #expect(pipeline.detect(pixels: [1, 2, 3, 4], width: 1, height: 1, categories: []).isEmpty)
        #expect(VisualPipeline.categoryFromPrompt("identity card") == "id_card")
        #expect(VisualPipeline.categoryFromPrompt("red round stamp") == "official_seal")
    }
}
