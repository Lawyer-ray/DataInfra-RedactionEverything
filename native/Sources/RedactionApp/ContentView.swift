import SwiftUI
import AppKit
import RedactionCore
import RedactionOCR
import RedactionPipeline
import RedactionNER

/// Native SwiftUI port of the real frontend (frontend/src):
/// Layout = Sidebar (210px = 15rem @14px root, frontend sidebar.tsx) + inset content: AppHeader (h48) + Playground page.
/// Preview stage = toolbar + paper/graph area (left) + entity panel (344px right).
/// Result stage = black hero banner + compare view + mapping rail.
struct ContentView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var sidebar: SidebarState

    var body: some View {
        HStack(spacing: 0) {
            // Sidebar collapse state lives in its own SidebarState (not AppModel) so the
            // animation doesn't republish to every view observing the model. The sidebar body
            // stays mounted at a fixed 210pt content width and is clipped while its HStack
            // slot animates 210 <-> 0.
            SidebarView()
                .frame(width: 210, alignment: .leading)
                .frame(width: sidebar.collapsed ? 0 : 210, alignment: .leading)
                .clipped()
            Divider().overlay(DS.border)
            VStack(spacing: 0) {
                AppHeaderView()
                Divider().overlay(DS.border)
                mainContent
            }
            .background(DS.background)
        }
        .animation(.easeInOut(duration: 0.18), value: sidebar.collapsed)
        .background(DS.shellBg)
        .sheet(isPresented: $model.showModelSetup) { ModelSetupSheet() }
    }

    @ViewBuilder
    private var mainContent: some View {
        switch model.page {
        case .start:
            StartPageView()
        case .single:
            switch model.stage {
            case .upload: UploadStageView()
            case .loading: LoadingStageView()
            case .preview: PreviewStageView()
            case .result: ResultStageView()
            }
        case .batch:
            BatchPageView()
        case .structured:
            StructuredPageView()
        case .jobs:
            JobsPageView()
        case .history:
            HistoryPageView()
        case .settings:
            SettingsPageView()
        case .settingsPreset:
            PresetPageView()
        }
    }
}

// MARK: - Sidebar (210px, bg #f5f5f6) — mirrors app-sidebar.tsx (SIDEBAR_WIDTH = 15rem)

struct SidebarView: View {
    @EnvironmentObject var model: AppModel

    private var activeKey: String {
        switch model.page {
        case .start: return "start"
        case .single: return "single"
        case .batch: return "batch"
        case .structured: return "structured"
        case .jobs: return "jobs"
        case .history: return "history"
        case .settings, .settingsPreset: return "settings"
        }
    }

    private var workflow: [(icon: String, label: String, key: String)] {
        [
            ("house", L.t("开始"), "start"),
            ("play.circle", L.t("处理单个文件"), "single"),
            ("square.stack", L.t("批量处理"), "batch"),
            ("cylinder.split.1x2", L.t("库表处理"), "structured"),
            ("checklist", L.t("任务中心"), "jobs"),
            ("clock", L.t("处理结果"), "history"),
        ]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Brand header — simple shield mark + name (mirrors brand-logo.svg / sidebar header)
            HStack(spacing: 8) {
                BrandMark()
                    .frame(width: 20, height: 20)
                Text(L.t("非结构化数据处理中台"))
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(DS.sidebarForegroundStrong)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .frame(height: 44)
            .padding(.top, 6)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    sideGroup(L.t("处理流程")) {
                        ForEach(workflow, id: \.key) { item in
                            DSNavItem(icon: item.icon, label: item.label, active: activeKey == item.key) {
                                switch item.key {
                                case "single": model.goSingle()
                                case "batch": model.page = .batch
                                case "structured": model.page = .structured
                                case "history": model.page = .history
                                case "start": model.page = .start
                                case "jobs": model.page = .jobs
                                default: break
                                }
                            }
                        }
                    }
                    if !model.recentFiles.isEmpty {
                        sideGroup(L.t("最近文稿")) {
                            ForEach(model.recentFiles) { file in
                                HStack(spacing: 8) {
                                    Circle()
                                        .fill(file.hasOutput ? DS.sigOk : DS.sigWarn)
                                        .frame(width: 6, height: 6)
                                    Text(file.name)
                                        .font(.system(size: DS.text2xs))
                                        .foregroundStyle(DS.mutedForeground)
                                        .lineLimit(1)
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 8)
                                .frame(height: 28)
                            }
                        }
                    }
                    sideGroup(L.t("配置")) {
                        DSNavItem(icon: "slider.horizontal.3", label: L.t("识别项设置"), active: activeKey == "settings") { model.page = .settings }
                        DSNavItem(icon: "list.bullet.rectangle", label: L.t("配置清单设置"), active: activeKey == "preset") { model.page = .settingsPreset }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.top, 8)
            }

            Spacer(minLength: 0)

            // Service status footer — real in-process services (不可用显示检查中/离线)
            VStack(alignment: .leading, spacing: 4) {
                serviceRow(L.t("文字识别服务"), value: model.ocrReady ? "GPU" : "—", online: model.ocrReady)
                serviceRow(L.t("文本语义服务"), value: model.nerLoaded ? "GPU" : (model.warmupDone ? "—" : L.t("加载中")), online: model.nerLoaded)
                serviceRow(L.t("视觉特征服务"), value: model.visionLoaded ? "Core ML" : (model.warmupDone ? "—" : L.t("加载中")), online: model.visionLoaded)
                serviceRow("GPU", value: model.gpuTotalGB > 0 ? String(format: "%.1f/%.1f GB", model.gpuUsedGB, model.gpuTotalGB) : "—", online: model.gpuTotalGB > 0)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .overlay(alignment: .top) { Divider().overlay(DS.sidebarBorder) }
        }
        .background(DS.sidebarBg)
    }

    private func sideGroup<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(DS.mutedForeground.opacity(0.75))
                .padding(.horizontal, 8)
                .padding(.bottom, 2)
            content()
        }
    }

    private func serviceRow(_ name: String, value: String, online: Bool) -> some View {
        HStack(spacing: 6) {
            Circle().fill(online ? DS.sigOk : DS.sigWarn).frame(width: 6, height: 6)
            Text(name).font(.system(size: 11)).foregroundStyle(DS.sidebarForeground).lineLimit(1)
            Spacer()
            Text(value).font(.system(size: 10, design: .monospaced)).foregroundStyle(DS.mutedForeground)
        }
        .frame(height: 18)
    }
}

// MARK: - App header (h48) — mirrors app-header.tsx

struct AppHeaderView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var sidebar: SidebarState
    @State private var search = ""

    private var pageTitle: String {
        switch model.page {
        case .start: return L.t("开始")
        case .single: return L.t("处理单个文件")
        case .batch: return L.t("批量处理")
        case .structured: return L.t("库表处理")
        case .jobs: return L.t("任务中心")
        case .history: return L.t("处理结果")
        case .settings: return L.t("识别项设置")
        case .settingsPreset: return L.t("配置清单设置")
        }
    }

    private var allOnline: Bool { model.nerLoaded && model.visionLoaded && model.ocrReady }

    var body: some View {
        HStack(spacing: 10) {
            // sidebar trigger (collapsible, mirrors SidebarTrigger)
            Button { sidebar.toggle() } label: {
                Image(systemName: "sidebar.left")
                    .font(.system(size: 12))
                    .foregroundStyle(DS.mutedForeground)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(DSPressStyle())
            .help(L.t("收起侧边栏"))
            .accessibilityIdentifier("sidebar-toggle")
            Rectangle().fill(DS.border).frame(width: 1, height: 14)
            // breadcrumb
            HStack(spacing: 6) {
                Text(model.page == .settings ? L.t("配置") : L.t("处理流程")).font(.system(size: DS.text2xs)).foregroundStyle(DS.mutedForeground)
                Text("/").font(.system(size: DS.text2xs)).foregroundStyle(DS.mutedForeground.opacity(0.5))
                Text(pageTitle).font(.system(size: DS.text2xs, weight: .medium)).foregroundStyle(DS.foreground)
            }
            Spacer()
            DSSearchField(text: $model.headerSearchQuery)
                .onSubmit {
                    // jump to single-file entity search via query
                    model.page = .single
                    model.query = model.headerSearchQuery
                }
            // health dot (real)
            Circle().fill(allOnline ? DS.sigOk : (model.warmupDone ? DS.sigWarn : DS.sigIdle))
                .frame(width: 6, height: 6)
                .help(allOnline ? L.t("流程可用") : L.t("服务加载中"))
            Button { model.toggleTheme() } label: { headerGhost(model.themeDark ? "sun.max" : "moon") }
                .buttonStyle(DSPressStyle())
                .help(model.themeDark ? L.t("浅色模式") : L.t("暗夜模式"))
                .accessibilityIdentifier("theme-toggle")
            Button { model.toggleLanguage() } label: { headerGhost("globe", text: model.lang == .zh ? L.t("切换英文") : L.t("中文")) }
                .buttonStyle(DSPressStyle())
                .accessibilityIdentifier("lang-toggle")
            Rectangle().fill(DS.border).frame(width: 1, height: 14)
            Button { model.showPasswordSheet = true } label: { headerGhost("key", text: L.t("修改密码")) }
                .buttonStyle(DSPressStyle())
            Button { model.page = .start } label: { headerGhost("rectangle.portrait.and.arrow.right", text: L.t("退出登录")) }
                .buttonStyle(DSPressStyle())
        }
        .padding(.horizontal, 14)
        .frame(height: 48)
        .background(DS.background.opacity(0.9))
        .sheet(isPresented: $model.showPasswordSheet) { PasswordSheet() }
    }

    private func headerGhost(_ icon: String, text: String? = nil) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon).font(.system(size: 11))
            if let text { Text(text).font(.system(size: DS.text2xs)) }
        }
        .foregroundStyle(DS.mutedForeground)
        .padding(.horizontal, 4)
        .frame(height: 28)
    }
}


// MARK: - First-run model setup sheet (Scheme B: weights not bundled in .app)

struct ModelSetupSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    Image(systemName: "arrow.down.circle")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(DS.foreground)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L.t("首次运行：需要准备大模型")).font(.system(size: DS.textTitle, weight: .semibold)).foregroundStyle(DS.foreground)
                        Text(L.t("可下载缺少的模型，也可以选择已有模型目录。"))
                            .font(.system(size: DS.text2xs)).foregroundStyle(DS.mutedForeground)
                    }
                }

                // Required model: HaS NER
                setupCard(ModelCatalog.hasNER, required: true)

                // Optional model pair: DocLayout
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(L.t("公章布局检测（可选，缺失时自动降级）"))
                            .font(.system(size: DS.textMeta, weight: .medium)).foregroundStyle(DS.mutedForeground)
                        Spacer()
                    }
                    setupCard(ModelCatalog.docLayout, required: false)
                    setupCard(ModelCatalog.docLayoutData, required: false)
                }

                HStack(spacing: 8) {
                    DSButton(title: L.t("打开模型目录"), systemImage: "folder", variant: .ghost, height: 30) { model.revealModelsFolder() }
                    DSButton(title: L.t("选择已有模型目录…"), variant: .outline, height: 30) { model.pickModelsDirectory() }
                    Spacer()
                    if model.requiredModelsPresent {
                        DSButton(title: L.t("开始使用"), variant: .primary, height: 32) {
                            Task { await model.warmup(); dismiss() }
                        }
                    } else if model.modelDownloading.contains(ModelCatalog.hasNER.id) {
                        DSButton(title: L.t("取消下载"), variant: .outline, height: 32) { model.cancelModelDownload(ModelCatalog.hasNER) }
                    } else if !model.modelDownloading.isEmpty {
                        DSButton(title: L.t("下载中…"), variant: .outline, height: 32) {}
                            .disabled(true)
                    } else {
                        DSButton(title: L.t("一键下载（约 520 MB）"), systemImage: "arrow.down.circle.fill", variant: .primary, height: 32) {
                            model.downloadAllMissingModels()
                        }
                    }
                }
                .padding(.top, 4)

                Text(L.t("模型目录：") + model.modelsDirPath)
                    .font(.system(size: DS.textMeta, design: .monospaced)).foregroundStyle(DS.mutedForeground)
                    .lineLimit(1).truncationMode(.middle)
            }
            .padding(20)
        }
        .frame(width: 560, height: 520)
        .onAppear { model.refreshModelStates() }
    }

    private func setupCard(_ spec: ModelSpec, required: Bool) -> some View {
        let present = model.modelPresent[spec.id] ?? false
        let downloading = model.modelDownloading.contains(spec.id)
        let frac = model.modelDownloadState[spec.id] ?? 0
        let status = model.modelDownloadStatus[spec.id] ?? ""
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(spec.displayName).font(.system(size: DS.textSmall, weight: .medium)).foregroundStyle(DS.foreground)
                    DSPillLabel(required ? L.t("必需") : L.t("可选"), tone: required ? .blue : .neutral)
                }
                Text("\(spec.fileName) · \(ByteCountFormatter.string(fromByteCount: spec.sizeBytes, countStyle: .file))")
                    .font(.system(size: DS.textMeta, design: .monospaced)).foregroundStyle(DS.mutedForeground)
                if downloading {
                    ProgressView(value: frac).frame(maxWidth: 260)
                    if !status.isEmpty { Text(status).font(.system(size: DS.textMeta)).foregroundStyle(DS.mutedForeground) }
                } else if !present && !status.isEmpty {
                    Text(status).font(.system(size: DS.textMeta)).foregroundStyle(DS.destructive).lineLimit(1)
                }
            }
            Spacer()
            if present {
                HStack(spacing: 4) {
                    Image(systemName: "checkmark.circle.fill").font(.system(size: 12)).foregroundStyle(DS.sigOk)
                    Text(L.t("已就绪")).font(.system(size: DS.text2xs)).foregroundStyle(DS.inkGreen)
                }
            } else if downloading {
                DSButton(title: L.t("取消"), variant: .outline, height: 26) { model.cancelModelDownload(spec) }
            } else {
                DSButton(title: L.t("下载"), systemImage: "arrow.down.circle", variant: .outline, height: 26) { model.downloadModel(spec) }
            }
        }
        .padding(12)
        .background(DS.card).clipShape(RoundedRectangle(cornerRadius: DS.radiusLg))
        .overlay(RoundedRectangle(cornerRadius: DS.radiusLg).strokeBorder(required && !present ? DS.warningBorder : DS.border, lineWidth: 1))
    }
}

// MARK: - Upload stage — mirrors PlaygroundUpload (h1 21px + subtitle + dropzone)

struct UploadStageView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L.t("处理单个文件"))
                        .font(.system(size: 21, weight: .semibold))
                        .foregroundStyle(DS.foreground)
                        .tracking(-0.5)
                    Text(L.t("先跑一个文件，确认配置清单和效果"))
                        .font(.system(size: DS.text13))
                        .foregroundStyle(DS.mutedForeground)
                }
                .padding(.top, 12)

                HStack(alignment: .top, spacing: 12) {
                    // Dropzone card (left, flex-1)
                    VStack(spacing: 10) {
                        Spacer(minLength: 40)
                        ZStack {
                            RoundedRectangle(cornerRadius: DS.radiusLg)
                                .fill(DS.surfaceControlMuted)
                                .frame(width: 48, height: 48)
                            Image(systemName: "tray.and.arrow.up")
                                .font(.system(size: 18))
                                .foregroundStyle(DS.foregroundSecondary)
                        }
                        Text(L.t("把文件拖到这里上传"))
                            .font(.system(size: DS.textLead, weight: .semibold))
                            .foregroundStyle(DS.foreground)
                        Text(L.t("支持 Word、PDF、文本、图片与扫描件"))
                            .font(.system(size: DS.text2xs))
                            .foregroundStyle(DS.mutedForeground)
                        DSButton(title: L.t("选择文件"), systemImage: "plus", variant: .outline, height: 32, fontSize: DS.text2xs) {
                            model.pickFile()
                        }
                        Spacer(minLength: 60)
                    }
                    .frame(maxWidth: .infinity, minHeight: 520)
                    .background(DS.card)
                    .clipShape(RoundedRectangle(cornerRadius: DS.radiusXl))
                    .overlay(
                        RoundedRectangle(cornerRadius: DS.radiusXl)
                            .strokeBorder(DS.border, style: StrokeStyle(lineWidth: 1, dash: [5, 5]))
                    )
                    .contentShape(Rectangle())
                    .onTapGesture { model.pickFile() }
                    .dropDestination(for: URL.self) { urls, _ in
                        guard let url = urls.first else { return false }
                        model.open(url: url)
                        return true
                    }

                    // Recognition config panel (right, 344px) — mirrors "识别类型" panel
                    recognitionConfigPanel
                        .frame(width: 344)
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 24)
        }
        .background(DS.background)
        .sheet(isPresented: $model.showPresetSheet) { PresetSheet() }
    }

    // Mirrors the right rail "识别类型" config: segmented text/visual + toggles + preset + checklist grid
    private var recognitionConfigPanel: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Header row
            HStack {
                Text(L.t("识别类型")).font(.system(size: DS.text135, weight: .semibold)).foregroundStyle(DS.foreground)
                Spacer()
                DSSegmented(options: [(AppModel.RecognitionTab.text, L.t("文本 67")), (AppModel.RecognitionTab.visual, L.t("图像 89"))],
                            selection: $model.recognitionTab)
                    .frame(width: 148)
            }
            .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 10)
            Divider().overlay(DS.border)

            // coref toggle card
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L.t("指代消解")).font(.system(size: DS.text2xs, weight: .semibold)).foregroundStyle(DS.foreground)
                        Text(L.t("同一实体（含简称/全称）合并为同一组并复用同一替换名；文本识别生效，调整后需重新识别"))
                            .font(.system(size: 10.5)).foregroundStyle(DS.mutedForeground)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    DSSwitch(isOn: $model.corefEnabled)
                }
            }
            .padding(10)
            .background(DS.surfaceControl)
            .clipShape(RoundedRectangle(cornerRadius: DS.radiusLg))
            .overlay(RoundedRectangle(cornerRadius: DS.radiusLg).strokeBorder(DS.border, lineWidth: 1))
            .padding(.horizontal, 12).padding(.top, 10)

            // bid mode toggle card
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L.t("投标模式")).font(.system(size: DS.text2xs, weight: .semibold)).foregroundStyle(DS.foreground)
                        Text(L.t("自动删除封面页与末页监督评价卡；除乙方律所名称与盖章外，被框选的敏感项全部打码"))
                            .font(.system(size: 10.5)).foregroundStyle(DS.mutedForeground)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    DSSwitch(isOn: $model.bidMode)
                }
            }
            .padding(10)
            .background(DS.surfaceControl)
            .clipShape(RoundedRectangle(cornerRadius: DS.radiusLg))
            .overlay(RoundedRectangle(cornerRadius: DS.radiusLg).strokeBorder(DS.border, lineWidth: 1))
            .padding(.horizontal, 12).padding(.top, 8)

            // preset row
            HStack(spacing: 8) {
                HStack {
                    Text(L.t("默认清单")).font(.system(size: DS.text2xs)).foregroundStyle(DS.foreground)
                    Spacer()
                    Image(systemName: "chevron.down").font(.system(size: 9)).foregroundStyle(DS.mutedForeground)
                }
                .padding(.horizontal, 8).frame(height: 28)
                .background(DS.surfaceControl)
                .clipShape(RoundedRectangle(cornerRadius: DS.radiusMd))
                .overlay(RoundedRectangle(cornerRadius: DS.radiusMd).strokeBorder(DS.input, lineWidth: 1))
                DSButton(title: L.t("另存为"), variant: .outline) { model.presetSheetName = ""; model.presetSheetKind = "text"; model.showPresetSheet = true }
                Text(L.t("\(model.selectedTypeIDs.count) / \(HybridNERService.defaultEnabledTypesCount()) 已选"))
                    .font(.system(size: DS.textMeta)).foregroundStyle(DS.mutedForeground)
            }
            .padding(.horizontal, 12).padding(.top, 10)

            // checklist header
            Text(L.t("文本语义识别 \(model.selectedTypeIDs.count)"))
                .font(.system(size: DS.text2xs, weight: .semibold))
                .foregroundStyle(DS.foreground)
                .padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 4)

            // checklist grid (3 columns of checkboxes)
            ScrollView {
                let cols = [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]
                LazyVGrid(columns: cols, alignment: .leading, spacing: 5) {
                    ForEach(HybridNERService.defaultEntityTypes(), id: \.id) { et in
                        HStack(spacing: 6) {
                            DSCheckbox(isOn: model.selectedTypeIDs.contains(et.id)) {
                                model.toggleType(et.id)
                            }
                            Text(L.entityName(et.id, zh: et.name)).font(.system(size: DS.text2xs)).foregroundStyle(DS.foreground).lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .frame(height: 22)
                    }
                }
                .padding(.horizontal, 12).padding(.bottom, 12)
            }
        }
        .background(DS.card)
        .clipShape(RoundedRectangle(cornerRadius: DS.radiusXl))
        .overlay(RoundedRectangle(cornerRadius: DS.radiusXl).strokeBorder(DS.border, lineWidth: 1))
    }
}

// MARK: - Loading stage

struct LoadingStageView: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        VStack(spacing: 12) {
            Spacer()
            if !model.exporting && model.pageCount > 1 {
                ProgressView(value: Double(model.completedPages), total: Double(model.pageCount))
                    .frame(width: 240)
                Text("\(model.completedPages) / \(model.pageCount)").monospacedDigit()
            } else {
                ProgressView().controlSize(.regular)
            }
            Text(model.statusMessage.isEmpty ? L.t("正在识别…") : model.statusMessage)
                .font(.system(size: DS.textSmall)).foregroundStyle(DS.mutedForeground)
            Text(model.fileName).font(.system(size: DS.text2xs)).foregroundStyle(DS.foregroundSubtle)
            DSButton(title: L.t("取消"), variant: .outline, height: 30) { model.cancelOperation() }
                .keyboardShortcut(.cancelAction)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(DS.background)
    }
}

private struct ScanPager: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        if model.kind == "pdf_scanned" && model.reviewCount > 1 {
            HStack(spacing: 8) {
                Button { model.displayPage(model.reviewPage - 1) } label: {
                    Image(systemName: "chevron.left")
                }
                .keyboardShortcut(.leftArrow, modifiers: [.option])
                .accessibilityLabel(L.t("上一页"))
                .disabled(model.reviewPage <= 1)
                Text("\(model.reviewPage) / \(model.reviewCount)")
                    .monospacedDigit().fixedSize()
                Button { model.displayPage(model.reviewPage + 1) } label: {
                    Image(systemName: "chevron.right")
                }
                .keyboardShortcut(.rightArrow, modifiers: [.option])
                .accessibilityLabel(L.t("下一页"))
                .disabled(model.reviewPage >= model.reviewCount)
            }
            .controlSize(.small)
            .font(.system(size: DS.text2xs, weight: .medium))
        }
    }
}

// MARK: - Preview stage (workbench)
// Mirrors playground-page.tsx preview: toolbar row + grid [content | 344px entity panel].

/// Unobserved reference cache for PreviewStageView's attributed text (see displayedAttr).
final class AttrCache {
    var key: String = ""
    var value: AttributedString? = nil
}

/// Keep pointer updates local to the overlay. The document changes once on mouse up.
private struct ManualRegionOverlay: View {
    let onCommit: (CGRect) -> Void
    @GestureState private var drag: CGRect?

    private func rectangle(_ value: DragGesture.Value) -> CGRect {
        CGRect(origin: value.startLocation, size: value.translation).standardized
    }

    var body: some View {
        Color.clear
            .contentShape(Rectangle())
            .overlay {
                if let drag {
                    Path(drag).fill(Color.accentColor.opacity(0.22))
                    Path(drag).stroke(Color.accentColor, lineWidth: 2)
                }
            }
            .clipped()
            .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .local)
                .updating($drag) { value, state, _ in state = rectangle(value) }
                .onEnded { onCommit(rectangle($0)) })
    }
}

struct PreviewStageView: View {
    @EnvironmentObject var model: AppModel
    @State private var previewMode: PreviewMode = .markup
    @State private var highlighted: String? = nil
    @State private var drawing = false
    // Memoised attributed text. Rebuilding it on every body evaluation (which happens every
    // animation frame while the sidebar width changes) re-ran CoreText line-breaking on the
    // whole document — by far the most expensive part of the preview page's frame.
    @State private var attrCache = AttrCache()

    enum PreviewMode: String, CaseIterable { case markup = "标注审阅", blackout = "涂黑预览", replace = "替换预览" }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider().overlay(DS.border)
            HStack(spacing: 0) {
                contentPane
                Divider().overlay(DS.border)
                EntityPanelView(previewMode: $previewMode, highlighted: $highlighted)
                    .frame(width: 344)
            }
            .frame(minHeight: 0)
        }
        .background(DS.background)
    }

    private var toolbar: some View {
        HStack(spacing: 8) {
            Image(systemName: "doc.text").font(.system(size: 12)).foregroundStyle(DS.mutedForeground)
            Text(model.fileName).font(.system(size: DS.text2xs, weight: .medium)).foregroundStyle(DS.foreground).lineLimit(1)
            if model.isScannedKind {
                ScanPager()
                DSButton(title: drawing ? L.t("完成框选") : L.t("手动框选"), systemImage: "rectangle.dashed",
                         variant: drawing ? .primary : .outline, height: 26) { drawing.toggle() }
                    .disabled(model.previewImage == nil)
                    .help(L.t("拖动框选漏检的签名、印章或其他内容"))
            } else {
                Text(L.t("查看高亮、选取文本并修正标注后复核"))
                    .font(.system(size: DS.textMeta)).foregroundStyle(DS.mutedForeground).lineLimit(1)
            }
            Spacer()
            DSButton(title: L.t("撤销"), systemImage: "arrow.uturn.backward", variant: .ghost, height: 26) { model.undoEntities() }
                .disabled(!model.canUndo)
            DSButton(title: L.t("重做"), systemImage: "arrow.uturn.forward", variant: .ghost, height: 26) { model.redoEntities() }
                .disabled(!model.canRedo)
            DSButton(title: L.t("重新上传"), systemImage: "arrow.clockwise", variant: .ghost, height: 26) {
                model.resetToUpload()
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 40)
        .background(DS.background)
    }

    private var contentPane: some View {
        ZStack {
            if model.isScannedKind {
                imageCanvas.id(model.reviewPage)
            } else {
                paperCanvas
            }
            // floating mode switch (bottom center) — mirrors "标注审阅 涂黑预览 替换预览 切涂黑"
            if !model.isScannedKind || !drawing {
                VStack {
                    Spacer()
                    floatingModeSwitch
                        .padding(.bottom, 14)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(dottedCanvas)
    }

    private var dottedCanvas: some View {
        ZStack {
            DS.surfaceCanvas
            // Single path + hoisted colour: resolving the dynamic NSColor inside the
            // per-dot loop (2400+ dots per frame) was re-entrant AppKit work every frame
            // while the sidebar width animated. Build the dot path once per redraw and
            // fill it in one call.
            Canvas { context, size in
                let step: CGFloat = 20
                let dotColor = DS.foreground.opacity(0.07)
                var path = Path()
                var y: CGFloat = 0
                while y < size.height {
                    var x: CGFloat = 0
                    while x < size.width {
                        path.addEllipse(in: CGRect(x: x, y: y, width: 1, height: 1))
                        x += step
                    }
                    y += step
                }
                context.fill(path, with: .color(dotColor))
            }
        }
    }

    private var paperCanvas: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                // DOCUMENT SHEET header row
                HStack {
                    Text("DOCUMENT SHEET").font(.system(size: 10, design: .monospaced)).foregroundStyle(DS.mutedForeground)
                    Spacer()
                    Text("\(model.entities.count) HITS").font(.system(size: 10, design: .monospaced)).foregroundStyle(DS.mutedForeground)
                }
                .padding(.horizontal, 40)
                .padding(.top, 26)
                .padding(.bottom, 14)

                Text(displayedAttr)
                    .font(.system(size: 14))
                    .lineSpacing(9)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 40)
                    .padding(.bottom, 30)
            }
            .background(DS.card)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(DS.border, lineWidth: 1))
            .frame(maxWidth: 760)
            .padding(.horizontal, 24)
            .padding(.vertical, 20)
            .frame(maxWidth: .infinity)
        }
    }

    /// Signature of everything that affects `attributedContent`: payload text, entity
    /// selection/order, preview mode and replacement mode. Used to memoise the CoreText
    /// layout work across pure layout changes (sidebar animation, window resize).
    private var attrSignature: String {
        var parts: [String] = [previewMode.rawValue, model.replacementMode.rawValue,
                               model.lang.rawValue, String(model.content.count),
                               String(model.content.hashValue)]
        parts.reserveCapacity(5 + model.entities.count * 5)
        for e in model.effectiveEntities {
            parts.append("\(e.id):\(e.start):\(e.end):\(e.selected ? 1 : 0):\(e.type)")
        }
        return parts.joined(separator: "|")
    }

    private var displayedAttr: AttributedString {
        let key = attrSignature
        if attrCache.key == key, let v = attrCache.value { return v }
        let built = attributedContent
        attrCache.key = key
        attrCache.value = built
        return built
    }

    /// Build attributed text by slicing the content into segments (entity occurrences),
    /// mirroring frontend `buildTextSegments` + `<mark>` styling.
    private var attributedContent: AttributedString {
        let ns = model.content as NSString
        var marks: [(start: Int, end: Int, entity: Entity)] = []
        // collect non-overlapping occurrences (first occurrence per entity text)
        let sorted = model.effectiveEntities.sorted { $0.start < $1.start }
        for e in sorted where !e.text.isEmpty {
            var s0 = e.start, e0 = e.end
            if s0 < 0 || e0 <= s0 || e0 > ns.length || ns.substring(with: NSRange(location: s0, length: e0 - s0)) != e.text {
                let r = ns.range(of: e.text)
                guard r.location != NSNotFound else { continue }
                s0 = r.location; e0 = r.location + r.length
            }
            if marks.contains(where: { s0 < $0.end && e0 > $0.start }) { continue }
            marks.append((s0, e0, e))
        }
        marks.sort { $0.start < $1.start }
        var out = AttributedString()
        var cursor = 0
        for m in marks {
            if m.start > cursor {
                out += AttributedString((model.content as NSString).substring(with: NSRange(location: cursor, length: m.start - cursor)))
            }
            let raw = NSAttributedString(string: (model.content as NSString).substring(with: NSRange(location: m.start, length: m.end - m.start)))
            var piece: AttributedString
            if m.entity.selected {
                switch previewMode {
                case .blackout:
                    piece = AttributedString(raw.string)
                    piece.backgroundColor = DS.redactedInk
                    piece.foregroundColor = .clear
                case .replace:
                    let replacement: String
                    switch model.replacementMode {
                    case .mask: replacement = "\(raw.string.prefix(1))" + String(repeating: "*", count: max(raw.string.count - 1, 2))
                    case .structured: replacement = "<\(model.typeName(m.entity.type))>"
                    default: replacement = "[\(model.typeName(m.entity.type))]"
                    }
                    piece = AttributedString(replacement)
                    piece.foregroundColor = DS.foreground
                    piece.backgroundColor = DS.secondary
                case .markup:
                    piece = AttributedString(raw.string)
                    let mk = DS.mark(for: m.entity.source?.rawValue)
                    piece.backgroundColor = mk.bg
                    piece.foregroundColor = mk.fg
                    piece.underlineStyle = .single
                }
            } else {
                piece = AttributedString(raw.string)
                piece.strikethroughStyle = .single
                piece.foregroundColor = DS.foregroundSubtle
            }
            out += piece
            cursor = m.end
        }
        if cursor < ns.length {
            out += AttributedString(ns.substring(with: NSRange(location: cursor, length: ns.length - cursor)))
        }
        return out
    }

    private var imageCanvas: some View {
        ScrollView {
            ZStack(alignment: .topLeading) {
                if let img = model.previewImage {
                    Image(nsImage: img)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .overlay(
                            GeometryReader { g in
                                let sx = g.size.width / max(1, Double(model.pageSize.width))
                                let sy = g.size.height / max(1, Double(model.pageSize.height))
                                let visible = model.visibleRegions
                                Canvas { context, _ in
                                    for r in visible {
                                        let frame = CGRect(x: Double(r.left) * sx, y: Double(r.top) * sy,
                                                           width: Double(r.width) * sx, height: Double(r.height) * sy)
                                        let path = Path(frame)
                                        if previewMode == .blackout {
                                            context.fill(path, with: .color(.black))
                                        } else {
                                            let mark = DS.mark(for: r.source == "visual_features" ? "visual" : "has")
                                            context.fill(path, with: .color(mark.bg))
                                            context.stroke(path, with: .color(mark.line), lineWidth: 1.5)
                                        }
                                    }
                                }
                                if drawing {
                                    let page = model.sourcePage
                                    ManualRegionOverlay { rect in
                                        model.addManualRegion(rect, in: g.size, page: page)
                                    }
                                }
                            }
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                        .frame(maxWidth: 760)
                } else if model.previewLoading {
                    ProgressView().controlSize(.small)
                } else {
                    Text(L.t("预览不可用")).foregroundStyle(DS.mutedForeground)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(24)
        }
    }

    private var floatingModeSwitch: some View {
        HStack(spacing: 2) {
            ForEach(PreviewMode.allCases.filter { !model.isScannedKind || $0 != .replace }, id: \.self) { mode in
                let sel = previewMode == mode
                Button {
                    previewMode = mode
                } label: {
                    Text(L.t(mode.rawValue))
                        .font(.system(size: DS.textMeta, weight: .medium))
                        .foregroundStyle(sel ? DS.foreground : DS.mutedForeground)
                        .padding(.horizontal, 10)
                        .frame(height: 28)
                        .background(sel ? DS.secondary : Color.clear)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(DSPressStyle())
            }
            Rectangle().fill(DS.border).frame(width: 1, height: 16).padding(.horizontal, 4)
            Button {
                previewMode = previewMode == .blackout ? .markup : .blackout
            } label: {
                HStack(spacing: 4) {
                    Text("B").font(.system(size: 9, weight: .semibold))
                        .frame(width: 14, height: 14)
                        .background(DS.background)
                        .clipShape(RoundedRectangle(cornerRadius: 3))
                        .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(DS.border, lineWidth: 1))
                    Text(L.t("切涂黑")).font(.system(size: DS.textMeta)).foregroundStyle(DS.mutedForeground)
                }
                .padding(.horizontal, 6)
            }
            .buttonStyle(.plain)
            .keyboardShortcut("b", modifiers: [])
        }
        .padding(4)
        .background(DS.background.opacity(0.96))
        .clipShape(RoundedRectangle(cornerRadius: DS.radiusXl))
        .overlay(RoundedRectangle(cornerRadius: DS.radiusXl).strokeBorder(DS.border, lineWidth: 1))
        .shadow(color: .black.opacity(0.08), radius: 12, y: 4)
    }
}

// MARK: - Entity panel (344px, right) — mirrors playground-entity-panel.tsx

struct EntityPanelView: View {
    @EnvironmentObject var model: AppModel
    @Binding var previewMode: PreviewStageView.PreviewMode
    @Binding var highlighted: String?

    var body: some View {
        let rows = filteredEntities
        let selected = model.selectedCount
        let effective = Set(model.effectiveEntities.filter(\.selected).map(\.id))
        VStack(spacing: 0) {
            // header: list title + count + re-recognize
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(L.t("识别结果")).font(.system(size: DS.text13, weight: .semibold)).foregroundStyle(DS.foreground)
                            Text("\(selected)/\(model.totalCount)")
                                .help(L.t("全篇已选可定位项"))
                                .font(.system(size: DS.text2xs, design: .monospaced)).foregroundStyle(DS.mutedForeground)
                        }
                        Text(model.isScannedKind ? L.t("核对签名和印章，漏检处可手动框选。") : L.t("可以逐条查看、微调、删除，再决定是否匿名化"))
                            .font(.system(size: DS.textMeta)).foregroundStyle(DS.mutedForeground)
                    }
                    Spacer()
                    DSButton(title: model.busy ? L.t("识别中…") : L.t("重新识别"), variant: .outline) { model.reprocess() }
                        .disabled(model.busy)
                }
                HStack(spacing: 6) {
                    DSButton(title: L.t("选中列表"), variant: .secondary, expand: true) { model.select(rows, value: true) }
                    DSButton(title: L.t("取消列表选择"), variant: .outline, expand: true) { model.select(rows, value: false) }
                }
                .disabled(rows.isEmpty)
                if model.isScannedKind {
                    DSSegmented(options: [(ImageRedactionMethod.mosaic, L.t("马赛克")),
                                          (.blackout, L.t("涂黑")), (.blur, L.t("模糊"))],
                                selection: $model.imageMethod)
                    if !model.unlocatedIDs.isDisjoint(with: effective) {
                        Text(L.t("存在未定位的识别项，导出后请逐页核对。"))
                            .font(.system(size: DS.textMeta)).foregroundStyle(DS.destructive)
                    }
                    if !model.visionLoaded {
                        Text(L.t("签名模型未就绪，请人工核对签名区域。"))
                            .font(.system(size: DS.textMeta)).foregroundStyle(DS.destructive)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(L.t("匿名化方式"))
                            .font(.system(size: 10.5, weight: .semibold)).foregroundStyle(DS.mutedForeground)
                            .textCase(.uppercase)
                        DSSegmented(options: [(ReplacementMode.structured, L.t("结构化标签")), (ReplacementMode.smart, L.t("智能替换")), (ReplacementMode.mask, L.t("掩码替换"))],
                                    selection: $model.replacementMode)
                        Text(modePreviewText)
                            .font(.system(size: DS.textMeta)).foregroundStyle(DS.mutedForeground).lineLimit(1)
                    }
                    compactToggle(L.t("指代消解"), isOn: $model.corefEnabled)
                }
                compactToggle(L.t("投标模式"), isOn: $model.bidMode)
                VStack(alignment: .leading, spacing: 3) {
                    Text(L.t("成品水印（可选）")).font(.system(size: DS.textMeta, weight: .medium)).foregroundStyle(DS.mutedForeground)
                    TextField(L.t("如：仅供XX项目使用，留空不加"), text: $model.watermarkText)
                        .textFieldStyle(.plain)
                        .font(.system(size: DS.text2xs))
                        .padding(.horizontal, 8).frame(height: 28)
                        .background(DS.surfaceControl)
                        .clipShape(RoundedRectangle(cornerRadius: DS.radiusMd))
                        .overlay(RoundedRectangle(cornerRadius: DS.radiusMd).strokeBorder(DS.input, lineWidth: 1))
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .overlay(alignment: .bottom) { Divider().overlay(DS.border) }

            if model.hasError && !model.entities.isEmpty {
                Text(model.statusMessage).font(.caption).foregroundStyle(DS.destructive).padding(8)
            }
            // scrollable entity list
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(rows, id: \.id) { e in
                        entityRow(e, exempt: e.selected && !effective.contains(e.id))
                        Divider().overlay(DS.borderLight)
                    }
                    if rows.isEmpty {
                        VStack(spacing: 4) {
                            Text(model.hasError ? L.t("识别失败") : L.t("尚未识别到敏感信息"))
                                .font(.system(size: DS.textSmall, weight: .medium))
                                .foregroundStyle(model.hasError ? DS.destructive : DS.foreground)
                            Text(model.hasError ? model.statusMessage : L.t("可以换一份文件，或调整右侧识别项后重新识别。"))
                                .font(.system(size: DS.text2xs)).foregroundStyle(DS.mutedForeground)
                                .multilineTextAlignment(.center)
                        }
                        .padding(24)
                    }
                }
            }
            .background(DS.background)

            // bottom action
            VStack(spacing: 0) {
                Divider().overlay(DS.border)
                DSButton(title: selected == 0 ? L.t("开始匿名化") : L.t("开始匿名化 (\(selected))"),
                         variant: .primary, height: 36, fontSize: DS.text13, expand: true) {
                    model.startRedaction()
                }
                .disabled(selected == 0 || model.busy)
                .padding(12)
            }
            .background(DS.secondary.opacity(0.35))
        }
        .background(DS.background)
    }

    private var modePreviewText: String {
        let sample = model.entities.first { !$0.text.isEmpty }?.text ?? L.t("张建国")
        switch model.replacementMode {
        case .structured: return "\(sample) → <\(model.typeName(model.entities.first?.type ?? "PERSON"))[001].个人.姓名>"
        case .mask: return "\(sample) → \(sample.prefix(1))\(String(repeating: "*", count: max(sample.count - 1, 2)))"
        default: return "\(sample) → [\(model.typeName(model.entities.first?.type ?? "PERSON"))一]"
        }
    }

    private func compactToggle(_ title: String, isOn: Binding<Bool>) -> some View {
        HStack {
            Text(title).font(.system(size: DS.text2xs, weight: .semibold)).foregroundStyle(DS.foreground)
            Spacer()
            DSSwitch(isOn: isOn)
        }
        .padding(.horizontal, 8)
        .frame(height: 30)
        .background(DS.surfaceControl)
        .clipShape(RoundedRectangle(cornerRadius: DS.radiusMd))
        .overlay(RoundedRectangle(cornerRadius: DS.radiusMd).strokeBorder(DS.border, lineWidth: 1))
    }

    private var filteredEntities: [Entity] {
        let q = model.query.trimmingCharacters(in: .whitespaces)
        let scope = model.kind == "pdf_scanned" ? model.entities.filter { $0.page == model.reviewPage } : model.entities
        if q.isEmpty { return scope }
        return scope.filter { $0.text.localizedCaseInsensitiveContains(q) || model.typeName($0.type).contains(q) }
    }

    private func entityRow(_ e: Entity, exempt: Bool) -> some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    TypeBadge(type: e.type, label: model.typeName(e.type))
                    DSBadge(text: model.sourceLabel(e.source), kind: .outline)
                    if let cid = e.corefId, !cid.isEmpty {
                        DSBadge(text: L.t("同组"), kind: .outline)
                    }
                }
                if exempt || model.unlocatedIDs.contains(e.id) {
                    Text(exempt ? L.t("投标保留") : L.t("未定位，无法遮盖"))
                        .font(.system(size: DS.textMeta)).foregroundStyle(DS.destructive)
                }
                Text(e.text)
                    .font(.system(size: DS.textSmall))
                    .foregroundStyle(e.selected ? DS.foreground : DS.foregroundSubtle)
                    .strikethrough(!e.selected)
                    .lineLimit(2)
                    .textSelection(.enabled)
            }
            Spacer(minLength: 0)
            DSIconButton(systemImage: "xmark") {
                if let idx = model.entities.firstIndex(where: { $0.id == e.id }) {
                    model.pushUndoSnapshot()
                    model.entities.remove(at: idx)
                }
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(highlighted == e.id ? DS.secondary : DS.background)
        .contentShape(Rectangle())
        .onTapGesture { model.toggle(e) }
    }
}

// MARK: - Result stage — mirrors PlaygroundResult (black hero banner + compare panes + mapping rail)

struct ResultStageView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                heroBanner
                if model.kind == "pdf_scanned" {
                    HStack {
                        ScanPager()
                        Spacer()
                        Text(L.t("原件页码") + " " + String(model.sourcePage))
                            .font(.caption).foregroundStyle(DS.mutedForeground)
                    }
                }
                HStack(alignment: .top, spacing: 12) {
                    comparePane(title: L.t("原始内容"), text: model.content, isOriginal: true)
                    comparePane(title: L.t("匿名化结果"), text: model.outcome?.redactedText ?? L.t("(二进制文件 — 已生成脱敏产物)"), isOriginal: false)
                    mappingRail
                        .frame(width: 256)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .background(DS.background)
    }

    private var heroBanner: some View {
        HStack(alignment: .center, spacing: 14) {
            Circle()
                .fill(Color.white.opacity(0.1))
                .frame(width: 34, height: 34)
                .overlay(Image(systemName: "checkmark.shield").font(.system(size: 14)).foregroundStyle(DS.primaryForeground))
            VStack(alignment: .leading, spacing: 5) {
                Text(L.t("匿名化完成")).font(.system(size: DS.text13, weight: .semibold)).foregroundStyle(DS.primaryForeground)
                Text(L.t("已处理 \(model.outcome?.redactedCount ?? 0) 个敏感项"))
                    .font(.system(size: DS.text2xs)).foregroundStyle(DS.primaryForeground.opacity(0.75))
                HStack(spacing: 4) {
                    miniStep(1, L.t("识别"))
                    miniStep(2, L.t("复核"))
                    miniStep(3, L.t("导出"))
                }
                Text(L.t("先复核高亮内容，确认无误后导出。"))
                    .font(.system(size: 10.5)).foregroundStyle(DS.primaryForeground.opacity(0.55))
            }
            Spacer()
            DSButton(title: L.t("返回编辑"), variant: .secondary, height: 30) { model.returnToReview() }
            DSButton(title: L.t("处理新文件"), variant: .secondary, height: 30) { model.resetToUpload() }
            Button {
                model.saveResult()
            } label: {
                Text(L.t("下载文件")).font(.system(size: DS.text2xs, weight: .medium)).foregroundStyle(DS.foreground)
                    .padding(.horizontal, 12).frame(height: 30)
                    .background(DS.background)
                    .clipShape(RoundedRectangle(cornerRadius: DS.radiusMd))
            }
            .buttonStyle(DSPressStyle())
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .background(DS.foreground)
        .clipShape(RoundedRectangle(cornerRadius: DS.radiusXl))
    }

    private func miniStep(_ n: Int, _ label: String) -> some View {
        HStack(spacing: 4) {
            Text("\(n)").font(.system(size: 9, weight: .semibold))
                .frame(width: 13, height: 13)
                .background(DS.primaryForeground.opacity(0.14))
                .clipShape(Circle())
            Text(label).font(.system(size: 10.5))
        }
        .foregroundStyle(DS.primaryForeground.opacity(0.85))
        .padding(.horizontal, 7)
        .frame(height: 20)
        .background(DS.primaryForeground.opacity(0.08))
        .clipShape(Capsule())
    }

    private func comparePane(title: String, text: String, isOriginal: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(title).font(.system(size: DS.text13, weight: .semibold)).foregroundStyle(DS.foreground)
                Spacer()
            }
            .padding(.horizontal, 16).frame(height: 42)
            Divider().overlay(DS.border)
            ScrollView {
                if model.isScannedKind {
                    if let image = isOriginal ? model.previewImage : model.resultImage {
                        Image(nsImage: image).resizable().scaledToFit().padding(10)
                    } else if model.previewLoading {
                        ProgressView().padding()
                    } else {
                        Text(L.t("预览不可用")).foregroundStyle(DS.mutedForeground).padding()
                    }
                } else if isOriginal {
                    let attributed = highlightedOriginal(text)
                    Text(attributed)
                        .font(.system(size: DS.textSmall))
                        .lineSpacing(8)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(16)
                } else {
                    Text(text)
                        .font(.system(size: DS.textSmall))
                        .lineSpacing(8)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(16)
                }
            }
            .frame(minHeight: 420, maxHeight: 640)
        }
        .frame(maxWidth: .infinity)
        .background(DS.card)
        .clipShape(RoundedRectangle(cornerRadius: DS.radiusXl))
        .overlay(RoundedRectangle(cornerRadius: DS.radiusXl).strokeBorder(DS.border, lineWidth: 1))
    }

    private func highlightedOriginal(_ text: String) -> AttributedString {
        let ns = text as NSString
        var marks: [(Int, Int)] = []
        for e in model.entities where !e.text.isEmpty {
            let r = ns.range(of: e.text)
            if r.location != NSNotFound { marks.append((r.location, r.location + r.length)) }
        }
        marks.sort { $0.0 < $1.0 }
        var out = AttributedString()
        var cursor = 0
        for (s0, e0) in marks {
            if s0 < cursor { continue }
            if s0 > cursor { out += AttributedString(ns.substring(with: NSRange(location: cursor, length: s0 - cursor))) }
            var piece = AttributedString(ns.substring(with: NSRange(location: s0, length: e0 - s0)))
            piece.foregroundColor = DS.foregroundSubtle
            piece.underlineStyle = .single
            out += piece
            cursor = e0
        }
        if cursor < ns.length {
            out += AttributedString(ns.substring(with: NSRange(location: cursor, length: ns.length - cursor)))
        }
        return out
    }

    private var mappingRail: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(L.t("映射记录")).font(.system(size: DS.text13, weight: .semibold)).foregroundStyle(DS.foreground)
                Spacer()
                Text("\(model.outcome?.entityMap.count ?? 0)").font(.system(size: DS.text2xs)).foregroundStyle(DS.mutedForeground)
            }
            .padding(.horizontal, 14).frame(height: 42)
            Divider().overlay(DS.border)
            ScrollView {
                LazyVStack(spacing: 6) {
                    ForEach(Array((model.outcome?.entityMap ?? [:]).keys.sorted()), id: \.self) { k in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(alignment: .top) {
                                Text(k).font(.system(size: DS.text2xs, weight: .medium)).foregroundStyle(DS.foreground).lineLimit(1)
                                Spacer()
                                Text("1×").font(.system(size: 9)).foregroundStyle(DS.mutedForeground)
                            }
                            Text("→ \(model.outcome?.entityMap[k] ?? "")")
                                .font(.system(size: 10.5)).foregroundStyle(DS.mutedForeground).lineLimit(1)
                        }
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(DS.secondary.opacity(0.6))
                        .clipShape(RoundedRectangle(cornerRadius: DS.radiusLg))
                    }
                }
                .padding(10)
            }
            .frame(minHeight: 420, maxHeight: 640)
        }
        .background(DS.card)
        .clipShape(RoundedRectangle(cornerRadius: DS.radiusXl))
        .overlay(RoundedRectangle(cornerRadius: DS.radiusXl).strokeBorder(DS.border, lineWidth: 1))
    }
}

extension HybridNERService {
    static func defaultEnabledTypesCount() -> Int { defaultEntityTypes().count }
}

// MARK: - Batch page (M6b)

struct BatchPageView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L.t("批量处理")).font(.system(size: 21, weight: .semibold)).foregroundStyle(DS.foreground)
                        Text(L.t("一套清单跑完整批：任务持久化、断点续跑、失败重试")).font(.system(size: DS.text13)).foregroundStyle(DS.mutedForeground)
                    }
                    Spacer()
                    DSButton(title: L.t("选择文件创建任务"), systemImage: "plus", variant: .primary, height: 32) {
                        model.pickBatchFiles()
                    }.disabled(model.batchRunning)
                }
                if model.jobs.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "square.stack").font(.system(size: 22)).foregroundStyle(DS.foregroundSubtle)
                        Text(L.t("还没有批量任务")).font(.system(size: DS.textLead, weight: .semibold)).foregroundStyle(DS.foreground)
                        Text(L.t("选择多个文件后，任务会被持久化，可随时取消、续跑或只重试失败项。"))
                            .font(.system(size: DS.text2xs)).foregroundStyle(DS.mutedForeground)
                    }
                    .frame(maxWidth: .infinity, minHeight: 240)
                    .padding(20)
                    .background(DS.card)
                    .clipShape(RoundedRectangle(cornerRadius: DS.radiusXl))
                    .overlay(RoundedRectangle(cornerRadius: DS.radiusXl).strokeBorder(DS.border, style: StrokeStyle(lineWidth: 1, dash: [5, 5])))
                } else {
                    ForEach(model.jobs) { job in
                        jobCard(job)
                    }
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 14)
        }
        .background(DS.background)
    }

    private func jobCard(_ job: BatchJob) -> some View {
        let active = model.activeJobID == job.id
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(job.name).font(.system(size: DS.text135, weight: .semibold)).foregroundStyle(DS.foreground)
                jobPill(job)
                Spacer()
                Text("\(job.doneCount)/\(job.items.count)").font(.system(size: DS.text2xs, design: .monospaced)).foregroundStyle(DS.mutedForeground)
                if job.failedCount > 0 {
                    DSButton(title: L.t("重试失败"), variant: .outline, height: 26) { model.runJob(job, retryFailed: true) }
                        .disabled(model.batchRunning)
                }
                DSButton(title: L.t("继续"), variant: .outline, height: 26) { model.runJob(job) }
                    .disabled(model.batchRunning || job.pendingCount == 0)
                if model.batchRunning && model.activeJobID == job.id {
                    DSButton(title: L.t("取消"), variant: .outline, height: 26) { model.cancelBatch() }
                }
                DSIconButton(systemImage: "trash") { model.deleteJob(job.id) }
            }
            ProgressView(value: job.progress).tint(DS.foreground)
            VStack(spacing: 0) {
                ForEach(job.items) { item in
                    HStack(spacing: 8) {
                        Circle().fill(stageColor(item.stage)).frame(width: 6, height: 6)
                        Image(systemName: item.name.hasSuffix(".pdf") ? "doc.richtext" : item.name.hasSuffix(".docx") ? "doc.text" : item.name.hasSuffix(".png") || item.name.hasSuffix(".jpg") ? "photo" : "doc.plaintext")
                            .font(.system(size: 11)).foregroundStyle(DS.mutedForeground).frame(width: 16)
                        Text(item.name).font(.system(size: DS.textSmall)).foregroundStyle(DS.foreground).lineLimit(1)
                        Spacer()
                        Text(stageLabel(item.stage)).font(.system(size: DS.textMeta)).foregroundStyle(DS.mutedForeground)
                        if item.stage == .done {
                            Text(L.t("实体 \(item.entityCount) · 脱敏 \(item.redactedCount)"))
                                .font(.system(size: DS.textMeta)).foregroundStyle(DS.mutedForeground)
                        }
                        if let err = item.error {
                            Text(err).font(.system(size: DS.textMeta)).foregroundStyle(DS.destructive).lineLimit(1)
                        }
                    }
                    .padding(.horizontal, 10).frame(height: 34)
                    if item.id != job.items.last?.id { Divider().overlay(DS.borderLight) }
                }
            }
            .background(DS.surfaceControlMuted)
            .clipShape(RoundedRectangle(cornerRadius: DS.radiusLg))
            .overlay(RoundedRectangle(cornerRadius: DS.radiusLg).strokeBorder(DS.border, lineWidth: 1))
        }
        .padding(12)
        .background(DS.card)
        .clipShape(RoundedRectangle(cornerRadius: DS.radiusXl))
        .overlay(RoundedRectangle(cornerRadius: DS.radiusXl).strokeBorder(active ? DS.foreground.opacity(0.3) : DS.border, lineWidth: 1))
    }

    private func jobPill(_ job: BatchJob) -> some View {
        let (text, color): (String, Color) = {
            if job.cancelled { return (L.t("已取消"), DS.sigWarn) }
            if job.pendingCount > 0 { return (L.t("进行中"), DS.sigBlue) }
            if job.failedCount > 0 { return (L.t("部分失败"), DS.sigErr) }
            return (L.t("已完成"), DS.sigOk)
        }()
        return HStack(spacing: 4) {
            Circle().fill(color).frame(width: 5, height: 5)
            Text(text).font(.system(size: 10.5, weight: .medium)).foregroundStyle(DS.foregroundSecondary)
        }
        .padding(.horizontal, 6).frame(height: 20)
        .background(DS.secondary).clipShape(Capsule())
    }

    private func stageColor(_ s: BatchItem.Stage) -> Color {
        switch s {
        case .queued: return DS.zinc300
        case .processing: return DS.sigBlue
        case .review: return DS.sigWarn
        case .done: return DS.sigOk
        case .failed: return DS.sigErr
        }
    }
    private func stageLabel(_ s: BatchItem.Stage) -> String {
        switch s {
        case .queued: return L.t("等待中")
        case .processing: return L.t("处理中")
        case .review: return L.t("待复核")
        case .done: return L.t("已完成")
        case .failed: return L.t("失败")
        }
    }
}

// MARK: - History page (M6a)
struct HistoryPageView: View {
    @EnvironmentObject var model: AppModel
    @State private var filter: String = "all"

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L.t("处理结果")).font(.system(size: 21, weight: .semibold)).foregroundStyle(DS.foreground)
                    Text(L.t("按批量分组、筛选、下载、对比与继续审阅。")).font(.system(size: DS.text13)).foregroundStyle(DS.mutedForeground)
                }
                HStack(spacing: 6) {
                    pill(L.t("全部"), count: totalRows, active: filter == "all") { filter = "all" }
                    pill(L.t("已脱敏"), count: doneRows.count, active: filter == "done") { filter = "done" }
                    pill(L.t("待处理"), count: pendingRows.count, active: filter == "pending") { filter = "pending" }
                    Spacer()
                    DSButton(title: L.t("刷新"), systemImage: "arrow.clockwise", variant: .outline, height: 28) {
                        model.jobs = BatchStore.shared.all()
                    }
                }
                historyTable
            }
            .padding(.horizontal, 20).padding(.vertical, 14)
        }
        .background(DS.background)
        .onAppear { model.jobs = BatchStore.shared.all() }
    }

    private var allRows: [(job: BatchJob, item: BatchItem)] {
        model.jobs.flatMap { j in j.items.map { (j, $0) } }
            .sorted { ($0.1.finishedAt ?? $0.1.startedAt ?? 0) > ($1.1.finishedAt ?? $1.1.startedAt ?? 0) }
    }
    private var doneRows: [(job: BatchJob, item: BatchItem)] { allRows.filter { $0.1.stage == .done } }
    private var pendingRows: [(job: BatchJob, item: BatchItem)] { allRows.filter { $0.1.stage != .done } }
    private var totalRows: Int { allRows.count }

    private var filteredRows: [(job: BatchJob, item: BatchItem)] {
        switch filter {
        case "done": return doneRows
        case "pending": return pendingRows
        default: return allRows
        }
    }

    private func pill(_ label: String, count: Int, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(label).font(.system(size: DS.text2xs, weight: active ? .semibold : .medium))
                Text("\(count)").font(.system(size: 10)).opacity(0.7)
            }
            .foregroundStyle(active ? DS.card : DS.mutedForeground)
            .padding(.horizontal, 10).frame(height: 26)
            .background(active ? DS.foreground : DS.card)
            .clipShape(Capsule())
            .overlay(Capsule().strokeBorder(active ? DS.foreground : DS.border, lineWidth: 1))
        }.buttonStyle(DSPressStyle())
    }

    private var historyTable: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                th(L.t("文件"), width: nil)
                th(L.t("来源批次"), width: 150)
                th(L.t("命中数"), width: 70)
                th(L.t("状态"), width: 90)
                th(L.t("操作"), width: 220)
            }
            .padding(.horizontal, 14).frame(height: 32)
            .background(DS.surfaceControlMuted)
            Divider().overlay(DS.border)
            if filteredRows.isEmpty {
                Text(L.t("还没有处理记录")).font(.system(size: DS.textSmall)).foregroundStyle(DS.mutedForeground)
                    .frame(maxWidth: .infinity, minHeight: 160)
            } else {
                ForEach(Array(filteredRows.enumerated()), id: \.offset) { _, pair in
                    row(pair.job, pair.item)
                    Divider().overlay(DS.borderLight)
                }
            }
        }
        .background(DS.card)
        .clipShape(RoundedRectangle(cornerRadius: DS.radiusXl))
        .overlay(RoundedRectangle(cornerRadius: DS.radiusXl).strokeBorder(DS.border, lineWidth: 1))
    }

    private func th(_ t: String, width: CGFloat?) -> some View {
        Text(t).font(.system(size: DS.textMeta)).foregroundStyle(DS.mutedForeground)
            .frame(width: width, alignment: .leading)
            .frame(maxWidth: width == nil ? .infinity : nil, alignment: .leading)
    }

    private func row(_ job: BatchJob, _ item: BatchItem) -> some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 1) {
                Text(item.name).font(.system(size: DS.textSmall, weight: .medium)).foregroundStyle(DS.foreground).lineLimit(1)
                Text(item.stage == .done ? L.t("实体 \(item.entityCount) · 脱敏 \(item.redactedCount)") : (item.error ?? L.t("等待处理")))
                    .font(.system(size: DS.textMeta)).foregroundStyle(DS.mutedForeground).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(job.name).font(.system(size: DS.text2xs)).foregroundStyle(DS.mutedForeground).lineLimit(1)
                .frame(width: 150, alignment: .leading)
            Text("\(item.entityCount)").font(.system(size: DS.text2xs, design: .monospaced)).foregroundStyle(DS.mutedForeground)
                .frame(width: 70, alignment: .leading)
            DSPillLabel(item.stage == .done ? L.t("已脱敏") : item.stage == .failed ? L.t("失败") : L.t("待处理"),
                        tone: item.stage == .done ? .green : item.stage == .failed ? .red : .yellow)
                .frame(width: 90, alignment: .leading)
            HStack(spacing: 4) {
                if let p = item.outputPath {
                    DSButton(title: L.t("打开文件"), variant: .ghost, height: 26) { model.openOutputFolder(p) }
                }
                if item.stage == .done {
                    DSButton(title: L.t("重新处理"), variant: .outline, height: 26) {
                        model.open(url: URL(fileURLWithPath: item.path))
                    }
                }
            }
            .frame(width: 220, alignment: .leading)
        }
        .padding(.horizontal, 14).frame(height: 48)
    }
}
