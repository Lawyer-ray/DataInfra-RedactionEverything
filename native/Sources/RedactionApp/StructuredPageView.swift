import SwiftUI
import AppKit
import RedactionCore
import RedactionNER

/// 任务中心 — mirrors frontend/src/features/jobs/index.tsx:
/// 统计卡（总数/运行中/待审核/已完成/异常）+ 任务记录表（进度、状态、继续审阅、查看、删除）。
struct JobsPageView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L.t("任务控制台")).font(.system(size: 21, weight: .semibold)).foregroundStyle(DS.foreground)
                    Text(L.t("把队列进度、复核积压和已完成任务放在一个地方查看。")).font(.system(size: DS.text13)).foregroundStyle(DS.mutedForeground)
                }
                HStack(spacing: 10) {
                    stat(L.t("任务总数"), model.jobs.count)
                    stat(L.t("运行任务"), model.jobs.filter { $0.pendingCount > 0 }.count)
                    stat(L.t("待审核文件"), model.jobs.reduce(0) { $0 + $1.reviewCount })
                    stat(L.t("已完成文件"), model.jobs.reduce(0) { $0 + $1.doneCount })
                    stat(L.t("异常文件"), model.jobs.reduce(0) { $0 + $1.failedCount })
                    Spacer()
                    DSButton(title: L.t("刷新"), systemImage: "arrow.clockwise", variant: .outline, height: 30) {
                        model.jobs = BatchStore.shared.all()
                    }
                    DSButton(title: L.t("清理所有数据"), systemImage: "trash", variant: .outline, height: 30) { model.killAllJobs() }
                }
                jobTable
            }
            .padding(.horizontal, 20).padding(.vertical, 14)
        }
        .background(DS.background)
        .onAppear { model.jobs = BatchStore.shared.all() }
    }

    private func stat(_ label: String, _ value: Int) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.system(size: DS.textMeta)).foregroundStyle(DS.mutedForeground)
            Text("\(value)").font(.system(size: 18, weight: .semibold)).foregroundStyle(DS.foreground)
        }
        .padding(.horizontal, 12).frame(height: 52)
        .frame(minWidth: 96)
        .background(DS.card)
        .clipShape(RoundedRectangle(cornerRadius: DS.radiusLg))
        .overlay(RoundedRectangle(cornerRadius: DS.radiusLg).strokeBorder(DS.border, lineWidth: 1))
    }

    private var jobTable: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(L.t("任务记录")).font(.system(size: DS.text13, weight: .semibold)).foregroundStyle(DS.foreground)
                Spacer()
            }
            .padding(.horizontal, 14).frame(height: 44)
            Divider().overlay(DS.border)
            if model.jobs.isEmpty {
                Text(L.t("暂无任务。可到「处理单个文件」或「批量处理」创建。"))
                    .font(.system(size: DS.textSmall)).foregroundStyle(DS.mutedForeground)
                    .frame(maxWidth: .infinity, minHeight: 120)
            } else {
                HStack(spacing: 0) {
                    header(L.t("任务"), width: nil)
                    header(L.t("总数"), width: 60)
                    header(L.t("已完成"), width: 64)
                    header(L.t("异常"), width: 52)
                    header(L.t("进度"), width: 160)
                    header(L.t("当前状态"), width: 96)
                    header(L.t("更新时间"), width: 140)
                    header(L.t("操作"), width: 120)
                }
                .padding(.horizontal, 14).frame(height: 32)
                .background(DS.surfaceControlMuted)
                Divider().overlay(DS.border)
                ForEach(model.jobs) { job in
                    jobRow(job)
                    Divider().overlay(DS.borderLight)
                }
            }
        }
        .background(DS.card)
        .clipShape(RoundedRectangle(cornerRadius: DS.radiusXl))
        .overlay(RoundedRectangle(cornerRadius: DS.radiusXl).strokeBorder(DS.border, lineWidth: 1))
    }

    private func header(_ t: String, width: CGFloat?) -> some View {
        Text(t).font(.system(size: DS.textMeta)).foregroundStyle(DS.mutedForeground)
            .frame(width: width, alignment: .leading)
            .frame(maxWidth: width == nil ? .infinity : nil, alignment: .leading)
    }

    private func jobRow(_ job: BatchJob) -> some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 1) {
                Text(job.name).font(.system(size: DS.textSmall, weight: .medium)).foregroundStyle(DS.foreground).lineLimit(1)
                Text(L.t("\(job.items.count) 个文件 · \(job.mode)")).font(.system(size: DS.textMeta)).foregroundStyle(DS.mutedForeground)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text("\(job.items.count)").frame(width: 60, alignment: .leading).font(.system(size: DS.text2xs))
            Text("\(job.doneCount)").frame(width: 64, alignment: .leading).font(.system(size: DS.text2xs))
            Text("\(job.failedCount)").frame(width: 52, alignment: .leading).font(.system(size: DS.text2xs))
            HStack(spacing: 6) {
                ProgressView(value: job.progress).frame(width: 100)
                Text("\(Int(job.progress * 100))%").font(.system(size: 10, design: .monospaced)).foregroundStyle(DS.mutedForeground)
            }
            .frame(width: 160, alignment: .leading)
            DSPillLabel(jobLabel(job), tone: jobTone(job), dot: true)
                .frame(width: 96, alignment: .leading)
            Text(dateLabel(job.updatedAt)).font(.system(size: DS.text2xs)).foregroundStyle(DS.mutedForeground)
                .frame(width: 140, alignment: .leading)
            HStack(spacing: 4) {
                DSIconButton(systemImage: "eye") { model.page = .history }
                DSIconButton(systemImage: "trash") { model.deleteJob(job.id) }
            }
            .frame(width: 120, alignment: .leading)
        }
        .padding(.horizontal, 14).frame(height: 52)
    }

    private func jobLabel(_ job: BatchJob) -> String {
        if job.cancelled { return L.t("已取消") }
        if job.pendingCount > 0 { return L.t("进行中") }
        if job.failedCount > 0 { return L.t("部分失败") }
        return L.t("已完成")
    }
    private func jobTone(_ job: BatchJob) -> DSPill.Tone {
        if job.cancelled { return .yellow }
        if job.pendingCount > 0 { return .blue }
        if job.failedCount > 0 { return .red }
        return .green
    }
    private func dateLabel(_ t: Double) -> String {
        let f = DateFormatter(); f.dateFormat = "yyyy/M/d HH:mm"; return f.string(from: Date(timeIntervalSince1970: t))
    }
}

// MARK: - 库表处理 (Structured data)

struct StructuredPageView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L.t("库表处理")).font(.system(size: 21, weight: .semibold)).foregroundStyle(DS.foreground)
                        Text(L.t("结构化数据不走 OCR/视觉主链路，而是按数据源、数据集、字段策略和交付任务拆开处理。"))
                            .font(.system(size: DS.text13)).foregroundStyle(DS.mutedForeground)
                    }
                    Spacer()
                }
                // tab pills
                HStack(spacing: 4) {
                    ForEach(AppModel.StructuredTab.allCases, id: \.self) { tab in
                        Button {
                            model.structuredTab = tab
                        } label: {
                            Text(tab.label)
                                .font(.system(size: DS.text2xs, weight: model.structuredTab == tab ? .semibold : .medium))
                                .foregroundStyle(model.structuredTab == tab ? DS.card : DS.mutedForeground)
                                .padding(.horizontal, 10).frame(height: 28)
                                .background(model.structuredTab == tab ? DS.foreground : DS.card)
                                .clipShape(Capsule())
                                .overlay(Capsule().strokeBorder(model.structuredTab == tab ? DS.foreground : DS.border, lineWidth: 1))
                        }.buttonStyle(DSPressStyle())
                    }
                    Spacer()
                    if !model.structuredMessage.isEmpty {
                        Text(model.structuredMessage).font(.system(size: DS.text2xs)).foregroundStyle(DS.mutedForeground).lineLimit(1)
                    }
                }
                switch model.structuredTab {
                case .overview: overview
                case .files: filesTab
                case .datasets: datasetsTab
                case .delivery: deliveryTab
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 14)
        }
        .background(DS.background)
        .onAppear { model.loadConfigState(); model.structuredDatasets = model.loadStructuredRegistry() }
    }

    private var overview: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 0) {
                ovStat(L.t("已登记数据集"), model.structuredDatasets.count, L.t("统一进入字段策略治理"))
                Rectangle().fill(DS.border).frame(width: 1, height: 56)
                ovStat(L.t("文件表数据集"), model.structuredDatasets.filter { $0.sourceKind != "sqlite" }.count, "CSV / JSONL / SQLite")
                Rectangle().fill(DS.border).frame(width: 1, height: 56)
                ovStat(L.t("数据库数据集"), model.structuredDatasets.filter { $0.sourceKind == "sqlite" }.count, L.t("SQLite 表/视图"))
                Rectangle().fill(DS.border).frame(width: 1, height: 56)
                ovStat(L.t("数据库连接"), 0, L.t("只读连接与发现"))
            }
            .background(DS.card).clipShape(RoundedRectangle(cornerRadius: DS.radiusXl))
            .overlay(RoundedRectangle(cornerRadius: DS.radiusXl).strokeBorder(DS.border, lineWidth: 1))

            VStack(alignment: .leading, spacing: 10) {
                Text(L.t("治理路径")).font(.system(size: DS.text13, weight: .semibold)).foregroundStyle(DS.foreground)
                Text(L.t("数据源入口二选一，后续按字段策略闭环。")).font(.system(size: DS.text2xs)).foregroundStyle(DS.mutedForeground)
                pathRow(L.t("登记数据源"), L.t("文件表或数据库任选其一"), model.structuredDatasets.isEmpty ? L.t("待登记") : L.t("已完成"))
                pathRow(L.t("复核字段策略"), L.t("登记后进入字段策略复核"), model.structuredProfiles.isEmpty ? L.t("待数据") : L.t("已完成"))
                pathRow(L.t("交付导出"), L.t("保存策略后可交付"), L.t("待复核"))
                HStack(spacing: 8) {
                    DSButton(title: L.t("导入第一个数据集"), systemImage: "plus", variant: .primary, height: 32) { model.pickStructuredFiles() }
                    DSButton(title: L.t("连接数据库"), systemImage: "cylinder.split.1x2", variant: .outline, height: 32) { model.pickStructuredFiles() }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(DS.card).clipShape(RoundedRectangle(cornerRadius: DS.radiusXl))
            .overlay(RoundedRectangle(cornerRadius: DS.radiusXl).strokeBorder(DS.border, lineWidth: 1))
        }
    }
    private func ovStat(_ label: String, _ value: Int, _ helper: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.system(size: DS.textMeta)).foregroundStyle(DS.mutedForeground)
            Text("\(value)").font(.system(size: 20, weight: .semibold)).foregroundStyle(DS.foreground)
            Text(helper).font(.system(size: DS.textMeta)).foregroundStyle(DS.mutedForeground)
        }
        .padding(.horizontal, 14).frame(maxWidth: .infinity, alignment: .leading)
    }
    @ViewBuilder
    private func pathRow(_ title: String, _ desc: String, _ badge: String) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: DS.textSmall, weight: .medium)).foregroundStyle(DS.foreground)
                Text(desc).font(.system(size: DS.textMeta)).foregroundStyle(DS.mutedForeground)
            }
            Spacer()
            Text(badge).font(.system(size: DS.textMeta)).foregroundStyle(DS.mutedForeground)
        }
        .padding(.vertical, 6)
        Divider().overlay(DS.borderLight)
    }

    private var filesTab: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                Text(L.t("文件表导入")).font(.system(size: DS.text13, weight: .semibold)).foregroundStyle(DS.foreground)
                Text(L.t("把离线表格、结构化日志和 SQLite 文件登记成数据集，再进入策略页做字段级去标识化。"))
                    .font(.system(size: DS.text2xs)).foregroundStyle(DS.mutedForeground)
                Button { model.pickStructuredFiles() } label: {
                    VStack(spacing: 6) {
                        Image(systemName: "tray.and.arrow.up").font(.system(size: 16)).foregroundStyle(DS.mutedForeground)
                        Text(L.t("选择结构化文件")).font(.system(size: DS.textSmall, weight: .medium)).foregroundStyle(DS.foreground)
                        Text("CSV / JSONL / SQLite").font(.system(size: DS.textMeta)).foregroundStyle(DS.mutedForeground)
                    }
                    .frame(maxWidth: .infinity, minHeight: 120)
                    .background(DS.surfaceControlMuted)
                    .clipShape(RoundedRectangle(cornerRadius: DS.radiusLg))
                    .overlay(RoundedRectangle(cornerRadius: DS.radiusLg).strokeBorder(DS.border, style: StrokeStyle(lineWidth: 1, dash: [5, 5])))
                }.buttonStyle(DSPressStyle())
            }
            .padding(14).frame(width: 300, alignment: .leading)
            .background(DS.card).clipShape(RoundedRectangle(cornerRadius: DS.radiusXl))
            .overlay(RoundedRectangle(cornerRadius: DS.radiusXl).strokeBorder(DS.border, lineWidth: 1))

            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(L.t("文件数据集")).font(.system(size: DS.text13, weight: .semibold)).foregroundStyle(DS.foreground)
                    Spacer()
                    Text("\(model.structuredDatasets.count)").font(.system(size: DS.text2xs, design: .monospaced)).foregroundStyle(DS.mutedForeground)
                }
                .padding(.horizontal, 14).frame(height: 40)
                Divider().overlay(DS.border)
                if model.structuredDatasets.isEmpty {
                    Text(L.t("暂无文件数据集")).font(.system(size: DS.textSmall)).foregroundStyle(DS.mutedForeground)
                        .frame(maxWidth: .infinity, minHeight: 100)
                } else {
                    ForEach(model.structuredDatasets) { ds in
                        HStack(spacing: 8) {
                            Image(systemName: ds.sourceKind == "sqlite" ? "cylinder" : "tablecells").font(.system(size: 12)).foregroundStyle(DS.mutedForeground)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(ds.name).font(.system(size: DS.textSmall, weight: .medium)).foregroundStyle(DS.foreground).lineLimit(1)
                                Text(L.t("\(ds.sourceKind.uppercased()) · \(ds.rowCount) 行 · \(ds.columnCount) 列")).font(.system(size: DS.textMeta)).foregroundStyle(DS.mutedForeground)
                            }
                            Spacer()
                            DSButton(title: L.t("去复核"), variant: .outline, height: 26) {
                                model.selectStructuredDataset(ds.id); model.structuredTab = .datasets
                            }
                            DSIconButton(systemImage: "trash") { model.deleteStructuredDataset(ds.id) }
                        }
                        .padding(.horizontal, 14).frame(height: 48)
                        Divider().overlay(DS.borderLight)
                    }
                }
            }
            .background(DS.card).clipShape(RoundedRectangle(cornerRadius: DS.radiusXl))
            .overlay(RoundedRectangle(cornerRadius: DS.radiusXl).strokeBorder(DS.border, lineWidth: 1))
        }
    }

    private var datasetsTab: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 0) {
                Text(L.t("数据集")).font(.system(size: DS.text13, weight: .semibold)).foregroundStyle(DS.foreground)
                    .padding(.horizontal, 12).frame(height: 40)
                Divider().overlay(DS.border)
                if model.structuredDatasets.isEmpty {
                    Text(L.t("先到「文件表」导入数据集")).font(.system(size: DS.textSmall)).foregroundStyle(DS.mutedForeground)
                        .frame(maxWidth: .infinity, minHeight: 80)
                } else {
                    ForEach(model.structuredDatasets) { ds in
                        let sel = model.structuredSelectedDatasetID == ds.id
                        Button { model.selectStructuredDataset(ds.id) } label: {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(ds.name).font(.system(size: DS.textSmall, weight: .medium)).foregroundStyle(DS.foreground).lineLimit(1)
                                Text(L.t("\(ds.rowCount) 行 · \(ds.columnCount) 列")).font(.system(size: DS.textMeta)).foregroundStyle(DS.mutedForeground)
                            }
                            .padding(.horizontal, 12).frame(height: 44, alignment: .leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(sel ? DS.secondary : DS.card)
                        }.buttonStyle(DSPressStyle())
                        Divider().overlay(DS.borderLight)
                    }
                }
            }
            .frame(width: 240)
            .background(DS.card).clipShape(RoundedRectangle(cornerRadius: DS.radiusXl))
            .overlay(RoundedRectangle(cornerRadius: DS.radiusXl).strokeBorder(DS.border, lineWidth: 1))

            VStack(alignment: .leading, spacing: 0) {
                let profiles = model.structuredProfiles[model.structuredSelectedDatasetID] ?? []
                let policies = model.structuredPolicies[model.structuredSelectedDatasetID] ?? []
                HStack {
                    Text(L.t("字段策略")).font(.system(size: DS.text13, weight: .semibold)).foregroundStyle(DS.foreground)
                    Text(L.t("\(profiles.count) 列")).font(.system(size: DS.textMeta)).foregroundStyle(DS.mutedForeground)
                    Spacer()
                    DSButton(title: L.t("保存策略"), systemImage: "square.and.arrow.down", variant: .outline, height: 26) { model.saveStructuredPolicy() }
                        .disabled(profiles.isEmpty)
                    DSButton(title: L.t("刷新预览"), systemImage: "eye", variant: .outline, height: 26) { model.refreshStructuredPreview() }
                        .disabled(profiles.isEmpty)
                    DSButton(title: L.t("导出 CSV"), systemImage: "arrow.down", variant: .primary, height: 26) { model.exportStructuredDataset() }
                        .disabled(profiles.isEmpty)
                }
                .padding(.horizontal, 12).frame(height: 44)
                Divider().overlay(DS.border)

                if profiles.isEmpty {
                    Text(L.t("选择左侧数据集后自动生成列画像与推荐策略"))
                        .font(.system(size: DS.textSmall)).foregroundStyle(DS.mutedForeground)
                        .frame(maxWidth: .infinity, minHeight: 120)
                } else {
                    ScrollView {
                        VStack(spacing: 0) {
                            ForEach(profiles, id: \.name) { p in
                                let pol = policies.first { $0.column == p.name }
                                HStack(spacing: 10) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(p.name).font(.system(size: DS.textSmall, weight: .medium)).foregroundStyle(DS.foreground)
                                        Text("\(p.entityType) · \(p.riskLevel) · \(String(format: "%.0f", p.confidence * 100))%").font(.system(size: DS.textMeta)).foregroundStyle(DS.mutedForeground)
                                    }
                                    .frame(width: 200, alignment: .leading)
                                    Text(p.sampleValues.prefix(3).joined(separator: " · ")).font(.system(size: DS.textMeta)).foregroundStyle(DS.mutedForeground).lineLimit(1)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    Toggle("", isOn: Binding(
                                        get: { pol?.enabled ?? false },
                                        set: { model.updateStructuredPolicy(column: p.name, enabled: $0) })).labelsHidden().toggleStyle(.switch).tint(DS.foreground)
                                    Picker("", selection: Binding(
                                        get: { pol?.action ?? "keep" },
                                        set: { model.updateStructuredPolicy(column: p.name, action: $0) })) {
                                        Text(L.t("保留")).tag("keep"); Text(L.t("掩码")).tag("mask"); Text(L.t("哈希")).tag("hash")
                                        Text(L.t("令牌化")).tag("tokenize"); Text(L.t("泛化")).tag("generalize")
                                        Text(L.t("分桶")).tag("bucket"); Text(L.t("抑制")).tag("suppress"); Text(L.t("自定义")).tag("custom")
                                    }.labelsHidden().frame(width: 96)
                                }
                                .padding(.horizontal, 12).frame(height: 44)
                                Divider().overlay(DS.borderLight)
                            }
                        }
                    }
                    .frame(minHeight: 120, maxHeight: 320)
                    Divider().overlay(DS.border)
                    previewTable
                }
            }
            .background(DS.card).clipShape(RoundedRectangle(cornerRadius: DS.radiusXl))
            .overlay(RoundedRectangle(cornerRadius: DS.radiusXl).strokeBorder(DS.border, lineWidth: 1))
        }
    }

    private var previewTable: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(L.t("数据预览（原始 → 脱敏）")).font(.system(size: DS.text2xs, weight: .semibold)).foregroundStyle(DS.mutedForeground)
                .padding(.horizontal, 12).frame(height: 28)
            ScrollView(.horizontal) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 0) {
                        ForEach(model.structuredPreviewColumns, id: \.self) { c in
                            Text(c).font(.system(size: DS.textMeta, weight: .semibold)).foregroundStyle(DS.mutedForeground)
                                .frame(width: 130, alignment: .leading).padding(.horizontal, 6).frame(height: 26)
                        }
                    }.background(DS.surfaceControlMuted)
                    ForEach(Array(model.structuredPreviewRows.prefix(8).enumerated()), id: \.offset) { _, pair in
                        HStack(spacing: 0) {
                            ForEach(model.structuredPreviewColumns, id: \.self) { c in
                                VStack(alignment: .leading, spacing: 0) {
                                    Text("\(pair.original[c] ?? "")").font(.system(size: 10)).foregroundStyle(DS.mutedForeground).lineLimit(1)
                                    Text("\(pair.redacted[c] ?? "")").font(.system(size: DS.textMeta)).foregroundStyle(DS.foreground).lineLimit(1)
                                }
                                .frame(width: 130, alignment: .leading).padding(.horizontal, 6).frame(height: 34)
                            }
                        }
                        Divider().overlay(DS.borderLight)
                    }
                }
            }
        }
    }

    private var deliveryTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L.t("交付导出")).font(.system(size: DS.text13, weight: .semibold)).foregroundStyle(DS.foreground)
            Text(L.t("选择数据集与导出格式，按已保存的字段策略生成脱敏文件。"))
                .font(.system(size: DS.text2xs)).foregroundStyle(DS.mutedForeground)
            if model.structuredDatasets.isEmpty {
                Text(L.t("尚无数据集，请先到「文件表」导入。")).font(.system(size: DS.textSmall)).foregroundStyle(DS.mutedForeground)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(model.structuredDatasets) { ds in
                        HStack {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(ds.name).font(.system(size: DS.textSmall, weight: .medium)).foregroundStyle(DS.foreground)
                                Text(L.t("\(ds.rowCount) 行 · \(ds.columnCount) 列 · \(ds.sourceKind.uppercased())")).font(.system(size: DS.textMeta)).foregroundStyle(DS.mutedForeground)
                            }
                            Spacer()
                            DSButton(title: L.t("导出 CSV"), variant: .outline, height: 26) {
                                model.selectStructuredDataset(ds.id)
                                model.exportStructuredDataset()
                            }
                        }
                        .padding(.horizontal, 12).frame(height: 44)
                        .background(DS.surfaceControlMuted).clipShape(RoundedRectangle(cornerRadius: DS.radiusLg))
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DS.card).clipShape(RoundedRectangle(cornerRadius: DS.radiusXl))
        .overlay(RoundedRectangle(cornerRadius: DS.radiusXl).strokeBorder(DS.border, lineWidth: 1))
    }
}

// MARK: - 配置清单设置 (Preset page)

struct PresetPageView: View {
    @EnvironmentObject var model: AppModel
    @State private var newName = ""
    @State private var newKind = "text"

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L.t("配置清单设置")).font(.system(size: 21, weight: .semibold)).foregroundStyle(DS.foreground)
                        Text(L.t("配置清单由多个识别项组成。单次处理和批量处理选择清单后，会把清单里的识别项作为本次要识别的主体传给算法。"))
                            .font(.system(size: DS.text13)).foregroundStyle(DS.mutedForeground)
                    }
                    Spacer()
                    DSButton(title: L.t("新建文本配置清单"), systemImage: "plus", variant: .outline, height: 30) {
                        model.presetSheetKind = "text"; model.presetSheetName = ""; model.showPresetSheet = true
                    }
                    DSButton(title: L.t("新建图像配置清单"), systemImage: "plus", variant: .outline, height: 30) {
                        model.presetSheetKind = "vision"; model.presetSheetName = ""; model.showPresetSheet = true
                    }
                }
                HStack(spacing: 12) {
                    presetColumn(kind: "text", title: L.t("文本配置清单"))
                    presetColumn(kind: "vision", title: L.t("图像配置清单"))
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 14)
        }
        .background(DS.background)
        .onAppear { model.loadConfigState() }
        .sheet(isPresented: $model.showPresetSheet) { PresetSheet() }
    }

    private func presetColumn(kind: String, title: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: DS.text13, weight: .semibold)).foregroundStyle(DS.foreground)
            let list = model.presets.filter { $0.kind == kind }
            ForEach(list) { p in
                let active = (kind == "text" ? model.activeTextPresetID : model.activeVisionPresetID) == p.id
                HStack(spacing: 8) {
                    Text(p.name).font(.system(size: DS.textSmall, weight: .medium)).foregroundStyle(DS.foreground).lineLimit(1)
                    DSPillLabel(p.builtIn ? L.t("系统默认") : L.t("自定义"), tone: p.builtIn ? .neutral : .blue)
                    Spacer()
                    Text(L.t("\(p.entityTypeIDs.count) 项")).font(.system(size: DS.textMeta)).foregroundStyle(DS.mutedForeground)
                    DSButton(title: active ? L.t("使用中") : L.t("设为默认"), variant: active ? .secondary : .outline, height: 24) {
                        if kind == "text" { model.selectTextPreset(p.id) } else { model.selectVisionPreset(p.id) }
                    }
                    if !p.builtIn {
                        DSIconButton(systemImage: "trash", size: 22) { model.deletePreset(p.id) }
                    }
                }
                .padding(.horizontal, 10).frame(height: 40)
                .background(active ? DS.secondary : DS.surfaceControl)
                .clipShape(RoundedRectangle(cornerRadius: DS.radiusLg))
                .overlay(RoundedRectangle(cornerRadius: DS.radiusLg).strokeBorder(active ? DS.foreground.opacity(0.3) : DS.border, lineWidth: 1))
            }
            if list.isEmpty {
                Text(L.t("暂无\(kind == ")text" ? "文本" : "图像L.t(")配置清单")).font(.system(size: DS.text2xs)).foregroundStyle(DS.mutedForeground)
                    .padding(12)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DS.card).clipShape(RoundedRectangle(cornerRadius: DS.radiusXl))
        .overlay(RoundedRectangle(cornerRadius: DS.radiusXl).strokeBorder(DS.border, lineWidth: 1))
    }
}

struct PresetSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var selected: Set<String> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L.t("新建配置清单")).font(.system(size: DS.textTitle, weight: .semibold)).foregroundStyle(DS.foreground)
            TextField(L.t("名称"), text: $name)
                .textFieldStyle(.plain).padding(.horizontal, 9).frame(height: 32)
                .background(DS.surfaceControl).clipShape(RoundedRectangle(cornerRadius: DS.radiusMd))
                .overlay(RoundedRectangle(cornerRadius: DS.radiusMd).strokeBorder(DS.input, lineWidth: 1))
            Text(L.t("勾选识别项（\(selected.count)）")).font(.system(size: DS.text2xs, weight: .semibold)).foregroundStyle(DS.mutedForeground)
            ScrollView {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 4) {
                    ForEach(HybridNERService.defaultEntityTypes(), id: \.id) { et in
                        Button {
                            if selected.contains(et.id) { selected.remove(et.id) } else { selected.insert(et.id) }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: selected.contains(et.id) ? "checkmark.square.fill" : "square")
                                    .font(.system(size: 11)).foregroundStyle(selected.contains(et.id) ? DS.foreground : DS.zinc300)
                                Text(et.name).font(.system(size: DS.text2xs)).foregroundStyle(DS.foreground).lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .frame(height: 24)
                        }.buttonStyle(DSPressStyle())
                    }
                }
            }
            .frame(height: 240)
            HStack {
                Spacer()
                DSButton(title: L.t("取消"), variant: .outline) { dismiss() }
                DSButton(title: L.t("创建"), variant: .primary) {
                    let trimmed = name.trimmingCharacters(in: .whitespaces)
                    guard !trimmed.isEmpty else { return }
                    model.createPreset(name: trimmed, kind: model.presetSheetKind,
                                       entityIDs: Array(selected), visualIDs: model.presetSheetKind == "vision" ? ["official_seal", "signature"] : [])
                    dismiss()
                }.disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 520)
        .onAppear { selected = model.selectedTypeIDs }
    }
}
