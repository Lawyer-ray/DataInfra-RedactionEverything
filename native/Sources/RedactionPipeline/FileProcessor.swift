import Foundation
import PDFKit
import RedactionCore
import RedactionDocIO
import RedactionOCR
import RedactionVision
import RedactionNER
import RedactionPDF

/// Shared native engines (loaded once): in-process NER (llama.cpp), OCR+HaS and
/// hybrid NER services, visual pipeline (Core ML + ORT + Apple Vision).
public final class NativeEngines: @unchecked Sendable {
    /// NOTE: intentionally NOT a static singleton — engines must be released
    /// before process exit (see shutdown()), otherwise llama.cpp's Metal device
    /// free runs during cxa_finalize after ggml's own static teardown (abort).

    public var nerModelPath: String = ""
    public var visionCompiledDir: String = "native/models/vision/compiled"
    public var visionPromptsPath: String = "native/models/vision/yoloworld_prompts.json"
    public var sealModelPath: String = ""

    private let loadLock = NSLock()
    private var engine: HaSNerEngine?
    public private(set) var ocrHas: OcrHasNerService?
    public private(set) var visual: VisualPipeline?

    public init() {
        resolvePaths()
    }

    /// Release llama.cpp/CoreML/ORT objects deterministically before process exit.
    public func shutdown() {
        loadLock.lock(); defer { loadLock.unlock() }
        visual = nil
        ocrHas = nil
        engine = nil
    }

    private func searchRoots() -> [URL] {
        var roots: [URL] = []
        let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        var u = cwd
        for _ in 0..<4 { roots.append(u); u = u.deletingLastPathComponent() }
        var exe = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath().deletingLastPathComponent()
        for _ in 0..<6 { roots.append(exe); exe = exe.deletingLastPathComponent() }
        roots.append(Bundle.main.bundleURL)
        if let res = Bundle.main.resourceURL { roots.append(res) }
        return roots
    }

    private func resolvePaths() {
        let env = ProcessInfo.processInfo.environment
        var ner: [String] = [env["REDACTION_NER_MODEL"] ?? ""]
        var seal: [String] = [env["REDACTION_SEAL_MODEL"] ?? ""]
        var visDir: [String] = [env["REDACTION_VISION_MODELS"] ?? ""]
        if let p = ModelStore.shared.existingPath(for: ModelCatalog.hasNER) { ner.append(p.path) }
        if let p = ModelStore.shared.existingPath(for: ModelCatalog.docLayout),
           ModelStore.shared.isPresent(ModelCatalog.docLayoutData) { seal.append(p.path) }
        if let res = Bundle.main.resourceURL {
            ner.append(res.appendingPathComponent("models/has/has_4.0_0.6B.Q8_0.gguf").path)
            ner.append(res.appendingPathComponent("models/has/" + ModelCatalog.hasNER.fileName).path)
            seal.append(res.appendingPathComponent("models/vision/pp_doclayoutv3/PP-DocLayoutV3.onnx").path)
            visDir.append(res.appendingPathComponent("models/vision/compiled").path)
        }
        for root in searchRoots() {
            ner.append(root.appendingPathComponent("backend/models/has/has_4.0_0.6B.Q8_0.gguf").path)
            ner.append(root.appendingPathComponent("backend/models/has/" + ModelCatalog.hasNER.fileName).path)
            seal.append(root.appendingPathComponent("backend/models/vision/pp_doclayoutv3/PP-DocLayoutV3.onnx").path)
            visDir.append(root.appendingPathComponent("native/models/vision/compiled").path)
        }
        nerModelPath = ner.filter { !$0.isEmpty }.first { FileManager.default.fileExists(atPath: $0) } ?? ""
        sealModelPath = seal.first {
            !$0.isEmpty && FileManager.default.fileExists(atPath: $0) &&
                FileManager.default.fileExists(atPath: $0 + ".data")
        } ?? ""
        if let d = visDir.first(where: { !$0.isEmpty && FileManager.default.fileExists(atPath: $0) }) {
            visionCompiledDir = d
            visionPromptsPath = (d as NSString).deletingLastPathComponent + "/yoloworld_prompts.json"
        }
    }

    @discardableResult
    public func ensureLoaded() -> Bool {
        loadLock.lock(); defer { loadLock.unlock() }
        if engine != nil { return true }
        // Keep a single 8192-token sequence. Mixing simultaneous requests in
        // the same Metal decode batch changed entity recall on scanned pages.
        guard !nerModelPath.isEmpty, let e = try? HaSNerEngine(modelPath: nerModelPath) else {
            return false
        }
        engine = e
        ocrHas = OcrHasNerService(engine: e)
        return true
    }

    /// Error state belongs to one document, while the Metal model is shared.
    public var hybrid: HybridNERService? {
        loadLock.withLock { engine.map { HybridNERService(engine: $0) } }
    }

    /// Text-only sessions do not need any Core ML / ONNX allocations.
    public func loadVisual() -> VisualPipeline {
        loadLock.lock(); defer { loadLock.unlock() }
        if let visual { return visual }
        let pipeline = VisualPipeline(
            config: VisualPipeline.Config(),
            orientationModel: visionCompiledDir + "/doc_orientation_fp16.mlmodelc",
            signatureModel: visionCompiledDir + "/signature_yolo11n_1024_nms.mlmodelc",
            yoloworldModel: visionCompiledDir + "/yoloworld_v2_640_40p_nms.mlmodelc",
            yoloworldPrompts: visionPromptsPath,
            docLayoutModel: sealModelPath.isEmpty ? nil : sealModelPath)
        visual = pipeline
        return pipeline
    }
}

public struct Inspection: Sendable {
    public var kind: String
    public var content: String
    public var pageCount: Int
    public var entities: [Entity]
    public var regions: [SensitiveRegion]
    public typealias Size = (width: Int, height: Int)
    public var pageSize: Size
    public var pageSizes: [Int: Size]
    public init(kind: String, content: String, pageCount: Int, entities: [Entity],
                regions: [SensitiveRegion], pageSize: Size, pageSizes: [Int: Size] = [:]) {
        self.kind = kind; self.content = content; self.pageCount = pageCount
        self.entities = entities; self.regions = regions; self.pageSize = pageSize
        self.pageSizes = pageSizes
    }

    /// Review and export must apply the same bid exemptions.
    public static func effectiveEntities(_ source: [Entity], config: RedactionConfig,
                                         selectedEntityIDs: Set<String>? = nil) -> [Entity] {
        var result = source
        if let ids = selectedEntityIDs {
            for i in result.indices { result[i].selected = ids.contains(result[i].id) }
        }
        if config.bidMode && !config.bidKeepNames.isEmpty {
            BidMode.exemptEntities(&result, keepNames: config.bidKeepNames)
        }
        return result
    }

    private struct Match: Hashable { let page: Int; let type, text: String }

    /// An OCR prediction without a corresponding image rectangle cannot be masked.
    public var unlocatedEntityIDs: Set<String> {
        guard kind == "image" || kind == "pdf_scanned" else { return [] }
        let ids = Set(regions.compactMap(\.entityID))
        let matches = Set(regions.filter { $0.entityID == nil }.map {
            Match(page: $0.page, type: $0.entityType, text: $0.text)
        })
        return Set(entities.compactMap { entity in
            if ids.contains(entity.id) || matches.contains(Match(page: entity.page, type: entity.type, text: entity.text)) {
                return nil
            }
            return entity.id
        })
    }

    /// Visual detections with the same label can be selected independently.
    /// Repeated OCR matches of the same value are grouped per page.
    public static func selectedRegions(_ regions: [SensitiveRegion], for entities: [Entity]) -> [SensitiveRegion] {
        var ids = Set<String>(), matches = Set<Match>()
        for e in entities where e.selected {
            ids.insert(e.id)
            matches.insert(Match(page: e.page, type: e.type, text: e.text))
        }
        return regions.filter { region in
            if let id = region.entityID { return ids.contains(id) }
            return matches.contains(Match(page: region.page, type: region.entityType, text: region.text))
        }
    }
}

public struct InspectOptions: Sendable {
    public var corefEnabled: Bool = true
    public var enableVisual: Bool = true
    public init(corefEnabled: Bool = true, enableVisual: Bool = true) {
        self.corefEnabled = corefEnabled; self.enableVisual = enableVisual
    }
}

public struct RedactionOutcome: Sendable {
    public var outputData: Data
    public var outputName: String
    public var entityMap: [String: String]
    public var redactedCount: Int
    public var redactedText: String?
    /// 1-based source page for each output page, including bid-mode omissions.
    public var sourcePages: [Int] = []
}

public enum FileProcessor {
    public static func detectKind(name: String, data: Data) -> String {
        var pages = [String]()
        return detectKind(name: name, data: data, pages: &pages)
    }

    private static func detectKind(name: String, data: Data, pages: inout [String]) -> String {
        let ext = (name as NSString).pathExtension.lowercased()
        switch ext {
        case "txt", "md", "csv", "json", "xml", "html": return "txt"
        case "docx": return "docx"
        case "png", "jpg", "jpeg", "tif", "tiff", "bmp", "heic", "webp": return "image"
        case "pdf":
            guard let pdf = PDFDocument(data: data), pdf.pageCount > 0 else { return "pdf_scanned" }
            var total = 0
            for i in 0..<pdf.pageCount {
                let text = autoreleasepool { pdf.page(at: i)?.string ?? "" }
                pages.append(text)
                total += text.trimmingCharacters(in: .whitespacesAndNewlines).count
            }
            return Double(total) / Double(pdf.pageCount) < 60 ? "pdf_scanned" : "pdf_text"
        default: return "txt"
        }
    }

    /// Inspect a file (parse + recognize) using native engines.
    public static func inspect(path: String, engines: NativeEngines,
                               options: InspectOptions = InspectOptions()) async throws -> Inspection {
        let url = URL(fileURLWithPath: path)
        return try await inspect(name: url.lastPathComponent, data: Data(contentsOf: url),
                                 engines: engines, options: options)
    }

    public static func inspect(name: String, data: Data, engines: NativeEngines,
                               options: InspectOptions = InspectOptions(),
                               progress: (@Sendable (Int, Int) async -> Void)? = nil) async throws -> Inspection {
        try Task.checkCancellation()
        var pages = [String]()
        let kind = detectKind(name: name, data: data, pages: &pages)
        try Task.checkCancellation()
        guard engines.ensureLoaded(), let hybrid = engines.hybrid, let ocrHas = engines.ocrHas else {
            throw NSError(domain: "FileProcessor", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "NER model unavailable (\(engines.nerModelPath))"])
        }
        switch kind {
        case "txt", "docx", "pdf_text":
            var content = ""
            var pageCount = 1
            if kind == "docx" {
                content = try DocxDocument(data: data).extractText()
            } else if kind == "pdf_text" {
                content = pages.joined(separator: "\n\n")
                pageCount = pages.count
            } else {
                content = TXTRedactor.decodeText(data)
            }
            var etypes = HybridNERService.defaultEntityTypes()
            if !options.corefEnabled { for i in etypes.indices { etypes[i].corefEnabled = false } }
            var entities = await hybrid.extract(text: content, entityTypes: etypes)
            try Task.checkCancellation()
            // HybridNERService swallows chunk failures (degradation); if every chunk failed we
            // have no signal — fail closed when a non-trivial text produced zero entities AND
            // the engine reported an error.
            if entities.isEmpty, let err = hybrid.lastError {
                throw NSError(domain: "FileProcessor", code: 7,
                              userInfo: [NSLocalizedDescriptionKey: "NER failed: \(err)"])
            }
            // Deterministic identity rule layer (D-010): validated ID/Luhn bank card/mobile/
            // email/credit-code superset so identity misses are impossible even when the
            // LLM output varies. New-only: skip spans already covered by an NER entity.
            let ruleHits = RuleEngine.extract(content)
            let existing = entities.map { ($0.start, $0.end) }
            for h in ruleHits where !existing.contains(where: { h.start < $0.1 && $0.0 < h.end }) {
                entities.append(Entity(id: "rule_\(entities.count)", text: h.text, type: h.type,
                                       start: h.start, end: h.end, page: 1, confidence: 0.96,
                                       source: .rule, selected: true))
            }
            entities.sort { $0.start < $1.start }
            return Inspection(kind: kind, content: content, pageCount: pageCount,
                              entities: entities, regions: [], pageSize: (0, 0))
        case "image", "pdf_scanned":
            // Multi-page: scan/photo pages all go through OCR → OCR+HaS NER → match, and the
            // visual pipeline (seal/signature/...) runs per page. Visual detections become
            // first-class selectable entities (type=slug, text=公章/签字) so the review UI and
            // redaction filter treat them like any other entity.
            let pageCount = kind == "image" ? 1 : try pdfiumPageCount(data: data)
            guard pageCount > 0 else { throw PDFiumError.io("Empty PDF") }
            let visual = options.enableVisual ? engines.loadVisual() : nil
            let memoryGB = ProcessInfo.processInfo.physicalMemory >> 30
            let limit = min(pageCount, memoryGB < 12 ? 1 : (memoryGB < 32 ? 2 : 3))
            let results = try await withThrowingTaskGroup(of: ScanPage.self) { group in
                var completed = [ScanPage]()
                func schedule(_ index: Int) {
                    group.addTask {
                        try await scanPage(index, kind: kind, data: data, ocrHas: ocrHas, visual: visual)
                    }
                }
                for index in 0..<limit { schedule(index) }
                while let result = try await group.next() {
                    try Task.checkCancellation()
                    completed.append(result)
                    if let progress { await progress(completed.count, pageCount) }
                    let next = completed.count + limit - 1
                    if next < pageCount { schedule(next) }
                }
                return completed.sorted { $0.index < $1.index }
            }
            var entities = results.flatMap(\.entities)
            var renumber = 0
            for i in entities.indices where entities[i].source != .visual {
                entities[i].id = "e\(renumber)"; renumber += 1
            }
            let sizes = Dictionary(uniqueKeysWithValues: results.map { ($0.index + 1, ($0.width, $0.height)) })
            return Inspection(kind: kind, content: "", pageCount: pageCount, entities: entities,
                              regions: results.flatMap(\.regions), pageSize: sizes[1] ?? (0, 0), pageSizes: sizes)
        default:
            throw NSError(domain: "FileProcessor", code: 2,
                          userInfo: [NSLocalizedDescriptionKey: "unsupported kind \(kind)"])
        }
    }

    private struct ScanPage: Sendable {
        let index, width, height: Int
        let entities: [Entity]
        let regions: [SensitiveRegion]
    }

    private static func scanPage(_ p: Int, kind: String, data: Data, ocrHas: OcrHasNerService,
                                 visual: VisualPipeline?) async throws -> ScanPage {
        try Task.checkCancellation()
        var allEntities: [Entity] = []
        var ocrBoxes: [OCRBox] = []
        var ocrCfg = OCRConfig()
        ocrCfg.includeChars = true
        var w = 0, h = 0
        var rgbaForVisual: [UInt8]? = nil
        if kind == "image" {
            let r = try VisionOCR.recognizeImageCG(data: data, config: ocrCfg)
            ocrBoxes = r.boxes
            guard let dims = ImageRedaction.decodeRGBA(data: data) else {
                throw PDFiumError.io("Image decode failed")
            }
            w = dims.width; h = dims.height
            rgbaForVisual = visual == nil ? nil : dims.pixels
        } else {
            let bmp = try pdfiumRenderPage(data: data, pageIndex: p, dpi: 150)
            guard let cg = cgImageFromBGRA(bmp) else {
                throw PDFiumError.io("Cannot decode page \(p + 1)")
            }
            ocrBoxes = try autoreleasepool { try VisionOCR.recognize(cgImage: cg, config: ocrCfg).boxes }
            w = bmp.width; h = bmp.height
            rgbaForVisual = visual != nil ? NativeVisualRGBA.fromBGRA(bmp) : nil
        }
        try Task.checkCancellation()
        let ents: [(type: String, text: String)]
        do {
            ents = try await ocrHas.analyzeChecked(blockTexts: ocrBoxes.map(\.text))
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw NSError(domain: "FileProcessor", code: 6, userInfo: [
                NSLocalizedDescriptionKey: "OCR NER failed on page \(p + 1): \(error.localizedDescription)"
            ])
        }
        try Task.checkCancellation()
        let blocks = OCRGeometry.blocks(from: ocrBoxes, pageWidth: w, pageHeight: h)
        var matched = OCRGeometry.matchEntitiesToOCR(blocks: blocks, entities: ents.map { ($0.type, $0.text) })
        for i in matched.indices { matched[i].page = p + 1 }
        // Visual detections for this page.
        if let vp = visual, let rgba = rgbaForVisual, w > 0 {
            let boxes = autoreleasepool { vp.detect(pixels: rgba, width: w, height: h,
                                  categories: ["official_seal", "signature"]) }
            for (bi, b) in boxes.enumerated() {
                let left = Int(b.x * Double(w)), top = Int(b.y * Double(h))
                let rw = Int(b.width * Double(w)), rh = Int(b.height * Double(h))
                let exists = matched.contains { $0.entityType == b.category && abs($0.left - left) <= 4 && abs($0.top - top) <= 4 }
                if exists { continue }
                let label = b.category == "official_seal" ? "公章" : (b.category == "signature" ? "签字" : b.category)
                matched.append(SensitiveRegion(text: label, entityType: b.category, left: left, top: top,
                                               width: rw, height: rh, confidence: b.confidence,
                                               source: "visual_features", page: p + 1))
                let visualID = "vis_\(p + 1)_\(bi)"
                matched[matched.count - 1].entityID = visualID
                allEntities.append(Entity(id: visualID, text: label, type: b.category,
                                          start: 0, end: 0, page: p + 1,
                                          confidence: b.confidence, source: .visual, selected: true))
            }
        }
        // Amount narrowing and label aliases can predict the same value twice.
        // One review row controls every occurrence of that value on this page.
        var seen = [String: Set<String>]()
        let unique = ents.filter { seen[$0.type, default: []].insert($0.text).inserted }
        let pageEntities = unique.enumerated().map { i, e in
            Entity(id: "e\(p + 1)_\(i)", text: e.text, type: e.type, start: 0, end: 0,
                   page: p + 1, confidence: 1.0, source: .has, selected: true)
        }
        allEntities.append(contentsOf: pageEntities)
        return ScanPage(index: p, width: w, height: h, entities: allEntities, regions: matched)
    }

    /// Redact a file using selected entities/regions.
    public static func redact(path: String, inspection: Inspection,
                              config: RedactionConfig,
                              selectedEntityIDs: Set<String>? = nil) throws -> RedactionOutcome {
        let url = URL(fileURLWithPath: path)
        return try redact(name: url.lastPathComponent, data: Data(contentsOf: url), inspection: inspection,
                          config: config, selectedEntityIDs: selectedEntityIDs)
    }

    public static func redact(name: String, data: Data, inspection: Inspection, config: RedactionConfig,
                              selectedEntityIDs: Set<String>? = nil) throws -> RedactionOutcome {
        try Task.checkCancellation()
        guard inspection.pageCount > 0 else { throw PDFiumError.io("No pages to redact") }
        let entities = Inspection.effectiveEntities(inspection.entities, config: config,
                                                     selectedEntityIDs: selectedEntityIDs)
        let selectedRegions = Inspection.selectedRegions(inspection.regions, for: entities)
        switch inspection.kind {
        case "txt":
            let r = TXTRedactor.redact(text: inspection.content, entities: entities, config: config)
            return RedactionOutcome(outputData: Data(r.content.utf8),
                                    outputName: "redacted_" + name,
                                    entityMap: r.entityMap, redactedCount: r.redactedCount,
                                    redactedText: r.content)
        case "docx":
            let doc = try DocxDocument(data: data)
            let (out, count, map) = try doc.redacting(entities: entities, config: config)
            let redactedText = try? DocxDocument(data: out).extractText()
            return RedactionOutcome(outputData: out, outputName: "redacted_" + name,
                                    entityMap: map, redactedCount: count, redactedText: redactedText)
        case "pdf_text":
            let ctx = RedactionContext(mode: config.replacementMode)
            var targets: [PDFRedactionTarget] = []
            var seen = Set<String>()
            for e in entities where e.selected && seen.insert(e.text).inserted {
                targets.append(PDFRedactionTarget(text: e.text, replacement: ctx.getReplacement(e)))
            }
            let rep = try PDFContentRedactor.redact(data: data, targets: targets, watermarkText: config.watermarkText)
            let text = (try? pdfiumExtractPages(data: rep.output).joined(separator: "\n\n")) ?? ""
            return RedactionOutcome(outputData: rep.output,
                                    outputName: "redacted_" + name,
                                    entityMap: ctx.entityMap,
                                    redactedCount: rep.totalReplaced + rep.totalRemoved,
                                    redactedText: text)
        case "image":
            guard var decoded = ImageRedaction.decodeRGBA(data: data) else {
                throw NSError(domain: "FileProcessor", code: 3, userInfo: [NSLocalizedDescriptionKey: "image decode failed"])
            }
            let W = Double(max(1, decoded.width)), H = Double(max(1, decoded.height))
            let boxes = selectedRegions.map { r in
                (Double(r.left) / W, Double(r.top) / H, Double(r.width) / W, Double(r.height) / H)
            }
            ImageRedaction.applyBoxes(pixels: &decoded.pixels, width: decoded.width, height: decoded.height,
                                      boxes: boxes,
                                      options: ImageRedactionOptions(method: ImageRedactionMethod(rawValue: config.imageRedactionMethod ?? "mosaic") ?? .mosaic,
                                                                     strength: config.imageRedactionStrength, fillColor: config.imageFillColor))
            if let wm = config.watermarkText, !wm.trimmingCharacters(in: .whitespaces).isEmpty {
                Watermark.apply(to: &decoded.pixels, width: decoded.width, height: decoded.height, text: wm)
            }
            guard let out = ImageRedaction.encodeRGBA(decoded.pixels, width: decoded.width, height: decoded.height, type: .png) else {
                throw NSError(domain: "FileProcessor", code: 4, userInfo: [NSLocalizedDescriptionKey: "image encode failed"])
            }
            let ctx = RedactionContext(mode: config.replacementMode)
            var map: [String: String] = [:]
            for e in entities where e.selected { map[e.text] = ctx.getReplacement(e) }
            let outputName = "redacted_" + (name as NSString).deletingPathExtension + ".png"
            return RedactionOutcome(outputData: out, outputName: outputName,
                                    entityMap: map, redactedCount: boxes.count, redactedText: nil)
        case "pdf_scanned":
            var byPage: [Int: [(x: Double, y: Double, width: Double, height: Double)]] = [:]
            for r in selectedRegions {
                guard let size = inspection.pageSizes[r.page] ?? (r.page == 1 ? inspection.pageSize : nil),
                      size.width > 0, size.height > 0, (1...inspection.pageCount).contains(r.page) else {
                    throw PDFiumError.redaction("Missing geometry for page \(r.page)")
                }
                let W = Double(size.width), H = Double(size.height)
                byPage[r.page, default: []].append((Double(r.left) / W, Double(r.top) / H,
                                                     Double(r.width) / W, Double(r.height) / H))
            }
            let pageBoxes = byPage.map { PDFRasterRedactor.PageBoxes(page: $0.key, boxes: $0.value) }
            var deletePages: Set<Int> = []
            if config.bidMode {
                let pdfDoc = PDFDocument(data: data)
                var texts: [Int: String] = [:]
                if let pdfDoc {
                    for i in 0..<pdfDoc.pageCount { texts[i + 1] = pdfDoc.page(at: i)?.string ?? "" }
                }
                deletePages = Set(BidMode.deletedPages(pageTexts: texts, pageCount: inspection.pageCount))
            }
            let res = try PDFRasterRedactor.redact(data: data, boxesByPage: pageBoxes,
                                                   options: ImageRedactionOptions(method: ImageRedactionMethod(rawValue: config.imageRedactionMethod ?? "mosaic") ?? .mosaic,
                                                                                  strength: config.imageRedactionStrength, fillColor: config.imageFillColor),
                                                   watermarkText: config.watermarkText,
                                                   deletePages: deletePages)
            let ctx = RedactionContext(mode: config.replacementMode)
            var map: [String: String] = [:]
            for e in entities where e.selected { map[e.text] = ctx.getReplacement(e) }
            let sourcePages = (1...inspection.pageCount).filter { !deletePages.contains($0) }
            return RedactionOutcome(outputData: res.output, outputName: "redacted_" + name,
                                    entityMap: map, redactedCount: selectedRegions.filter { !deletePages.contains($0.page) }.count,
                                    redactedText: nil, sourcePages: sourcePages)
        default:
            throw NSError(domain: "FileProcessor", code: 5, userInfo: [NSLocalizedDescriptionKey: "unsupported kind"])
        }
    }

    public static func cgImageFromBGRA(_ bmp: RenderedBitmap) -> CGImage? {
        let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let info = CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue)
        guard let provider = CGDataProvider(data: bmp.bgra as CFData) else { return nil }
        return CGImage(width: bmp.width, height: bmp.height, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: bmp.bytesPerRow, space: cs, bitmapInfo: info, provider: provider,
                       decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}

public enum NativeVisualRGBA {
    public static func fromBGRA(_ bmp: RenderedBitmap) -> [UInt8] {
        let w = bmp.width, h = bmp.height, stride = bmp.bytesPerRow
        var out = [UInt8](repeating: 0, count: w * h * 4)
        bmp.bgra.withUnsafeBytes { buf in
            guard let base = buf.bindMemory(to: UInt8.self).baseAddress else { return }
            for y in 0..<h {
                let row = base + y * stride
                let dst = y * w * 4
                for x in 0..<w {
                    let b = row[x * 4], g = row[x * 4 + 1], r = row[x * 4 + 2]
                    out[dst + x * 4] = r
                    out[dst + x * 4 + 1] = g
                    out[dst + x * 4 + 2] = b
                    out[dst + x * 4 + 3] = 255
                }
            }
        }
        return out
    }
}
