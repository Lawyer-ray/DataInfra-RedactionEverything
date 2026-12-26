import Darwin
import Foundation

struct TimingEntry: Codable, Sendable {
    let page: String
    let decodeMs: Double
    let blitMs: Double
    let visionMs: Double
    let totalMs: Double
    let boxCount: Int
    let error: String?
}

struct PhaseBenchmark: Codable {
    let pages: [TimingEntry]
    let totalMs: Double
    let meanMs: Double
    let medianMs: Double
    let minMs: Double
    let maxMs: Double
}

struct ConcurrentBenchmark: Codable {
    let concurrency: Int
    let pages: [TimingEntry]
    let totalMs: Double
    let meanMs: Double
    let medianMs: Double
    let minMs: Double
    let maxMs: Double
    let boxCountsMatchSequential: Bool
    let mismatchedPages: [String]
}

struct MemoryOutput: Codable {
    let getrusageMaxRSSBytes: UInt64
    let physFootprintBytes: UInt64
}

struct BenchmarkOutput: Codable {
    let warmupRuns: Int
    let warmupPage: String
    let warmupMs: [Double]
    let sequential: PhaseBenchmark
    let concurrent: ConcurrentBenchmark
    let memory: MemoryOutput
    let memoryNote: String
}

struct PageOutput: Codable {
    let page: String
    let model: String
    let width: Int
    let height: Int
    let inputWidth: Int
    let inputHeight: Int
    let usedThumbnail: Bool
    let orientation: UInt32
    let pixelFormat: String
    let iosurfaceBacked: Bool
    let decodeMs: Double
    let blitMs: Double
    let visionMs: Double
    let elapsedMs: Double
    let boxes: [OCRBox]
}

struct SwiftResultsOutput: Codable {
    let schema: String
    let source: String
    let model: String
    let inputDir: String
    let pipeline: String
    let maxSide: Int
    let languages: [String]
    let usesLanguageCorrection: Bool
    let includeChars: Bool
    let pages: [PageOutput]
    let benchmark: BenchmarkOutput
}

struct CLIOptions {
    var inputDir = "native/corpus/scanned_10p_pages"
    var output = "native/spikes/ocr/results_swift.json"
    var maxSide = 2048
    var languages = ["zh-Hans", "zh-Hant", "en-US"]
    var usesLanguageCorrection = true
    var includeChars = true
    var concurrency = 4
    var warmupRuns = 2
}

struct CLIError: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

func usageText() -> String {
    return """
    Usage: VisionOCRSpike [options]
      --input-dir <dir>          Directory of page images (default: native/corpus/scanned_10p_pages)
      --output <file>            Output JSON path (default: native/spikes/ocr/results_swift.json)
      --max-side <px>            ImageIO thumbnail max side (default: 2048; 0 disables downscaling)
      --languages <csv>          Recognition languages (default: zh-Hans,zh-Hant,en-US)
      --no-language-correction   Disable usesLanguageCorrection
      --no-chars                 Skip per-character bounding boxes
      --concurrency <n>          TaskGroup concurrency for concurrent benchmark (default: 4)
      --warmup <n>               Warmup runs on the first page before timing (default: 2)
      --help                     Show this help
    """
}

func parseCLIOptions(_ arguments: [String]) throws -> CLIOptions {
    var options = CLIOptions()
    var index = 0
    while index < arguments.count {
        let argument = arguments[index]
        switch argument {
        case "--input-dir":
            guard index + 1 < arguments.count else { throw CLIError("--input-dir requires a value") }
            options.inputDir = arguments[index + 1]
            index += 2
        case "--output":
            guard index + 1 < arguments.count else { throw CLIError("--output requires a value") }
            options.output = arguments[index + 1]
            index += 2
        case "--max-side":
            guard index + 1 < arguments.count, let value = Int(arguments[index + 1]) else {
                throw CLIError("--max-side requires an integer")
            }
            options.maxSide = value
            index += 2
        case "--languages":
            guard index + 1 < arguments.count else { throw CLIError("--languages requires a value") }
            options.languages = arguments[index + 1]
                .split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            index += 2
        case "--no-language-correction":
            options.usesLanguageCorrection = false
            index += 1
        case "--no-chars":
            options.includeChars = false
            index += 1
        case "--concurrency":
            guard index + 1 < arguments.count, let value = Int(arguments[index + 1]), value > 0 else {
                throw CLIError("--concurrency requires a positive integer")
            }
            options.concurrency = value
            index += 2
        case "--warmup":
            guard index + 1 < arguments.count, let value = Int(arguments[index + 1]), value >= 0 else {
                throw CLIError("--warmup requires a non-negative integer")
            }
            options.warmupRuns = value
            index += 2
        case "--help", "-h":
            print(usageText())
            exit(0)
        default:
            throw CLIError("unknown argument: \(argument)\n\(usageText())")
        }
    }
    return options
}

struct ConcurrentTiming: Sendable {
    let index: Int
    let entry: TimingEntry
}

func runConcurrent(paths: [String], config: OCRConfig, concurrency: Int) async -> [ConcurrentTiming] {
    let limit = max(1, min(concurrency, paths.count))
    return await withTaskGroup(of: ConcurrentTiming.self) { group in
        var collected: [ConcurrentTiming] = []
        var nextIndex = 0

        for _ in 0..<limit {
            let taskIndex = nextIndex
            nextIndex += 1
            let path = paths[taskIndex]
            let pageName = URL(fileURLWithPath: path).lastPathComponent
            group.addTask {
                return runConcurrentTask(index: taskIndex, page: pageName, path: path, config: config)
            }
        }

        while let item = await group.next() {
            collected.append(item)
            if nextIndex < paths.count {
                let taskIndex = nextIndex
                nextIndex += 1
                let path = paths[taskIndex]
                let pageName = URL(fileURLWithPath: path).lastPathComponent
                group.addTask {
                    return runConcurrentTask(index: taskIndex, page: pageName, path: path, config: config)
                }
            }
        }
        return collected.sorted { $0.index < $1.index }
    }
}

func runConcurrentTask(index: Int, page: String, path: String, config: OCRConfig) -> ConcurrentTiming {
    do {
        let result = try processPage(path: path, config: config)
        return ConcurrentTiming(
            index: index,
            entry: TimingEntry(
                page: page,
                decodeMs: result.decodeMs,
                blitMs: result.blitMs,
                visionMs: result.visionMs,
                totalMs: result.totalMs,
                boxCount: result.boxes.count,
                error: nil
            )
        )
    } catch {
        return ConcurrentTiming(
            index: index,
            entry: TimingEntry(
                page: page,
                decodeMs: 0,
                blitMs: 0,
                visionMs: 0,
                totalMs: 0,
                boxCount: 0,
                error: "\(error)"
            )
        )
    }
}

func makePhaseBenchmark(entries: [TimingEntry], wallMs: Double) -> PhaseBenchmark {
    let totals = entries.map { $0.totalMs }.sorted()
    let mean: Double
    let median: Double
    let minValue: Double
    let maxValue: Double
    if totals.isEmpty {
        mean = 0
        median = 0
        minValue = 0
        maxValue = 0
    } else {
        mean = totals.reduce(0, +) / Double(totals.count)
        let middle = totals.count / 2
        median = totals.count % 2 == 0
            ? (totals[middle - 1] + totals[middle]) / 2.0
            : totals[middle]
        minValue = totals.first ?? 0
        maxValue = totals.last ?? 0
    }
    return PhaseBenchmark(
        pages: entries,
        totalMs: round3(wallMs),
        meanMs: round3(mean),
        medianMs: round3(median),
        minMs: round3(minValue),
        maxMs: round3(maxValue)
    )
}

func memorySnapshot() -> MemoryOutput {
    var usage = rusage()
    getrusage(RUSAGE_SELF, &usage)
    let maxRSS = UInt64(max(0, usage.ru_maxrss))

    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(
        MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size
    )
    let kr = withUnsafeMutablePointer(to: &info) { pointer -> kern_return_t in
        pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPointer in
            task_info(
                mach_task_self_,
                task_flavor_t(TASK_VM_INFO),
                intPointer,
                &count
            )
        }
    }
    let footprint: UInt64 = kr == KERN_SUCCESS ? UInt64(info.phys_footprint) : 0
    return MemoryOutput(getrusageMaxRSSBytes: maxRSS, physFootprintBytes: footprint)
}

func writeJSON<T: Encodable>(_ value: T, to path: String) throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    let data = try encoder.encode(value)
    let url = URL(fileURLWithPath: path)
    try FileManager.default.createDirectory(
        at: url.deletingLastPathComponent(),
        withIntermediateDirectories: true
    )
    try data.write(to: url, options: .atomic)
}

@main
struct VisionOCRSpikeApp {
    static func main() async {
        setvbuf(stdout, nil, _IOLBF, 0)
        do {
            try await run()
        } catch {
            fputs("error: \(error)\n", stderr)
            exit(1)
        }
    }

    static func run() async throws {
        let options = try parseCLIOptions(Array(CommandLine.arguments.dropFirst()))
        let config = OCRConfig(
            maxSide: options.maxSide,
            languages: options.languages,
            usesLanguageCorrection: options.usesLanguageCorrection,
            includeChars: options.includeChars
        )

        let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "tif", "tiff", "bmp", "heic"]
        let entries = try FileManager.default.contentsOfDirectory(atPath: options.inputDir)
        let pageNames = entries
            .filter { imageExtensions.contains(URL(fileURLWithPath: $0).pathExtension.lowercased()) }
            .sorted()
        guard !pageNames.isEmpty else {
            throw CLIError("no page images found in \(options.inputDir)")
        }
        let pagePaths = pageNames.map {
            (options.inputDir as NSString).appendingPathComponent($0)
        }
        guard let warmupPath = pagePaths.first else {
            throw CLIError("no page images found in \(options.inputDir)")
        }

        print("VisionOCRSpike: \(pagePaths.count) pages from \(options.inputDir)")
        print("  max_side=\(options.maxSide) languages=\(options.languages.joined(separator: ",")) language_correction=\(options.usesLanguageCorrection) chars=\(options.includeChars) concurrency=\(options.concurrency)")

        var warmupMs: [Double] = []
        for runIndex in 0..<options.warmupRuns {
            let result = try processPage(path: warmupPath, config: config)
            warmupMs.append(round3(result.totalMs))
            print(String(
                format: "  warmup %d/%d: %@ total=%.1fms (decode=%.1f blit=%.1f vision=%.1f) boxes=%d",
                runIndex + 1,
                options.warmupRuns,
                result.page,
                result.totalMs,
                result.decodeMs,
                result.blitMs,
                result.visionMs,
                result.boxes.count
            ))
        }

        var sequentialResults: [PageOCRResult] = []
        let sequentialWallStart = nowMs()
        for path in pagePaths {
            let result = try processPage(path: path, config: config)
            sequentialResults.append(result)
            print(String(
                format: "  seq %@ total=%.1fms (decode=%.1f blit=%.1f vision=%.1f) boxes=%d ioSurface=%@",
                result.page,
                result.totalMs,
                result.decodeMs,
                result.blitMs,
                result.visionMs,
                result.boxes.count,
                result.iosurfaceBacked ? "yes" : "no"
            ))
        }
        let sequentialWallMs = nowMs() - sequentialWallStart

        let sequentialEntries = sequentialResults.map { result in
            TimingEntry(
                page: result.page,
                decodeMs: result.decodeMs,
                blitMs: result.blitMs,
                visionMs: result.visionMs,
                totalMs: result.totalMs,
                boxCount: result.boxes.count,
                error: nil
            )
        }
        let sequentialBenchmark = makePhaseBenchmark(
            entries: sequentialEntries,
            wallMs: sequentialWallMs
        )

        let concurrentWallStart = nowMs()
        let concurrentItems = await runConcurrent(
            paths: pagePaths,
            config: config,
            concurrency: options.concurrency
        )
        let concurrentWallMs = nowMs() - concurrentWallStart
        let concurrentEntries = concurrentItems.map { $0.entry }
        for entry in concurrentEntries {
            if let error = entry.error {
                print("  conc \(entry.page) FAILED: \(error)")
            } else {
                print(String(
                    format: "  conc %@ total=%.1fms (decode=%.1f blit=%.1f vision=%.1f) boxes=%d",
                    entry.page,
                    entry.totalMs,
                    entry.decodeMs,
                    entry.blitMs,
                    entry.visionMs,
                    entry.boxCount
                ))
            }
        }

        let sequentialBoxCounts = Dictionary(
            uniqueKeysWithValues: sequentialResults.map { ($0.page, $0.boxes.count) }
        )
        let mismatchedPages = concurrentEntries
            .filter { entry in
                entry.error != nil || sequentialBoxCounts[entry.page] != entry.boxCount
            }
            .map { $0.page }
        let concurrentBenchmarkBase = makePhaseBenchmark(
            entries: concurrentEntries,
            wallMs: concurrentWallMs
        )
        let concurrentBenchmark = ConcurrentBenchmark(
            concurrency: options.concurrency,
            pages: concurrentBenchmarkBase.pages,
            totalMs: concurrentBenchmarkBase.totalMs,
            meanMs: concurrentBenchmarkBase.meanMs,
            medianMs: concurrentBenchmarkBase.medianMs,
            minMs: concurrentBenchmarkBase.minMs,
            maxMs: concurrentBenchmarkBase.maxMs,
            boxCountsMatchSequential: mismatchedPages.isEmpty,
            mismatchedPages: mismatchedPages
        )

        let memory = memorySnapshot()
        let benchmark = BenchmarkOutput(
            warmupRuns: options.warmupRuns,
            warmupPage: URL(fileURLWithPath: warmupPath).lastPathComponent,
            warmupMs: warmupMs,
            sequential: sequentialBenchmark,
            concurrent: concurrentBenchmark,
            memory: memory,
            memoryNote: "getrusage ru_maxrss and task_vm_info phys_footprint sampled at process end; external /usr/bin/time -l peak RSS recorded in docs"
        )

        let pageOutputs = sequentialResults.map { result in
            PageOutput(
                page: result.page,
                model: visionOCRModelName,
                width: result.pixelWidth,
                height: result.pixelHeight,
                inputWidth: result.inputWidth,
                inputHeight: result.inputHeight,
                usedThumbnail: result.usedThumbnail,
                orientation: result.orientation,
                pixelFormat: result.pixelFormat,
                iosurfaceBacked: result.iosurfaceBacked,
                decodeMs: result.decodeMs,
                blitMs: result.blitMs,
                visionMs: result.visionMs,
                elapsedMs: result.totalMs,
                boxes: result.boxes
            )
        }

        let output = SwiftResultsOutput(
            schema: "vision-ocr-spike-v1",
            source: "swift-vision-cvpixelbuffer",
            model: visionOCRModelName,
            inputDir: options.inputDir,
            pipeline: "ImageIO CGImageSource -> CGImage (thumbnail max side \(options.maxSide) when longest > maxSide) -> CGContext blit into CVPixelBufferCreate(IOSurface-backed, 32BGRA) -> VNImageRequestHandler(cvPixelBuffer:orientation:options:)",
            maxSide: options.maxSide,
            languages: options.languages,
            usesLanguageCorrection: options.usesLanguageCorrection,
            includeChars: options.includeChars,
            pages: pageOutputs,
            benchmark: benchmark
        )
        try writeJSON(output, to: options.output)

        print(String(
            format: "sequential: total=%.1fms mean=%.1fms median=%.1fms min=%.1fms max=%.1fms",
            sequentialBenchmark.totalMs,
            sequentialBenchmark.meanMs,
            sequentialBenchmark.medianMs,
            sequentialBenchmark.minMs,
            sequentialBenchmark.maxMs
        ))
        print(String(
            format: "concurrent(\(options.concurrency)): total=%.1fms mean=%.1fms median=%.1fms min=%.1fms max=%.1fms box_counts_match=%@",
            concurrentBenchmark.totalMs,
            concurrentBenchmark.meanMs,
            concurrentBenchmark.medianMs,
            concurrentBenchmark.minMs,
            concurrentBenchmark.maxMs,
            concurrentBenchmark.boxCountsMatchSequential ? "yes" : "no"
        ))
        print("memory: getrusage_maxrss=\(memory.getrusageMaxRSSBytes) bytes phys_footprint=\(memory.physFootprintBytes) bytes")
        print("wrote \(options.output)")
    }
}
