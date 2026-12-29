import Foundation
import RedactionCore

/// Red-ink contour seal detector (port of `_detect_red_seals` in mac_visual_server.py):
/// HSV mask (H 0–12 or 165–180, S ≥ 75, V ≥ 55), elliptical closing (kernel ≈ min_dim*0.014 | 1, 2 iterations),
/// external contours → bbox filters (min/max side, aspect, edge binding seals, red ink density 4%–72%).
///
/// Keep both the original and merged masks bit-packed. A4 scans usually have
/// very few red pixels, so traverse only nonempty rows and components.
public enum RedSealDetector {
    @inline(__always) private static func isRed(_ pixels: [UInt8], _ i: Int) -> Bool {
        let r = Int(pixels[i]), g = Int(pixels[i + 1]), b = Int(pixels[i + 2])
        guard r >= 55, r >= g, r >= b else { return false }
        let chroma = r - min(g, b), gb = g - b
        // For red-dominant pixels, OpenCV hue is 30*(g-b)/chroma modulo 180.
        return chroma * 255 >= 75 * r && 5 * gb <= 2 * chroma && 2 * gb >= -chroma
    }

    /// Layout models can fit the circular rim while missing protruding lettering.
    /// Only search a narrow band near that rim. Preserve every original edge.
    static func enclosingInk(_ box: VisionBox, pixels: [UInt8], width: Int, height: Int) -> VisionBox {
        let w = Double(width), h = Double(height)
        let x0 = max(0, Int(box.x * w)), y0 = max(0, Int(box.y * h))
        let x1 = min(width, Int(ceil((box.x + box.width) * w)))
        let y1 = min(height, Int(ceil((box.y + box.height) * h)))
        guard x0 < x1, y0 < y1 else { return box }
        let band = max(3, min(x1 - x0, y1 - y0) / 12)
        var left = x0, top = y0, right = x1, bottom = y1
        for y in max(0, y0 - band)..<min(height, y1 + band) {
            for x in max(0, x0 - band)..<min(width, x1 + band) {
                if x >= x0 + 2 && x < x1 - 2 && y >= y0 + 2 && y < y1 - 2 { continue }
                guard isRed(pixels, (y * width + x) * 4) else { continue }
                // Cover antialiasing and rounding when scaling from OCR to export DPI.
                left = min(left, x - 2)
                top = min(top, y - 2)
                right = max(right, x + 3)
                bottom = max(bottom, y + 3)
            }
        }
        guard left < x0 || right > x1 || top < y0 || bottom > y1 else { return box }
        left = max(0, left)
        top = max(0, top)
        return VisionBox(x: Double(left) / w, y: Double(top) / h,
                         width: Double(min(width, right) - left) / w,
                         height: Double(min(height, bottom) - top) / h,
                         confidence: box.confidence, category: box.category)
    }

    public static func detect(pixels: [UInt8], width: Int, height: Int, edgeStripsOnly: Bool = false) -> [VisionBox] {
        guard width >= 32, height >= 32, pixels.count / 4 / width >= height else { return [] }
        let words = (width + 63) / 64
        var mask = [UInt64](repeating: 0, count: words * height)
        let strip = max(24, Int(Double(width) * 0.06))
        let ranges = edgeStripsOnly && 2 * strip < width ? [0..<strip, (width - strip)..<width] : [0..<width]
        for y in 0..<height {
            for range in ranges {
                for x in range {
                    let i = (y * width + x) * 4
                    guard isRed(pixels, i) else { continue }
                    mask[y * words + x / 64] |= 1 << (x % 64)
                }
            }
        }
        guard mask.contains(where: { $0 != 0 }) else { return [] }

        let radius = max(5, Int(Double(min(width, height)) * 0.014) | 1) / 2
        var merged = mask
        for _ in 0..<2 { merged = morphology(merged, width: width, height: height, radius: radius, erode: false) }
        for _ in 0..<2 { merged = morphology(merged, width: width, height: height, radius: radius, erode: true) }

        // Pop visited pixels from the merged mask; measure ink density on the original.
        var boxes: [VisionBox] = []
        let minDim = Double(min(width, height))
        let minSide = max(24.0, minDim * 0.035)
        let maxSide = minDim * 0.45
        let edgeMargin = max(12, Int(Double(width) * 0.025))
        let minEdgeW = max(8.0, minDim * 0.010)
        let minEdgeH = max(20.0, minDim * 0.024)
        var stack: [Int] = []
        stack.reserveCapacity(4096)
        func enqueue(_ x: Int, _ y: Int) {
            let i = y * words + x / 64
            let bit = UInt64(1) << (x % 64)
            guard merged[i] & bit != 0 else { return }
            merged[i] &= ~bit
            stack.append(y * width + x)
        }
        var index = 0
        while index < merged.count {
            if merged[index] == 0 {
                index += 1
                continue
            }
            enqueue((index % words) * 64 + merged[index].trailingZeroBitCount, index / words)
            var x0 = width, y0 = height, x1 = -1, y1 = -1
            while let idx = stack.popLast() {
                let x = idx % width, y = idx / width
                x0 = min(x0, x)
                x1 = max(x1, x)
                y0 = min(y0, y)
                y1 = max(y1, y)
                if x > 0 { enqueue(x - 1, y) }
                if x + 1 < width { enqueue(x + 1, y) }
                if y > 0 { enqueue(x, y - 1) }
                if y + 1 < height { enqueue(x, y + 1) }
            }
            let w = x1 - x0 + 1, h = y1 - y0 + 1
            if Double(w) > maxSide || Double(h) > maxSide { continue }
            let touchesEdge = x0 <= edgeMargin || (x0 + w) >= (width - edgeMargin)
            let aspect = Double(w) / Double(max(1, h))
            if touchesEdge {
                if Double(w) < minEdgeW || Double(h) < minEdgeH { continue }
                if aspect < 0.08 || aspect > 3.5 { continue }
            } else {
                if Double(w) < minSide || Double(h) < minSide { continue }
                if aspect < 0.45 || aspect > 2.2 { continue }
            }
            var redPixels = 0
            for y in y0...y1 {
                let row = y * words
                for x in x0...x1 where mask[row + x / 64] & (1 << (x % 64)) != 0 { redPixels += 1 }
            }
            let redRatio = Double(redPixels) / Double(max(1, w * h))
            if redRatio < 0.04 || redRatio > 0.72 { continue }
            let padX = max(2, Int(Double(w) * 0.04)), padY = max(2, Int(Double(h) * 0.04))
            let bx1 = max(0, x0 - padX), by1 = max(0, y0 - padY)
            let bx2 = min(width, x1 + 1 + padX), by2 = min(height, y1 + 1 + padY)
            let conf = min(0.92, 0.70 + min(0.22, redRatio))
            boxes.append(VisionBox(x: Double(bx1) / Double(width), y: Double(by1) / Double(height),
                                   width: Double(bx2 - bx1) / Double(width), height: Double(by2 - by1) / Double(height),
                                   confidence: (conf * 1e4).rounded() / 1e4, category: "official_seal"))
        }
        return boxes
    }

    // Erosion is the complement of dilation on the complement. Outside the page
    // is always zero in dilation space, including padding in the last word.
    static func morphology(_ bits: [UInt64], width: Int, height: Int, radius: Int, erode: Bool) -> [UInt64] {
        let words = (width + 63) / 64
        let valid = UInt64.max >> (words * 64 - width)
        let invert = erode ? UInt64.max : 0
        var out = [UInt64](repeating: 0, count: bits.count)
        var row = [UInt64](repeating: 0, count: words)
        var scratch = row
        let halfWidths = (0...radius).map { dy in
            Int(Double(radius * radius - dy * dy).squareRoot().rounded())
        }
        for y in 0..<height {
            let base = y * words
            for i in 0..<words { row[i] = bits[base + i] ^ invert }
            row[words - 1] &= valid
            if !row.contains(where: { $0 != 0 }) { continue }
            var covered = 0
            // Grow a continuous [-covered, covered] interval from the poles
            // towards the equator. Reuse it for both symmetric target rows.
            for dy in (0...radius).reversed() {
                while covered < halfWidths[dy] {
                    // A source at the page edge has only one valid half-interval.
                    let shift = min(63, covered + 1, halfWidths[dy] - covered)
                    for i in 0..<words {
                        let value = row[i]
                        var expanded = value | (value << shift) | (value >> shift)
                        if i > 0 { expanded |= row[i - 1] >> (64 - shift) }
                        if i + 1 < words { expanded |= row[i + 1] << (64 - shift) }
                        scratch[i] = expanded
                    }
                    swap(&row, &scratch)
                    covered += shift
                }
                if y >= dy {
                    let dst = (y - dy) * words
                    for i in 0..<words { out[dst + i] |= row[i] }
                }
                if dy != 0 && y + dy < height {
                    let dst = (y + dy) * words
                    for i in 0..<words { out[dst + i] |= row[i] }
                }
            }
        }
        if erode {
            for i in out.indices { out[i] = ~out[i] }
        }
        for y in 0..<height { out[(y + 1) * words - 1] &= valid }
        return out
    }
}
