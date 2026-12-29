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
    var sourcePages: [Int] = []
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
    @Published private(set) var reviewPage = 1
    @Published private(set) var previewLoading = false
    @Published private(set) var resultImage: NSImage?
    @Published private(set) var completedPages = 0
    @Published private(set) var exporting = false
    private var inspection: Inspection?
    private var operation: Task<Void, Never>?
    private var previewTask: Task<Void, Never>?
    private var batchTask: Task<Void, Never>?
    var sourcePage: Int {
        if stage == .result, let pages = outcome?.sourcePages, pages.indices.contains(reviewPage - 1) {
            return pages[reviewPage - 1]
        }
        return reviewPage
    }
    var reviewCount: Int {
        if stage == .result, let pages = outcome?.sourcePages, !pages.isEmpty { return pages.count }
        return pageCount
    }
    var pageSize: CGSize {
        guard let size = inspection?.pageSizes[sourcePage] ?? inspection?.pageSize else { return .zero }
        return CGSize(width: size.width, height: size.height)
    }
    private(set) var unlocatedIDs = Set<String>()
    private var bidNames: [String] {
        bidKeepNamesText.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
    private var redactionConfig: RedactionConfig {
        RedactionConfig(replacementMode: replacementMode, bidMode: bidMode, bidKeepNames: bidNames,
                        imageRedactionMethod: imageMethod.rawValue, watermarkText: watermarkText.isEmpty ? nil : watermarkText)
    }
    var effectiveEntities: [Entity] {
        Inspection.effectiveEntities(entities, config: redactionConfig)
    }
    var visibleRegions: [SensitiveRegion] {
        let page = sourcePage
        return Inspection.selectedRegions(regions.filter { $0.page == page },
                                          for: effectiveEntities.filter { $0.page == page })
    }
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
    private var engines = NativeEngines()
    private let engineWork = DispatchGroup()
    private var terminating = false
    private var activeRunner: BatchRunner?
    private var gpuTimer: Timer?

    init() {
        selectedTypeIDs = Set(HybridNERService.defaultEntityTypes().map { $0.id })
        // Persisted UI prefs (mirror frontend localStorage keys)
        if let t = UserDefaults.standard.string(forKey: "redaction_theme_v1"), t == "dark" { themeDark = true }
        if let l = UserDefaults.standard.string(forKey: "redaction_lang_v1"), l == "en" { lang = .en }
        L.set(lang)
        applyAppearance()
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
        if nerModelPath.isEmpty || ProcessInfo.processInfo.environment["REDACTION_SHOW_MODEL_SETUP"] == "1" {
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
        let next = NativeEngines()
        if next.nerModelPath != nerModelPath || next.sealModelPath != sealModelPath ||
            next.visionCompiledDir != engines.visionCompiledDir {
            // Existing jobs retain their own engines. New work sees the new paths.
            engines = next
            nerLoaded = false
            warmupDone = false
            visionLoaded = false
        }
        nerModelPath = engines.nerModelPath
        sealModelPath = engines.sealModelPath
        present[ModelCatalog.hasNER.id] = !nerModelPath.isEmpty
        if !sealModelPath.isEmpty {
            present[ModelCatalog.docLayout.id] = true
            present[ModelCatalog.docLayoutData.id] = FileManager.default.fileExists(atPath: sealModelPath + ".data")
        }
        modelPresent = present
        modelsDirPath = store.dir.path
    }

    /// True if all required models (HaS NER) are on disk.
    var requiredModelsPresent: Bool {
        !nerModelPath.isEmpty
    }

    /// Total download size for missing optional files, for display.
    var missingOptionalModels: [ModelSpec] {
        ModelCatalog.docLayoutFiles.filter { modelPresent[$0.id] != true }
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
                    self.refreshModelStates()
                    if self.requiredModelsPresent { Task { await self.warmup() } }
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
        let missing = ModelCatalog.all.filter { modelPresent[$0.id] != true }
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
        rescanModels()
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

    /// Warm up the NER engine. Only scanned documents need the vision models.
    /// Runs off the main thread so the window stays responsive (Metal kernel compile takes seconds).
    func warmup() async {
        guard !terminating else { return }
        guard !nerLoaded else { warmupDone = true; return }
        engineWork.enter()
        defer { engineWork.leave() }
        let eng = engines
        let ok = await Task.detached(priority: .userInitiated) { eng.ensureLoaded() }.value
        guard eng === engines else { return }
        warmupDone = true
        visionLoaded = FileManager.default.fileExists(atPath: eng.visionCompiledDir + "/signature_yolo11n_1024_nms.mlmodelc")
        if ok {
            nerLoaded = true
        } else {
            statusMessage = L.t("未找到 HaS 模型文件（可用 REDACTION_NER_MODEL 指定路径）")
            if !requiredModelsPresent { showModelSetup = true }
        }
    }

    /// Metal can abort on exit if its static teardown runs with live model buffers.
    /// Include previously cancelled documents still returning from native inference.
    func prepareForTermination() async {
        terminating = true
        gpuTimer?.invalidate()
        operation?.cancel()
        batchTask?.cancel()
        activeRunner?.cancel()
        previewTask?.cancel()
        await withCheckedContinuation { continuation in
            engineWork.notify(queue: .main) { continuation.resume() }
        }
        engines.shutdown()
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
        bidConfig = BidConfig(lawFirmNames: bidNames)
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
        activeJobID = job.id
        batchTask = Task {
            guard !terminating else { return }
            engineWork.enter()
            defer { engineWork.leave() }
            let result = await runner.run(job: job, retryFailed: retryFailed) { item in
                var item = item
                do {
                    try Task.checkCancellation()
                    let url = URL(fileURLWithPath: item.path)
                    let data = try Data(contentsOf: url)
                    let insp = try await FileProcessor.inspect(name: url.lastPathComponent, data: data, engines: sharedEngines)
                    let outcome = try FileProcessor.redact(name: url.lastPathComponent, data: data, inspection: insp, config: cfg)
                    try Task.checkCancellation()
                    var outURL = outDir.appendingPathComponent(outcome.outputName)
                    if FileManager.default.fileExists(atPath: outURL.path) {
                        outURL = outDir.appendingPathComponent(item.id.uuidString + "_" + outcome.outputName)
                    }
                    try outcome.outputData.write(to: outURL, options: .withoutOverwriting)
                    item.stage = .done
                    item.entityCount = insp.entities.count
                    item.redactedCount = outcome.redactedCount
                    item.outputPath = outURL.path
                    item.finishedAt = Date().timeIntervalSince1970
                } catch is CancellationError {
                    item.stage = .queued
                    item.startedAt = nil
                } catch {
                    item.stage = .failed
                    item.error = error.localizedDescription
                    item.finishedAt = Date().timeIntervalSince1970
                }
                return item
            }
            jobs = BatchStore.shared.all()
            activeJobID = result.id
            batchRunning = false
            activeRunner = nil
            batchTask = nil
            statusMessage = result.cancelled ? L.t("已取消") : L.t("批量完成: \(result.doneCount)/\(result.items.count)")
        }
    }

    func cancelBatch() {
        batchTask?.cancel()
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
    var hasFile: Bool { fileURL != nil }
    var selectedCount: Int { effectiveEntities.lazy.filter { $0.selected && !self.unlocatedIDs.contains($0.id) }.count }
    var totalCount: Int { entities.count }

    var statusLabel: String {
        if hasError { return L.t("识别失败") }
        if exporting { return L.t("正在生成脱敏文件…") }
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
        if t == "manual_region" { return L.t("框选区域") }
        if t == "official_seal" { return L.t("公章") }
        if t == "signature" { return L.t("签字") }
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
        resetToUpload()
        page = .single
        fileURL = url
        fileName = url.lastPathComponent
        query = ""
        beginInspection(url)
    }

    func reprocess() {
        guard let url = fileURL, !busy else { return }
        open(url: url)
    }

    func resetToUpload() {
        operation?.cancel()
        previewTask?.cancel()
        operation = nil
        previewTask = nil
        inspection = nil
        unlocatedIDs = []
        fileURL = nil
        fileData = nil
        fileName = ""
        kind = ""
        content = ""
        entities = []
        regions = []
        selectedEntitiesUndoStack = []
        selectedEntitiesRedoStack = []
        previewImage = nil
        resultImage = nil
        previewLoading = false
        reviewPage = 1
        pageCount = 0
        completedPages = 0
        outcome = nil
        hasError = false
        busy = false
        exporting = false
        statusMessage = ""
        stage = .upload
    }

    private nonisolated static func readDocument(_ url: URL) async throws -> Data {
        try Task.checkCancellation()
        return try Data(contentsOf: url)
    }

    private func beginInspection(_ url: URL) {
        busy = true
        statusMessage = L.t("解析中…")
        stage = .loading
        let options = InspectOptions(corefEnabled: corefEnabled)
        let engine = engines
        operation = Task {
            guard !terminating else { return }
            engineWork.enter()
            defer { engineWork.leave() }
            do {
                // Keep the same bytes for recognition, review and final export.
                let data = try await Self.readDocument(url)
                try Task.checkCancellation()
                fileData = data
                let result = try await FileProcessor.inspect(name: url.lastPathComponent, data: data,
                                                             engines: engine, options: options) {
                    [weak self] completed, total in
                    await self?.reportProgress(completed, total: total)
                }
                try Task.checkCancellation()
                inspection = result
                unlocatedIDs = result.unlocatedEntityIDs
                kind = result.kind
                pageCount = result.pageCount
                content = result.content
                entities = result.entities
                regions = result.regions
                if engine === engines, isScannedKind { visionLoaded = engine.visual?.hasSignatureModel == true }
                statusMessage = entities.isEmpty ? L.t("未识别到敏感信息") : L.t("识别到 \(entities.count) 处敏感信息")
                stage = .preview
                busy = false
                addRecent(hasOutput: false)
                if ProcessInfo.processInfo.environment["REDACTION_AUTOREDACT"] == "1" { startRedaction() }
                else if isScannedKind { displayPage(1) }
            } catch {
                guard !Task.isCancelled else { return }
                hasError = true
                busy = false
                statusMessage = L.t("处理失败: \(error.localizedDescription)")
                stage = .preview
            }
        }
    }

    private func reportProgress(_ completed: Int, total: Int) {
        guard !Task.isCancelled else { return }
        pageCount = total
        completedPages = completed
        statusMessage = L.t("正在识别…")
    }

    private func addRecent(hasOutput: Bool) {
        guard let name = fileURL?.lastPathComponent else { return }
        recentFiles.removeAll { $0.name == name }
        recentFiles.insert(RecentFile(name: name, kind: kind, hasOutput: hasOutput), at: 0)
        if recentFiles.count > 5 { recentFiles = Array(recentFiles.prefix(5)) }
    }

    /// Only the visible pair of pages is retained. Cancelled renders never
    /// publish into a newer document, even when the page number is identical.
    func displayPage(_ number: Int) {
        guard isScannedKind, (1...max(1, reviewCount)).contains(number), let data = fileData else { return }
        previewTask?.cancel()
        reviewPage = number
        previewImage = nil
        resultImage = nil
        let redacted = stage == .result ? outcome?.outputData : nil
        if kind == "image" {
            previewImage = NSImage(data: data)
            resultImage = redacted.flatMap { NSImage(data: $0) }
            return
        }
        let original = sourcePage
        previewLoading = true
        previewTask = Task {
            let left = await Self.renderPage(data, number: original)
            guard !Task.isCancelled else { return }
            if let redacted {
                let right = await Self.renderPage(redacted, number: number)
                guard !Task.isCancelled else { return }
                resultImage = right.map { NSImage(cgImage: $0, size: .zero) }
            }
            previewImage = left.map { NSImage(cgImage: $0, size: .zero) }
            previewLoading = false
        }
    }

    private nonisolated static func renderPage(_ data: Data, number: Int) async -> CGImage? {
        guard !Task.isCancelled,
              let bitmap = try? pdfiumRenderPage(data: data, pageIndex: number - 1, dpi: 150) else { return nil }
        return FileProcessor.cgImageFromBGRA(bitmap)
    }

    func returnToReview() {
        let original = sourcePage
        stage = .preview
        outcome = nil
        displayPage(original)
    }

    // MARK: - Review actions

    /// The image overlay supplies top-left coordinates in display points.
    /// Store rectangles by immutable ID so undo/redo only needs entity snapshots.
    func addManualRegion(_ rect: CGRect, in display: CGSize, page: Int) {
        guard stage == .preview, isScannedKind, page == sourcePage, previewImage != nil,
              display.width > 0, display.height > 0, pageSize.width > 0, pageSize.height > 0 else { return }
        let clip = rect.standardized.intersection(CGRect(origin: .zero, size: display))
        guard !clip.isNull, clip.width >= 2, clip.height >= 2 else { return }
        let sx = pageSize.width / display.width, sy = pageSize.height / display.height
        let x = Int(floor(clip.minX * sx)), y = Int(floor(clip.minY * sy))
        let right = min(Int(pageSize.width), Int(ceil(clip.maxX * sx)))
        let bottom = min(Int(pageSize.height), Int(ceil(clip.maxY * sy)))
        let id = UUID().uuidString
        let number = regions.lazy.filter { $0.source == "manual" }.count + 1
        let label = "\(L.t("框选区域")) #\(number)"
        var box = SensitiveRegion(text: label, entityType: "manual_region", left: x, top: y,
                                  width: right - x, height: bottom - y,
                                  confidence: 1, source: "manual", page: page)
        box.entityID = id
        pushUndoSnapshot()
        regions.append(box)
        entities.insert(Entity(id: id, text: label, type: box.entityType, start: 0, end: 0,
                               page: page, source: .manual), at: 0)
    }

    func toggle(_ entity: Entity) {
        pushUndoSnapshot()
        guard let idx = entities.firstIndex(where: { $0.id == entity.id }) else { return }
        entities[idx].selected.toggle()
    }
    func select(_ rows: [Entity], value: Bool) {
        let ids = Set(rows.map(\.id))
        guard entities.contains(where: { ids.contains($0.id) && $0.selected != value }) else { return }
        pushUndoSnapshot()
        var updated = entities
        for i in updated.indices where ids.contains(updated[i].id) {
            updated[i].selected = value
        }
        entities = updated
    }
    func toggleType(_ id: String) {
        if selectedTypeIDs.contains(id) { selectedTypeIDs.remove(id) } else { selectedTypeIDs.insert(id) }
    }

    // MARK: - Redact (preview result stage)

    func startRedaction() {
        guard !busy, let data = fileData, var snapshot = inspection else { return }
        snapshot.entities = entities
        snapshot.regions = regions
        let config = redactionConfig
        let name = fileName
        busy = true
        exporting = true
        hasError = false
        statusMessage = L.t("正在生成脱敏文件…")
        stage = .loading
        operation = Task {
            do {
                let result = try await Self.generate(name, data: data, inspection: snapshot, config: config)
                try Task.checkCancellation()
                var out = RedactionOutcome()
                out.entityMap = result.entityMap
                out.redactedCount = result.redactedCount
                out.redactedText = result.redactedText
                out.outputData = result.outputData
                out.outputName = result.outputName
                out.outputExtension = (result.outputName as NSString).pathExtension
                out.sourcePages = result.sourcePages
                outcome = out
                addRecent(hasOutput: true)
                statusMessage = L.t("匿名化完成，共处理 \(out.redactedCount) 处")
                stage = .result
                displayPage((out.sourcePages.firstIndex(of: reviewPage) ?? 0) + 1)
            } catch {
                guard !Task.isCancelled else { return }
                hasError = true
                statusMessage = L.t("匿名化失败: \(error.localizedDescription)")
                stage = .preview
                displayPage(reviewPage)
            }
            exporting = false
            busy = false
        }
    }

    private nonisolated static func generate(_ name: String, data: Data, inspection: Inspection,
                                             config: RedactionConfig) async throws -> RedactionPipeline.RedactionOutcome {
        try FileProcessor.redact(name: name, data: data, inspection: inspection, config: config)
    }

    func cancelOperation() {
        guard exporting else { resetToUpload(); return }
        operation?.cancel()
        busy = false
        exporting = false
        statusMessage = L.t("已取消")
        stage = .preview
        displayPage(reviewPage)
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
