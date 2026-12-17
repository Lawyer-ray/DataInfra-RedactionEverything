import CPDFium
import Foundation

/// Content-level PDF redaction using PDFium (see docs/native/spikes/pdfium-redaction.md).
///
/// Strategy:
/// 1. Collect text objects per page and read each object's text.
/// 2. For each target (entity text), replace inline occurrences with a mask of `*`
///    (same scalar length, mirroring the spike) OR a caller-provided replacement text.
/// 3. Objects whose trimmed text equals a target are removed entirely (FPDFPage_RemoveObject).
/// 4. Regenerate page content and save with FPDF_NO_INCREMENTAL.
///
/// For items split across text objects, callers pass `pairs` with
/// `fullText` (the target) and `replacement`; the page-level char→object mapping
/// (FPDFText_GetTextObject) is used to find all objects contributing to an
/// occurrence and rewrite them: first contributing object gets the replacement,
/// later ones have the covered characters blanked.
public struct PDFRedactionTarget: Sendable {
    public let text: String
    public let replacement: String
    public init(text: String, replacement: String) {
        self.text = text; self.replacement = replacement
    }
}

public struct PDFRedactionPageReport: Sendable {
    public let page: Int
    public let textObjects: Int
    public let matchedObjects: Int
    public let replaced: Int
    public let removed: Int
}

public struct PDFRedactionReport: Sendable {
    public let pageCount: Int
    public let pages: [PDFRedactionPageReport]
    public let totalReplaced: Int
    public let totalRemoved: Int
    public let bytesIn: Int
    public let bytesOut: Int
    public let output: Data
}

private enum PDFAction {
    case setText(FPDF_PAGEOBJECT, String)
    case remove(FPDF_PAGEOBJECT)
}

/// FPDF_PAGEOBJ_TEXT is a C #define (= 1) so Swift cannot import it by name.
let PDFPageObjectTypeText: Int32 = 1

public enum PDFContentRedactor {
    /// Produce a redacted PDF where every target is content-level removed.
    public static func redact(data: Data, targets: [PDFRedactionTarget],
                              watermarkText: String? = nil) throws -> PDFRedactionReport {
        let cleanTargets = targets.filter { !$0.text.isEmpty }
        guard !cleanTargets.isEmpty else {
            return PDFRedactionReport(pageCount: try pdfiumPageCount(data: data), pages: [],
                                      totalReplaced: 0, totalRemoved: 0,
                                      bytesIn: data.count, bytesOut: data.count, output: data)
        }
        return try withPDFium {
            try withPDFiumDocument(data: data) { doc in
                let pageCount = Int(FPDF_GetPageCount(doc))
                var reports: [PDFRedactionPageReport] = []
                var totalReplaced = 0, totalRemoved = 0

                for pageIndex in 0..<pageCount {
                    guard let page = FPDF_LoadPage(doc, Int32(pageIndex)) else {
                        throw PDFiumError.pdfium("FPDF_LoadPage failed page \(pageIndex): \(pdfiumLastErrorDescription())")
                    }
                    do {
                        let rep = try redactPage(page: page, pageIndex: pageIndex, targets: cleanTargets)
                        if let wm = watermarkText, !wm.trimmingCharacters(in: .whitespaces).isEmpty {
                            addWatermark(to: page, doc: doc, text: wm)
                        }
                        guard FPDFPage_GenerateContent(page) != 0 else {
                            throw PDFiumError.pdfium("FPDFPage_GenerateContent failed page \(pageIndex)")
                        }
                        reports.append(rep)
                        totalReplaced += rep.replaced
                        totalRemoved += rep.removed
                    } catch {
                        FPDF_ClosePage(page)
                        throw error
                    }
                    FPDF_ClosePage(page)
                }
                let output = try savePDFiumDocument(doc, noIncremental: true)
                return PDFRedactionReport(pageCount: pageCount, pages: reports,
                                          totalReplaced: totalReplaced, totalRemoved: totalRemoved,
                                          bytesIn: data.count, bytesOut: output.count, output: output)
            }
        }
    }

    /// Tiled 30° grey watermark text objects (only Chinese font file ships on macOS).
    private static func addWatermark(to page: FPDF_PAGE, doc: FPDF_DOCUMENT, text: String) {
        guard let fontData = try? Data(contentsOf: URL(fileURLWithPath: "/System/Library/Fonts/Hiragino Sans GB.ttc")) else { return }
        let font = fontData.withUnsafeBytes { buf -> FPDF_FONT? in
            guard let base = buf.bindMemory(to: UInt8.self).baseAddress else { return nil }
            return FPDFText_LoadFont(doc, base, UInt32(fontData.count), 1, 1)
        }
        guard let font else { return }
        let w = Double(FPDF_GetPageWidthF(page)), h = Double(FPDF_GetPageHeightF(page))
        let fontSize = max(18.0, min(w, h) / 16.0)
        let angle = 30.0 * .pi / 180.0
        let textWidth = Double(text.utf16.count) * fontSize * 0.9
        let stepX = textWidth + 90, stepY = fontSize * 7
        var row = 0
        var y = stepY / 2
        while y < h + stepY {
            var x = -stepX / 2 + Double(row % 2) * (stepX / 2)
            while x < w + stepX {
                guard let obj = FPDFPageObj_CreateTextObj(doc, font, Float(fontSize)) else { break }
                let ok = withPDFiumWideString(text) { FPDFText_SetText(obj, $0) }
                if ok != 0 {
                    // rotate around pivot and translate into place
                    let c = cos(angle), s = sin(angle)
                    FPDFPageObj_Transform(obj, c, -s, s, c, x, y)
                    FPDFPageObj_SetFillColor(obj, 115, 115, 115, 36)
                    FPDFPage_InsertObject(page, obj)
                } else {
                    FPDFPageObj_Destroy(obj)
                }
                x += stepX
            }
            y += stepY
            row += 1
        }
    }

    private static func redactPage(page: FPDF_PAGE, pageIndex: Int,
                                   targets: [PDFRedactionTarget]) throws -> PDFRedactionPageReport {
        guard let textPage = FPDFText_LoadPage(page) else {
            throw PDFiumError.pdfium("FPDFText_LoadPage failed page \(pageIndex)")
        }
        let objectCount = Int(FPDFPage_CountObjects(page))
        var objectTexts: [FPDF_PAGEOBJECT: String] = [:]
        var textObjects = 0
        for i in 0..<objectCount {
            guard let obj = FPDFPage_GetObject(page, Int32(i)) else { continue }
            guard FPDFPageObj_GetType(obj) == PDFPageObjectTypeText else { continue }
            textObjects += 1
            objectTexts[obj] = pdfiumTextObjectString(obj, textPage: textPage)
        }

        // Page-level char → object mapping for split-object occurrences.
        let charCount = Int(FPDFText_CountChars(textPage))
        var charObjects: [FPDF_PAGEOBJECT?] = []
        charObjects.reserveCapacity(charCount)
        var charUnicodes: [UnicodeScalar] = []
        charUnicodes.reserveCapacity(charCount)
        for i in 0..<charCount {
            charObjects.append(FPDFText_GetTextObject(textPage, Int32(i)))
            let u = FPDFText_GetUnicode(textPage, Int32(i))
            if let scalar = UnicodeScalar(u) { charUnicodes.append(scalar) } else { charUnicodes.append("\u{FFFD}") }
        }
        let pageString = String(String.UnicodeScalarView(charUnicodes))
        // Map String index (by UTF-16 offset) into charObjects.
        let pageNS = pageString as NSString
        var objectCharRanges: [FPDF_PAGEOBJECT: [NSRange]] = [:]
        // Build per-object char index list
        var objectIndices: [FPDF_PAGEOBJECT: [Int]] = [:]
        for (idx, objOpt) in charObjects.enumerated() {
            guard let obj = objOpt else { continue }
            objectIndices[obj, default: []].append(idx)
        }
        for (obj, idxs) in objectIndices {
            var ranges: [NSRange] = []
            var start = idxs.first!
            var prev = start
            for i in idxs.dropFirst() {
                if i == prev + 1 { prev = i; continue }
                ranges.append(NSRange(location: start, length: prev - start + 1))
                start = i; prev = i
            }
            ranges.append(NSRange(location: start, length: prev - start + 1))
            objectCharRanges[obj] = ranges
        }

        // Track per-object mutable text; apply replacements & removals.
        var updated: [FPDF_PAGEOBJECT: String] = objectTexts
        var toRemove: Set<FPDF_PAGEOBJECT> = []
        var matchedCount = 0

        for target in targets {
            // 1) Whole-object matches
            for (obj, text) in updated {
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed == target.text || text == target.text {
                    toRemove.insert(obj)
                    updated[obj] = ""
                    matchedCount += 1
                }
            }
            // 2) Inline matches within each object
            for (obj, text) in updated where !toRemove.contains(obj) {
                if text.contains(target.text) {
                    updated[obj] = text.replacingOccurrences(of: target.text, with: target.replacement)
                    matchedCount += 1
                }
            }
            // 3) Split-object occurrences via page-level char ranges
            if charCount > 0 {
                var search = NSRange(location: 0, length: pageNS.length)
                while true {
                    let r = pageNS.range(of: target.text, options: [], range: search)
                    if r.location == NSNotFound { break }
                    // Find objects whose char indices overlap [r.location, r.location+r.length)
                    var contributors: [(FPDF_PAGEOBJECT, Int, Int)] = [] // obj, localStart, localEnd (char idx range in page)
                    for (obj, idxs) in objectIndices {
                        let overlapping = idxs.filter { $0 >= r.location && $0 < r.location + r.length }
                        if let first = overlapping.first, let last = overlapping.last {
                            contributors.append((obj, first, last))
                        }
                    }
                    if contributors.count > 1 {
                        // Split across objects: replace in first contributing object's text,
                        // clear the covered char span from subsequent objects.
                        // (Handled object-locally using the object's own text and the substring covered.)
                        for (ci, (obj, first, last)) in contributors.enumerated() {
                            let covered = pageNS.substring(with: NSRange(location: first, length: last - first + 1))
                            if toRemove.contains(obj) { continue }
                            if let cur = updated[obj], cur.contains(covered) {
                                if ci == 0 {
                                    updated[obj] = cur.replacingOccurrences(of: covered, with: target.replacement)
                                } else {
                                    let mask = String(repeating: "*", count: covered.unicodeScalars.count)
                                    updated[obj] = cur.replacingOccurrences(of: covered, with: mask)
                                }
                                matchedCount += 1
                            }
                        }
                    }
                    let nextLocation = r.location + max(r.length, 1)
                    if nextLocation >= pageNS.length { break }
                    search = NSRange(location: nextLocation, length: pageNS.length - nextLocation)
                }
            }
        }

        FPDFText_ClosePage(textPage)

        for (obj, newText) in updated {
            if toRemove.contains(obj) { continue }
            guard let old = objectTexts[obj], old != newText else { continue }
            let ok = withPDFiumWideString(newText) { FPDFText_SetText(obj, $0) }
            if ok == 0 { throw PDFiumError.redaction("FPDFText_SetText failed on page \(pageIndex)") }
        }
        var removed = 0, replaced = 0
        for (obj, text) in updated where toRemove.contains(obj) {
            let ok = FPDFPage_RemoveObject(page, obj)
            if ok == 0 { throw PDFiumError.redaction("FPDFPage_RemoveObject failed on page \(pageIndex)") }
            FPDFPageObj_Destroy(obj)
            removed += 1
            _ = text
        }
        for (obj, newText) in updated where !toRemove.contains(obj) {
            if let old = objectTexts[obj], old != newText { replaced += 1 }
        }
        return PDFRedactionPageReport(page: pageIndex, textObjects: textObjects,
                                      matchedObjects: matchedCount, replaced: replaced, removed: removed)
    }
}
