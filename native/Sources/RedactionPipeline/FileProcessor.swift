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

    private var loaded = false
    private var engine: HaSNerEngine?
    public private(set) var hybrid: HybridNERService?
    public private(set) var ocrHas: OcrHasNerService?
    public private(set) var visual: VisualPipeline?

    public init() {
        resolvePaths()
    }

    /// Release llama.cpp/CoreML/ORT objects deterministically before process exit.
    public func shutdown() {
        visual = nil
        ocrHas = nil
        hybrid = nil
        engine = nil
        loaded = false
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
        if let p = ModelStore.shared.existingPath(for: ModelCatalog.docLayout) { seal.append(p.path) }
        if let res = Bundle.main.resourceURL {
            ner.append(res.appendingPathComponent("models/has/has_4.0_0.6B.Q8_0.gguf").path)
            seal.append(res.appendingPathComponent("models/vision/pp_doclayoutv3/PP-DocLayoutV3.onnx").path)
            visDir.append(res.appendingPathComponent("models/vision/compiled").path)
        }
        if let res = Bundle.main.resourceURL {
            visDir.append(res.appendingPathComponent("models/vision/compiled").path)
        }
        for root in searchRoots() {
            ner.append(root.appendingPathComponent("backend/models/has/has_4.0_0.6B.Q8_0.gguf").path)
            seal.append(root.appendingPathComponent("backend/models/vision/pp_doclayoutv3/PP-DocLayoutV3.onnx").path)
            visDir.append(root.appendingPathComponent("native/models/vision/compiled").path)
        }
        nerModelPath = ner.filter { !$0.isEmpty }.first { FileManager.default.fileExists(atPath: $0) } ?? ""
        sealModelPath = seal.filter { !$0.isEmpty }.first { FileManager.default.fileExists(atPath: $0) } ?? ""
        if let d = visDir.filter { !$0.isEmpty }.first(where: { FileManager.default.fileExists(atPath: $0 + "/doc_orientation_fp16.mlmodelc") }) {
            visionCompiledDir = d
            visionPromptsPath = (d as NSString).deletingLastPathComponent + "/yoloworld_prompts.json"
        }
    }

    @discardableResult
    public func ensureLoaded() -> Bool {
        if loaded { return engine != nil }
        loaded = true
        guard !nerModelPath.isEmpty, let e = try? HaSNerEngine(modelPath: nerModelPath) else {
            return false
        }
        engine = e
        hybrid = HybridNERService(engine: e)
        ocrHas = OcrHasNerService(engine: e)
        visual = VisualPipeline(
            config: VisualPipeline.Config(),
            orientationModel: visionCompiledDir + "/doc_orientation_fp16.mlmodelc",
            signatureModel: visionCompiledDir + "/signature_yolo11n_1024_nms.mlmodelc",
            yoloworldModel: visionCompiledDir + "/yoloworld_v2_640_40p_nms.mlmodelc",
            yoloworldPrompts: visionPromptsPath,
            docLayoutModel: sealModelPath.isEmpty ? nil : sealModelPath)
        return true
    }
}

public struct Inspection: Sendable {
    public var kind: String
    public var content: String
    public var pageCount: Int
    public var entities: [Entity]
    public var regions: [SensitiveRegion]
    public var pageSize: (width: Int, height: Int)
    public init(kind: String, content: String, pageCount: Int, entities: [Entity],
                regions: [SensitiveRegion], pageSize: (width: Int, height: Int)) {
        self.kind = kind; self.content = content; self.pageCount = pageCount
        self.entities = entities; self.regions = regions; self.pageSize = pageSize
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
}

public enum FileProcessor {
    public static func detectKind(name: String, data: Data) -> String {
        let ext = (name as NSString).pathExtension.lowercased()
        switch ext {
        case "txt", "md", "csv", "json", "xml", "html": return "txt"
        case "docx": return "docx"
        case "png", "jpg", "jpeg", "tif", "tiff", "bmp", "heic", "webp": return "image"
        case "pdf":
            guard let pdf = PDFDocument(data: data), pdf.pageCount > 0 else { return "pdf_scanned" }
            var total = 0
            for i in 0..<pdf.pageCount {
                total += (pdf.page(at: i)?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).count
            }
            return Double(total) / Double(pdf.pageCount) < 60 ? "pdf_scanned" : "pdf_text"
        default: return "txt"
        }
    }

    /// Inspect a file (parse + recognize) using native engines.
    public static func inspect(path: String, engines: NativeEngines,
                               options: InspectOptions = InspectOptions()) async throws -> Inspection {
        let url = URL(fileURLWithPath: path)
        let data = try Data(contentsOf: url)
        let kind = detectKind(name: url.lastPathComponent, data: data)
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
            } else if kind == "pdf_text", let pdf = PDFDocument(data: data) {
                content = (0..<pdf.pageCount).map { pdf.page(at: $0)?.string ?? "" }.joined(separator: "\n\n")
                pageCount = pdf.pageCount
            } else {
                content = TXTRedactor.decodeText(data)
            }
            var etypes = HybridNERService.defaultEntityTypes()
            if !options.corefEnabled { for i in etypes.indices { etypes[i].corefEnabled = false } }
            var entities = await hybrid.extract(text: content, entityTypes: etypes)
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
            let pageCount: Int = kind == "image" ? 1 : max(1, PDFDocument(data: data)?.pageCount ?? 1)
            var allEntities: [Entity] = []
            var allRegions: [SensitiveRegion] = []
            var pageW = 0, pageH = 0
            let ocrCfg: OCRConfig = { var c = OCRConfig(); c.includeChars = true; return c }()
            for p in 0..<pageCount {
                var ocrBoxes: [OCRBox] = []
                var w = 0, h = 0
                var rgbaForVisual: [UInt8]? = nil
                if kind == "image" {
                    let r = try VisionOCR.recognizeImageCG(data: data, config: ocrCfg)
                    ocrBoxes = r.boxes
                    let dims = ImageRedaction.decodeRGBA(data: data)
                    w = dims?.width ?? 1; h = dims?.height ?? 1
                    rgbaForVisual = dims?.pixels
                } else {
                    let bmp = try pdfiumRenderPage(data: data, pageIndex: p, dpi: 150)
                    if let cg = cgImageFromBGRA(bmp) {
                        let r = try VisionOCR.recognize(cgImage: cg, config: ocrCfg)
                        ocrBoxes = r.boxes
                    }
                    w = bmp.width; h = bmp.height
                    rgbaForVisual = options.enableVisual ? NativeVisualRGBA.fromBGRA(bmp) : nil
                }
                if pageW == 0 { pageW = w; pageH = h }
                let ents = await ocrHas.analyze(blockTexts: ocrBoxes.map { $0.text })
                if let err = ocrHas.lastError {
                    throw NSError(domain: "FileProcessor", code: 6,
                                  userInfo: [NSLocalizedDescriptionKey: "OCR NER failed on page \(p + 1): \(err)"])
                }
                let blocks = OCRGeometry.blocks(from: ocrBoxes, pageWidth: w, pageHeight: h)
                var matched = OCRGeometry.matchEntitiesToOCR(blocks: blocks, entities: ents.map { ($0.type, $0.text) })
                for i in matched.indices { matched[i].page = p + 1 }
                // Visual detections for this page.
                if options.enableVisual, let vp = engines.visual, let rgba = rgbaForVisual, w > 0 {
                    let boxes = vp.detect(pixels: rgba, width: w, height: h,
                                          categories: ["official_seal", "signature"])
                    for (bi, b) in boxes.enumerated() {
                        let left = Int(b.x * Double(w)), top = Int(b.y * Double(h))
                        let rw = Int(b.width * Double(w)), rh = Int(b.height * Double(h))
                        let exists = matched.contains { $0.entityType == b.category && abs($0.left - left) <= 4 && abs($0.top - top) <= 4 }
                        if exists { continue }
                        let label = b.category == "official_seal" ? "公章" : (b.category == "signature" ? "签字" : b.category)
                        matched.append(SensitiveRegion(text: label, entityType: b.category, left: left, top: top,
                                                       width: rw, height: rh, confidence: b.confidence,
                                                       source: "visual_features", page: p + 1))
                        allEntities.append(Entity(id: "vis_\(p + 1)_\(bi)", text: label, type: b.category,
                                                  start: 0, end: 0, page: p + 1,
                                                  confidence: b.confidence, source: .visual, selected: true))
                    }
                }
                let pageEntities = ents.enumerated().map { i, e in
                    Entity(id: "e\(p + 1)_\(i)", text: e.text, type: e.type, start: 0, end: 0,
                           page: p + 1, confidence: 1.0, source: .has, selected: true)
                }
                // de-dupe OCR entities across pages (same type+text on multiple pages is kept once
                // per page; ids stay unique) — append per page.
                allEntities.append(contentsOf: pageEntities)
                allRegions.append(contentsOf: matched)
            }
            // Stable id renumber for OCR entities while keeping visual ids.
            var renumber = 0
            for i in allEntities.indices where allEntities[i].source != .visual {
                allEntities[i].id = "e\(renumber)"; renumber += 1
            }
            return Inspection(kind: kind, content: "", pageCount: pageCount,
                              entities: allEntities, regions: allRegions, pageSize: (pageW, pageH))
        default:
            throw NSError(domain: "FileProcessor", code: 2,
                          userInfo: [NSLocalizedDescriptionKey: "unsupported kind \(kind)"])
        }
    }

    /// Redact a file using selected entities/regions.
    public static func redact(path: String, inspection: Inspection,
                              config: RedactionConfig,
                              selectedEntityIDs: Set<String>? = nil) throws -> RedactionOutcome {
        let url = URL(fileURLWithPath: path)
        let data = try Data(contentsOf: url)
        var entities = inspection.entities.map { e -> Entity in
            var c = e
            if let sel = selectedEntityIDs { c.selected = sel.contains(e.id) }
            return c
        }
        if config.bidMode && !config.bidKeepNames.isEmpty {
            BidMode.exemptEntities(&entities, keepNames: config.bidKeepNames)
        }
        let selectedRegions = inspection.regions.filter { r in
            entities.contains { $0.selected && $0.type == r.entityType && $0.text == r.text && $0.page == r.page }
        }
        switch inspection.kind {
        case "txt":
            let r = TXTRedactor.redact(text: inspection.content, entities: entities, config: config)
            return RedactionOutcome(outputData: Data(r.content.utf8),
                                    outputName: "redacted_" + url.lastPathComponent,
                                    entityMap: r.entityMap, redactedCount: r.redactedCount,
                                    redactedText: r.content)
        case "docx":
            let doc = try DocxDocument(data: data)
            let (out, count, map) = try doc.redacting(entities: entities, config: config)
            let redactedText = try? DocxDocument(data: out).extractText()
            return RedactionOutcome(outputData: out, outputName: "redacted_" + url.lastPathComponent,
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
                                    outputName: "redacted_" + url.lastPathComponent,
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
                                                                     strength: config.imageRedactionStrength))
            if let wm = config.watermarkText, !wm.trimmingCharacters(in: .whitespaces).isEmpty {
                Watermark.apply(to: &decoded.pixels, width: decoded.width, height: decoded.height, text: wm)
            }
            guard let out = ImageRedaction.encodeRGBA(decoded.pixels, width: decoded.width, height: decoded.height, type: .png) else {
                throw NSError(domain: "FileProcessor", code: 4, userInfo: [NSLocalizedDescriptionKey: "image encode failed"])
            }
            let ctx = RedactionContext(mode: config.replacementMode)
            var map: [String: String] = [:]
            for e in entities where e.selected { map[e.text] = ctx.getReplacement(e) }
            return RedactionOutcome(outputData: out, outputName: "redacted_" + url.lastPathComponent,
                                    entityMap: map, redactedCount: boxes.count, redactedText: nil)
        case "pdf_scanned":
            let W = Double(max(1, inspection.pageSize.width)), H = Double(max(1, inspection.pageSize.height))
            var byPage: [Int: [(x: Double, y: Double, width: Double, height: Double)]] = [:]
            for r in selectedRegions {
                byPage[ r.page, default: []].append((Double(r.left) / W, Double(r.top) / H,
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
                                                                                  strength: config.imageRedactionStrength),
                                                   watermarkText: config.watermarkText,
                                                   deletePages: deletePages)
            let ctx = RedactionContext(mode: config.replacementMode)
            var map: [String: String] = [:]
            for e in entities where e.selected { map[e.text] = ctx.getReplacement(e) }
            return RedactionOutcome(outputData: res.output, outputName: "redacted_" + url.lastPathComponent,
                                    entityMap: map, redactedCount: selectedRegions.count, redactedText: nil)
        default:
            throw NSError(domain: "FileProcessor", code: 5, userInfo: [NSLocalizedDescriptionKey: "unsupported kind"])
        }
    }

    static func cgImageFromBGRA(_ bmp: RenderedBitmap) -> CGImage? {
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
