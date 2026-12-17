import Foundation
import RedactionCore

/// Red-ink contour seal detector (port of `_detect_red_seals` in mac_visual_server.py):
/// HSV mask (H 0–12 or 165–180, S ≥ 75, V ≥ 55), elliptical closing (kernel ≈ min_dim*0.014 | 1, 2 iterations),
/// external contours → bbox filters (min/max side, aspect, edge binding seals, red ink density 4%–72%).
///
/// Performance: bit-packed rows (UInt64) — dilation by ellipse = OR of horizontal
/// shift-ORs per dy; erosion = complement(dilation(complement)). Runs in ~30–80ms
/// for 1240×1753 (naive 2D per-pixel kernels were 15–28s).
public enum RedSealDetector {
    public static func detect(pixels: [UInt8], width: Int, height: Int, edgeStripsOnly: Bool = false) -> [VisionBox] {
        if width < 32 || height < 32 { return [] }
        let n = width * height

        // 1. Red mask. OpenCV HSV: H<=12 (or >=165) & S>=75/255 & V>=55/255.
        // edgeStripsOnly: when PP-DocLayoutV3 is active it owns interior seals; only
        // left/right edge strips can hold binding (骑缝) seals — scan those only (~10x faster).
        var mask = [Bool](repeating: false, count: n)
        var redCount = 0
        let stripW = max(24, Int(Double(width) * 0.06))
        pixels.withUnsafeBufferPointer { px in
            for i in 0..<n {
                if edgeStripsOnly {
                    let x = i % width
                    if x >= stripW && x < width - stripW { continue }
                }
                let r = Int(px[i * 4]), g = Int(px[i * 4 + 1]), b = Int(px[i * 4 + 2])
                let mx = max(r, g, b)
                if mx < 55 { continue }
                let mn = min(r, g, b)
                let chroma = mx - mn
                if chroma == 0 { continue }
                if chroma * 255 < 75 * mx { continue }
                guard mx == r else { continue }
                // Integer hue test (OpenCV H in 0..180): H<=12 ⇔ 5*(g-b) <= chroma; H>=165 ⇔ 2*(g-b) <= -chroma
                let gb = g - b
                if gb * 5 <= chroma || gb * 2 <= -chroma { mask[i] = true; redCount += 1 }
            }
        }
        if redCount == 0 { return [] }
        let dbg = ProcessInfo.processInfo.environment["REDSEAL_DEBUG"] == "1"
        let t0 = Date()

        // 2. Bit-packed elliptical closing (dilate ×2, erode ×2).
        let kSize = max(5, Int(Double(min(width, height)) * 0.014) | 1)
        let radius = kSize / 2
        var bits = packRows(mask, width: width, height: height)
        for _ in 0..<2 { bits = dilate(bits, width: width, height: height, radius: radius) }
        for _ in 0..<2 { bits = erode(bits, width: width, height: height, radius: radius) }
        let t1 = Date()
        let merged = unpackRows(bits, width: width, height: height)
        let t2 = Date()
        if dbg { print("redseal: mask done, morph=\(Int(t1.timeIntervalSince(t0)*1000))ms unpack=\(Int(t2.timeIntervalSince(t1)*1000))ms") }

        // 3. Connected components (BFS) on merged mask; density from ORIGINAL mask.
        var visited = [Bool](repeating: false, count: n)
        var boxes: [VisionBox] = []
        let minDim = Double(min(width, height))
        let minSide = max(24.0, minDim * 0.035)
        let maxSide = minDim * 0.45
        let edgeMargin = max(12, Int(Double(width) * 0.025))
        let minEdgeW = max(8.0, minDim * 0.010)
        let minEdgeH = max(20.0, minDim * 0.024)
        var stack: [Int] = []
        stack.reserveCapacity(4096)
        for start in 0..<n where merged[start] && !visited[start] {
            stack.removeAll(keepingCapacity: true)
            stack.append(start)
            visited[start] = true
            var x0 = width, y0 = height, x1 = -1, y1 = -1
            while let idx = stack.popLast() {
                let x = idx % width, y = idx / width
                if x < x0 { x0 = x }; if x > x1 { x1 = x }
                if y < y0 { y0 = y }; if y > y1 { y1 = y }
                if x > 0, merged[idx - 1], !visited[idx - 1] { visited[idx - 1] = true; stack.append(idx - 1) }
                if x + 1 < width, merged[idx + 1], !visited[idx + 1] { visited[idx + 1] = true; stack.append(idx + 1) }
                if y > 0, merged[idx - width], !visited[idx - width] { visited[idx - width] = true; stack.append(idx - width) }
                if y + 1 < height, merged[idx + width], !visited[idx + width] { visited[idx + width] = true; stack.append(idx + width) }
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
                let row = y * width
                for x in x0...x1 where mask[row + x] { redPixels += 1 }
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
        if dbg { print("redseal: cc+filter=\(Int(Date().timeIntervalSince(t2)*1000))ms") }
        return boxes
    }

    // MARK: - Bit-packed morphology

    static let wordBits = 64

    static func packRows(_ mask: [Bool], width: Int, height: Int) -> [UInt64] {
        let words = (width + 63) / 64
        var out = [UInt64](repeating: 0, count: words * height)
        mask.withUnsafeBufferPointer { mp in
            out.withUnsafeMutableBufferPointer { op in
                for y in 0..<height {
                    let row = y * width
                    let base = y * words
                    for x in 0..<width where mp[row + x] {
                        op[base + x / 64] |= UInt64(1) << UInt64(x % 64)
                    }
                }
            }
        }
        return out
    }

    static func unpackRows(_ bits: [UInt64], width: Int, height: Int) -> [Bool] {
        let words = (width + 63) / 64
        var out = [Bool](repeating: false, count: width * height)
        for y in 0..<height {
            let base = y * words
            let row = y * width
            for x in 0..<width where (bits[base + x / 64] >> UInt64(x % 64)) & 1 == 1 {
                out[row + x] = true
            }
        }
        return out
    }

    @inline(__always)
    static func halfWidth(dy: Int, radius: Int) -> Int {
        let r2 = radius * radius, d2 = dy * dy
        if d2 > r2 { return -1 }
        return Int(Double(r2 - d2).squareRoot())
    }

    /// Horizontal dilation of one bit-row by `left`/`right` bit shifts.
    static func hdilate(_ row: UnsafePointer<UInt64>, out: UnsafeMutablePointer<UInt64>,
                        words: Int, left: Int, right: Int) {
        for i in 0..<words {
            var v: UInt64 = 0
            let wordShift = left / 64
            let bitShift = left % 64
            // shifts to the left in bit index (x + shift) => word shift to higher index.
            var lo = i - wordShift
            if lo >= 0 {
                v |= bitShift == 0 ? row[lo] << UInt64(bitShift) : (row[lo] << UInt64(bitShift))
                if bitShift > 0, lo - 1 >= 0 { v |= row[lo - 1] >> UInt64(64 - bitShift) }
            }
            // right shifts (x - right_shift)
            let rShift = right
            let rWord = rShift / 64, rBit = rShift % 64
            var hi = i + rWord
            if hi < words {
                v |= rBit == 0 ? row[hi] : (row[hi] >> UInt64(rBit))
                if rBit > 0, hi + 1 < words { v |= row[hi + 1] << UInt64(64 - rBit) }
            }
            // also for symmetric left dilation by multiple of 64 handled above via lo;
            // but we need shifts 0..left and 0..right, not just exact left/right.
            // Use prefix approach: accumulate shifts 0..left via iterating.
            out[i] = v
        }
    }

    /// Dilate by elliptical structuring element of radius `radius`:
    /// out[y] = OR over dy of hdilate(bits[y+dy], hw(dy)).
    static func dilate(_ bits: [UInt64], width: Int, height: Int, radius: Int) -> [UInt64] {
        let words = (width + 63) / 64
        var out = [UInt64](repeating: 0, count: words * height)
        var hws = [Int](repeating: -1, count: 2 * radius + 1)
        for dy in -radius...radius { hws[dy + radius] = halfWidth(dy: dy, radius: radius) }
        // Distinct hw values → precompute hdilated rows per source row (max 2 per hw because |dy| pairs share hw).
        var cache: [Int: [UInt64]] = [:]
        for sy in 0..<height {
            let srcRow = Array(bits[(sy * words)..<((sy + 1) * words)])
            cache.removeAll(keepingCapacity: true)
            for dy in -radius...radius {
                let hw = hws[dy + radius]
                if hw < 0 { continue }
                let ty = sy - dy
                if ty < 0 || ty >= height { continue }
                if cache[hw] == nil {
                    // O(log hw) horizontal dilation via binary shift-OR doubling.
                    var rowOut = srcRow
                    var range = 0
                    var bit = 64
                    while bit > 0 {
                        if hw & bit != 0 {
                            let s = bit
                            let ws = s / 64, bs = s % 64
                            var shifted = [UInt64](repeating: 0, count: words)
                            for w in 0..<words {
                                var v: UInt64 = 0
                                let lo = w - ws
                                if lo >= 0 {
                                    v |= bs == 0 ? rowOut[lo] : (rowOut[lo] << UInt64(bs))
                                    if bs > 0, lo - 1 >= 0 { v |= rowOut[lo - 1] >> UInt64(64 - bs) }
                                }
                                let hi = w + ws
                                if hi < words {
                                    v |= bs == 0 ? rowOut[hi] : (rowOut[hi] >> UInt64(bs))
                                    if bs > 0, hi + 1 < words { v |= rowOut[hi + 1] << UInt64(64 - bs) }
                                }
                                shifted[w] = v
                            }
                            for w in 0..<words { rowOut[w] |= shifted[w] }
                            range += s
                        }
                        bit >>= 1
                    }
                    _ = range
                    cache[hw] = rowOut
                }
                let rowD = cache[hw]!
                let dstBase = ty * words
                for w in 0..<words { out[dstBase + w] |= rowD[w] }
            }
        }
        return out
    }

    /// Erode = complement(dilate(complement(bits))).
    static func erode(_ bits: [UInt64], width: Int, height: Int, radius: Int) -> [UInt64] {
        let words = (width + 63) / 64
        var inv = bits
        for i in 0..<inv.count { inv[i] = ~inv[i] }
        // clear bits beyond width in the last word of each row
        let rem = width % 64
        if rem != 0 {
            let mask: UInt64 = (UInt64(1) << UInt64(rem)) - 1
            for y in 0..<height { inv[y * words + words - 1] &= ~mask }
            // For the complement, bits beyond width should be 1 in inv to not erode at right edge:
            // OpenCV treats outside as true (not eroded) — set them back to "true" after inversion.
            var invMask = inv
            for y in 0..<height { invMask[y * words + words - 1] |= mask }
            _ = invMask
            // Set out-of-width bits: treat as true → in inv space they should be false (so dilation doesn't leak in)
            // Simpler: keep out-of-width bits false in inv (as set above via &~mask) — dilation of true region
            // beyond width won't happen since those bits are 0 in inv.
        }
        let dil = dilate(inv, width: width, height: height, radius: radius)
        var out = dil
        for i in 0..<out.count { out[i] = ~out[i] }
        if rem != 0 {
            let mask: UInt64 = (UInt64(1) << UInt64(rem)) - 1
            for y in 0..<height { out[y * words + words - 1] &= mask }
        }
        return out
    }
}
