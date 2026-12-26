import SwiftUI
import AppKit
import PDFKit
import IOKit
import Metal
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


/// Sidebar collapse state lives outside AppModel so a 60fps width animation does
/// NOT invalidate the whole ObservableObject tree every frame (root-only publishing
/// made every page re-layout per frame; the start page dropped to ~30fps).
@MainActor
final class SidebarState: ObservableObject {
    @Published var collapsed: Bool
    static let storageKey = "redaction_sidebar_collapsed"
    init() {
        let d = UserDefaults.standard
        collapsed = d.object(forKey: Self.storageKey) != nil ? d.bool(forKey: Self.storageKey) : false
    }
    func toggle() {
        collapsed.toggle()
        UserDefaults.standard.set(collapsed, forKey: Self.storageKey)
    }
}

@MainActor
final class AppModel: ObservableObject {
    enum Page: String { case start, single, batch, structured, jobs, history, settings, settingsPreset }
    enum Stage: Equatable { case upload, loading, preview, result }
    enum StructuredTab: String, CaseIterable {
        case overview, files, datasets, delivery
        var label: String {
            switch self {
            case .overview: return L.t("概览")
            case .files: return L.t("文件表")
            case .datasets: return L.t("数据集策略")
            case .delivery: return L.t("交付导出")
            }
        }
    }
    enum SettingsTab: String, CaseIterable {
        case text, visual, bid, models
        var label: String {
            switch self {
            case .text: return L.t("文本识别项设置")
            case .visual: return L.t("图像识别项设置")
            case .bid: return L.t("投标模式")
            case .models: return L.t("模型管理")
            }
        }
    }

    @Published var page: Page = .start
    @Published var jobs: [BatchJob] = []
    @Published var activeJobID: UUID? = nil
    @Published var batchRunning: Bool = false
    @Published var settingsPreset: String = L.t("默认清单")
    @Published var settingsTab: SettingsTab = .text
    @Published var structuredTab: StructuredTab = .overview
    @Published var entityTypes: [EntityTypeEntry] = []
    @Published var presets: [RedactionPreset] = []
    @Published var activeTextPresetID: String = "default_text"
    @Published var activeVisionPresetID: String = "default_vision"
    @Published var bidConfig: BidConfig = BidConfig()
    @Published var bidKeepNamesText: String = ""
    @Published var structuredDatasets: [StructuredDataset] = []
    @Published var structuredSelectedDatasetID: String = ""
    @Published var structuredProfiles: [String: [StructuredColumnProfile]] = [:]
    @Published var structuredPolicies: [String: [StructuredColumnPolicy]] = [:]
    @Published var structuredPreviewRows: [(original: [String: Any], redacted: [String: Any])] = []
    @Published var structuredPreviewColumns: [String] = []
    @Published var structuredMessage: String = ""
    @Published var structuredExportFormat: String = "csv"
    @Published var selectedEntitiesUndoStack: [[Entity]] = []
    @Published var selectedEntitiesRedoStack: [[Entity]] = []
    @Published var passwordStatus: String = ""
    @Published var headerSearchQuery: String = ""
    @Published var showPasswordSheet: Bool = false
    @Published var showPresetSheet: Bool = false
    @Published var presetSheetName: String = ""
    @Published var presetSheetKind: String = "text"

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
    @Published var visionLoaded: Bool = false
    @Published var ocrReady: Bool = true
    @Published var gpuUsedGB: Double = 0
    @Published var gpuTotalGB: Double = 0
    @Published var themeDark: Bool = false
    @Published var lang: L.Lang = .zh
    @Published var engineError: String = ""
    @Published var warmupDone: Bool = false
    @Published var showModelSetup: Bool = false
    @Published var modelDownloadState: [String: Double] = [:]   // spec id -> 0..1
    @Published var modelDownloadStatus: [String: String] = [:]  // spec id -> text
    @Published var modelDownloading: Set<String> = []
    @Published var modelPresent: [String: Bool] = [:]
    @Published var modelsDirPath: String = ModelStore.shared.dir.path
    private var downloader: ModelDownloader?

    enum RecognitionTab: String, CaseIterable {
        case text, visual
        var label: String { self == .text ? L.t("文本") : L.t("图像") }
    }

    private var fileData: Data?
    private let engines = NativeEngines()
    private var activeRunner: BatchRunner?
    private var gpuTimer: Timer?

    init() {
        selectedTypeIDs = Set(HybridNERService.defaultEntityTypes().map { $0.id })
        resolveModelPaths()
        // Persisted UI prefs (mirror frontend localStorage keys)
        if let t = UserDefaults.standard.string(forKey: "redaction_theme_v1"), t == "dark" { themeDark = true }
        if let l = UserDefaults.standard.string(forKey: "redaction_lang_v1"), l == "en" { lang = .en }
        L.set(lang)
        applyAppearance()
        // Shared engines point at resolved model paths
        engines.nerModelPath = nerModelPath
        engines.sealModelPath = sealModelPath
        engines.visionCompiledDir = resolveVisionModelsDir()
        engines.visionPromptsPath = (resolveVisionModelsDir() as NSString).deletingLastPathComponent + "/yoloworld_prompts.json"
        jobs = BatchStore.shared.all()
        loadConfigState()
        // Dev/automation: REDACTION_START_PAGE=batch|structured|jobs|history|settings|preset|start
        if let p = ProcessInfo.processInfo.environment["REDACTION_START_PAGE"] {
            switch p {
            case "batch": page = .batch
            case "structured": page = .structured
            case "jobs": page = .jobs
            case "history": page = .history
            case "settings": page = .settings
            case "preset", "settingsPreset": page = .settingsPreset
            case "single": page = .single
            default: page = .start
            }
        }
        if let tab = ProcessInfo.processInfo.environment["REDACTION_STRUCTURED_TAB"] {
            switch tab {
            case "files": structuredTab = .files
            case "datasets": structuredTab = .datasets
            case "delivery": structuredTab = .delivery
            default: structuredTab = .overview
            }
        }
        if let tab = ProcessInfo.processInfo.environment["REDACTION_SETTINGS_TAB"] {
            switch tab {
            case "visual": settingsTab = .visual
            case "bid": settingsTab = .bid
            case "models": settingsTab = .models
            default: settingsTab = .text
            }
        }
        if ProcessInfo.processInfo.environment["REDACTION_DEMO_STRUCTURED"] == "1" {
            seedStructuredDemo()
        }
        if ProcessInfo.processInfo.environment["REDACTION_AUTOREDACT"] == "1",
           let p = ProcessInfo.processInfo.environment["REDACTION_START_PAGE"], p == "single" {
            page = .single
        }
        // Refresh GPU readout every 3s (like frontend /health/services poll)
        refreshGPU()
        gpuTimer = Timer.scheduledTimer(withTimeInterval: 3.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshGPU() }
        }
        // Model presence (Scheme B: weights live in Application Support or user-picked dir)
        refreshModelStates()
        if !nerModelPath.isEmpty == false || ProcessInfo.processInfo.environment["REDACTION_SHOW_MODEL_SETUP"] == "1" {
            showModelSetup = true
        }
        // Preload local engines in background so service dots are real and first run is fast
        Task { await warmup() }
    }

    // MARK: - Model management (Scheme B: download on first run / pick path)

    /// Re-scan the catalog: which files exist (size match) and where the models dir is.
    func refreshModelStates() {
        let store = ModelStore.shared
        var present: [String: Bool] = [:]
        for spec in ModelCatalog.all {
            present[spec.id] = store.isPresent(spec)
        }
        modelPresent = present
        modelsDirPath = store.dir.path
        resolveModelPaths()
    }

    /// True if all required models (HaS NER) are on disk.
    var requiredModelsPresent: Bool {
        ModelStore.shared.isPresent(ModelCatalog.hasNER)
    }

    /// Total download size for missing optional files, for display.
    var missingOptionalModels: [ModelSpec] {
        ModelCatalog.docLayoutFiles.filter { !ModelStore.shared.isPresent($0) }
    }

    /// Download one spec with progress; updates published state and re-resolves paths on finish.
    func downloadModel(_ spec: ModelSpec, preferMirror: Bool = true) {
        guard !modelDownloading.contains(spec.id) else { return }
        modelDownloading.insert(spec.id)
        modelDownloadState[spec.id] = 0
        modelDownloadStatus[spec.id] = L.t("正在连接…")
        let dl = downloader ?? ModelDownloader()
        downloader = dl
        dl.onProgress = { [weak self] p in
            Task { @MainActor in
                guard let self else { return }
                self.modelDownloadState[p.specID] = p.fraction
                let mb = Double(p.receivedBytes) / 1_048_576.0
                let total = Double(p.totalBytes) / 1_048_576.0
                self.modelDownloadStatus[p.specID] = String(format: "%.0f / %.0f MB", mb, total)
            }
        }
        dl.start(spec: spec, store: .shared, preferMirror: preferMirror) { [weak self] result in
            Task { @MainActor in
                guard let self else { return }
                self.modelDownloading.remove(spec.id)
                switch result {
                case .success:
                    self.modelDownloadState[spec.id] = 1
                    self.modelDownloadStatus[spec.id] = L.t("已完成")
                    self.modelPresent[spec.id] = true
                    self.resolveModelPaths()
                    // If NER just arrived, load it now
                    if spec.id == ModelCatalog.hasNER.id { Task { await self.warmup() } }
                case .failure(let err):
                    self.modelDownloadStatus[spec.id] = L.t("下载失败：") + err.localizedDescription
                }
            }
        }
    }

    func cancelModelDownload(_ spec: ModelSpec) {
        downloader?.cancel()
        modelDownloading.remove(spec.id)
        modelDownloadStatus[spec.id] = L.t("已取消")
    }

    /// Download all missing files (NER first, then DocLayout pair).
    func downloadAllMissingModels() {
        let missing = ModelCatalog.all.filter { !ModelStore.shared.isPresent($0) }
        guard !missing.isEmpty else { showModelSetup = false; return }
        downloadMissingSequentially(missing)
    }

    private func downloadMissingSequentially(_ queue: [ModelSpec]) {
        guard let next = queue.first else { return }
        downloadModel(next)
        // poll completion via status (simple chained timer)
        let deadline = Date().addingTimeInterval(3600)
        Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] timer in
            Task { @MainActor in
                guard let self else { timer.invalidate(); return }
                if !self.modelDownloading.contains(next.id) {
                    timer.invalidate()
                    if self.modelPresent[next.id] == true || Date() > deadline {
                        self.downloadMissingSequentially(Array(queue.dropFirst()))
                    }
                }
            }
        }
    }

    /// Let the user pick a directory that already contains the model files.
    func pickModelsDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = L.t("选择模型目录")
        if panel.runModal() == .OK, let url = panel.url {
            ModelStore.shared.setCustomDir(url)
            refreshModelStates()
            if requiredModelsPresent { Task { await warmup() } }
        }
    }

    func resetModelsDirectory() {
        ModelStore.shared.setCustomDir(nil)
        refreshModelStates()
    }

    /// Open the models folder in Finder (so the user can drop files manually).
    func revealModelsFolder() {
        let dir = ModelStore.shared.dir
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        NSWorkspace.shared.open(dir)
    }

    /// Call after the user manually copies files into the models dir.
    func rescanModels() {
        refreshModelStates()
        if requiredModelsPresent { Task { await warmup() } }
    }

    // MARK: - Appearance / language

    func applyAppearance() {
        let name: NSAppearance.Name = themeDark ? .darkAqua : .aqua
        NSApp?.appearance = NSAppearance(named: name)
    }

    func toggleTheme() {
        themeDark.toggle()
        UserDefaults.standard.set(themeDark ? "dark" : "light", forKey: "redaction_theme_v1")
        applyAppearance()
    }

    func toggleLanguage() {
        lang = lang == .zh ? .en : .zh
        UserDefaults.standard.set(lang.rawValue, forKey: "redaction_lang_v1")
        L.set(lang)
        objectWillChange.send()
    }

    // MARK: - Local service health (real, no fake dots)

    /// Query Metal/IOAccelerator unified-memory usage + hw.memsize, mirroring
    /// backend/app/core/gpu_memory.py `_query_gpu_memory_apple_silicon`.
    func refreshGPU() {
        var used: Int64 = 0
        var iter: io_iterator_t = 0
        if IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iter) == KERN_SUCCESS {
            var svc = IOIteratorNext(iter)
            while svc != 0 {
                if let props = IORegistryEntryCreateCFProperty(svc, "PerformanceStatistics" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? [String: Any] {
                    if let v = props["In use system memory"] as? NSNumber { used += v.int64Value }
                    else if let v = props["Alloc system memory"] as? NSNumber { used += v.int64Value }
                }
                IOObjectRelease(svc)
                svc = IOIteratorNext(iter)
            }
            IOObjectRelease(iter)
        }
        var total: Int64 = 0
        var size = MemoryLayout<Int64>.size
        if sysctlbyname("hw.memsize", nil, &size, nil, 0) == 0 {
            var v: Int64 = 0
            if sysctlbyname("hw.memsize", &v, &size, nil, 0) == 0 { total = v }
        }
        // Only publish when the displayed value actually changes: this timer fires every
        // 3s unconditionally, and each unconditional @Published write invalidated the whole
        // view tree (an occasional dropped frame in the sidebar animation).
        let usedGB = (Double(used) / 1_073_741_824.0 * 10).rounded() / 10
        let totalGB = Double(total) / 1_073_741_824.0
        if usedGB != gpuUsedGB { gpuUsedGB = usedGB }
        if totalGB != gpuTotalGB { gpuTotalGB = totalGB }
    }

    /// Load the in-process NER engine + vision pipeline once (called at launch and before use).
    /// Runs off the main thread so the window stays responsive (Metal kernel compile takes seconds).
    func warmup() async {
        guard !nerLoaded else { warmupDone = true; return }
        let eng = engines
        let ok = await Task.detached(priority: .userInitiated) { eng.ensureLoaded() }.value
        warmupDone = true
        if ok {
            nerLoaded = true
            visionLoaded = true
        } else {
            statusMessage = L.t("未找到 HaS 模型文件（可用 REDACTION_NER_MODEL 指定路径）")
            if !requiredModelsPresent { showModelSetup = true }
        }
    }

    /// Ensure shared engines are loaded (NER + OCR-HaS + visual pipeline).
    @discardableResult
    func ensureEngines() -> Bool {
        if nerLoaded { return true }
        engines.nerModelPath = nerModelPath
        engines.sealModelPath = sealModelPath
        engines.visionCompiledDir = resolveVisionModelsDir()
        engines.visionPromptsPath = (resolveVisionModelsDir() as NSString).deletingLastPathComponent + "/yoloworld_prompts.json"
        if engines.ensureLoaded() {
            nerLoaded = true
            visionLoaded = true
            return true
        }
        statusMessage = L.t("未找到 HaS 模型文件（可用 REDACTION_NER_MODEL 指定路径）")
        return false
    }

    /// Navigate to the single-file page with a clean upload stage (sidebar click never resumes a stale stage).
    func goSingle(reset: Bool = true) {
        if reset { resetToUpload() }
        page = .single
    }

    /// Seeds a small synthetic CSV dataset for UI verification (dev-only automation).
    func seedStructuredDemo() {
        if !structuredDatasets.isEmpty { return }
        let dir = FileManager.default.temporaryDirectory
        let csv = "name,phone,email,id_card,amount,city\n张建国,13811112222,wanglina@shulian.com,31010119880312456X,12000,北京\n王丽娜,13922223333,lina.wang@example.com,110105196512087892,3500,上海\n"
        let path = dir.appendingPathComponent("structured_demo.csv")
        try? csv.data(using: .utf8)?.write(to: path)
        if let ds = try? StructuredEngine.readFile(path: path.path) {
            structuredDatasets = ds
            structuredSelectedDatasetID = ds.first?.id ?? ""
            if let first = ds.first { selectStructuredDataset(first.id) }
        }
    }

    // MARK: - Config state (entity types / presets / bid)

    func loadConfigState() {
        entityTypes = ConfigStore.shared.entityTypes()
        presets = ConfigStore.shared.presets()
        bidConfig = ConfigStore.shared.bidConfig()
        bidKeepNamesText = bidConfig.lawFirmNames.joined(separator: "\n")
        structuredDatasets = loadStructuredRegistry()
        if structuredSelectedDatasetID.isEmpty, let first = structuredDatasets.first {
            structuredSelectedDatasetID = first.id
        }
        applyActivePresets()
    }

    private func applyActivePresets() {
        if let p = presets.first(where: { $0.id == activeTextPresetID }) {
            selectedTypeIDs = Set(p.entityTypeIDs)
            replacementMode = ReplacementMode(rawValue: p.replacementMode) ?? .structured
        }
    }

    func selectTextPreset(_ id: String) {
        activeTextPresetID = id
        applyActivePresets()
    }
    func selectVisionPreset(_ id: String) {
        activeVisionPresetID = id
    }

    func saveEntityTypes() {
        ConfigStore.shared.saveEntityTypes(entityTypes)
    }
    func savePresets() {
        ConfigStore.shared.savePresets(presets)
    }
    func saveBidConfig() {
        let names = bidKeepNamesText.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        bidConfig = BidConfig(lawFirmNames: names)
        ConfigStore.shared.saveBidConfig(bidConfig)
    }

    func createPreset(name: String, kind: String, entityIDs: [String], visualIDs: [String]) {
        let p = RedactionPreset(id: "custom_" + UUID().uuidString.prefix(8).lowercased(), name: name, kind: kind,
                                entityTypeIDs: entityIDs, visualTypeIDs: visualIDs, replacementMode: replacementMode.rawValue, builtIn: false)
        presets.append(p)
        savePresets()
        if kind == "text" { activeTextPresetID = p.id; applyActivePresets() } else { activeVisionPresetID = p.id }
    }

    func deletePreset(_ id: String) {
        guard let idx = presets.firstIndex(where: { $0.id == id }), !presets[idx].builtIn else { return }
        presets.remove(at: idx)
        savePresets()
    }

    func resetAllPresets() {
        ConfigStore.shared.resetPresets()
        presets = ConfigStore.shared.presets()
        ConfigStore.shared.resetEntityTypes()
        entityTypes = ConfigStore.shared.entityTypes()
    }

    // MARK: - Undo / redo for entity selection edits

    func pushUndoSnapshot() {
        selectedEntitiesUndoStack.append(entities)
        if selectedEntitiesUndoStack.count > 50 { selectedEntitiesUndoStack.removeFirst() }
        selectedEntitiesRedoStack.removeAll()
    }
    var canUndo: Bool { !selectedEntitiesUndoStack.isEmpty }
    var canRedo: Bool { !selectedEntitiesRedoStack.isEmpty }
    func undoEntities() {
        guard let prev = selectedEntitiesUndoStack.popLast() else { return }
        selectedEntitiesRedoStack.append(entities)
        entities = prev
    }
    func redoEntities() {
        guard let next = selectedEntitiesRedoStack.popLast() else { return }
        selectedEntitiesUndoStack.append(entities)
        entities = next
    }

    // MARK: - Workspace password (local single-user; no server auth)

    func changePassword(newPassword: String, oldPassword: String) -> Bool {
        guard oldPassword == UserDefaults.standard.string(forKey: "localPassword") || UserDefaults.standard.string(forKey: "localPassword") == nil else {
            passwordStatus = L.t("原密码不正确")
            return false
        }
        guard newPassword.count >= 6 else { passwordStatus = L.t("密码至少 6 位"); return false }
        UserDefaults.standard.set(newPassword, forKey: "localPassword")
        passwordStatus = L.t("密码已更新")
        return true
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
        let job = BatchJob(name: L.t("批量任务 \(jobs.count + 1)"), mode: replacementMode.rawValue, items: items)
        BatchStore.shared.upsert(job)
        jobs = BatchStore.shared.all()
        activeJobID = job.id
        runJob(job)
    }

    func runJob(_ job: BatchJob, retryFailed: Bool = false) {
        guard !batchRunning else { return }
        batchRunning = true
        let cfg = RedactionConfig(replacementMode: replacementMode)
        let outDir = (FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())).appendingPathComponent(L.t("RedactionEverything/输出"), isDirectory: true)
        try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        let runner = BatchRunner(store: .shared)
        activeRunner = runner
        let sharedEngines = engines
        Task.detached { [weak self] in
            let result = await runner.run(job: job, retryFailed: retryFailed) { item in
                var item = item
                do {
                    let insp = try await FileProcessor.inspect(path: item.path, engines: sharedEngines)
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
            await MainActor.run {
                self?.jobs = BatchStore.shared.all()
                self?.activeJobID = result.id
                self?.batchRunning = false
                self?.activeRunner = nil
                self?.statusMessage = L.t("批量完成: \(result.doneCount)/\(result.items.count)")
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

    // MARK: - Structured (库表处理) actions

    func loadStructuredRegistry() -> [StructuredDataset] {
        struct Entry: Codable {
            var id: String; var name: String; var path: String; var sourceKind: String
            var tableName: String?; var rowCount: Int; var columnCount: Int; var columns: [String]
            var createdAt: Double
        }
        let url = structuredRegistryURL()
        guard let data = try? Data(contentsOf: url),
              let entries = try? JSONDecoder().decode([Entry].self, from: data) else { return [] }
        return entries.map { StructuredDataset(id: $0.id, name: $0.name, path: $0.path, sourceKind: $0.sourceKind,
                                               tableName: $0.tableName, rowCount: $0.rowCount, columnCount: $0.columnCount,
                                               columns: $0.columns, createdAt: $0.createdAt) }
    }

    private func saveStructuredRegistry() {
        let url = structuredRegistryURL()
        let data = try? JSONEncoder().encode(structuredDatasets)
        try? data?.write(to: url, options: .atomic)
    }
    private func structuredRegistryURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = base.appendingPathComponent("RedactionEverything", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("structured_datasets.json")
    }
    private func structuredPolicyURL(_ datasetID: String) -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return base.appendingPathComponent("RedactionEverything/structured_policies/", isDirectory: true)
            .appendingPathComponent("\(datasetID).json")
    }

    func pickStructuredFiles() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.commaSeparatedText, .json, .init(filenameExtension: "jsonl")!,
                                      .init(filenameExtension: "sqlite")!, .init(filenameExtension: "db")!]
        guard panel.runModal() == .OK else { return }
        var added = 0
        for url in panel.urls {
            do {
                let ds = try StructuredEngine.readFile(path: url.path)
                for d in ds {
                    if !structuredDatasets.contains(where: { $0.path == d.path && $0.tableName == d.tableName }) {
                        structuredDatasets.append(d)
                        added += 1
                    }
                }
            } catch {
                structuredMessage = L.t("导入失败 \(url.lastPathComponent): \(error.localizedDescription)")
            }
        }
        if added > 0 {
            saveStructuredRegistry()
            structuredMessage = L.t("已导入 \(added) 个数据集")
            if structuredSelectedDatasetID.isEmpty { structuredSelectedDatasetID = structuredDatasets.first?.id ?? "" }
            if let first = structuredDatasets.last { selectStructuredDataset(first.id) }
        }
    }

    func selectStructuredDataset(_ id: String) {
        structuredSelectedDatasetID = id
        guard let ds = structuredDatasets.first(where: { $0.id == id }) else { return }
        if structuredProfiles[id] == nil {
            do {
                let table = try StructuredEngine.loadRows(ds, limit: 500)
                let profiles = StructuredEngine.profile(ds, table: table)
                structuredProfiles[id] = profiles
                let saved = loadStructuredPolicy(id)
                structuredPolicies[id] = saved ?? StructuredEngine.defaultPolicy(profiles)
            } catch {
                structuredMessage = L.t("画像失败: \(error.localizedDescription)")
            }
        }
        refreshStructuredPreview()
    }

    func loadStructuredPolicy(_ id: String) -> [StructuredColumnPolicy]? {
        let url = structuredPolicyURL(id)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode([StructuredColumnPolicy].self, from: data)
    }

    func saveStructuredPolicy() {
        let id = structuredSelectedDatasetID
        guard let policy = structuredPolicies[id] else { return }
        let url = structuredPolicyURL(id)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(policy).write(to: url, options: .atomic)
        structuredMessage = L.t("策略已保存")
    }

    func updateStructuredPolicy(column: String, action: String? = nil, enabled: Bool? = nil) {
        let id = structuredSelectedDatasetID
        guard var list = structuredPolicies[id] else { return }
        if let idx = list.firstIndex(where: { $0.column == column }) {
            if let action { list[idx].action = action; list[idx].enabled = action != "keep" }
            if let enabled { list[idx].enabled = enabled }
        }
        structuredPolicies[id] = list
    }

    func refreshStructuredPreview(limit: Int = 50) {
        let id = structuredSelectedDatasetID
        guard let ds = structuredDatasets.first(where: { $0.id == id }) else {
            structuredPreviewRows = []; structuredPreviewColumns = []; return
        }
        do {
            let table = try StructuredEngine.loadRows(ds, limit: limit)
            let policy = structuredPolicies[id] ?? []
            structuredPreviewColumns = table.columns
            structuredPreviewRows = table.rows.map { row in
                (original: row, redacted: StructuredEngine.redactRow(row, policy: policy, datasetID: id))
            }
        } catch {
            structuredMessage = L.t("预览失败: \(error.localizedDescription)")
        }
    }

    func exportStructuredDataset() {
        let id = structuredSelectedDatasetID
        guard let ds = structuredDatasets.first(where: { $0.id == id }) else { return }
        let policy = structuredPolicies[id] ?? []
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "redacted_\((ds.name as NSString).deletingPathExtension).csv"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try StructuredEngine.exportCSV(dataset: ds, policy: policy)
            try data.write(to: url)
            structuredMessage = L.t("已导出 \(url.lastPathComponent)")
        } catch {
            structuredMessage = L.t("导出失败: \(error.localizedDescription)")
        }
    }

    func deleteStructuredDataset(_ id: String) {
        structuredDatasets.removeAll { $0.id == id }
        structuredProfiles[id] = nil
        structuredPolicies[id] = nil
        try? FileManager.default.removeItem(at: structuredPolicyURL(id))
        saveStructuredRegistry()
        if structuredSelectedDatasetID == id { structuredSelectedDatasetID = structuredDatasets.first?.id ?? "" }
    }

    // MARK: - Jobs / history helpers

    func deleteJobResult(_ jobID: UUID) {
        deleteJob(jobID)
    }

    func openOutputFolder(_ path: String) {
        NSWorkspace.shared.selectFile(path, inFileViewerRootedAtPath: "")
    }

    func killAllJobs() {
        jobs.removeAll()
        BatchStore.shared.save()
    }

    // MARK: - Derived

    var fileSizeLabel: String {
        guard let d = fileData else { return "—" }
        return ByteCountFormatter.string(fromByteCount: Int64(d.count), countStyle: .file)
    }
    var isScannedKind: Bool { kind == "image" || kind == "pdf_scanned" }
    var modelEngineError: String { statusMessage.isEmpty ? L.t("未找到 HaS 模型文件（可用 REDACTION_NER_MODEL 指定路径）") : statusMessage }
    var hasFile: Bool { fileURL != nil }
    var selectedCount: Int { entities.filter { $0.selected }.count }
    var totalCount: Int { entities.count }

    var statusLabel: String {
        if hasError { return L.t("识别失败") }
        if busy { return L.t("识别中") }
        if entities.isEmpty { return hasFile ? L.t("无识别结果") : L.t("待上传") }
        return L.t("待复核")
    }

    var kindLabel: String {
        switch kind {
        case "txt": return "TXT"
        case "docx": return "DOCX"
        case "pdf_text": return L.t("PDF · 文本层")
        case "pdf_scanned": return L.t("PDF · 扫描件")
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
        let zh = TypeRegistry.shared.name(for: t) ?? t
        return L.entityName(t, zh: zh.isEmpty ? t : zh)
    }

    func sourceLabel(_ s: EntitySource?) -> String {
        switch s {
        case .regex: return L.t("正则")
        case .manual: return L.t("手动")
        case .rule: return L.t("规则")
        case .visual: return L.t("视觉模型")
        default: return L.t("语义模型")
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
        let store = ModelStore.shared
        var nerCandidates: [String] = [env["REDACTION_NER_MODEL"] ?? ""]
        var sealCandidates: [String] = [env["REDACTION_SEAL_MODEL"] ?? ""]
        // 1) downloaded models (Application Support or user-picked dir); accepts catalog name + aliases
        if let p = store.existingPath(for: ModelCatalog.hasNER) { nerCandidates.append(p.path) }
        if let p = store.existingPath(for: ModelCatalog.docLayout) { sealCandidates.append(p.path) }
        // 2) bundle (if built with --with-models)
        if let res = Bundle.main.resourceURL {
            nerCandidates.append(res.appendingPathComponent("models/has/has_4.0_0.6B.Q8_0.gguf").path)
            sealCandidates.append(res.appendingPathComponent("models/vision/pp_doclayoutv3/PP-DocLayoutV3.onnx").path)
        }
        // 3) repo-relative (dev)
        for root in searchRoots() {
            nerCandidates.append(root.appendingPathComponent(relNer).path)
            sealCandidates.append(root.appendingPathComponent(relSeal).path)
        }
        nerCandidates = nerCandidates.filter { !$0.isEmpty }
        sealCandidates = sealCandidates.filter { !$0.isEmpty }
        nerModelPath = nerCandidates.first { FileManager.default.fileExists(atPath: $0) } ?? ""
        sealModelPath = sealCandidates.first { FileManager.default.fileExists(atPath: $0) } ?? ""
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
            page = .single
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
            statusMessage = L.t("解析中…")
            stage = .loading
            Task { await process() }
        } catch {
            hasError = true
            statusMessage = L.t("读取失败: \(error.localizedDescription)")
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
        let detectedKind = detectKind(name: url.lastPathComponent, data: data)
        self.kind = detectedKind
        defer { busy = false }
        do {
            // Multi-page aware native pipeline (same code path as batch/CLI): OCR+HaS NER,
            // visual features (seal/signature) as selectable entities, RuleEngine identity
            // superset, coref toggle honoured.
            guard ensureEngines() else { hasError = true; statusMessage = modelEngineError; stage = .preview; return }
            let opts = InspectOptions(corefEnabled: corefEnabled, enableVisual: true)
            let insp = try await FileProcessor.inspect(path: url.path, engines: engines, options: opts)
            kind = insp.kind
            self.kind = insp.kind
            pageCount = insp.pageCount
            content = insp.content
            entities = insp.entities
            regions = insp.regions
            if insp.kind == "image" {
                pageSize = CGSize(width: insp.pageSize.width, height: insp.pageSize.height)
                previewImage = NSImage(data: data)
            } else if insp.kind == "pdf_scanned" {
                pageSize = CGSize(width: insp.pageSize.width, height: insp.pageSize.height)
                previewImage = previewImageForScanPage(data: data, dpi: 150)
            }
            statusMessage = entities.isEmpty ? L.t("未识别到敏感信息") : L.t("识别到 \(entities.count) 处敏感信息")
            stage = .preview
            addRecent(hasOutput: false)
            if ProcessInfo.processInfo.environment["REDACTION_AUTOREDACT"] == "1" { startRedaction() }
        } catch {
            hasError = true
            statusMessage = L.t("处理失败: \(error.localizedDescription)")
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
            let label: String = b.category == "official_seal" ? L.t("公章") : L.t("签字")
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
        pushUndoSnapshot()
        guard let idx = entities.firstIndex(where: { $0.id == entity.id }) else { return }
        entities[idx].selected.toggle()
    }
    func selectAll(_ value: Bool) {
        pushUndoSnapshot()
        for i in entities.indices { entities[i].selected = value }
    }
    func toggleType(_ id: String) {
        if selectedTypeIDs.contains(id) { selectedTypeIDs.remove(id) } else { selectedTypeIDs.insert(id) }
    }

    // MARK: - Redact (preview result stage)

    func startRedaction() {
        guard let url = fileURL else { return }
        do {
            let insp = Inspection(kind: kind, content: content, pageCount: pageCount,
                                  entities: entities, regions: regions,
                                  pageSize: (Int(pageSize.width), Int(pageSize.height)))
            var cfg = RedactionConfig(replacementMode: replacementMode,
                                      imageRedactionMethod: imageMethod.rawValue,
                                      watermarkText: watermarkText.isEmpty ? nil : watermarkText)
            cfg.bidMode = bidMode
            cfg.bidKeepNames = bidKeepNamesText.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            let outcome = try FileProcessor.redact(path: url.path, inspection: insp, config: cfg, selectedEntityIDs: Set(entities.filter { $0.selected }.map { $0.id }))
            var out = RedactionOutcome()
            out.entityMap = outcome.entityMap
            out.redactedCount = outcome.redactedCount
            out.redactedText = outcome.redactedText
            out.outputData = outcome.outputData
            out.outputName = outcome.outputName
            out.outputExtension = (outcome.outputName as NSString).pathExtension
            if kind == "image" || kind == "pdf_scanned" {
                // preview of redacted image (first page) for the result stage
                if let img = NSImage(data: outcome.outputData) { out.redactedImage = img }
            }
            self.outcome = out
            addRecent(hasOutput: true)
            statusMessage = L.t("匿名化完成，共处理 \(out.redactedCount) 处")
            stage = .result
        } catch {
            hasError = true
            statusMessage = L.t("匿名化失败: \(error.localizedDescription)")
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
                statusMessage = L.t("已保存: \(url.lastPathComponent)")
            } catch {
                statusMessage = L.t("保存失败: \(error.localizedDescription)")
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
