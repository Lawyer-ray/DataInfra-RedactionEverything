import SwiftUI
import AppKit
import RedactionCore
import RedactionNER

/// 识别项设置 — mirrors frontend settings-hub.tsx:
/// tabs 文本识别项设置 / 图像识别项设置 / 投标模式 + 导出/导入识别项 + 文本清单网格（勾选、指代消解、增删改）。
struct SettingsPageView: View {
    @EnvironmentObject var model: AppModel
    @State private var query = ""
    @State private var editing: EntityTypeEntry?
    @State private var showEditor = false
    @State private var isNew = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    ForEach(AppModel.SettingsTab.allCases, id: \.self) { tab in
                        let sel = model.settingsTab == tab
                        Button { model.settingsTab = tab } label: {
                            Text(tab.label)
                                .font(.system(size: DS.text2xs, weight: sel ? .semibold : .medium))
                                .foregroundStyle(sel ? DS.foreground : DS.mutedForeground)
                                .padding(.horizontal, 10).frame(height: 30)
                                .background(sel ? DS.secondary : Color.clear)
                                .clipShape(RoundedRectangle(cornerRadius: DS.radiusMd))
                        }.buttonStyle(DSPressStyle())
                    }
                    Spacer()
                    DSButton(title: L.t("导出识别项"), systemImage: "arrow.up.doc", variant: .outline, height: 30) { exportPresets() }
                    DSButton(title: L.t("导入识别项"), systemImage: "arrow.down.doc", variant: .outline, height: 30) { model.loadConfigState() }
                }
                switch model.settingsTab {
                case .text: textTab
                case .visual: visualTab
                case .bid: bidTab
                case .models: modelsTab
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 14)
        }
        .background(DS.background)
        .onAppear { model.loadConfigState(); model.refreshModelStates() }
        .sheet(isPresented: $showEditor) { EntityTypeEditor(entry: editing, isNew: isNew) }
    }

    private func exportPresets() {
        guard let data = ConfigStore.shared.exportPresetsJSON() else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "redaction_presets.json"
        if panel.runModal() == .OK, let url = panel.url { try? data.write(to: url) }
    }

    // MARK: - Text tab (67 entity types table)

    private var textTab: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L.t("文本识别默认完全交给语义模型。只有遇到明确疑难样例时，再新增自定义兜底项。"))
                .font(.system(size: DS.text2xs)).foregroundStyle(DS.mutedForeground)
            HStack(spacing: 8) {
                Text(L.t("• 文本语义识别项")).font(.system(size: DS.text13, weight: .semibold)).foregroundStyle(DS.foreground)
                Text("\(model.entityTypes.count)").font(.system(size: DS.textMeta, design: .monospaced)).foregroundStyle(DS.mutedForeground)
                Spacer()
                HStack(spacing: 5) {
                    Image(systemName: "magnifyingglass").font(.system(size: 10)).foregroundStyle(DS.mutedForeground)
                    TextField(L.t("筛选名称、标识或说明…"), text: $query).textFieldStyle(.plain).font(.system(size: DS.text2xs))
                }
                .padding(.horizontal, 8).frame(width: 220, height: 28)
                .background(DS.card).clipShape(RoundedRectangle(cornerRadius: DS.radiusMd))
                .overlay(RoundedRectangle(cornerRadius: DS.radiusMd).strokeBorder(DS.input, lineWidth: 1))
                DSButton(title: L.t("重置文本识别项"), variant: .outline, height: 28) {
                    ConfigStore.shared.resetEntityTypes(); model.entityTypes = ConfigStore.shared.entityTypes()
                }
                DSButton(title: L.t("+ 新增"), variant: .primary, height: 28) {
                    editing = EntityTypeEntry(id: "", name: "", description: "", examples: [], color: "#6B7280",
                                              useLLM: true, tagTemplate: nil, dataDomain: "pii", genericTarget: nil,
                                              corefEnabled: true, defaultEnabled: false, enabled: true, regexPattern: nil)
                    isNew = true; showEditor = true
                }
            }
            entityTable
        }
    }

    private var filteredTypes: [EntityTypeEntry] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        if q.isEmpty { return model.entityTypes }
        return model.entityTypes.filter {
            $0.name.lowercased().contains(q) || $0.id.lowercased().contains(q) || $0.description.lowercased().contains(q)
        }
    }

    private var entityTable: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                th(L.t("识别项"), width: 230)
                th(L.t("来源"), width: 90)
                th(L.t("说明"), width: nil)
                th(L.t("指代消解"), width: 84)
                th(L.t("操作"), width: 80)
            }
            .padding(.horizontal, 12).frame(height: 30)
            .background(DS.surfaceControlMuted)
            Divider().overlay(DS.border)
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(filteredTypes, id: \.id) { t in
                        HStack(spacing: 0) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(t.name).font(.system(size: DS.textSmall, weight: .medium)).foregroundStyle(DS.foreground)
                                Text(t.id).font(.system(size: 10, design: .monospaced)).foregroundStyle(DS.mutedForeground)
                            }
                            .frame(width: 230, alignment: .leading)
                            DSPillLabel(t.regexPattern != nil ? L.t("自定义正则") : (t.id.hasPrefix("CUSTOM_") || t.id.hasPrefix("custom_") ? L.t("自定义") : L.t("系统配置")),
                                        tone: (t.regexPattern != nil || t.id.hasPrefix("CUSTOM_")) ? .blue : .neutral)
                                .frame(width: 90, alignment: .leading)
                            Text(t.description).font(.system(size: DS.textSmall)).foregroundStyle(DS.mutedForeground).lineLimit(1)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Toggle("", isOn: Binding(
                                get: { t.corefEnabled },
                                set: { v in
                                    var all = model.entityTypes
                                    if let i = all.firstIndex(where: { $0.id == t.id }) { all[i].corefEnabled = v; model.entityTypes = all; model.saveEntityTypes() }
                                })).labelsHidden().toggleStyle(.switch).tint(DS.foreground).frame(width: 84, alignment: .leading)
                            HStack(spacing: 4) {
                                DSIconButton(systemImage: "pencil", size: 24) { editing = t; isNew = false; showEditor = true }
                                DSIconButton(systemImage: "trash", size: 24) {
                                    guard t.regexPattern != nil || t.id.hasPrefix("CUSTOM_") else { return }
                                    model.entityTypes.removeAll { $0.id == t.id }; model.saveEntityTypes()
                                }.disabled(t.regexPattern == nil && !t.id.hasPrefix("CUSTOM_"))
                            }
                            .frame(width: 80, alignment: .leading)
                        }
                        .padding(.horizontal, 12).frame(height: 46)
                        Divider().overlay(DS.borderLight)
                    }
                }
            }
            .frame(maxHeight: 520)
            HStack {
                Text(L.t("共 \(filteredTypes.count) 项")).font(.system(size: DS.textMeta)).foregroundStyle(DS.mutedForeground)
                Spacer()
                Text(L.t("系统配置 %@ · 自定义 %@", String(model.entityTypes.filter { $0.regexPattern == nil && !$0.id.hasPrefix("CUSTOM_") }.count), String(model.entityTypes.filter { $0.regexPattern != nil || $0.id.hasPrefix("CUSTOM_") }.count)))
                    .font(.system(size: DS.textMeta)).foregroundStyle(DS.mutedForeground)
            }
            .padding(.horizontal, 12).frame(height: 32)
        }
        .background(DS.card).clipShape(RoundedRectangle(cornerRadius: DS.radiusXl))
        .overlay(RoundedRectangle(cornerRadius: DS.radiusXl).strokeBorder(DS.border, lineWidth: 1))
    }

    private func th(_ t: String, width: CGFloat?) -> some View {
        Text(t).font(.system(size: DS.textMeta)).foregroundStyle(DS.mutedForeground)
            .frame(width: width, alignment: .leading)
            .frame(maxWidth: width == nil ? .infinity : nil, alignment: .leading)
    }

    // MARK: - Visual tab

    private var visualTab: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L.t("图像识别项由视觉链路（Apple Vision / Core ML / ONNX Runtime）负责，勾选后随视觉管线启用。"))
                .font(.system(size: DS.text2xs)).foregroundStyle(DS.mutedForeground)
            VStack(spacing: 0) {
                ForEach(["official_seal", "signature", "face", "fingerprint", "qr_code", "barcode", "id_card", "bank_card", "license_plate", "passport"], id: \.self) { id in
                    HStack(spacing: 10) {
                        Image(systemName: "viewfinder").font(.system(size: 12)).foregroundStyle(DS.mutedForeground)
                        Text(model.typeName(id)).font(.system(size: DS.textSmall, weight: .medium)).foregroundStyle(DS.foreground)
                        Text(id).font(.system(size: 10, design: .monospaced)).foregroundStyle(DS.mutedForeground)
                        Spacer()
                        DSPillLabel(["official_seal", "signature"].contains(id) ? L.t("默认启用") : L.t("可选"), tone: ["official_seal", "signature"].contains(id) ? .green : .neutral)
                    }
                    .padding(.horizontal, 12).frame(height: 42)
                    Divider().overlay(DS.borderLight)
                }
            }
            .background(DS.card).clipShape(RoundedRectangle(cornerRadius: DS.radiusXl))
            .overlay(RoundedRectangle(cornerRadius: DS.radiusXl).strokeBorder(DS.border, lineWidth: 1))
        }
    }


    // MARK: - Models tab (Scheme B: weights downloaded on first run, not bundled in .app)

    private var modelsTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L.t("大模型权重不随 App 分发，首次运行或更换目录时可在此下载/指定。下载走 hf-mirror.com / huggingface.co，完成后按 SHA-256 校验。"))
                .font(.system(size: DS.text2xs)).foregroundStyle(DS.mutedForeground)

            // storage dir card
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(L.t("模型目录")).font(.system(size: DS.text13, weight: .semibold)).foregroundStyle(DS.foreground)
                    Spacer()
                    DSButton(title: L.t("打开文件夹"), systemImage: "folder", variant: .ghost, height: 26) { model.revealModelsFolder() }
                    DSButton(title: L.t("更换目录…"), variant: .outline, height: 26) { model.pickModelsDirectory() }
                    DSButton(title: L.t("重新扫描"), systemImage: "arrow.clockwise", variant: .outline, height: 26) { model.rescanModels() }
                }
                HStack(spacing: 6) {
                    Image(systemName: "folder").font(.system(size: 11)).foregroundStyle(DS.mutedForeground)
                    Text(model.modelsDirPath).font(.system(size: DS.textMeta, design: .monospaced)).foregroundStyle(DS.foreground)
                        .lineLimit(1).truncationMode(.middle)
                    Spacer()
                    if ModelStore.shared.dir.path != ModelStore.shared.defaultDir.path {
                        Button(L.t("恢复默认")) { model.resetModelsDirectory() }.buttonStyle(DSPressStyle())
                            .font(.system(size: DS.textMeta)).foregroundStyle(DS.mutedForeground)
                    }
                }
                .padding(.horizontal, 8).frame(height: 30)
                .background(DS.surfaceControlMuted)
                .clipShape(RoundedRectangle(cornerRadius: DS.radiusMd))
                .overlay(RoundedRectangle(cornerRadius: DS.radiusMd).strokeBorder(DS.border, lineWidth: 1))
            }
            .padding(14)
            .background(DS.card).clipShape(RoundedRectangle(cornerRadius: DS.radiusXl))
            .overlay(RoundedRectangle(cornerRadius: DS.radiusXl).strokeBorder(DS.border, lineWidth: 1))

            // model rows
            VStack(spacing: 0) {
                modelRow(ModelCatalog.hasNER, required: true)
                Divider().overlay(DS.borderLight)
                modelRow(ModelCatalog.docLayout, required: false)
                Divider().overlay(DS.borderLight)
                modelRow(ModelCatalog.docLayoutData, required: false)
            }
            .background(DS.card).clipShape(RoundedRectangle(cornerRadius: DS.radiusXl))
            .overlay(RoundedRectangle(cornerRadius: DS.radiusXl).strokeBorder(DS.border, lineWidth: 1))

            Text(L.t("说明：文字识别（Apple Vision）与 3 个视觉模型（方向/签名/YOLOWorld）已内嵌在 App 中，无需下载。PP-DocLayoutV3 用于公章布局检测，缺失时自动降级为轮廓红章检测。"))
                .font(.system(size: DS.textMeta)).foregroundStyle(DS.mutedForeground)
        }
    }

    @ViewBuilder
    private func modelRow(_ spec: ModelSpec, required: Bool) -> some View {
        let present = model.modelPresent[spec.id] ?? false
        let downloading = model.modelDownloading.contains(spec.id)
        let frac = model.modelDownloadState[spec.id] ?? 0
        let status = model.modelDownloadStatus[spec.id] ?? ""
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(spec.displayName).font(.system(size: DS.textSmall, weight: .medium)).foregroundStyle(DS.foreground).lineLimit(1)
                    DSPillLabel(required ? L.t("必需") : L.t("可选"), tone: required ? .blue : .neutral)
                }
                Text("\(spec.fileName) · \(ByteCountFormatter.string(fromByteCount: spec.sizeBytes, countStyle: .file))")
                    .font(.system(size: DS.textMeta, design: .monospaced)).foregroundStyle(DS.mutedForeground).lineLimit(1)
                if downloading {
                    ProgressView(value: frac).frame(maxWidth: 260)
                    if !status.isEmpty { Text(status).font(.system(size: DS.textMeta)).foregroundStyle(DS.mutedForeground) }
                } else if !status.isEmpty && !present {
                    Text(status).font(.system(size: DS.textMeta)).foregroundStyle(DS.destructive).lineLimit(1)
                }
            }
            Spacer()
            if present {
                HStack(spacing: 4) {
                    Image(systemName: "checkmark.circle.fill").font(.system(size: 12)).foregroundStyle(DS.sigOk)
                    Text(L.t("已就绪")).font(.system(size: DS.text2xs)).foregroundStyle(DS.inkGreen)
                }
                DSButton(title: L.t("重新下载"), variant: .ghost, height: 26) { model.downloadModel(spec) }
            } else if downloading {
                DSButton(title: L.t("取消"), variant: .outline, height: 26) { model.cancelModelDownload(spec) }
            } else {
                DSButton(title: L.t("下载"), systemImage: "arrow.down.circle", variant: .primary, height: 26) { model.downloadModel(spec) }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
    }

    // MARK: - Bid tab

    private var bidTab: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L.t("投标模式")).font(.system(size: DS.text13, weight: .semibold)).foregroundStyle(DS.foreground)
            Text(L.t("启用后：自动删除封面页与末页「监督评价卡」；正文页整页遮盖，仅保留乙方律所名称（全称/简称）与盖章区域可读。"))
                .font(.system(size: DS.text2xs)).foregroundStyle(DS.mutedForeground)
            Toggle(L.t("启用投标模式"), isOn: $model.bidMode).toggleStyle(.switch).tint(DS.foreground)
            Text(L.t("乙方律所名称（每行一个，全称及常用简称）")).font(.system(size: DS.text2xs, weight: .medium)).foregroundStyle(DS.mutedForeground)
            TextEditor(text: $model.bidKeepNamesText)
                .font(.system(size: DS.textSmall))
                .frame(height: 120)
                .padding(4)
                .background(DS.surfaceControl)
                .clipShape(RoundedRectangle(cornerRadius: DS.radiusMd))
                .overlay(RoundedRectangle(cornerRadius: DS.radiusMd).strokeBorder(DS.input, lineWidth: 1))
            HStack {
                Spacer()
                DSButton(title: L.t("保存投标配置"), variant: .primary, height: 30) { model.saveBidConfig() }
            }
            if !model.bidConfig.lawFirmNames.isEmpty {
                Text(L.t("已保存 \(model.bidConfig.lawFirmNames.count) 个律所名称")).font(.system(size: DS.textMeta)).foregroundStyle(DS.mutedForeground)
            }
        }
        .padding(14)
        .background(DS.card).clipShape(RoundedRectangle(cornerRadius: DS.radiusXl))
        .overlay(RoundedRectangle(cornerRadius: DS.radiusXl).strokeBorder(DS.border, lineWidth: 1))
    }
}

struct EntityTypeEditor: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State var entry: EntityTypeEntry?
    var isNew: Bool
    @State private var name = ""
    @State private var id = ""
    @State private var desc = ""
    @State private var regex = ""
    @State private var tagTemplate = ""
    @State private var coref = true
    @State private var useLLM = true

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(isNew ? L.t("新增识别项") : L.t("编辑识别项")).font(.system(size: DS.textTitle, weight: .semibold)).foregroundStyle(DS.foreground)
            field(L.t("名称"), $name)
            if isNew { field(L.t("标识（大写，如 CUSTOM_FOO）"), $id) }
            field(L.t("说明"), $desc)
            field(L.t("正则（可选，命中即识别）"), $regex)
            field(L.t("标签模板（可选，如 <姓名[{index}]>）"), $tagTemplate)
            HStack {
                Toggle(L.t("指代消解"), isOn: $coref).toggleStyle(.switch).tint(DS.foreground)
                Toggle(L.t("交给语义模型"), isOn: $useLLM).toggleStyle(.switch).tint(DS.foreground)
            }
            HStack {
                Spacer()
                DSButton(title: L.t("取消"), variant: .outline) { dismiss() }
                DSButton(title: L.t("保存"), variant: .primary) {
                    let finalID = isNew ? id.trimmingCharacters(in: .whitespaces).uppercased().replacingOccurrences(of: " ", with: "_") : (entry?.id ?? "")
                    guard !name.trimmingCharacters(in: .whitespaces).isEmpty, !finalID.isEmpty else { return }
                    let e = EntityTypeEntry(id: finalID, name: name, description: desc, examples: entry?.examples ?? [],
                                            color: entry?.color ?? "#6B7280", useLLM: useLLM,
                                            tagTemplate: tagTemplate.isEmpty ? nil : tagTemplate,
                                            dataDomain: entry?.dataDomain ?? "pii", genericTarget: entry?.genericTarget,
                                            corefEnabled: coref, defaultEnabled: entry?.defaultEnabled ?? false,
                                            enabled: true, regexPattern: regex.isEmpty ? nil : regex)
                    model.entityTypes.removeAll { $0.id == finalID }
                    model.entityTypes.append(e)
                    model.saveEntityTypes()
                    dismiss()
                }.disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 420)
        .onAppear {
            if let e = entry {
                name = e.name; id = e.id; desc = e.description; regex = e.regexPattern ?? ""
                tagTemplate = e.tagTemplate ?? ""; coref = e.corefEnabled; useLLM = e.useLLM
            }
        }
    }

    private func field(_ label: String, _ binding: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.system(size: DS.text2xs, weight: .medium)).foregroundStyle(DS.mutedForeground)
            TextField("", text: binding).textFieldStyle(.plain)
                .padding(.horizontal, 8).frame(height: 30)
                .background(DS.surfaceControl).clipShape(RoundedRectangle(cornerRadius: DS.radiusMd))
                .overlay(RoundedRectangle(cornerRadius: DS.radiusMd).strokeBorder(DS.input, lineWidth: 1))
        }
    }
}
