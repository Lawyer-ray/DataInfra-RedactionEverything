import CPDFium
import Foundation

struct PageRedactionReport: Codable {
    let page: Int
    let textObjects: Int
    let matchedObjects: Int
    let replaced: Int
    let removed: Int
}

struct RedactionReport: Codable {
    let input: String
    let output: String
    let pageCount: Int
    let targets: [String]
    let pages: [PageRedactionReport]
    let totalMatchedObjects: Int
    let totalReplaced: Int
    let totalRemoved: Int
    let bytesIn: Int
    let bytesOut: Int
}

private enum RedactionAction {
    case setText(FPDF_PAGEOBJECT, String)
    case remove(FPDF_PAGEOBJECT)
}

func redactPDF(inputPath: String, outputPath: String, targets rawTargets: [String]) throws -> RedactionReport {
    var seen = Set<String>()
    let targets = rawTargets
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty && seen.insert($0).inserted }
    guard !targets.isEmpty else {
        throw SpikeError.usage("at least one non-empty target is required")
    }
    let masks = Dictionary(uniqueKeysWithValues: targets.map { target in
        (target, String(repeating: "*", count: target.unicodeScalars.count))
    })

    return try withPDFium {
        try withDocument(path: inputPath) { document, inputData in
            let pageCount = Int(FPDF_GetPageCount(document))
            var pageReports: [PageRedactionReport] = []
            var totalMatched = 0
            var totalReplaced = 0
            var totalRemoved = 0

            for pageIndex in 0..<pageCount {
                guard let page = FPDF_LoadPage(document, Int32(pageIndex)) else {
                    throw SpikeError.pdfium("FPDF_LoadPage failed for page \(pageIndex): \(pdfiumLastErrorDescription())")
                }
                do {
                    let report = try redactPage(page: page, pageIndex: pageIndex, targets: targets, masks: masks)
                    guard FPDFPage_GenerateContent(page) != 0 else {
                        throw SpikeError.pdfium("FPDFPage_GenerateContent failed for page \(pageIndex)")
                    }
                    pageReports.append(report)
                    totalMatched += report.matchedObjects
                    totalReplaced += report.replaced
                    totalRemoved += report.removed
                } catch {
                    FPDF_ClosePage(page)
                    throw error
                }
                FPDF_ClosePage(page)
            }

            let outputData = try saveDocument(document, noIncremental: true)
            do {
                try outputData.write(to: URL(fileURLWithPath: outputPath), options: .atomic)
            } catch {
                throw SpikeError.io("cannot write \(outputPath): \(error)")
            }

            return RedactionReport(
                input: inputPath,
                output: outputPath,
                pageCount: pageCount,
                targets: targets,
                pages: pageReports,
                totalMatchedObjects: totalMatched,
                totalReplaced: totalReplaced,
                totalRemoved: totalRemoved,
                bytesIn: inputData.count,
                bytesOut: outputData.count
            )
        }
    }
}

private func redactPage(
    page: FPDF_PAGE,
    pageIndex: Int,
    targets: [String],
    masks: [String: String]
) throws -> PageRedactionReport {
    guard let textPage = FPDFText_LoadPage(page) else {
        throw SpikeError.pdfium("FPDFText_LoadPage failed for page \(pageIndex)")
    }

    var actions: [RedactionAction] = []
    var textObjectCount = 0
    let objectCount = Int(FPDFPage_CountObjects(page))

    for objectIndex in 0..<objectCount {
        guard let object = FPDFPage_GetObject(page, Int32(objectIndex)) else { continue }
        guard FPDFPageObj_GetType(object) == FPDF_PAGEOBJ_TEXT else { continue }
        textObjectCount += 1

        let text = textObjectString(object, textPage: textPage)
        guard !text.isEmpty else { continue }

        var updated = text
        var matched = false
        for target in targets where updated.contains(target) {
            updated = updated.replacingOccurrences(of: target, with: masks[target]!)
            matched = true
        }
        guard matched else { continue }

        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if targets.contains(trimmed) {
            actions.append(.remove(object))
        } else {
            actions.append(.setText(object, updated))
        }
    }

    // FPDFPage_RemoveObject invalidates every FPDF_TEXTPAGE handle for the page,
    // so close the text page before applying mutations.
    FPDFText_ClosePage(textPage)

    var replaced = 0
    var removed = 0
    for action in actions {
        switch action {
        case .setText(let object, let newText):
            let ok = withWideString(newText) { wideText in
                FPDFText_SetText(object, wideText)
            }
            guard ok != 0 else {
                throw SpikeError.pdfium("FPDFText_SetText failed for object on page \(pageIndex)")
            }
            replaced += 1
        case .remove(let object):
            let ok = FPDFPage_RemoveObject(page, object)
            guard ok != 0 else {
                throw SpikeError.pdfium("FPDFPage_RemoveObject failed for object on page \(pageIndex)")
            }
            FPDFPageObj_Destroy(object)
            removed += 1
        }
    }

    return PageRedactionReport(
        page: pageIndex,
        textObjects: textObjectCount,
        matchedObjects: actions.count,
        replaced: replaced,
        removed: removed
    )
}
