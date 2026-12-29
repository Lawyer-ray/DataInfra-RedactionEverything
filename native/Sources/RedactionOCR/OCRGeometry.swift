import Foundation

/// Port of the core of `backend/app/services/vision/ocr_cjk_geometry.py` +
/// `OCRTextBlock` and `match_entities_to_ocr` (ocr_entity_match.py).
/// Coordinates in this file are PIXEL ints (x1, y1, x2, y2), top-left origin.
public struct OCRTextBlock: Sendable {
    public var text: String
    public var left: Int
    public var top: Int
    public var right: Int
    public var bottom: Int
    public var confidence: Double
    public var chars: [OCRCharPx]

    public init(text: String, left: Int, top: Int, right: Int, bottom: Int,
                confidence: Double, chars: [OCRCharPx]) {
        self.text = text; self.left = left; self.top = top
        self.right = right; self.bottom = bottom
        self.confidence = confidence; self.chars = chars
    }
}

public struct OCRCharPx: Sendable {
    public let c: String
    public let x1: Int
    public let y1: Int
    public let x2: Int
    public let y2: Int
    public init(c: String, x1: Int, y1: Int, x2: Int, y2: Int) {
        self.c = c; self.x1 = x1; self.y1 = y1; self.x2 = x2; self.y2 = y2
    }
}

public struct SensitiveRegion: Sendable, Equatable {
    public var text: String
    public var entityType: String
    public var left: Int
    public var top: Int
    public var width: Int
    public var height: Int
    public var confidence: Double
    public var source: String
    public var page: Int
    public var entityID: String? = nil
    public init(text: String, entityType: String, left: Int, top: Int, width: Int, height: Int,
                confidence: Double, source: String, page: Int = 1) {
        self.text = text; self.entityType = entityType
        self.left = left; self.top = top; self.width = width; self.height = height
        self.confidence = confidence; self.source = source; self.page = page
    }
}

public enum OCRGeometry {
    static let cjkLineHeightRatio = 1.5

    /// OCR items (normalized boxes) → OCRTextBlock[] in pixel coords (oracle `_ocr_items_to_blocks`).
    public static func blocks(from boxes: [OCRBox], pageWidth: Int, pageHeight: Int) -> [OCRTextBlock] {
        var out: [OCRTextBlock] = []
        for box in boxes {
            let left = max(0, min(Int(box.x * Double(pageWidth)), pageWidth - 1))
            let top = max(0, min(Int(box.y * Double(pageHeight)), pageHeight - 1))
            let w = Int(box.width * Double(pageWidth))
            let h = Int(box.height * Double(pageHeight))
            let right = max(left + 1, min(max(left + max(w, 1), left + 1), pageWidth))
            let bottom = max(top + 1, min(max(top + max(h, 1), top + 1), pageHeight))
            let text = box.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty { continue }
            let chars: [OCRCharPx] = box.chars.map { ch in
                OCRCharPx(c: ch.c,
                          x1: Int(ch.x * Double(pageWidth)),
                          y1: Int(ch.y * Double(pageHeight)),
                          x2: Int((ch.x + ch.w) * Double(pageWidth)),
                          y2: Int((ch.y + ch.h) * Double(pageHeight)))
            }
            out.append(OCRTextBlock(text: text, left: left, top: top, right: right, bottom: bottom,
                                    confidence: box.confidence, chars: chars))
        }
        return out
    }

    static func isCJK(_ ch: Character) -> Bool {
        guard let s = ch.unicodeScalars.first else { return false }
        return s.value >= 0x4E00 && s.value <= 0x9FFF
    }

    static func medianSingleCJKWidth(_ chars: [OCRCharPx]) -> Double? {
        var widths: [Double] = []
        for c in chars where c.c.count == 1 {
            guard let ch = c.c.first, isCJK(ch) else { continue }
            let w = Double(c.x2 - c.x1)
            if w > 0 { widths.append(w) }
        }
        if widths.isEmpty { return nil }
        widths.sort()
        return widths[widths.count / 2]
    }

    /// _document_line_height: median CJK width × calibrated ratio (floor 1.5).
    public static func documentLineHeight(_ blocks: [OCRTextBlock]) -> Double? {
        let allChars = blocks.flatMap { $0.chars }
        guard let em = medianSingleCJKWidth(allChars) else { return nil }
        return em * cjkLineHeightRatio
    }

    /// Align a block once in the same non-whitespace Character space as OcrHasNer.
    /// Never index these arrays with UTF-16 offsets (e.g. after a non-BMP surname).
    private static func alignedBoxes(_ block: OCRTextBlock, glyphs searchGlyphs: [Character]) -> [OCRCharPx?] {
        var charGlyphs: [Character] = []
        var glyphBoxes: [OCRCharPx] = []
        for c in block.chars {
            for ch in c.c where !ch.isWhitespace {
                charGlyphs.append(ch)
                glyphBoxes.append(c)
            }
        }
        guard !charGlyphs.isEmpty else { return [] }
        if searchGlyphs == charGlyphs { return glyphBoxes.map { $0 } }
        // Keep the quadratic fallback under ~2 MiB of cells for noisy long lines.
        // Unproven endpoints cause full-block coverage, never a guessed crop.
        guard searchGlyphs.count + 1 <= 262_144 / (charGlyphs.count + 1) else { return [] }
        var boxByGlyph = [OCRCharPx?](repeating: nil, count: searchGlyphs.count)
        let matches = lcsMatch(searchGlyphs, charGlyphs)
        var consumed = Set<Int>()
        for (sp, cp, len) in matches {
            for off in 0..<len { boxByGlyph[sp + off] = glyphBoxes[cp + off] }
            consumed.formUnion(cp..<(cp + len))
        }
        // Recover unique glyphs missed by the monotone alignment.
        var unmatchedSearch: [Character: [Int]] = [:]
        for (i, g) in searchGlyphs.enumerated() where boxByGlyph[i] == nil {
            unmatchedSearch[g, default: []].append(i)
        }
        var unmatchedChars: [Character: [Int]] = [:]
        for (i, g) in charGlyphs.enumerated() where !consumed.contains(i) {
            unmatchedChars[g, default: []].append(i)
        }
        for (g, spList) in unmatchedSearch {
            if let cpList = unmatchedChars[g], spList.count == 1, cpList.count == 1 {
                boxByGlyph[spList[0]] = glyphBoxes[cpList[0]]
            }
        }
        return boxByGlyph
    }

    /// Simple LCS-based matching blocks (approximate difflib SequenceMatcher.get_matching_blocks).
    private static func lcsMatch(_ a: [Character], _ b: [Character]) -> [(Int, Int, Int)] {
        let n = a.count, m = b.count
        if n == 0 || m == 0 { return [] }
        let strideWidth = m + 1
        var dp = [Int](repeating: 0, count: (n + 1) * strideWidth)
        for i in stride(from: n - 1, through: 0, by: -1) {
            for j in stride(from: m - 1, through: 0, by: -1) {
                let k = i * strideWidth + j
                dp[k] = a[i] == b[j] ? dp[k + strideWidth + 1] + 1 : max(dp[k + strideWidth], dp[k + 1])
            }
        }
        var blocks: [(Int, Int, Int)] = []
        var i = 0, j = 0
        while i < n && j < m {
            if a[i] == b[j] {
                var len = 0
                while i + len < n && j + len < m && a[i + len] == b[j + len] { len += 1 }
                blocks.append((i, j, len))
                i += len; j += len
            } else if dp[(i + 1) * strideWidth + j] >= dp[i * strideWidth + j + 1] { i += 1 } else { j += 1 }
        }
        return blocks
    }

    /// _line_rects_from_span_boxes + grow logic (simplified for single-line).
    private static func entityCharBoxLineRects(block: OCRTextBlock, spanBoxes: ArraySlice<OCRCharPx?>,
                                               blockEm: Double?, lineHeight: Double?) -> [(Int, Int, Int, Int)]? {
        guard let first = spanBoxes.first, first != nil,
              let last = spanBoxes.last, last != nil else { return nil }
        var rects: [(Int, Int, Int, Int)] = []
        var current: (Int, Int, Int, Int)?
        var prevX1: Double?
        for box in spanBoxes {
            guard let b = box else { continue }
            let x1 = Double(b.x1)
            if let px = prevX1, current != nil {
                let rowBreak = blockEm == nil ? x1 < px : x1 <= px - blockEm!
                if rowBreak { if let c = current { rects.append(c) }; current = nil }
            }
            if let c = current {
                current = (min(c.0, b.x1), min(c.1, b.y1), max(c.2, b.x2), max(c.3, b.y2))
            } else {
                current = (b.x1, b.y1, b.x2, b.y2)
            }
            prevX1 = x1
        }
        if let c = current { rects.append(c) }
        rects = rects.filter { $0.2 > $0.0 }
        if rects.isEmpty { return nil }
        // grow to row_h (simplified port of _line_rects_from_span_boxes grow block)
        let entityEm = medianSingleCJKWidth(spanBoxes.compactMap { $0 })
        var floors: [Double] = []
        if let lh = lineHeight, lh > 0 { floors.append(lh) }
        if let be = blockEm { floors.append(be * cjkLineHeightRatio) }
        if let ee = entityEm { floors.append(ee * cjkLineHeightRatio) }
        let inkBand = spanBoxes.compactMap { $0 }.map { Double($0.y2 - $0.y1) }.max() ?? 0
        if inkBand > 0 { floors.append(inkBand) }
        let rowH = floors.max() ?? Double(block.bottom - block.top)
        if rowH > 0 {
            var grown: [(Int, Int, Int, Int)] = []
            for (x1r, y1r, x2r, y2r) in rects {
                let y2f = Double(y2r), y1f = Double(y1r)
                if y2f - y1f >= rowH {
                    grown.append((x1r, max(block.top, y1r), x2r, min(block.bottom, y2r)))
                    continue
                }
                let cy = (y1f + y2f) / 2
                let y1g = min(y1r, Int(cy - rowH / 2))
                let y2g = max(y2r, Int(cy + rowH / 2))
                grown.append((x1r, max(block.top, y1g), x2r, min(block.bottom, y2g)))
            }
            rects = grown.filter { $0.2 > $0.0 && $0.3 > $0.1 }
        }
        return rects.isEmpty ? nil : rects
    }

    /// Match every occurrence, including overlapping values. The NER service
    /// strips whitespace from values; use compact glyphs on both sides, while
    /// retaining the original entity text for the review selection.
    public static func matchEntitiesToOCR(blocks: [OCRTextBlock], entities: [(type: String, text: String)]) -> [SensitiveRegion] {
        struct Needle: Hashable {
            let type: String
            let text: String
            let glyphs: [Character]
        }
        var seen = Set<Needle>()
        var byFirst: [Character: [Needle]] = [:]
        for entity in entities {
            let glyphs = entity.text.compactMap { $0.isWhitespace ? nil : $0 }
            guard let first = glyphs.first else { continue }
            let needle = Needle(type: entity.type, text: entity.text, glyphs: glyphs)
            if seen.insert(needle).inserted { byFirst[first, default: []].append(needle) }
        }
        guard !byFirst.isEmpty else { return [] }
        let lineHeight = documentLineHeight(blocks)
        var regions: [SensitiveRegion] = []
        for block in blocks {
            let glyphs = block.text.compactMap { $0.isWhitespace ? nil : $0 }
            lazy var aligned = alignedBoxes(block, glyphs: glyphs)
            lazy var blockEm = medianSingleCJKWidth(block.chars)
            for i in glyphs.indices {
                guard let candidates = byFirst[glyphs[i]] else { continue }
                for needle in candidates where glyphs[i...].starts(with: needle.glyphs) {
                    let end = i + needle.glyphs.count
                    let span = aligned.isEmpty ? [] : aligned[i..<end]
                    let rects = entityCharBoxLineRects(block: block, spanBoxes: span,
                                                       blockEm: blockEm, lineHeight: lineHeight)
                    for (x1, y1, x2, y2) in rects ?? [(block.left, block.top, block.right, block.bottom)] {
                        regions.append(SensitiveRegion(text: needle.text, entityType: needle.type,
                                                       left: x1, top: y1, width: x2 - x1, height: y2 - y1,
                                                       confidence: 1.0, source: "text_match"))
                    }
                }
            }
        }
        return dedupeRegions(regions)
    }

    /// Only compare boxes that are selected and exported together. A larger
    /// enclosing entity can be deselected, and a whole-block fallback can cover
    /// an additional occurrence that did not have reliable glyph boxes.
    public static func dedupeRegions(_ regions: [SensitiveRegion]) -> [SensitiveRegion] {
        struct Selection: Hashable {
            let page: Int
            let entityID: String?
            let type: String
            let text: String
        }
        var covers: [Selection: [(Int, Int, Int, Int)]] = [:]
        let ordered = regions.sorted { a, b in a.width * a.height > b.width * b.height }
        var kept: [SensitiveRegion] = []
        for box in ordered {
            let key = Selection(page: box.page, entityID: box.entityID, type: box.entityType, text: box.text)
            let rect = (box.left, box.top, box.width, box.height)
            if let existing = covers[key], coveredByUnion(target: rect, covers: existing) { continue }
            covers[key, default: []].append(rect)
            kept.append(box)
        }
        return kept
    }

    static func coveredByUnion(target: (Int, Int, Int, Int), covers: [(Int, Int, Int, Int)]) -> Bool {
        let (tx1, ty1, tw, th) = target
        if tw <= 0 || th <= 0 { return true }
        let tx2 = tx1 + tw, ty2 = ty1 + th
        // coordinate compression exact coverage
        var xs: Set<Int> = [tx1, tx2]
        var ys: Set<Int> = [ty1, ty2]
        var clipped: [(Int, Int, Int, Int)] = []
        for (cx, cy, cw, ch) in covers {
            let x1 = max(tx1, cx), y1 = max(ty1, cy)
            let x2 = min(tx2, cx + cw), y2 = min(ty2, cy + ch)
            if x1 == tx1 && x2 == tx2 && y1 == ty1 && y2 == ty2 { return true }
            if x2 > x1 && y2 > y1 {
                clipped.append((x1, y1, x2, y2))
                xs.insert(x1); xs.insert(x2); ys.insert(y1); ys.insert(y2)
            }
        }
        if clipped.isEmpty { return false }
        let xsSorted = xs.sorted(), ysSorted = ys.sorted()
        for i in 0..<(xsSorted.count - 1) where xsSorted[i+1] > xsSorted[i] {
            let mx = Double(xsSorted[i] + xsSorted[i+1]) / 2
            for j in 0..<(ysSorted.count - 1) where ysSorted[j+1] > ysSorted[j] {
                let my = Double(ysSorted[j] + ysSorted[j+1]) / 2
                if !clipped.contains(where: { Double($0.0) <= mx && mx <= Double($0.2) && Double($0.1) <= my && my <= Double($0.3) }) {
                    return false
                }
            }
        }
        return true
    }
}
