import Foundation
import CryptoKit
import PDFKit
import RedactionCore
import RedactionDocIO
import RedactionOCR
import RedactionNER
import RedactionPDF
import RedactionVision
import ImageIO
import Vision

// redactctl — dev CLI for the native core (M1 vertical slice).
// Subcommands:
//   parse   <file>                  Print JSON ParseResult
//   golden  <file> --out <json>     Emit oracle-v1 GoldenArtifact (rules-only until Phase 4 adds LLM)
//   redact  <file> --out <file> --mode smart|mask|structured|custom
//   rules   <text>                  Print rule hits

func sha256Hex(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
}

func detectKind(fileName: String, data: Data) -> String {
    let ext = (fileName as NSString).pathExtension.lowercased()
    switch ext {
    case "txt", "md", "html", "rtf", "csv", "json", "xml": return "txt"
    case "docx": return "docx"
    case "png", "jpg", "jpeg", "tif", "tiff", "bmp", "heic", "webp": return "image"
    case "pdf":
        // text density heuristic matching oracle FileParser: avg chars/page < 60 => scanned
        guard let doc = PDFDocument(data: data), doc.pageCount > 0 else { return "pdf_scanned" }
        var total = 0
        for i in 0..<doc.pageCount {
            total += (doc.page(at: i)?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).count
        }
        let avg = Double(total) / Double(doc.pageCount)
        return avg < 60 ? "pdf_scanned" : "pdf_text"
    default:
        // magic bytes
        if data.starts(with: [0x25, 0x50, 0x44, 0x46]) { return "pdf_text" }
        if data.starts(with: [0x50, 0x4B]) { return "docx" }
        return "txt"
    }
}

struct ParsedFile {
    var kind: String
    var isScanned: Bool
    var pageCount: Int
    var content: String
    var pages: [String]
}

func parseFile(path: String, data: Data) throws -> ParsedFile {
    let kind = detectKind(fileName: path, data: data)
    switch kind {
    case "txt":
        let text = TXTRedactor.decodeText(data)
        return ParsedFile(kind: "txt", isScanned: false, pageCount: 1, content: text, pages: [text])
    case "docx":
        let doc = try DocxDocument(data: data)
        let text = try doc.extractText()
        return ParsedFile(kind: "docx", isScanned: false, pageCount: 1, content: text, pages: [text])
    case "pdf_text", "pdf_scanned":
        guard let pdf = PDFDocument(data: data) else {
            return ParsedFile(kind: "pdf_scanned", isScanned: true, pageCount: 1, content: "", pages: [])
        }
        let count = max(1, pdf.pageCount)
        var pages: [String] = []
        var total = 0
        for i in 0..<pdf.pageCount {
            let t = pdf.page(at: i)?.string ?? ""
            pages.append(t)
            total += t.trimmingCharacters(in: .whitespacesAndNewlines).count
        }
        let avg = Double(total) / Double(count)
        let scanned = avg < 60
        let content = scanned ? "" : pages.joined(separator: "\n\n")
        return ParsedFile(kind: scanned ? "pdf_scanned" : "pdf_text", isScanned: scanned,
                          pageCount: count, content: content, pages: scanned ? [] : pages)
    case "image":
        return ParsedFile(kind: "image", isScanned: true, pageCount: 1, content: "", pages: [])
    default:
        return ParsedFile(kind: kind, isScanned: false, pageCount: 1, content: "", pages: [])
    }
}

// MARK: - Rules → Entities

func ruleEntities(text: String, page: Int = 1) -> [Entity] {
    let hits = RuleEngine.extract(text)
    return hits.enumerated().map { idx, hit in
        Entity(id: "rule_\(idx)", text: hit.text, type: hit.type, start: hit.start, end: hit.end,
               page: page, confidence: 0.96, source: .rule)
    }
}

// MARK: - Residual leak check

func extractTextFromBytes(_ blob: Data, kind: String, fileName: String) -> String {
    if kind == "txt" {
        return TXTRedactor.decodeText(blob)
    }
    if kind == "docx" {
        if let doc = try? DocxDocument(data: blob), let text = try? doc.extractText() {
            // also raw XML parts as a haystack
            var hay = text
            for entry in doc.archive.entries where entry.name.hasSuffix(".xml") || entry.name.hasSuffix(".rels") {
                hay += "\n" + TXTRedactor.decodeText(entry.data)
            }
            return hay
        }
        return TXTRedactor.decodeText(blob)
    }
    if kind.hasPrefix("pdf") {
        var hay = ""
        if let pdf = PDFDocument(data: blob) {
            for i in 0..<pdf.pageCount { hay += "\n" + (pdf.page(at: i)?.string ?? "") }
            hay += "\n" + String(describing: pdf.documentAttributes ?? [:])
        }
        // raw bytes latin1 (catches uncompressed streams/metadata)
        hay += "\n" + String(decoding: blob, as: UTF8.self)
        return hay
    }
    return String(decoding: blob, as: UTF8.self)
}

// MARK: - Commands

func cmdParse(_ args: [String]) throws {
    let path = args[0]
    let data = try Data(contentsOf: URL(fileURLWithPath: path))
    let p = try parseFile(path: path, data: data)
    let obj: [String: Any] = ["file_type": p.kind, "is_scanned": p.isScanned,
                              "page_count": p.pageCount, "content": p.content, "pages": p.pages]
    let out = try JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys])
    print(String(decoding: out, as: UTF8.self))
}

func cmdRules(_ args: [String]) {
    let text = args[0]
    let hits = RuleEngine.extract(text)
    for h in hits { print("\(h.type)\t\(h.text)\t\(h.start)-\(h.end)") }
}

func cmdGolden(_ args: [String]) throws {
    var path = ""
    var outPath = ""
    var doExport = false
    var entitiesFrom = ""
    var nerModel = ""
    var i = 0
    while i < args.count {
        if args[i] == "--out", i + 1 < args.count { outPath = args[i+1]; i += 2 }
        else if args[i] == "--export" { doExport = true; i += 1 }
        else if args[i] == "--entities-from", i + 1 < args.count { entitiesFrom = args[i+1]; i += 2 }
        else if args[i] == "--ner-model", i + 1 < args.count { nerModel = args[i+1]; i += 2 }
        else if !args[i].hasPrefix("-") { path = args[i]; i += 1 }
        else { i += 1 }
    }
    let data = try Data(contentsOf: URL(fileURLWithPath: path))
    let parsed = try parseFile(path: path, data: data)
    let name = (path as NSString).lastPathComponent

    var entities: [Entity] = []
    var redaction: GoldenRedaction? = nil
    var export: GoldenExport? = nil

    if parsed.kind == "txt" || parsed.kind == "docx" || parsed.kind == "pdf_text" {
        let fullText = parsed.content
        if !nerModel.isEmpty {
            // Hybrid NER (HaS in-process + cross-validate) — oracle-faithful path.
            let engine = try HaSNerEngine(modelPath: nerModel)
            let svc = HybridNERService(engine: engine)
            let etypes = HybridNERService.defaultEntityTypes()
            let nerEntities = runSync { await svc.extract(text: fullText, entityTypes: etypes) }
            entities = nerEntities
        } else {
            entities = ruleEntities(text: fullText, page: 1)
        }
    }
    if !entitiesFrom.isEmpty {
        // Replay mode: use the entity list from an oracle-v1 golden JSON (redaction parity test).
        let srcData = try Data(contentsOf: URL(fileURLWithPath: entitiesFrom))
        let src = try JSONDecoder().decode(GoldenArtifact.self, from: srcData)
        entities = src.entities.map { ge in
            Entity(id: ge.id ?? "e", text: ge.text, type: ge.type, start: ge.start, end: ge.end,
                   page: ge.page, confidence: ge.confidence,
                   source: EntitySource(rawValue: ge.source) ?? .has, corefId: ge.corefId)
        }
    }

    if doExport && (parsed.kind == "txt" || parsed.kind == "docx" || parsed.kind == "pdf_text") {
        let config = RedactionConfig()
        let selected = entities
        var output: Data
        var count = 0
        var entityMap: [String: String] = [:]
        if parsed.kind == "txt" {
            let r = TXTRedactor.redact(text: parsed.content, entities: selected, config: config)
            output = Data(r.content.utf8)
            count = r.redactedCount
            entityMap = r.entityMap
        } else if parsed.kind == "docx" {
            let doc = try DocxDocument(data: data)
            let (outData, n, map) = try doc.redacting(entities: selected, config: config)
            output = outData
            count = n
            entityMap = map
        } else {
            // pdf_text: content-level redaction via PDFium
            let ctx = RedactionContext(mode: config.replacementMode)
            var targets: [PDFRedactionTarget] = []
            var seen = Set<String>()
            for e in selected where !seen.contains(e.text) {
                seen.insert(e.text)
                targets.append(PDFRedactionTarget(text: e.text, replacement: ctx.getReplacement(e)))
            }
            let rep = try PDFContentRedactor.redact(data: data, targets: targets)
            output = rep.output
            count = rep.totalReplaced + rep.totalRemoved
            entityMap = ctx.entityMap
        }
        let outName = "redacted_" + name
        let outURL = URL(fileURLWithPath: outPath).deletingLastPathComponent().appendingPathComponent(outName)
        try output.write(to: outURL)
        let strings = Array(Set(selected.map { $0.text })).sorted()
        let hay = extractTextFromBytes(output, kind: parsed.kind, fileName: outName).lowercased()
        var leaks: [String] = []
        for s in strings where !s.isEmpty && hay.contains(s.lowercased()) { leaks.append(s) }
        redaction = GoldenRedaction(replacementMode: config.replacementMode.rawValue,
                                    entityTypes: Array(Set(selected.map { $0.type })).sorted(),
                                    entityMap: entityMap, redactedCount: count,
                                    deletedPages: [], outputPageCount: nil)
        export = GoldenExport(outputName: outName, sha256: sha256Hex(output), bytes: output.count,
                              residualCheck: GoldenResidualCheck(checkedStrings: strings, leaks: leaks))
    }

    let goldenEntities: [GoldenEntity] = entities.map { e in
        GoldenEntity(page: e.page, id: e.id, type: e.type, text: e.text, start: e.start, end: e.end,
                     confidence: e.confidence, source: (e.source ?? .rule).rawValue,
                     corefId: e.corefId, box: nil)
    }
    let fmt = ISO8601DateFormatter()
    let artifact = GoldenArtifact(
        schemaVersion: "oracle-v1",
        producer: "swift-native",
        generatedAt: fmt.string(from: Date()),
        artifact: GoldenArtifactMeta(name: name, kind: parsed.kind, sha256: sha256Hex(data),
                                     bytes: data.count, pages: parsed.pageCount, pageSizePx: nil),
        parse: GoldenParse(fileType: parsed.kind, isScanned: parsed.isScanned,
                           pageCount: parsed.pageCount,
                           pagesText: parsed.isScanned ? nil : parsed.pages),
        ocrBoxes: [],
        entities: goldenEntities,
        regions: [],
        redaction: redaction,
        export: export
    )
    let enc = JSONEncoder()
    enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    let outData = try enc.encode(artifact)
    if outPath.isEmpty {
        print(String(decoding: outData, as: UTF8.self))
    } else {
        try outData.write(to: URL(fileURLWithPath: outPath))
        print("wrote \(outPath) entities=\(goldenEntities.count)")
    }
}

func cmdRedact(_ args: [String]) throws {
    var path = ""
    var outPath = ""
    var mode = "smart"
    var i = 0
    while i < args.count {
        if args[i] == "--out", i + 1 < args.count { outPath = args[i+1]; i += 2 }
        else if args[i] == "--mode", i + 1 < args.count { mode = args[i+1]; i += 2 }
        else if !args[i].hasPrefix("-") { path = args[i]; i += 1 }
        else { i += 1 }
    }
    let data = try Data(contentsOf: URL(fileURLWithPath: path))
    let parsed = try parseFile(path: path, data: data)
    let entities = ruleEntities(text: parsed.content)
    let cfg = RedactionConfig(replacementMode: ReplacementMode(rawValue: mode) ?? .smart)
    if parsed.kind == "txt" {
        let r = TXTRedactor.redact(text: parsed.content, entities: entities, config: cfg)
        try Data(r.content.utf8).write(to: URL(fileURLWithPath: outPath))
        print("txt redacted=\(r.redactedCount) -> \(outPath)")
    } else if parsed.kind == "docx" {
        let doc = try DocxDocument(data: data)
        let (out, n, _) = try doc.redacting(entities: entities, config: cfg)
        try out.write(to: URL(fileURLWithPath: outPath))
        print("docx redacted=\(n) -> \(outPath)")
    } else {
        FileHandle.standardError.write(Data("redact: kind \(parsed.kind) not supported by redactctl M1 (PDF/image in M2-M5)\n".utf8))
        exit(2)
    }
}

func cmdOCR(_ args: [String]) throws {
    // redactctl ocr <input.png|...> [--out boxes.json] [--mode cgimage|pixelbuffer] [--chars]
    var path = ""
    var outPath = ""
    var mode = "oracle"
    var includeChars = false
    var i = 0
    while i < args.count {
        if args[i] == "--out", i + 1 < args.count { outPath = args[i+1]; i += 2 }
        else if args[i] == "--mode", i + 1 < args.count { mode = args[i+1]; i += 2 }
        else if args[i] == "--chars" { includeChars = true; i += 1 }
        else if !args[i].hasPrefix("-") { path = args[i]; i += 1 }
        else { i += 1 }
    }
    let data = try Data(contentsOf: URL(fileURLWithPath: path))
    var cfg = OCRConfig()
    cfg.includeChars = includeChars
    let result: OCRPageResult
    if mode == "oracle" {
        let r = try VisionOCR.recognizeImageCG(data: data, config: cfg)
        let obj: [String: Any] = ["mode": "oracle-cgimage", "elapsed_ms": r.totalMs, "boxes": r.boxes.map { b in
            ["text": b.text, "x": b.x, "y": b.y, "width": b.width, "height": b.height, "confidence": b.confidence, "label": b.label]
        }]
        let out = try JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys])
        if outPath.isEmpty { print(String(decoding: out, as: UTF8.self)) } else { try out.write(to: URL(fileURLWithPath: outPath)); print("wrote \(outPath) boxes=\(r.boxes.count)") }
        return
    }
    if mode == "cgimage" {
        // Match the Python sidecar: VNImageRequestHandler(cgImage:orientation:options:)
        // Decode with ImageIO; thumbnail path when > maxSide.
        let options: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithData(data as CFData, options as CFDictionary) else {
            throw OCRError.imageDecode("CGImageSourceCreateWithData failed")
        }
        let props = (CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]) ?? [:]
        let iw = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
        let ih = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
        let rawOrientation = (props[kCGImagePropertyOrientation] as? NSNumber)?.uint32Value ?? 1
        var cgImage: CGImage?
        var orientation = CGImagePropertyOrientation(rawValue: rawOrientation) ?? .up
        if cfg.maxSide > 0 && max(iw, ih) > cfg.maxSide {
            let opts: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: cfg.maxSide,
                kCGImageSourceCreateThumbnailWithTransform: true,
            ]
            cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, opts as CFDictionary)
            if cgImage != nil { orientation = .up }
        }
        if cgImage == nil {
            cgImage = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
        }
        guard let image = cgImage else { throw OCRError.imageDecode("CGImage decode failed") }
        let t0 = VisionOCR.nowMs()
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = cfg.languages
        request.usesLanguageCorrection = cfg.usesLanguageCorrection
        let handler = VNImageRequestHandler(cgImage: image, orientation: orientation, options: [:])
        try handler.perform([request])
        let obs = request.results ?? []
        var boxes: [OCRBox] = []
        for o in obs {
            guard let cand = o.topCandidates(1).first else { continue }
            let text = cand.string.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty { continue }
            let bb = VisionOCR.visionRectToTopLeft(o.boundingBox)
            if bb.2 <= 1e-5 || bb.3 <= 1e-5 { continue }
            boxes.append(OCRBox(text: text, x: (bb.0 * 1e6).rounded() / 1e6, y: (bb.1 * 1e6).rounded() / 1e6,
                                width: (bb.2 * 1e6).rounded() / 1e6, height: (bb.3 * 1e6).rounded() / 1e6,
                                confidence: ((max(0, min(1, Double(cand.confidence)))) * 1e4).rounded() / 1e4))
        }
        boxes.sort { a, b in
            let ab = (a.y / 0.012).rounded(), bb2 = (b.y / 0.012).rounded()
            if ab != bb2 { return ab < bb2 }
            return a.x < b.x
        }
        let ms = VisionOCR.nowMs() - t0
        let obj: [String: Any] = ["mode": "cgimage", "elapsed_ms": ms, "boxes": boxes.map { b in
            ["text": b.text, "x": b.x, "y": b.y, "width": b.width, "height": b.height, "confidence": b.confidence, "label": b.label]
        }]
        let out = try JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys])
        if outPath.isEmpty { print(String(decoding: out, as: UTF8.self)) } else { try out.write(to: URL(fileURLWithPath: outPath)); print("wrote \(outPath) boxes=\(boxes.count)") }
        return
    }
    result = try VisionOCR.recognizeImage(data: data, config: cfg)
    let obj: [String: Any] = ["mode": "pixelbuffer", "elapsed_ms": result.totalMs, "boxes": result.boxes.map { b in
        ["text": b.text, "x": b.x, "y": b.y, "width": b.width, "height": b.height, "confidence": b.confidence, "label": b.label]
    }]
    let out = try JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys])
    if outPath.isEmpty { print(String(decoding: out, as: UTF8.self)) } else { try out.write(to: URL(fileURLWithPath: outPath)); print("wrote \(outPath) boxes=\(result.boxes.count)") }
}

func cmdNER(_ args: [String]) throws {
    // redactctl ner --model <gguf> --text-file <txt> [--out json] [--types A,B]
    var model = ""
    var textPath = ""
    var outPath = ""
    var types = HaSNerPrompt.defaultTypes
    var hybrid = false
    var i = 0
    while i < args.count {
        if args[i] == "--model", i + 1 < args.count { model = args[i+1]; i += 2 }
        else if args[i] == "--text-file", i + 1 < args.count { textPath = args[i+1]; i += 2 }
        else if args[i] == "--out", i + 1 < args.count { outPath = args[i+1]; i += 2 }
        else if args[i] == "--types", i + 1 < args.count { types = args[i+1].split(separator: ",").map(String.init); i += 2 }
        else if args[i] == "--hybrid" { hybrid = true; i += 1 }
        else { i += 1 }
    }
    let raw = try Data(contentsOf: URL(fileURLWithPath: textPath))
    let text = TXTRedactor.decodeText(raw)
    let engine = try HaSNerEngine(modelPath: model)
    let t0 = Date()
    let entities: [Entity]
    if hybrid {
        // Oracle-faithful hybrid path: default registry types, chunking, cross-validate.
        let svc = HybridNERService(engine: engine)
        let etypes = types.isEmpty ? HybridNERService.defaultEntityTypes() : types.map { et in
            let cid = canonicalTypeID(et)
            let entry = TypeRegistry.shared.entries[cid]
            return HybridNERService.EntityTypeConfig(id: cid, name: entry?.name ?? cid,
                                                     description: entry?.description ?? "",
                                                     useLLM: true, regexPattern: nil,
                                                     corefEnabled: entry?.corefEnabled ?? true)
        }
        entities = runSync { await svc.extract(text: text, entityTypes: etypes) }
    } else {
        let prompt = HaSNerPrompt.build(text: text, types: types)
        let maxTok = Int32(HaSNerPrompt.maxTokens(types: types, text: text))
        let result = try engine.generate(userPrompt: prompt, maxTokens: maxTok)
        guard let parsed = HaSNerPrompt.parseJSONObject(result.text) else {
            FileHandle.standardError.write(Data("ner: JSON parse failed: \(result.text.prefix(300))\n".utf8))
            exit(3)
        }
        entities = HaSEntityMapper.entities(from: parsed, text: text)
    }
    let wallMs = Date().timeIntervalSince(t0) * 1000
    var out: [String: Any] = [
        "type": "ner", "wall_ms": wallMs,
        "entities": entities.map { e in
            ["id": e.id, "type": e.type, "text": e.text, "start": e.start, "end": e.end,
             "confidence": e.confidence, "source": (e.source ?? .has).rawValue, "coref_id": e.corefId ?? ""]
        }
    ]
    out["entity_count"] = entities.count
    let data = try JSONSerialization.data(withJSONObject: out, options: [.prettyPrinted, .sortedKeys])
    if outPath.isEmpty { print(String(decoding: data, as: UTF8.self)) }
    else { try data.write(to: URL(fileURLWithPath: outPath)); print("wrote \(outPath) entities=\(entities.count)") }
}

/// Adapter so NativeScannedPipeline can call RedactionNER's OCR+HaS service.
struct RedactionNERAdapter: HybridNERLike {
    let service: OcrHasNerService
    func extractScanBlocks(blockTexts: [String]) async -> [(type: String, text: String)] {
        return await service.analyze(blockTexts: blockTexts)
    }
}

func cmdGoldenImage(_ args: [String]) throws {
    // redactctl golden-image --image <png> --model <gguf> --out <golden.json> [--export]
    var imagePath = ""
    var model = ""
    var outPath = ""
    var doExport = false
    var i = 0
    while i < args.count {
        if args[i] == "--image", i + 1 < args.count { imagePath = args[i+1]; i += 2 }
        else if args[i] == "--model", i + 1 < args.count { model = args[i+1]; i += 2 }
        else if args[i] == "--out", i + 1 < args.count { outPath = args[i+1]; i += 2 }
        else if args[i] == "--export" { doExport = true; i += 1 }
        else { i += 1 }
    }
    let data = try Data(contentsOf: URL(fileURLWithPath: imagePath))
    let adapter: HybridNERLike? = model.isEmpty ? nil : RedactionNERAdapter(service: OcrHasNerService(engine: try HaSNerEngine(modelPath: model)))
    let artifact: GoldenArtifact = try runSync { () async -> GoldenArtifact in
        do {
            return try await NativeImageGolden.build(imagePath: imagePath, imageData: data, ner: adapter, withExport: doExport)
        } catch {
            FileHandle.standardError.write(Data("golden-image error: \(error)\n".utf8))
            exit(1)
        }
    }
    let enc = JSONEncoder()
    enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    let out = try enc.encode(artifact)
    try out.write(to: URL(fileURLWithPath: outPath))
    print("wrote \(outPath) ocr=\(artifact.ocrBoxes.count) entities=\(artifact.entities.count) regions=\(artifact.regions.count)")
}

func cmdRedactPDFText(_ args: [String]) throws {
    // redact-pdf-text --pdf <text.pdf> --entities-from <golden.json> --out <out.pdf> [--mode smart]
    var pdfPath = ""
    var entitiesPath = ""
    var outPath = ""
    var mode = "smart"
    var i = 0
    while i < args.count {
        if args[i] == "--pdf", i + 1 < args.count { pdfPath = args[i+1]; i += 2 }
        else if args[i] == "--entities-from", i + 1 < args.count { entitiesPath = args[i+1]; i += 2 }
        else if args[i] == "--out", i + 1 < args.count { outPath = args[i+1]; i += 2 }
        else if args[i] == "--mode", i + 1 < args.count { mode = args[i+1]; i += 2 }
        else { i += 1 }
    }
    let data = try Data(contentsOf: URL(fileURLWithPath: pdfPath))
    let gdata = try Data(contentsOf: URL(fileURLWithPath: entitiesPath))
    let golden = try JSONDecoder().decode(GoldenArtifact.self, from: gdata)
    let entities: [Entity] = golden.entities.map { ge in
        Entity(id: ge.id ?? "e", text: ge.text, type: ge.type, start: ge.start, end: ge.end,
               page: ge.page, confidence: ge.confidence,
               source: EntitySource(rawValue: ge.source) ?? .has, corefId: ge.corefId)
    }
    let cfg = RedactionConfig(replacementMode: ReplacementMode(rawValue: mode) ?? .smart)
    // Build replacement map via RedactionContext (same as oracle preview map).
    let ctx = RedactionContext(mode: cfg.replacementMode)
    var targets: [PDFRedactionTarget] = []
    var seen = Set<String>()
    for e in entities where !seen.contains(e.text) {
        seen.insert(e.text)
        targets.append(PDFRedactionTarget(text: e.text, replacement: ctx.getReplacement(e)))
    }
    let t0 = Date()
    let report = try PDFContentRedactor.redact(data: data, targets: targets)
    let ms = Date().timeIntervalSince(t0) * 1000
    try report.output.write(to: URL(fileURLWithPath: outPath))
    print(String(format: "wrote %@ pages=%d replaced=%d removed=%d bytes %d->%d in %.0fms",
                 outPath, report.pageCount, report.totalReplaced, report.totalRemoved,
                 report.bytesIn, report.bytesOut, ms))
}

func cmdRedactScan(_ args: [String]) throws {
    // redact-scan --pdf <scanned.pdf> --regions <golden.json> --out <redacted.pdf> [--method mosaic] [--strength 75]
    var pdfPath = ""
    var regionsPath = ""
    var outPath = ""
    var method = "mosaic"
    var strength = 75
    var i = 0
    while i < args.count {
        if args[i] == "--pdf", i + 1 < args.count { pdfPath = args[i+1]; i += 2 }
        else if args[i] == "--regions", i + 1 < args.count { regionsPath = args[i+1]; i += 2 }
        else if args[i] == "--out", i + 1 < args.count { outPath = args[i+1]; i += 2 }
        else if args[i] == "--method", i + 1 < args.count { method = args[i+1]; i += 2 }
        else if args[i] == "--strength", i + 1 < args.count { strength = Int(args[i+1]) ?? 75; i += 2 }
        else { i += 1 }
    }
    let data = try Data(contentsOf: URL(fileURLWithPath: pdfPath))
    let gdata = try Data(contentsOf: URL(fileURLWithPath: regionsPath))
    let golden = try JSONDecoder().decode(GoldenArtifact.self, from: gdata)
    var byPage: [Int: [(x: Double, y: Double, width: Double, height: Double)]] = [:]
    for r in golden.regions {
        byPage[r.page, default: []].append((r.x, r.y, r.width, r.height))
    }
    for e in golden.entities {
        if let b = e.box { byPage[e.page, default: []].append((b.x, b.y, b.width, b.height)) }
    }
    let pageBoxes = byPage.map { PDFRasterRedactor.PageBoxes(page: $0.key, boxes: $0.value) }
    let opts = ImageRedactionOptions(method: ImageRedactionMethod(rawValue: method) ?? .mosaic,
                                     strength: strength)
    let t0 = Date()
    let res = try PDFRasterRedactor.redact(data: data, boxesByPage: pageBoxes, options: opts)
    let ms = Date().timeIntervalSince(t0) * 1000
    try res.output.write(to: URL(fileURLWithPath: outPath))
    print(String(format: "wrote %@ pages=%d bytes %d->%d in %.0fms", outPath, res.pages, res.bytesIn, res.bytesOut, ms))
}

func cmdSeal(_ args: [String]) throws {
    // redactctl seal --pdf <file> [--page 1] [--model PP-DocLayoutV3.onnx] [--dpi 150] [--out json]
    var pdfPath = ""
    var page = 1
    var model = "backend/models/vision/pp_doclayoutv3/PP-DocLayoutV3.onnx"
    var dpi = 150.0
    var outPath = ""
    var i = 0
    while i < args.count {
        if args[i] == "--pdf", i + 1 < args.count { pdfPath = args[i+1]; i += 2 }
        else if args[i] == "--page", i + 1 < args.count { page = Int(args[i+1]) ?? 1; i += 2 }
        else if args[i] == "--model", i + 1 < args.count { model = args[i+1]; i += 2 }
        else if args[i] == "--dpi", i + 1 < args.count { dpi = Double(args[i+1]) ?? 150; i += 2 }
        else if args[i] == "--out", i + 1 < args.count { outPath = args[i+1]; i += 2 }
        else { i += 1 }
    }
    let data = try Data(contentsOf: URL(fileURLWithPath: pdfPath))
    let t0 = Date()
    let bmp = try pdfiumRenderPage(data: data, pageIndex: page - 1, dpi: dpi)
    let renderMs = Date().timeIntervalSince(t0) * 1000
    let detector = try DocLayoutSealDetector(modelPath: model)
    let t1 = Date()
    let dets = try detector.detectSeals(pixels: NativeVisualPipeline.rgba(from: bmp), width: bmp.width, height: bmp.height)
    let inferMs = Date().timeIntervalSince(t1) * 1000
    let obj: [String: Any] = [
        "page": page, "width": bmp.width, "height": bmp.height,
        "render_ms": renderMs, "infer_ms": inferMs,
        "seals": dets.map { d in
            ["x": d.x, "y": d.y, "width": d.width, "height": d.height, "confidence": d.confidence] as [String: Any]
        }
    ]
    let out = try JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys])
    if outPath.isEmpty { print(String(decoding: out, as: UTF8.self)) }
    else { try out.write(to: URL(fileURLWithPath: outPath)); print("wrote \(outPath) seals=\(dets.count)") }
}

func cmdGoldenScan(_ args: [String]) throws {
    // redactctl golden-scan --pdf <scanned.pdf> --model <gguf> --out <golden.json> [--dpi 150]
    var pdfPath = ""
    var model = ""
    var outPath = ""
    var dpi = 150.0
    var sealModel = "backend/models/vision/pp_doclayoutv3/PP-DocLayoutV3.onnx"
    var i = 0
    while i < args.count {
        if args[i] == "--pdf", i + 1 < args.count { pdfPath = args[i+1]; i += 2 }
        else if args[i] == "--model", i + 1 < args.count { model = args[i+1]; i += 2 }
        else if args[i] == "--seal-model", i + 1 < args.count { sealModel = args[i+1]; i += 2 }
        else if args[i] == "--out", i + 1 < args.count { outPath = args[i+1]; i += 2 }
        else if args[i] == "--dpi", i + 1 < args.count { dpi = Double(args[i+1]) ?? 150; i += 2 }
        else { i += 1 }
    }
    let pdfData = try Data(contentsOf: URL(fileURLWithPath: pdfPath))
    let nerAdapter: HybridNERLike?
    if model.isEmpty {
        nerAdapter = nil
    } else {
        let engine = try HaSNerEngine(modelPath: model)
        nerAdapter = RedactionNERAdapter(service: OcrHasNerService(engine: engine))
    }
    let artifact: GoldenArtifact = try runSync { () async -> GoldenArtifact in
        do {
            let sealPath = FileManager.default.fileExists(atPath: sealModel) ? sealModel : nil
            return try await NativeScannedGolden.build(pdfPath: pdfPath, pdfData: pdfData, ner: nerAdapter, dpi: dpi, sealModelPath: sealPath)
        } catch {
            FileHandle.standardError.write(Data("golden-scan error: \(error)\n".utf8))
            exit(1)
        }
    }
    let enc = JSONEncoder()
    enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    let data = try enc.encode(artifact)
    try data.write(to: URL(fileURLWithPath: outPath))
    print("wrote \(outPath) ocr=\(artifact.ocrBoxes.count) entities=\(artifact.entities.count) regions=\(artifact.regions.count)")
}

func cmdPagescan(_ args: [String]) throws {
    // redactctl pagescan --pdf <scanned.pdf> --page 1 [--model gguf] [--out json]
    var pdfPath = ""
    var page = 1
    var model = ""
    var outPath = ""
    var dpi = 150.0
    var i = 0
    while i < args.count {
        if args[i] == "--pdf", i + 1 < args.count { pdfPath = args[i+1]; i += 2 }
        else if args[i] == "--page", i + 1 < args.count { page = Int(args[i+1]) ?? 1; i += 2 }
        else if args[i] == "--model", i + 1 < args.count { model = args[i+1]; i += 2 }
        else if args[i] == "--out", i + 1 < args.count { outPath = args[i+1]; i += 2 }
        else if args[i] == "--dpi", i + 1 < args.count { dpi = Double(args[i+1]) ?? 150; i += 2 }
        else { i += 1 }
    }
    let pdfData = try Data(contentsOf: URL(fileURLWithPath: pdfPath))
    let nerAdapter: HybridNERLike?
    if model.isEmpty {
        nerAdapter = nil
    } else {
        let engine = try HaSNerEngine(modelPath: model)
        let svc = OcrHasNerService(engine: engine)
        nerAdapter = RedactionNERAdapter(service: svc)
    }
    let result: ScannedPageResult = try runSync { () async -> ScannedPageResult in
        do {
            return try await NativeScannedPipeline.processPage(
                pdfData: pdfData, pageIndex: page - 1, dpi: dpi, ner: nerAdapter)
        } catch {
            FileHandle.standardError.write(Data("pagescan error: \(error)\n".utf8))
            exit(1)
        }
    }
    let W = Double(result.pageWidth), H = Double(result.pageHeight)
    let boxDicts: [[String: Any]] = result.boxes.map { (b: OCRBox) -> [String: Any] in
        var d: [String: Any] = [:]
        d["text"] = b.text; d["x"] = b.x; d["y"] = b.y; d["width"] = b.width; d["height"] = b.height
        d["confidence"] = b.confidence; d["label"] = b.label
        return d
    }
    let regionDicts: [[String: Any]] = result.regions.map { (r: SensitiveRegion) -> [String: Any] in
        var d: [String: Any] = [:]
        d["type"] = r.entityType; d["text"] = r.text
        d["x"] = Double(r.left) / W; d["y"] = Double(r.top) / H
        d["width"] = Double(r.width) / W; d["height"] = Double(r.height) / H
        return d
    }
    let entityDicts: [[String: Any]] = result.entities.map { (e: (type: String, text: String)) -> [String: Any] in
        var d: [String: Any] = [:]
        d["type"] = e.type; d["text"] = e.text
        return d
    }
    let obj: [String: Any] = [
        "page": result.page, "page_width": result.pageWidth, "page_height": result.pageHeight,
        "render_ms": result.renderMs, "ocr_ms": result.ocrMs, "ner_ms": result.nerMs,
        "match_ms": result.matchMs, "ocr_boxes": boxDicts, "entities": entityDicts,
        "regions": regionDicts,
    ]
    let data = try JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys])
    if outPath.isEmpty { print(String(decoding: data, as: UTF8.self)) }
    else { try data.write(to: URL(fileURLWithPath: outPath)); print("wrote \(outPath) boxes=\(boxDicts.count) regions=\(regionDicts.count)") }
}

func runSync<T>(_ op: @escaping @Sendable () async -> T) -> T {
    let sem = DispatchSemaphore(value: 0)
    var result: T!
    Task.detached {
        result = await op()
        sem.signal()
    }
    sem.wait()
    return result
}

let args = Array(CommandLine.arguments.dropFirst())
guard let cmd = args.first else {
    print("usage: redactctl <parse|golden|redact|rules> ...")
    exit(1)
}
do {
    let rest = Array(args.dropFirst())
    switch cmd {
    case "parse": try cmdParse(rest)
    case "golden": try cmdGolden(rest)
    case "redact": try cmdRedact(rest)
    case "rules": cmdRules(rest)
    case "ocr": try cmdOCR(rest)
    case "ner": try cmdNER(rest)
    case "pagescan": try cmdPagescan(rest)
    case "golden-scan": try cmdGoldenScan(rest)
    case "seal": try cmdSeal(rest)
    case "redact-scan": try cmdRedactScan(rest)
    case "redact-pdf-text": try cmdRedactPDFText(rest)
    case "golden-image": try cmdGoldenImage(rest)
    default:
        print("unknown command: \(cmd)")
        exit(1)
    }
} catch {
    FileHandle.standardError.write(Data("error: \(error)\n".utf8))
    exit(1)
}
