import CPDFium
import Foundation

struct RenderPageSample: Codable {
    let page: Int
    let width: Int
    let height: Int
    let ms: Double
    let nonWhiteSamples: Int
    let samples: Int
}

struct RenderIteration: Codable {
    let iteration: Int
    let totalMs: Double
    let pages: [RenderPageSample]
}

struct RenderPageAggregate: Codable {
    let page: Int
    let width: Int
    let height: Int
    let meanMs: Double
    let minMs: Double
    let maxMs: Double
    let nonWhiteSamples: Int
    let samples: Int
}

struct RenderBenchReport: Codable {
    let input: String
    let pageCount: Int
    let maxSide: Int
    let flags: Int32
    let warmupIterations: Int
    let measuredIterations: Int
    let documentLoadMs: Double
    let pages: [RenderPageAggregate]
    let allPagesMs: [Double]
    let meanMsPerPage: Double
    let medianMsPerPage: Double
    let minMsPerPage: Double
    let maxMsPerPage: Double
    let meanIterationTotalMs: Double
    let iterations: [RenderIteration]
}

func benchmarkRender(
    path: String,
    maxSide: Int,
    iterations: Int,
    warmup: Int,
    flags: Int32
) throws -> RenderBenchReport {
    guard maxSide > 0 else { throw SpikeError.usage("--max-side must be positive") }
    guard iterations > 0 else { throw SpikeError.usage("--iterations must be positive") }
    guard warmup >= 0 else { throw SpikeError.usage("--warmup must be non-negative") }

    return try withPDFium {
        let documentLoadMs = try measureDocumentLoadMs(path: path)
        return try withDocument(path: path) { document, _ in
            let pageCount = Int(FPDF_GetPageCount(document))
            for _ in 0..<warmup {
                for pageIndex in 0..<pageCount {
                    _ = try renderOnePage(document: document, pageIndex: pageIndex, maxSide: maxSide, flags: flags)
                }
            }

            var measured: [RenderIteration] = []
            for iteration in 0..<iterations {
                var samples: [RenderPageSample] = []
                var totalMs = 0.0
                for pageIndex in 0..<pageCount {
                    let sample = try renderOnePage(document: document, pageIndex: pageIndex, maxSide: maxSide, flags: flags)
                    samples.append(sample)
                    totalMs += sample.ms
                }
                measured.append(RenderIteration(iteration: iteration, totalMs: totalMs, pages: samples))
            }

            var allMs: [Double] = []
            var perPage: [RenderPageAggregate] = []
            for pageIndex in 0..<pageCount {
                let pageSamples = measured.compactMap { iteration -> RenderPageSample? in
                    iteration.pages.first { $0.page == pageIndex }
                }
                let msValues = pageSamples.map(\.ms)
                allMs.append(contentsOf: msValues)
                perPage.append(RenderPageAggregate(
                    page: pageIndex,
                    width: pageSamples.first?.width ?? 0,
                    height: pageSamples.first?.height ?? 0,
                    meanMs: mean(msValues),
                    minMs: msValues.min() ?? 0,
                    maxMs: msValues.max() ?? 0,
                    nonWhiteSamples: pageSamples.first?.nonWhiteSamples ?? 0,
                    samples: pageSamples.first?.samples ?? 0
                ))
            }

            return RenderBenchReport(
                input: path,
                pageCount: pageCount,
                maxSide: maxSide,
                flags: flags,
                warmupIterations: warmup,
                measuredIterations: iterations,
                documentLoadMs: documentLoadMs,
                pages: perPage,
                allPagesMs: allMs,
                meanMsPerPage: mean(allMs),
                medianMsPerPage: median(allMs),
                minMsPerPage: allMs.min() ?? 0,
                maxMsPerPage: allMs.max() ?? 0,
                meanIterationTotalMs: mean(measured.map(\.totalMs)),
                iterations: measured
            )
        }
    }
}

private func measureDocumentLoadMs(path: String) throws -> Double {
    let data: Data
    do {
        data = try Data(contentsOf: URL(fileURLWithPath: path))
    } catch {
        throw SpikeError.io("cannot read \(path): \(error)")
    }
    let start = DispatchTime.now().uptimeNanoseconds
    let document = data.withUnsafeBytes { raw -> FPDF_DOCUMENT? in
        guard let baseAddress = raw.baseAddress else { return nil }
        return FPDF_LoadMemDocument64(baseAddress, data.count, nil)
    }
    let elapsedNs = DispatchTime.now().uptimeNanoseconds - start
    guard let document else {
        throw SpikeError.pdfium("FPDF_LoadMemDocument64 failed for \(path): \(pdfiumLastErrorDescription())")
    }
    FPDF_CloseDocument(document)
    return Double(elapsedNs) / 1_000_000.0
}

private func renderOnePage(
    document: FPDF_DOCUMENT,
    pageIndex: Int,
    maxSide: Int,
    flags: Int32
) throws -> RenderPageSample {
    let start = DispatchTime.now().uptimeNanoseconds
    guard let page = FPDF_LoadPage(document, Int32(pageIndex)) else {
        throw SpikeError.pdfium("FPDF_LoadPage failed for page \(pageIndex): \(pdfiumLastErrorDescription())")
    }
    defer { FPDF_ClosePage(page) }

    let pageWidth = Double(FPDF_GetPageWidthF(page))
    let pageHeight = Double(FPDF_GetPageHeightF(page))
    guard pageWidth > 0, pageHeight > 0 else {
        throw SpikeError.pdfium("invalid page size on page \(pageIndex)")
    }

    let pixelWidth: Int
    let pixelHeight: Int
    if pageWidth >= pageHeight {
        pixelWidth = maxSide
        pixelHeight = max(1, Int((pageHeight * Double(maxSide) / pageWidth).rounded()))
    } else {
        pixelHeight = maxSide
        pixelWidth = max(1, Int((pageWidth * Double(maxSide) / pageHeight).rounded()))
    }

    guard let bitmap = FPDFBitmap_Create(Int32(pixelWidth), Int32(pixelHeight), 0) else {
        throw SpikeError.pdfium("FPDFBitmap_Create failed on page \(pageIndex)")
    }
    defer { FPDFBitmap_Destroy(bitmap) }

    guard FPDFBitmap_FillRect(bitmap, 0, 0, Int32(pixelWidth), Int32(pixelHeight), 0xFFFF_FFFF) != 0 else {
        throw SpikeError.pdfium("FPDFBitmap_FillRect failed on page \(pageIndex)")
    }
    FPDF_RenderPageBitmap(bitmap, page, 0, 0, Int32(pixelWidth), Int32(pixelHeight), 0, flags)
    let end = DispatchTime.now().uptimeNanoseconds

    let (nonWhite, total) = countNonWhiteSamples(bitmap: bitmap)
    return RenderPageSample(
        page: pageIndex,
        width: pixelWidth,
        height: pixelHeight,
        ms: Double(end - start) / 1_000_000.0,
        nonWhiteSamples: nonWhite,
        samples: total
    )
}

/// Samples a ~64x64 grid of pixels from the BGRx bitmap to prove the page
/// actually rendered ink without copying the full 1500px buffer.
private func countNonWhiteSamples(bitmap: FPDF_BITMAP) -> (nonWhite: Int, total: Int) {
    guard let buffer = FPDFBitmap_GetBuffer(bitmap)?.assumingMemoryBound(to: UInt8.self) else {
        return (0, 0)
    }
    let width = Int(FPDFBitmap_GetWidth(bitmap))
    let height = Int(FPDFBitmap_GetHeight(bitmap))
    let rowStride = Int(FPDFBitmap_GetStride(bitmap))
    let stepX = max(1, width / 64)
    let stepY = max(1, height / 64)
    var nonWhite = 0
    var total = 0
    var y = 0
    while y < height {
        let row = buffer + y * rowStride
        var x = 0
        while x < width {
            let pixel = row + x * 4
            if pixel[0] < 245 || pixel[1] < 245 || pixel[2] < 245 {
                nonWhite += 1
            }
            total += 1
            x += stepX
        }
        y += stepY
    }
    return (nonWhite, total)
}

private func mean(_ values: [Double]) -> Double {
    guard !values.isEmpty else { return 0 }
    return values.reduce(0, +) / Double(values.count)
}

private func median(_ values: [Double]) -> Double {
    guard !values.isEmpty else { return 0 }
    let sorted = values.sorted()
    let mid = sorted.count / 2
    if sorted.count % 2 == 1 {
        return sorted[mid]
    }
    return (sorted[mid - 1] + sorted[mid]) / 2
}
