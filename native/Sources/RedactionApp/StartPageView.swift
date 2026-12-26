import SwiftUI
import AppKit
import RedactionCore

/// 开始页 — mirrors frontend/src/features/home/start-page.tsx:
/// 标题 + 统计条 + 处理单个文件/批量/本地服务 三卡 + 最近记录 + 队列与存储。
struct StartPageView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header
                statsRow
                HStack(alignment: .top, spacing: 12) {
                    VStack(spacing: 12) {
                        HStack(alignment: .top, spacing: 12) {
                            singleCard
                            batchCard
                        }
                        recentTable
                    }
                    VStack(spacing: 12) {
                        localServices
                        activePresetCard
                        queueCard
                    }
                    .frame(width: 300)
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 14)
        }
        .background(DS.background)
        .onAppear { model.loadConfigState() }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L.t("先处理单个文件，再扩展到批量"))
                .font(.system(size: 21, weight: .semibold)).foregroundStyle(DS.foreground)
            Text(L.t("先用一个文件确认配置清单和复核策略；效果稳定后，再把同一套清单用于混合文件批量。"))
                .font(.system(size: DS.text13)).foregroundStyle(DS.mutedForeground)
        }
    }

    private var statsRow: some View {
        HStack(spacing: 0) {
            statCell(L.t("待复核文档"), String(model.jobs.filter { $0.reviewCount > 0 }.count), L.t("支持逐项复核与低置信筛选"), DS.sigYellow)
            divider
            statCell(L.t("进行中任务"), String(model.jobs.filter { $0.pendingCount > 0 }.count), L.t("库表单次去标识化"), DS.sigBlue)
            divider
            statCell(L.t("已交付脱敏"), String(model.jobs.reduce(0) { $0 + $1.doneCount }), L.t("累计处理 \(model.jobs.reduce(0) { $0 + $1.items.reduce(0) { $0 + $1.redactedCount } }) 处敏感项"), DS.sigOk)
            divider
            statCell(L.t("本地服务"), localServiceSummary.count, localServiceSummary.detail, localServiceSummary.dot)
        }
        .background(DS.card)
        .clipShape(RoundedRectangle(cornerRadius: DS.radiusXl))
        .overlay(RoundedRectangle(cornerRadius: DS.radiusXl).strokeBorder(DS.border, lineWidth: 1))
    }
    private var divider: some View { Rectangle().fill(DS.border).frame(width: 1, height: 56) }

    /// Real service readiness derived from loaded engines + GPU availability.
    private var localServiceSummary: (count: String, detail: String, dot: Color) {
        let svc: [(Bool, String, String)] = [
            (model.ocrReady, L.t("文字识别服务"), "OCR"),
            (model.nerLoaded, L.t("文本语义服务"), "NER"),
            (model.visionLoaded, L.t("视觉特征服务"), "Vision"),
        ]
        let up = svc.filter { $0.0 }.count
        if up == 3 {
            let gpu = model.gpuTotalGB > 0 ? String(format: "%.1f/%.1f GB", model.gpuUsedGB, model.gpuTotalGB) : "GPU"
            return ("3/3", "\(gpu) · " + L.t("本地闭环"), DS.sigOk)
        }
        let loading = !model.warmupDone
        let missing = svc.filter { !$0.0 }.map { $0.2 }.joined(separator: " · ")
        return ("\(up)/3", (loading ? L.t("正在加载本地引擎…") : L.t("未就绪：") + missing), loading ? DS.sigWarn : DS.sigErr)
    }

    private func statCell(_ label: String, _ value: String, _ helper: String, _ dot: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(label).font(.system(size: DS.textMeta)).foregroundStyle(DS.mutedForeground)
                Spacer()
                Circle().fill(dot).frame(width: 5, height: 5)
            }
            Text(value).font(.system(size: 22, weight: .semibold)).foregroundStyle(DS.foreground)
            Text(helper).font(.system(size: DS.textMeta)).foregroundStyle(DS.mutedForeground)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var singleCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "doc.text").font(.system(size: 13)).foregroundStyle(DS.foreground)
                Text(L.t("处理单个文件")).font(.system(size: DS.text13, weight: .semibold)).foregroundStyle(DS.foreground)
            }
            Text(L.t("先上传一个 Word、PDF、扫描件或图片，调好配置清单后再扩展到批量。"))
                .font(.system(size: DS.textSmall)).foregroundStyle(DS.mutedForeground)
            Button {
                model.goSingle()
            } label: {
                HStack {
                    Image(systemName: "tray.and.arrow.up").font(.system(size: 12))
                    Text(L.t("打开工作台")).font(.system(size: DS.textSmall, weight: .medium))
                    Spacer()
                    Image(systemName: "arrow.right").font(.system(size: 11))
                }
                .foregroundStyle(DS.foreground)
                .padding(.horizontal, 12).frame(height: 40)
                .background(DS.surfaceControlMuted)
                .clipShape(RoundedRectangle(cornerRadius: DS.radiusLg))
                .overlay(RoundedRectangle(cornerRadius: DS.radiusLg).strokeBorder(DS.border, style: StrokeStyle(lineWidth: 1, dash: [4, 4])))
            }.buttonStyle(DSPressStyle())
            HStack(spacing: 6) {
                DSButton(title: L.t("打开工作台"), systemImage: "play.fill", variant: .primary, height: 30) { model.goSingle() }
                DSButton(title: L.t("看一次复核示例"), variant: .outline, height: 30) { model.goSingle() }
            }
            Text(L.t("识别与脱敏都在本机完成，文件不会离开这台机器。"))
                .font(.system(size: DS.textMeta)).foregroundStyle(DS.mutedForeground)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DS.card)
        .clipShape(RoundedRectangle(cornerRadius: DS.radiusXl))
        .overlay(RoundedRectangle(cornerRadius: DS.radiusXl).strokeBorder(DS.border, lineWidth: 1))
    }

    private var batchCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "square.stack").font(.system(size: 13)).foregroundStyle(DS.foreground)
                Text(L.t("处理多个文件")).font(.system(size: DS.text13, weight: .semibold)).foregroundStyle(DS.foreground)
            }
            Text(L.t("一套清单跑完整批，文档、扫描件、图片可以混在同一批里。"))
                .font(.system(size: DS.textSmall)).foregroundStyle(DS.mutedForeground)
            let running = model.jobs.first(where: { $0.pendingCount > 0 })
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(running?.name ?? L.t("创建批量任务")).font(.system(size: DS.textSmall, weight: .medium)).foregroundStyle(DS.foreground)
                    Text(running != nil ? L.t("待处理 \(running!.pendingCount) · 失败 \(running!.failedCount)") : L.t("选择多个文件后自动排队"))
                        .font(.system(size: DS.textMeta)).foregroundStyle(DS.mutedForeground)
                }
                Spacer()
                if running != nil { DSPillLabel(L.t("进行中"), tone: .blue) }
            }
            .padding(10)
            .background(DS.surfaceControlMuted)
            .clipShape(RoundedRectangle(cornerRadius: DS.radiusLg))
            HStack(spacing: 6) {
                DSButton(title: L.t("新建批量任务"), systemImage: "plus", variant: .primary, height: 30) {
                    model.page = .batch
                    model.pickBatchFiles()
                }
                DSButton(title: L.t("打开批量中心"), variant: .outline, height: 30) { model.page = .batch }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DS.card)
        .clipShape(RoundedRectangle(cornerRadius: DS.radiusXl))
        .overlay(RoundedRectangle(cornerRadius: DS.radiusXl).strokeBorder(DS.border, lineWidth: 1))
    }

    private var recentTable: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(L.t("最近记录")).font(.system(size: DS.text13, weight: .semibold)).foregroundStyle(DS.foreground)
                Text(L.t("处理结果与前后对比")).font(.system(size: DS.textMeta)).foregroundStyle(DS.mutedForeground)
                Spacer()
                Button(L.t("全部记录")) { model.page = .history }.buttonStyle(DSPressStyle())
                    .font(.system(size: DS.text2xs)).foregroundStyle(DS.mutedForeground)
            }
            .padding(.horizontal, 14).frame(height: 44)
            Divider().overlay(DS.border)
            let items = model.jobs.flatMap { j in j.items.map { (j, $0) } }.sorted { ($0.1.finishedAt ?? 0) > ($1.1.finishedAt ?? 0) }.prefix(6)
            if items.isEmpty {
                Text(L.t("还没有处理记录")).font(.system(size: DS.textSmall)).foregroundStyle(DS.mutedForeground)
                    .frame(maxWidth: .infinity, minHeight: 80)
            } else {
                ForEach(Array(items.enumerated()), id: \.offset) { _, pair in
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(pair.1.name).font(.system(size: DS.textSmall, weight: .medium)).foregroundStyle(DS.foreground).lineLimit(1)
                            Text(pair.0.name).font(.system(size: DS.textMeta)).foregroundStyle(DS.mutedForeground)
                        }
                        Spacer()
                        Text("\(pair.1.redactedCount)").font(.system(size: DS.text2xs, design: .monospaced)).foregroundStyle(DS.mutedForeground)
                        DSPillLabel(pair.1.stage == .done ? L.t("已脱敏") : pair.1.stage == .failed ? L.t("失败") : L.t("待处理"),
                                    tone: pair.1.stage == .done ? .green : pair.1.stage == .failed ? .red : .yellow)
                        Button(L.t("打开复核")) { model.page = .history }.buttonStyle(DSPressStyle())
                            .font(.system(size: DS.text2xs)).foregroundStyle(DS.mutedForeground)
                    }
                    .padding(.horizontal, 14).frame(height: 48)
                    Divider().overlay(DS.borderLight)
                }
            }
        }
        .background(DS.card)
        .clipShape(RoundedRectangle(cornerRadius: DS.radiusXl))
        .overlay(RoundedRectangle(cornerRadius: DS.radiusXl).strokeBorder(DS.border, lineWidth: 1))
    }

    private var localServices: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(L.t("本地服务")).font(.system(size: DS.text13, weight: .semibold)).foregroundStyle(DS.foreground)
                Spacer()
                let all = model.ocrReady && model.nerLoaded && model.visionLoaded
                DSPillLabel(all ? L.t("流程可用") : (model.warmupDone ? L.t("未就绪") : L.t("加载中")),
                            tone: all ? .green : (model.warmupDone ? .red : .yellow), dot: true)
            }
            .padding(.horizontal, 12).frame(height: 40)
            Divider().overlay(DS.border)
            serviceRow(L.t("文字识别服务"), L.t("Apple Vision (VNRecognizeTextRequest)"), online: model.ocrReady)
            serviceRow(L.t("文本语义服务"), "HaS_Text_0209_0.6B", online: model.nerLoaded)
            serviceRow(L.t("视觉特征服务"), L.t("视觉模型"), online: model.visionLoaded)
        }
        .background(DS.card)
        .clipShape(RoundedRectangle(cornerRadius: DS.radiusXl))
        .overlay(RoundedRectangle(cornerRadius: DS.radiusXl).strokeBorder(DS.border, lineWidth: 1))
    }

    private func serviceRow(_ name: String, _ detail: String, online: Bool) -> some View {
        HStack(spacing: 8) {
            Circle().fill(online ? DS.sigOk : (model.warmupDone ? DS.sigErr : DS.sigWarn)).frame(width: 6, height: 6)
            VStack(alignment: .leading, spacing: 0) {
                Text(name).font(.system(size: DS.text2xs, weight: .medium)).foregroundStyle(DS.foreground).lineLimit(1)
                Text(detail).font(.system(size: 10)).foregroundStyle(DS.mutedForeground).lineLimit(1)
            }
            Spacer()
            Text(online ? "GPU" : (model.warmupDone ? L.t("离线") : L.t("加载中")))
                .font(.system(size: 10, design: .monospaced)).foregroundStyle(DS.mutedForeground)
        }
        .padding(.horizontal, 12).frame(height: 42)
    }

    private var activePresetCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(L.t("当前配置清单")).font(.system(size: DS.text13, weight: .semibold)).foregroundStyle(DS.foreground)
                Spacer()
                Button(L.t("切换 →")) { model.page = .settingsPreset }.buttonStyle(DSPressStyle())
                    .font(.system(size: DS.text2xs)).foregroundStyle(DS.mutedForeground)
            }
            Text(L.t("\(model.selectedTypeIDs.count) 个文本识别项 · 2 个图像识别项"))
                .font(.system(size: DS.textMeta)).foregroundStyle(DS.mutedForeground)
            // Plain 4-column grid (non-lazy). LazyVGrid re-measures its adaptive/flexible
            // columns on every layout pass, which made the sidebar width animation drop
            // to ~40fps on this page; 8 chips is tiny enough to lay out eagerly.
            let chips = Array(model.selectedTypeIDs.sorted().prefix(8))
            VStack(alignment: .leading, spacing: 4) {
                ForEach(0..<2, id: \.self) { row in
                    HStack(spacing: 4) {
                        ForEach(0..<4, id: \.self) { col in
                            let idx = row * 4 + col
                            if idx < chips.count {
                                Text(model.typeName(chips[idx]))
                                    .font(.system(size: 10.5)).foregroundStyle(DS.foreground)
                                    .padding(.horizontal, 6).frame(height: 20)
                                    .background(DS.secondary).clipShape(RoundedRectangle(cornerRadius: DS.radiusSm))
                            }
                        }
                    }
                }
            }
        }
        .padding(12)
        .background(DS.card)
        .clipShape(RoundedRectangle(cornerRadius: DS.radiusXl))
        .overlay(RoundedRectangle(cornerRadius: DS.radiusXl).strokeBorder(DS.border, lineWidth: 1))
    }

    private var queueCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L.t("队列与存储")).font(.system(size: DS.text13, weight: .semibold)).foregroundStyle(DS.foreground)
            queueRow(L.t("执行队列"), L.t("\(model.jobs.filter { $0.pendingCount > 0 }.count) 个等待"))
            queueRow(L.t("最近任务"), L.t("\(model.jobs.count) 个"))
            queueRow(L.t("本次导出"), L.t("\(model.jobs.reduce(0) { $0 + $1.doneCount }) 个文件"))
            queueRow(L.t("保留策略"), L.t("30 天"))
        }
        .padding(12)
        .background(DS.card)
        .clipShape(RoundedRectangle(cornerRadius: DS.radiusXl))
        .overlay(RoundedRectangle(cornerRadius: DS.radiusXl).strokeBorder(DS.border, lineWidth: 1))
    }

    private func queueRow(_ k: String, _ v: String) -> some View {
        HStack {
            Text(k).font(.system(size: DS.text2xs)).foregroundStyle(DS.mutedForeground)
            Spacer()
            Text(v).font(.system(size: DS.text2xs, design: .monospaced)).foregroundStyle(DS.foreground)
        }
    }
}

/// Lightweight pill with tone (nested helper to avoid colliding with DSPill).
struct DSPillLabel: View {
    let text: String
    var tone: DSPill.Tone = .neutral
    var dot: Bool = false
    init(_ text: String, tone: DSPill.Tone = .neutral, dot: Bool = false) {
        self.text = text; self.tone = tone; self.dot = dot
    }
    var body: some View { DSPill(text: text, tone: tone, dot: dot) }
}

// MARK: - Password sheet

struct PasswordSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var old = ""
    @State private var new = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L.t("修改本机密码")).font(.system(size: DS.textTitle, weight: .semibold)).foregroundStyle(DS.foreground)
            Text(L.t("本地单用户模式，密码只保存在本机。")).font(.system(size: DS.text2xs)).foregroundStyle(DS.mutedForeground)
            TextField(L.t("原密码（首次可留空）"), text: $old)
                .textFieldStyle(.plain).padding(.horizontal, 9).frame(height: 32)
                .background(DS.surfaceControl).clipShape(RoundedRectangle(cornerRadius: DS.radiusMd))
                .overlay(RoundedRectangle(cornerRadius: DS.radiusMd).strokeBorder(DS.input, lineWidth: 1))
            SecureField(L.t("新密码（至少 6 位）"), text: $new)
                .textFieldStyle(.plain).padding(.horizontal, 9).frame(height: 32)
                .background(DS.surfaceControl).clipShape(RoundedRectangle(cornerRadius: DS.radiusMd))
                .overlay(RoundedRectangle(cornerRadius: DS.radiusMd).strokeBorder(DS.input, lineWidth: 1))
            if !model.passwordStatus.isEmpty {
                Text(model.passwordStatus).font(.system(size: DS.text2xs))
                    .foregroundStyle(model.passwordStatus.contains(L.t("已")) ? DS.inkGreen : DS.destructive)
            }
            HStack {
                Spacer()
                DSButton(title: L.t("取消"), variant: .outline) { dismiss() }
                DSButton(title: L.t("保存"), variant: .primary) {
                    if model.changePassword(newPassword: new, oldPassword: old) { dismiss() }
                }
            }
        }
        .padding(20)
        .frame(width: 360)
    }
}
