import Foundation
import Darwin

let usageText = """
usage:
  pdfium-spike redact <input.pdf> <output.pdf> <target1,target2,...>
  pdfium-spike extract-text <input.pdf>
  pdfium-spike render-bench <input.pdf> [--max-side 1500] [--iterations 3] [--warmup 1] [--flags 1]
"""

func printJSON<T: Encodable>(_ value: T) throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    let data = try encoder.encode(value)
    print(String(decoding: data, as: UTF8.self))
}

do {
    var arguments = Array(CommandLine.arguments.dropFirst())
    guard let command = arguments.first else {
        throw SpikeError.usage(usageText)
    }
    arguments.removeFirst()

    switch command {
    case "redact":
        guard arguments.count == 3 else { throw SpikeError.usage(usageText) }
        let targets = arguments[2]
            .split(separator: ",", omittingEmptySubsequences: false)
            .map(String.init)
        let report = try redactPDF(
            inputPath: arguments[0],
            outputPath: arguments[1],
            targets: targets
        )
        try printJSON(report)

    case "extract-text":
        guard arguments.count == 1 else { throw SpikeError.usage(usageText) }
        try printJSON(extractText(path: arguments[0]))

    case "render-bench":
        guard let inputPath = arguments.first else { throw SpikeError.usage(usageText) }
        var maxSide = 1500
        var iterations = 3
        var warmup = 1
        var flags: Int32 = 1  // FPDF_ANNOT = 0x01
        var index = 1
        while index < arguments.count {
            let option = arguments[index]
            guard index + 1 < arguments.count, let value = Int(arguments[index + 1]) else {
                throw SpikeError.usage("invalid option \(option)\n\(usageText)")
            }
            switch option {
            case "--max-side": maxSide = value
            case "--iterations": iterations = value
            case "--warmup": warmup = value
            case "--flags": flags = Int32(value)
            default: throw SpikeError.usage("unknown option \(option)\n\(usageText)")
            }
            index += 2
        }
        let report = try benchmarkRender(
            path: inputPath,
            maxSide: maxSide,
            iterations: iterations,
            warmup: warmup,
            flags: flags
        )
        try printJSON(report)

    case "help", "--help", "-h":
        print(usageText)

    default:
        throw SpikeError.usage("unknown command \(command)\n\(usageText)")
    }
} catch {
    FileHandle.standardError.write(Data("error: \(error)\n".utf8))
    exit(1)
}
