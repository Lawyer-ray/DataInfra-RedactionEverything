import SwiftUI
import AppKit
import PDFKit
import UniformTypeIdentifiers
import RedactionCore
import RedactionDocIO
import RedactionOCR
import RedactionVision
import RedactionNER
import RedactionPDF
import RedactionPipeline

struct RecentFile: Identifiable, Equatable {
    let id = UUID()
    var name: String
    var kind: String
    var hasOutput: Bool
}

struct RedactionOutcome {
    var redactedText: String? = nil
    var entityMap: [String: String] = [:]
    var redactedCount: Int = 0
    var redactedImage: NSImage? = nil
    var outputData: Data? = nil
    var outputExtension: String = "txt"
    var outputName: String = "redacted.txt"
}

@MainActor
final class AppModel: ObservableObject {
    enum Page: String { case single, batch, history, settings }
    enum Stage: Equatable { case upload, loading, preview, result }

    @Published var page: Page = .single
    @Published var jobs: [BatchJob] = []
    @Published var activeJobID: UUID? = nil
    @Published var batchRunning: Bool = false
    @Published var settingsPreset: String = "默认清单"

    @Published var stage: Stage = .upload
    @Published var fileURL: URL?
    @Published var fileName: String = ""
    @Published var kind: String = ""
    @Published var busy: Bool = false
    @Published var hasError: Bool = false
    @Published var content: String = ""
    @Published var entities: [Entity] = []
    @Published var regions: [SensitiveRegion] = []
    @Published var pageSize: CGSize = .zero
    @Published var pageCount: Int = 0
    @Published var previewImage: NSImage?
    @Published var replacementMode: ReplacementMode = .structured
    @Published var imageMethod: ImageRedactionMethod = .mosaic
    @Published var corefEnabled: Bool = true
    @Published var bidMode: Bool = false
    @Published var watermarkText: String = ""
    @Published var selectedTypeIDs: Set<String> = []
    @Published var recognitionTab: RecognitionTab = .text
    @Published var query: String = ""
    @Published var outcome: RedactionOutcome?
    @Published var recentFiles: [RecentFile] = []
    @Published var statusMessage: String = ""
    @Published var nerModelPath: String = ""
    @Published var sealModelPath: String = ""
    @Published var nerLoaded: Bool = false

    enum RecognitionTab: String, CaseIterable { case text = "文本", visual = "图像" }

    private var fileData: Data?
    private var nerService: HybridNERService?
    private var ocrHasService: OcrHasNerService?
    private var sealDetector: DocLayoutSealDetector?
    private var visualPipeline: VisualPipeline?
    private var activeRunner: BatchRunner?

    init() {
        selectedTypeIDs = Set(HybridNERService.defaultEntityTypes().map { $0.id })
        resolveModelPaths()
        jobs = BatchStore.shared.all()
    }

    // MARK: - Batch (M6b)

    func pickBatchFiles() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.plainText, .pdf, .image, .init(filenameExtension: "docx")!]
        guard panel.runModal() == .OK else { return }
        let items = panel.urls.map { url in
            BatchItem(path: url.path, name: url.lastPathComponent, stage: .queued)
        }
        let job = BatchJob(name: "批量任务 \(jobs.count + 1)", mode: replacementMode.rawValue, items: items)
        BatchStore.shared.upsert(job)
        jobs = BatchStore.shared.all()
        activeJobID = job.id
        runJob(job)
    }

    func runJob(_ job: BatchJob, retryFailed: Bool = false) {
        guard !batchRunning else { return }
        batchRunning = true
        let engines = NativeEngines()
        let cfg = RedactionConfig(replacementMode: replacementMode)
        let outDir = (FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())).appendingPathComponent("RedactionEverything/输出", isDirectory: true)
        try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        let runner = BatchRunner(store: .shared)
        activeRunner = runner
        Task.detached { [weak self] in
            let result = await runner.run(job: job, retryFailed: retryFailed) { item in
                var item = item
                do {
                    let insp = try await FileProcessor.inspect(path: item.path, engines: engines)
                    let outcome = try FileProcessor.redact(path: item.path, inspection: insp, config: cfg)
                    let outURL = outDir.appendingPathComponent(outcome.outputName)
                    try outcome.outputData.write(to: outURL)
                    item.stage = .done
                    item.entityCount = insp.entities.count
                    item.redactedCount = outcome.redactedCount
                    item.outputPath = outURL.path
                    item.finishedAt = Date().timeIntervalSince1970
                } catch {
                    item.stage = .failed
                    item.error = error.localizedDescription
                    item.finishedAt = Date().timeIntervalSince1970
                }
                return item
            }
            engines.shutdown()
            await MainActor.run {
                self?.jobs = BatchStore.shared.all()
                self?.activeJobID = result.id
                self?.batchRunning = false
                self?.activeRunner = nil
                self?.statusMessage = "批量完成: \(result.doneCount)/\(result.items.count)"
            }
        }
    }

    func cancelBatch() {
        activeRunner?.cancel()
        if let id = activeJobID, var job = BatchStore.shared.job(id) {
            job.cancelled = true
            BatchStore.shared.upsert(job)
            jobs = BatchStore.shared.all()
        }
    }

    func deleteJob(_ id: UUID) {
        BatchStore.shared.delete(id)
        jobs = BatchStore.shared.all()
    }

    // MARK: - Derived

    var fileSizeLabel: String {
        guard let d = fileData else { return "—" }
        return ByteCountFormatter.string(fromByteCount: Int64(d.count), countStyle: .file)
    }
    var isScannedKind: Bool { kind == "image" || kind == "pdf_scanned" }
    var hasFile: Bool { fileURL != nil }
    var selectedCount: Int { entities.filter { $0.selected }.count }
    var totalCount: Int { entities.count }

    var statusLabel: String {
        if hasError { return "识别失败" }
        if busy { return "识别中" }
        if entities.isEmpty { return hasFile ? "无识别结果" : "待上传" }
        return "待复核"
    }

    var kindLabel: String {
        switch kind {
        case "txt": return "TXT"
        case "docx": return "DOCX"
        case "pdf_text": return "PDF · 文本层"
        case "pdf_scanned": return "PDF · 扫描件"
        case "image": return "IMAGE"
        default: return kind.uppercased()
        }
    }

    func isVisualType(_ t: String) -> Bool {
        ["official_seal", "signature", "face", "qr_code", "barcode", "fingerprint",
         "id_card", "bank_card", "license_plate", "passport", "hk_macau_permit",
         "employee_badge", "receipt", "shipping_label", "whiteboard", "sticky_note",
         "mobile_screen", "monitor_screen", "paper"].contains(t)
    }

    func typeName(_ t: String) -> String {
        if let n = TypeRegistry.shared.name(for: t), !n.isEmpty { return n }
        return t
    }

    func sourceLabel(_ s: EntitySource?) -> String {
        switch s {
        case .regex: return "正则"
        case .manual: return "手动"
        case .rule: return "规则"
        case .visual: return "视觉模型"
        default: return "语义模型"
        }
    }

    // MARK: - Model resolution

    /// Search roots: explicit env > app bundle Resources > cwd > ancestors of cwd > ancestors of the
    /// executable (e.g. native/build/RedactionEverything.app → repo root). `open -a` starts with cwd "/",
    /// so the executable-relative walk is essential for local dev runs.
    private func searchRoots() -> [URL] {
        var roots: [URL] = []
        let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        var u = cwd
        for _ in 0..<4 { roots.append(u); u = u.deletingLastPathComponent() }
        var exe = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
        exe = exe.deletingLastPathComponent()
        for _ in 0..<6 { roots.append(exe); exe = exe.deletingLastPathComponent() }
        roots.append(Bundle.main.bundleURL)
        if let res = Bundle.main.resourceURL { roots.append(res) }
        return roots
    }

    private func resolveVisionModelsDir() -> String {
        for root in searchRoots() {
            let dir = root.appendingPathComponent("native/models/vision/compiled").path
            if FileManager.default.fileExists(atPath: dir + "/doc_orientation_fp16.mlmodelc") {
                return dir
            }
        }
        return "native/models/vision/compiled"
    }

    private func resolveModelPaths() {
        let env = ProcessInfo.processInfo.environment
        let relNer = "backend/models/has/has_4.0_0.6B.Q8_0.gguf"
        let relSeal = "backend/models/vision/pp_doclayoutv3/PP-DocLayoutV3.onnx"
        var nerCandidates: [String] = [env["REDACTION_NER_MODEL"] ?? ""]
        var sealCandidates: [String] = [env["REDACTION_SEAL_MODEL"] ?? ""]
        if let res = Bundle.main.resourceURL {
            nerCandidates.append(res.appendingPathComponent("models/has/has_4.0_0.6B.Q8_0.gguf").path)
            sealCandidates.append(res.appendingPathComponent("models/vision/pp_doclayoutv3/PP-DocLayoutV3.onnx").path)
        }
        for root in searchRoots() {
            nerCandidates.append(root.appendingPathComponent(relNer).path)
            sealCandidates.append(root.appendingPathComponent(relSeal).path)
        }
        nerCandidates = nerCandidates.filter { !$0.isEmpty }
        sealCandidates = sealCandidates.filter { !$0.isEmpty }
        nerModelPath = nerCandidates.first { FileManager.default.fileExists(atPath: $0) } ?? ""
        sealModelPath = sealCandidates.first { FileManager.default.fileExists(atPath: $0) } ?? ""
    }

    private func ensureNer() -> Bool {
        if nerService != nil && ocrHasService != nil { return true }
        guard !nerModelPath.isEmpty, FileManager.default.fileExists(atPath: nerModelPath) else {
            statusMessage = "未找到 HaS 模型文件（可用 REDACTION_NER_MODEL 指定路径）"
            return false
        }
        do {
            let engine = try HaSNerEngine(modelPath: nerModelPath)
            nerService = HybridNERService(engine: engine)
            ocrHasService = OcrHasNerService(engine: engine)
            if sealDetector == nil, !sealModelPath.isEmpty {
                sealDetector = try? DocLayoutSealDetector(modelPath: sealModelPath)
            }
            if visualPipeline == nil {
                let dir = resolveVisionModelsDir()
                let vp = VisualPipeline(
                    config: VisualPipeline.Config(),
                    orientationModel: dir + "/doc_orientation_fp16.mlmodelc",
                    signatureModel: dir + "/signature_yolo11n_1024_nms.mlmodelc",
                    yoloworldModel: dir + "/yoloworld_v2_640_40p_nms.mlmodelc",
                    yoloworldPrompts: dir + "/yoloworld_prompts.json",
                    docLayoutModel: sealModelPath.isEmpty ? nil : sealModelPath)
                visualPipeline = vp
            }
            nerLoaded = true
            return true
        } catch {
            statusMessage = "NER 模型加载失败: \(error.localizedDescription)"
            return false
        }
    }

    // MARK: - Open

    func pickFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.plainText, .pdf, .image,
                                     .init(filenameExtension: "docx")!,
                                     .init(filenameExtension: "md")!]
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url { open(url: url) }
    }

    func open(url: URL) {
        do {
            let data = try Data(contentsOf: url)
            fileURL = url
            fileData = data
            fileName = url.lastPathComponent
            entities = []
            regions = []
            content = ""
            outcome = nil
            previewImage = nil
            hasError = false
            busy = true
            query = ""
            statusMessage = "解析中…"
            stage = .loading
            Task { await process() }
        } catch {
            hasError = true
            statusMessage = "读取失败: \(error.localizedDescription)"
        }
    }

    func reprocess() {
        guard fileURL != nil, !busy else { return }
        busy = true
        hasError = false
        entities = []; regions = []; content = ""; previewImage = nil; outcome = nil
        stage = .loading
        Task { await process() }
    }

    func resetToUpload() {
        fileURL = nil
        fileData = nil
        fileName = ""
        kind = ""
        content = ""
        entities = []
        regions = []
        previewImage = nil
        outcome = nil
        hasError = false
        busy = false
        stage = .upload
    }

    private func detectKind(name: String, data: Data) -> String {
        let ext = (name as NSString).pathExtension.lowercased()
        switch ext {
        case "txt", "md", "csv", "json", "xml", "html": return "txt"
        case "docx": return "docx"
        case "png", "jpg", "jpeg", "tif", "tiff", "bmp", "heic": return "image"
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

    // MARK: - Process pipeline

    private func process() async {
        guard let url = fileURL, let data = fileData else { return }
        let kind = detectKind(name: url.lastPathComponent, data: data)
        self.kind = kind
        defer { busy = false }
        do {
            switch kind {
            case "txt", "docx", "pdf_text":
                if kind == "docx" {
                    content = try DocxDocument(data: data).extractText()
                    pageCount = 1
                } else if kind == "pdf_text", let pdf = PDFDocument(data: data) {
                    content = (0..<pdf.pageCount).map { pdf.page(at: $0)?.string ?? "" }.joined(separator: "\n\n")
                    pageCount = pdf.pageCount
                } else {
                    content = TXTRedactor.decodeText(data)
                    pageCount = 1
                }
                statusMessage = "识别中…"
                guard ensureNer(), let svc = nerService else { hasError = true; stage = .preview; return }
                let etypes = HybridNERService.defaultEntityTypes().filter { selectedTypeIDs.contains($0.id) }
                let found = await svc.extract(text: content, entityTypes: etypes.isEmpty ? HybridNERService.defaultEntityTypes() : etypes)
                entities = found
                statusMessage = found.isEmpty ? "未识别到敏感信息" : "识别到 \(found.count) 处敏感信息"
                stage = .preview
                addRecent(hasOutput: false)
                if ProcessInfo.processInfo.environment["REDACTION_AUTOREDACT"] == "1" { startRedaction() }
            case "image", "pdf_scanned":
                guard ensureNer(), let ocrSvc = ocrHasService else { hasError = true; stage = .preview; return }
                statusMessage = "OCR 与识别中…"
                var ocrBoxes: [OCRBox] = []
                var pageW = 0, pageH = 0
                if kind == "image" {
                    let r = try VisionOCR.recognizeImageCG(data: data, config: { var c = OCRConfig(); c.includeChars = true; return c }())
                    ocrBoxes = r.boxes
                    let dims = ImageRedaction.decodeRGBA(data: data)
                    pageW = dims?.width ?? 1; pageH = dims?.height ?? 1
                    pageCount = 1
                    previewImage = NSImage(data: data)
                } else {
                    let bmp = try pdfiumRenderPage(data: data, pageIndex: 0, dpi: 150)
                    if let cg = CGImageFromBitmap(bmp) {
                        let r = try VisionOCR.recognize(cgImage: cg, config: { var c = OCRConfig(); c.includeChars = true; return c }())
                        ocrBoxes = r.boxes
                    }
                    pageW = bmp.width; pageH = bmp.height
                    pageCount = PDFDocument(data: data)?.pageCount ?? 1
                    previewImage = previewImageForScanPage(data: data, dpi: 150)
                }
                pageSize = CGSize(width: pageW, height: pageH)
                let adapter = OCRHasAdapter(service: ocrSvc)
                let ents = await adapter.extractScanBlocks(blockTexts: ocrBoxes.map { $0.text })
                let blocks = OCRGeometry.blocks(from: ocrBoxes, pageWidth: pageW, pageHeight: pageH)
                var matched = OCRGeometry.matchEntitiesToOCR(blocks: blocks, entities: ents.map { ($0.type, $0.text) })
                if let vp = visualPipeline {
                    let r = visualBoxesToRegions(vp, pageW: pageW, pageH: pageH)
                    let existingTypes = Set(ents.map { $0.type })
                    for reg in r where !existingTypes.contains(reg.entityType) || reg.entityType == "official_seal" {
                        // avoid duplicate same-type text/region overlap
                        if !matched.contains(where: { $0.entityType == reg.entityType && abs($0.left - reg.left) <= 4 && abs($0.top - reg.top) <= 4 }) {
                            matched.append(reg)
                        }
                    }
                }
                regions = matched
                entities = ents.enumerated().map { i, e in
                    Entity(id: "e\(i)", text: e.text, type: e.type, start: 0, end: 0, page: 1,
                           confidence: 1.0, source: .has, selected: true)
                }
                statusMessage = "识别到 \(entities.count) 处敏感信息"
                stage = .preview
                addRecent(hasOutput: false)
            default:
                hasError = true
                statusMessage = "不支持的文件类型"
                stage = .preview
            }
        } catch {
            hasError = true
            statusMessage = "处理失败: \(error.localizedDescription)"
            stage = .preview
        }
    }

    private func addRecent(hasOutput: Bool) {
        guard let name = fileURL?.lastPathComponent else { return }
        recentFiles.removeAll { $0.name == name }
        recentFiles.insert(RecentFile(name: name, kind: kind, hasOutput: hasOutput), at: 0)
        if recentFiles.count > 5 { recentFiles = Array(recentFiles.prefix(5)) }
    }

    private func visualBoxesToRegions(_ vp: VisualPipeline, pageW: Int, pageH: Int) -> [SensitiveRegion] {
        guard let img = previewImage, let tiff = img.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff), let cg = rep.cgImage else { return [] }
        let rgba = VisionImage.rgba(cg)
        let boxes = vp.detect(pixels: rgba.pixels, width: rgba.width, height: rgba.height,
                              categories: ["official_seal", "signature"])
        var out: [SensitiveRegion] = []
        for b in boxes {
            let label: String = b.category == "official_seal" ? "公章" : "签字"
            let left = Int(b.x * Double(pageW))
            let top = Int(b.y * Double(pageH))
            let w = Int(b.width * Double(pageW))
            let h = Int(b.height * Double(pageH))
            out.append(SensitiveRegion(text: label, entityType: b.category, left: left, top: top,
                                       width: w, height: h, confidence: b.confidence,
                                       source: "visual_features"))
        }
        return out
    }

    private func previewImageForScanPage(data: Data, dpi: Double) -> NSImage? {
        guard let bmp = try? pdfiumRenderPage(data: data, pageIndex: 0, dpi: dpi),
              let cg = CGImageFromBitmap(bmp) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: bmp.width, height: bmp.height))
    }

    private func CGImageFromBitmap(_ bmp: RenderedBitmap) -> CGImage? {
        let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let info = CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue)
        guard let provider = CGDataProvider(data: bmp.bgra as CFData) else { return nil }
        return CGImage(width: bmp.width, height: bmp.height, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: bmp.bytesPerRow, space: cs, bitmapInfo: info, provider: provider,
                       decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    // MARK: - Review actions

    func toggle(_ entity: Entity) {
        guard let idx = entities.firstIndex(where: { $0.id == entity.id }) else { return }
        entities[idx].selected.toggle()
    }
    func selectAll(_ value: Bool) {
        for i in entities.indices { entities[i].selected = value }
    }
    func toggleType(_ id: String) {
        if selectedTypeIDs.contains(id) { selectedTypeIDs.remove(id) } else { selectedTypeIDs.insert(id) }
    }

    // MARK: - Redact (preview result stage)

    func startRedaction() {
        guard let url = fileURL, let data = fileData else { return }
        let cfg = RedactionConfig(replacementMode: replacementMode,
                                  imageRedactionMethod: imageMethod.rawValue,
                                  watermarkText: watermarkText.isEmpty ? nil : watermarkText)
        do {
            var out = RedactionOutcome()
            switch kind {
            case "txt":
                let r = TXTRedactor.redact(text: content, entities: entities, config: cfg)
                out.redactedText = r.content
                out.entityMap = r.entityMap
                out.redactedCount = r.redactedCount
                out.outputData = Data(r.content.utf8)
                out.outputExtension = "txt"
                out.outputName = "redacted_" + url.lastPathComponent
            case "docx":
                let doc = try DocxDocument(data: data)
                let (outData, count, map) = try doc.redacting(entities: entities, config: cfg)
                out.entityMap = map
                out.redactedCount = count
                out.outputData = outData
                out.outputExtension = "docx"
                out.outputName = "redacted_" + url.lastPathComponent
                let redoc = try DocxDocument(data: outData)
                out.redactedText = try redoc.extractText()
            case "pdf_text":
                let ctx = RedactionContext(mode: cfg.replacementMode)
                var targets: [PDFRedactionTarget] = []
                var seen = Set<String>()
                for e in entities where e.selected && seen.insert(e.text).inserted {
                    targets.append(PDFRedactionTarget(text: e.text, replacement: ctx.getReplacement(e)))
                }
                let rep = try PDFContentRedactor.redact(data: data, targets: targets)
                out.entityMap = ctx.entityMap
                out.redactedCount = rep.totalReplaced + rep.totalRemoved
                out.outputData = rep.output
                out.outputExtension = "pdf"
                out.outputName = "redacted_" + url.lastPathComponent
                out.redactedText = (try? pdfiumExtractPages(data: rep.output).joined(separator: "\n\n")) ?? ""
            case "image":
                guard var decoded = ImageRedaction.decodeRGBA(data: data) else { break }
                let boxes = selectedNormalizedBoxes()
                ImageRedaction.applyBoxes(pixels: &decoded.pixels, width: decoded.width, height: decoded.height,
                                          boxes: boxes, options: ImageRedactionOptions(method: imageMethod, strength: 75))
                if let outData = ImageRedaction.encodeRGBA(decoded.pixels, width: decoded.width, height: decoded.height, type: .png) {
                    out.outputData = outData
                    out.redactedImage = NSImage(data: outData)
                    out.outputExtension = "png"
                    out.outputName = "redacted_" + url.lastPathComponent
                    let strings = Array(Set(entities.filter { $0.selected }.map { $0.text })).sorted()
                    var map: [String: String] = [:]
                    let ctx = RedactionContext(mode: cfg.replacementMode)
                    for e in entities where e.selected { map[e.text] = ctx.getReplacement(e) }
                    out.entityMap = map
                    out.redactedCount = min(boxes.count, strings.count)
                }
            case "pdf_scanned":
                let boxes = regions.filter { r in
                    entities.contains { $0.selected && $0.type == r.entityType && $0.text == r.text }
                }.map { r in
                    PDFRasterRedactor.PageBoxes(page: 1, boxes: [
                        (Double(r.left) / Double(pageSize.width), Double(r.top) / Double(pageSize.height),
                         Double(r.width) / Double(pageSize.width), Double(r.height) / Double(pageSize.height))
                    ])
                }
                let res = try PDFRasterRedactor.redact(data: data, boxesByPage: boxes,
                                                       options: ImageRedactionOptions(method: imageMethod, strength: 75))
                out.outputData = res.output
                out.outputExtension = "pdf"
                out.outputName = "redacted_" + url.lastPathComponent
                let ctx = RedactionContext(mode: cfg.replacementMode)
                var map: [String: String] = [:]
                for e in entities where e.selected { map[e.text] = ctx.getReplacement(e) }
                out.entityMap = map
                out.redactedCount = boxes.count
            default: break
            }
            outcome = out
            addRecent(hasOutput: true)
            statusMessage = "匿名化完成，共处理 \(out.redactedCount) 处"
            stage = .result
        } catch {
            hasError = true
            statusMessage = "匿名化失败: \(error.localizedDescription)"
        }
    }

    private func selectedNormalizedBoxes() -> [(x: Double, y: Double, width: Double, height: Double)] {
        let W = max(1, Double(pageSize.width)), H = max(1, Double(pageSize.height))
        return regions.filter { r in
            entities.contains { $0.selected && $0.type == r.entityType && $0.text == r.text }
        }.map { r in
            (Double(r.left) / W, Double(r.top) / H, Double(r.width) / W, Double(r.height) / H)
        }
    }

    // MARK: - Download

    func saveResult() {
        guard let out = outcome, let data = out.outputData else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = out.outputName
        if panel.runModal() == .OK, let url = panel.url {
            do {
                try data.write(to: url)
                statusMessage = "已保存: \(url.lastPathComponent)"
            } catch {
                statusMessage = "保存失败: \(error.localizedDescription)"
            }
        }
    }
}

struct OCRHasAdapter: HybridNERLike {
    let service: OcrHasNerService
    func extractScanBlocks(blockTexts: [String]) async -> [(type: String, text: String)] {
        await service.analyze(blockTexts: blockTexts)
    }
}
