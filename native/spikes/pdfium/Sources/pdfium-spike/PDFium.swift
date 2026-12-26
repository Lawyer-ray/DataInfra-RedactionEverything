import CPDFium
import Foundation

enum SpikeError: Error, CustomStringConvertible {
    case usage(String)
    case io(String)
    case pdfium(String)

    var description: String {
        switch self {
        case .usage(let message): return message
        case .io(let message): return message
        case .pdfium(let message): return message
        }
    }
}

final class PDFiumRuntime {
    init() {
        var config = FPDF_LIBRARY_CONFIG()
        config.version = 2
        FPDF_InitLibraryWithConfig(&config)
    }

    deinit {
        FPDF_DestroyLibrary()
    }
}

func withPDFium<Result>(_ body: () throws -> Result) rethrows -> Result {
    let runtime = PDFiumRuntime()
    return try withExtendedLifetime(runtime) {
        try body()
    }
}

func pdfiumLastErrorDescription() -> String {
    let code = FPDF_GetLastError()
    let names: [UInt: String] = [
        0: "SUCCESS",
        1: "UNKNOWN",
        2: "FILE",
        3: "FORMAT",
        4: "PASSWORD",
        5: "SECURITY",
        6: "PAGE",
        7: "XFALOAD",
        8: "XFALAYOUT",
    ]
    return "\(names[code] ?? "UNKNOWN")(\(code))"
}

/// Runs `body` while the PDF bytes stay pinned in memory (FPDF_LoadMemDocument64
/// requires the buffer to remain valid for the lifetime of the document).
func withDocument<Result>(path: String, _ body: (FPDF_DOCUMENT, Data) throws -> Result) throws -> Result {
    let data: Data
    do {
        data = try Data(contentsOf: URL(fileURLWithPath: path))
    } catch {
        throw SpikeError.io("cannot read \(path): \(error)")
    }
    return try data.withUnsafeBytes { raw -> Result in
        guard let baseAddress = raw.baseAddress else {
            throw SpikeError.io("empty file: \(path)")
        }
        guard let document = FPDF_LoadMemDocument64(baseAddress, data.count, nil) else {
            throw SpikeError.pdfium("FPDF_LoadMemDocument64 failed for \(path): \(pdfiumLastErrorDescription())")
        }
        defer { FPDF_CloseDocument(document) }
        return try body(document, data)
    }
}

private final class DataSink {
    var data = Data()
}

private func pdfiumWriteBlock(
    _ selfPointer: UnsafeMutablePointer<FPDF_FILEWRITE>?,
    _ data: UnsafeRawPointer?,
    _ size: UInt
) -> Int32 {
    guard let selfPointer, let data else { return 0 }
    let context = UnsafeMutableRawPointer(selfPointer).assumingMemoryBound(to: CPDFIUMWriteContext.self)
    guard let userData = context.pointee.user_data else { return 0 }
    let sink = Unmanaged<DataSink>.fromOpaque(userData).takeUnretainedValue()
    sink.data.append(data.assumingMemoryBound(to: UInt8.self), count: Int(size))
    return 1
}

func saveDocument(_ document: FPDF_DOCUMENT, noIncremental: Bool = true) throws -> Data {
    let sink = DataSink()
    var context = CPDFIUMWriteContext()
    context.file_write.version = 1
    context.file_write.WriteBlock = pdfiumWriteBlock
    context.user_data = Unmanaged.passUnretained(sink).toOpaque()

    // FPDF_NO_INCREMENTAL = (1 << 1) in fpdf_save.h.
    let flags = FPDF_DWORD(noIncremental ? (1 << 1) : 0)
    let saved = withUnsafeMutablePointer(to: &context.file_write) { pointer in
        FPDF_SaveAsCopy(document, pointer, flags)
    }
    guard saved != 0 else {
        throw SpikeError.pdfium("FPDF_SaveAsCopy failed: \(pdfiumLastErrorDescription())")
    }
    return sink.data
}

/// Extracts the text of a single page object via FPDFTextObj_GetText.
/// PDFium always returns UTF-16LE bytes; macOS arm64 is little-endian, so the
/// returned FPDF_WCHAR words are already host-order UTF-16 code units.
func textObjectString(_ object: FPDF_PAGEOBJECT, textPage: FPDF_TEXTPAGE) -> String {
    let byteCount = Int(FPDFTextObj_GetText(object, textPage, nil, 0))
    guard byteCount > 2 else { return "" }
    let wordCount = (byteCount + 1) / 2
    var words = [FPDF_WCHAR](repeating: 0, count: wordCount)
    let writtenBytes = words.withUnsafeMutableBufferPointer { buffer in
        FPDFTextObj_GetText(object, textPage, buffer.baseAddress, UInt(byteCount))
    }
    guard writtenBytes > 2 else { return "" }
    let payload = Array(words.prefix((Int(writtenBytes) - 2) / 2))
    return String(decoding: payload, as: UTF16.self)
}

func withWideString<Result>(_ string: String, _ body: (FPDF_WIDESTRING) -> Result) -> Result {
    var units = Array(string.utf16)
    units.append(0)
    return units.withUnsafeBufferPointer { buffer in
        body(buffer.baseAddress!)
    }
}

func pageText(_ textPage: FPDF_TEXTPAGE) -> String {
    let charCount = Int(FPDFText_CountChars(textPage))
    guard charCount > 0 else { return "" }
    var units = [UInt16](repeating: 0, count: charCount + 1)
    let written = units.withUnsafeMutableBufferPointer { buffer in
        FPDFText_GetText(textPage, 0, Int32(charCount), buffer.baseAddress)
    }
    guard written > 1 else { return "" }
    return String(decoding: units.prefix(Int(written) - 1), as: UTF16.self)
}

func extractText(path: String) throws -> ExtractReport {
    try withPDFium {
        try withDocument(path: path) { document, _ in
            let pageCount = Int(FPDF_GetPageCount(document))
            var pages: [ExtractPage] = []
            for pageIndex in 0..<pageCount {
                guard let page = FPDF_LoadPage(document, Int32(pageIndex)) else {
                    throw SpikeError.pdfium("FPDF_LoadPage failed for page \(pageIndex): \(pdfiumLastErrorDescription())")
                }
                defer { FPDF_ClosePage(page) }
                guard let textPage = FPDFText_LoadPage(page) else {
                    throw SpikeError.pdfium("FPDFText_LoadPage failed for page \(pageIndex)")
                }
                defer { FPDFText_ClosePage(textPage) }
                pages.append(ExtractPage(page: pageIndex, text: pageText(textPage)))
            }
            return ExtractReport(input: path, pageCount: pageCount, pages: pages)
        }
    }
}

struct ExtractPage: Codable {
    let page: Int
    let text: String
}

struct ExtractReport: Codable {
    let input: String
    let pageCount: Int
    let pages: [ExtractPage]
}
