import CPDFium
import Foundation
import RedactionCore

/// PDFium C API wrapper (production port of native/spikes/pdfium).
/// `withPDFium` initializes the library once per call scope (cheap, <1ms);
/// all PDF parsing happens inside this module. See docs/native/DECISIONS.md
/// (XPC helper for shipped app, in-process for CLI/MVP).
public enum PDFiumError: Error, CustomStringConvertible {
    case io(String)
    case pdfium(String)
    case redaction(String)
    public var description: String {
        switch self {
        case .io(let m): return m
        case .pdfium(let m): return m
        case .redaction(let m): return m
        }
    }
}

/// PDFium is initialized exactly once per process (FPDF_InitLibraryWithConfig is
/// not safe to call concurrently, and DestroyLibrary mid-process breaks other
/// documents). A global recursive lock serializes all PDFium API calls (PDFium
/// documents/pages are not thread-safe across concurrent access).
private let pdfiumInitOnce: Void = {
    var config = FPDF_LIBRARY_CONFIG()
    config.version = 2
    FPDF_InitLibraryWithConfig(&config)
}()

private let pdfiumAPILock = NSRecursiveLock()

public final class PDFiumRuntime {
    public init() { _ = pdfiumInitOnce }
    deinit {
        // Intentionally not destroying the library: other in-flight/queued calls
        // share the process-wide PDFium state; process exit reclaims it.
    }
}

public func withPDFium<R>(_ body: () throws -> R) rethrows -> R {
    _ = pdfiumInitOnce
    pdfiumAPILock.lock()
    defer { pdfiumAPILock.unlock() }
    return try body()
}

public func pdfiumLastErrorDescription() -> String {
    let code = FPDF_GetLastError()
    let names: [UInt: String] = [
        0: "SUCCESS", 1: "UNKNOWN", 2: "FILE", 3: "FORMAT", 4: "PASSWORD",
        5: "SECURITY", 6: "PAGE", 7: "XFALOAD", 8: "XFALAYOUT",
    ]
    return "\(names[code] ?? "UNKNOWN")(\(code))"
}

/// Run body with the PDF bytes pinned in memory.
public func withPDFiumDocument<R>(data: Data, _ body: (FPDF_DOCUMENT) throws -> R) throws -> R {
    try data.withUnsafeBytes { raw -> R in
        guard let base = raw.baseAddress else { throw PDFiumError.io("empty data") }
        guard let doc = FPDF_LoadMemDocument64(base, data.count, nil) else {
            throw PDFiumError.pdfium("FPDF_LoadMemDocument64 failed: \(pdfiumLastErrorDescription())")
        }
        defer { FPDF_CloseDocument(doc) }
        return try body(doc)
    }
}

private final class DataSink { var data = Data() }

private func pdfiumWriteBlock(_ selfPointer: UnsafeMutablePointer<FPDF_FILEWRITE>?,
                              _ data: UnsafeRawPointer?, _ size: UInt) -> Int32 {
    guard let selfPointer, let data else { return 0 }
    let ctx = UnsafeMutableRawPointer(selfPointer).assumingMemoryBound(to: CPDFIUMWriteContext.self)
    guard let ud = ctx.pointee.user_data else { return 0 }
    let sink = Unmanaged<DataSink>.fromOpaque(ud).takeUnretainedValue()
    sink.data.append(data.assumingMemoryBound(to: UInt8.self), count: Int(size))
    return 1
}

public func savePDFiumDocument(_ document: FPDF_DOCUMENT, noIncremental: Bool = true) throws -> Data {
    let sink = DataSink()
    var ctx = CPDFIUMWriteContext()
    ctx.file_write.version = 1
    ctx.file_write.WriteBlock = pdfiumWriteBlock
    ctx.user_data = Unmanaged.passUnretained(sink).toOpaque()
    let flags = FPDF_DWORD(noIncremental ? (1 << 1) : 0)
    // Pin the entire context. Swift can materialize a temporary for a pointer
    // to a stored property, leaving the callback without its trailing user_data.
    let saved = withUnsafeMutablePointer(to: &ctx) { p in
        UnsafeMutableRawPointer(p).withMemoryRebound(to: FPDF_FILEWRITE.self, capacity: 1) {
            FPDF_SaveAsCopy(document, $0, flags)
        }
    }
    guard saved != 0 else {
        throw PDFiumError.pdfium("FPDF_SaveAsCopy failed: \(pdfiumLastErrorDescription())")
    }
    return sink.data
}

public func pdfiumTextObjectString(_ object: FPDF_PAGEOBJECT, textPage: FPDF_TEXTPAGE) -> String {
    let byteCount = Int(FPDFTextObj_GetText(object, textPage, nil, 0))
    guard byteCount > 2 else { return "" }
    let wordCount = (byteCount + 1) / 2
    var words = [FPDF_WCHAR](repeating: 0, count: wordCount)
    let written = words.withUnsafeMutableBufferPointer { buf in
        FPDFTextObj_GetText(object, textPage, buf.baseAddress, UInt(byteCount))
    }
    guard written > 2 else { return "" }
    let payload = Array(words.prefix((Int(written) - 2) / 2))
    return String(decoding: payload, as: UTF16.self)
}

public func withPDFiumWideString<R>(_ string: String, _ body: (FPDF_WIDESTRING) -> R) -> R {
    var units = Array(string.utf16)
    units.append(0)
    return units.withUnsafeBufferPointer { buf in body(buf.baseAddress!) }
}

public func pdfiumPageText(_ textPage: FPDF_TEXTPAGE) -> String {
    let count = Int(FPDFText_CountChars(textPage))
    guard count > 0 else { return "" }
    var units = [UInt16](repeating: 0, count: count + 1)
    let written = units.withUnsafeMutableBufferPointer { buf in
        FPDFText_GetText(textPage, 0, Int32(count), buf.baseAddress)
    }
    guard written > 1 else { return "" }
    return String(decoding: units.prefix(Int(written) - 1), as: UTF16.self)
}

/// Extract per-page text from a PDF (diagnostics / residual checks / parity).
public func pdfiumExtractPages(data: Data) throws -> [String] {
    try withPDFium {
        try withPDFiumDocument(data: data) { doc in
            let pageCount = Int(FPDF_GetPageCount(doc))
            var pages: [String] = []
            for i in 0..<pageCount {
                guard let page = FPDF_LoadPage(doc, Int32(i)) else {
                    throw PDFiumError.pdfium("FPDF_LoadPage failed page \(i): \(pdfiumLastErrorDescription())")
                }
                defer { FPDF_ClosePage(page) }
                guard let tp = FPDFText_LoadPage(page) else {
                    throw PDFiumError.pdfium("FPDFText_LoadPage failed page \(i)")
                }
                defer { FPDFText_ClosePage(tp) }
                pages.append(pdfiumPageText(tp))
            }
            return pages
        }
    }
}

public func pdfiumPageCount(data: Data) throws -> Int {
    try withPDFium {
        try withPDFiumDocument(data: data) { doc in Int(FPDF_GetPageCount(doc)) }
    }
}

/// Reject invalid page geometry before converting to C integers or allocating
/// more than 256 MiB for a single 4-channel bitmap. Never silently lower DPI.
func rasterDimensions(width: Double, height: Double, scale: Double) throws -> (Int, Int) {
    let w = (width * scale).rounded(), h = (height * scale).rounded()
    guard width > 0, height > 0, scale > 0, w >= 1, h >= 1,
          w * h <= 64 * 1024 * 1024 else {
        throw PDFiumError.pdfium("Invalid or oversized page at requested resolution")
    }
    return (Int(w), Int(h))
}

/// Render one page to an 8-bit BGRA bitmap (top-left origin, no PNG encode).
public struct RenderedBitmap: Sendable {
    public let width: Int
    public let height: Int
    public let bytesPerRow: Int
    public let bgra: Data   // width*height*4, BGRA order (FPDFBitmap_BGRA)
}

public func pdfiumRenderPage(data: Data, pageIndex: Int, dpi: Double) throws -> RenderedBitmap {
    let scale = dpi / 72.0
    return try pdfiumRenderPageScaled(data: data, pageIndex: pageIndex, scale: scale)
}

public func pdfiumRenderPageScaled(data: Data, pageIndex: Int, scale: Double) throws -> RenderedBitmap {
    try withPDFium {
        try withPDFiumDocument(data: data) { doc in
            let pageCount = Int(FPDF_GetPageCount(doc))
            guard pageIndex >= 0, pageIndex < pageCount else {
                throw PDFiumError.pdfium("page index \(pageIndex) out of range 0..<\(pageCount)")
            }
            guard let page = FPDF_LoadPage(doc, Int32(pageIndex)) else {
                throw PDFiumError.pdfium("FPDF_LoadPage failed \(pageIndex)")
            }
            defer { FPDF_ClosePage(page) }
            let wpt = Double(FPDF_GetPageWidthF(page))
            let hpt = Double(FPDF_GetPageHeightF(page))
            let (w, h) = try rasterDimensions(width: wpt, height: hpt, scale: scale)
            let stride = w * 4
            var pixels = Data(repeating: 255, count: stride * h)
            try pixels.withUnsafeMutableBytes { raw in
                guard let bitmap = FPDFBitmap_CreateEx(Int32(w), Int32(h), Int32(FPDFBitmap_BGRx),
                                                       raw.baseAddress, Int32(stride)) else {
                    throw PDFiumError.pdfium("FPDFBitmap_CreateEx failed")
                }
                defer { FPDFBitmap_Destroy(bitmap) }
                FPDF_RenderPageBitmap(bitmap, page, 0, 0, Int32(w), Int32(h), 0, Int32(FPDF_ANNOT))
            }
            return RenderedBitmap(width: w, height: h, bytesPerRow: stride, bgra: pixels)
        }
    }
}


