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
            Text("先处理单个文件，再扩展到批量")
                .font(.system(size: 21, weight: .semibold)).foregroundStyle(DS.foreground)
            Text("先用一个文件确认配置清单和复核策略；效果稳定后，再把同一套清单用于混合文件批量。")
                .font(.system(size: DS.text13)).foregroundStyle(DS.mutedForeground)
        }
    }

    private var statsRow: some View {
        HStack(spacing: 0) {
            statCell("待复核文档", String(model.jobs.filter { $0.reviewCount > 0 }.count), "支持逐项复核与低置信筛选", DS.sigYellow)
            divider
            statCell("进行中任务", String(model.jobs.filter { $0.pendingCount > 0 }.count), "库表单次去标识化", DS.sigBlue)
            divider
            statCell("已交付脱敏", String(model.jobs.reduce(0) { $0 + $1.doneCount }), "累计处理 \(model.jobs.reduce(0) { $0 + $1.items.reduce(0) { $0 + $1.redactedCount } }) 处敏感项", DS.sigOk)
            divider
            statCell("本地服务", "3/3", "112 ms · 本地闭环", DS.sigOk)
        }
        .background(DS.card)
        .clipShape(RoundedRectangle(cornerRadius: DS.radiusXl))
        .overlay(RoundedRectangle(cornerRadius: DS.radiusXl).strokeBorder(DS.border, lineWidth: 1))
    }
    private var divider: some View { Rectangle().fill(DS.border).frame(width: 1, height: 56) }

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
                Text("处理单个文件").font(.system(size: DS.text13, weight: .semibold)).foregroundStyle(DS.foreground)
            }
            Text("先上传一个 Word、PDF、扫描件或图片，调好配置清单后再扩展到批量。")
                .font(.system(size: DS.textSmall)).foregroundStyle(DS.mutedForeground)
            Button {
                model.page = .single
                model.resetToUpload()
            } label: {
                HStack {
                    Image(systemName: "tray.and.arrow.up").font(.system(size: 12))
                    Text("打开工作台").font(.system(size: DS.textSmall, weight: .medium))
                    Spacer()
                    Image(systemName: "arrow.right").font(.system(size: 11))
                }
                .foregroundStyle(DS.foreground)
                .padding(.horizontal, 12).frame(height: 40)
                .background(DS.surfaceControlMuted)
                .clipShape(RoundedRectangle(cornerRadius: DS.radiusLg))
                .overlay(RoundedRectangle(cornerRadius: DS.radiusLg).strokeBorder(DS.border, style: StrokeStyle(lineWidth: 1, dash: [4, 4])))
            }.buttonStyle(.plain)
            HStack(spacing: 6) {
                DSButton(title: "打开工作台", systemImage: "play.fill", variant: .primary, height: 30) { model.page = .single; model.resetToUpload() }
                DSButton(title: "看一次复核示例", variant: .outline, height: 30) { model.page = .single }
            }
            Text("识别与脱敏都在本机完成，文件不会离开这台机器。")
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
                Text("处理多个文件").font(.system(size: DS.text13, weight: .semibold)).foregroundStyle(DS.foreground)
            }
            Text("一套清单跑完整批，文档、扫描件、图片可以混在同一批里。")
                .font(.system(size: DS.textSmall)).foregroundStyle(DS.mutedForeground)
            let running = model.jobs.first(where: { $0.pendingCount > 0 })
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(running?.name ?? "创建批量任务").font(.system(size: DS.textSmall, weight: .medium)).foregroundStyle(DS.foreground)
                    Text(running != nil ? "待处理 \(running!.pendingCount) · 失败 \(running!.failedCount)" : "选择多个文件后自动排队")
                        .font(.system(size: DS.textMeta)).foregroundStyle(DS.mutedForeground)
                }
                Spacer()
                if running != nil { DSPillLabel("进行中", tone: .blue) }
            }
            .padding(10)
            .background(DS.surfaceControlMuted)
            .clipShape(RoundedRectangle(cornerRadius: DS.radiusLg))
            HStack(spacing: 6) {
                DSButton(title: "新建批量任务", systemImage: "plus", variant: .primary, height: 30) {
                    model.page = .batch
                    model.pickBatchFiles()
                }
                DSButton(title: "打开批量中心", variant: .outline, height: 30) { model.page = .batch }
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
                Text("最近记录").font(.system(size: DS.text13, weight: .semibold)).foregroundStyle(DS.foreground)
                Text("处理结果与前后对比").font(.system(size: DS.textMeta)).foregroundStyle(DS.mutedForeground)
                Spacer()
                Button("全部记录") { model.page = .history }.buttonStyle(.plain)
                    .font(.system(size: DS.text2xs)).foregroundStyle(DS.mutedForeground)
            }
            .padding(.horizontal, 14).frame(height: 44)
            Divider().overlay(DS.border)
            let items = model.jobs.flatMap { j in j.items.map { (j, $0) } }.sorted { ($0.1.finishedAt ?? 0) > ($1.1.finishedAt ?? 0) }.prefix(6)
            if items.isEmpty {
                Text("还没有处理记录").font(.system(size: DS.textSmall)).foregroundStyle(DS.mutedForeground)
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
                        DSPillLabel(pair.1.stage == .done ? "已脱敏" : pair.1.stage == .failed ? "失败" : "待处理",
                                    tone: pair.1.stage == .done ? .green : pair.1.stage == .failed ? .red : .yellow)
                        Button("打开复核") { model.page = .history }.buttonStyle(.plain)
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
                Text("本地服务").font(.system(size: DS.text13, weight: .semibold)).foregroundStyle(DS.foreground)
                Spacer()
                DSPillLabel("流程可用", tone: .green, dot: true)
            }
            .padding(.horizontal, 12).frame(height: 40)
            Divider().overlay(DS.border)
            ForEach(["Apple Vision (VNRecognizeTextRequest)", "HaS_Text_0209_0.6B", "LocateAnything-3B Visual Features"], id: \.self) { name in
                HStack(spacing: 8) {
                    Circle().fill(DS.sigOk).frame(width: 6, height: 6)
                    Text(name).font(.system(size: DS.text2xs)).foregroundStyle(DS.foreground).lineLimit(1)
                    Spacer()
                    Text("GPU").font(.system(size: 10, design: .monospaced)).foregroundStyle(DS.mutedForeground)
                }
                .padding(.horizontal, 12).frame(height: 30)
            }
            .padding(.vertical, 2)
        }
        .background(DS.card)
        .clipShape(RoundedRectangle(cornerRadius: DS.radiusXl))
        .overlay(RoundedRectangle(cornerRadius: DS.radiusXl).strokeBorder(DS.border, lineWidth: 1))
    }

    private var activePresetCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("当前配置清单").font(.system(size: DS.text13, weight: .semibold)).foregroundStyle(DS.foreground)
                Spacer()
                Button("切换 →") { model.page = .settingsPreset }.buttonStyle(.plain)
                    .font(.system(size: DS.text2xs)).foregroundStyle(DS.mutedForeground)
            }
            Text("\(model.selectedTypeIDs.count) 个文本识别项 · 2 个图像识别项")
                .font(.system(size: DS.textMeta)).foregroundStyle(DS.mutedForeground)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 62), spacing: 4)], alignment: .leading, spacing: 4) {
                ForEach(Array(model.selectedTypeIDs.sorted().prefix(8)), id: \.self) { id in
                    Text(model.typeName(id))
                        .font(.system(size: 10.5)).foregroundStyle(DS.foreground)
                        .padding(.horizontal, 6).frame(height: 20)
                        .background(DS.secondary).clipShape(RoundedRectangle(cornerRadius: DS.radiusSm))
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
            Text("队列与存储").font(.system(size: DS.text13, weight: .semibold)).foregroundStyle(DS.foreground)
            queueRow("执行队列", "\(model.jobs.filter { $0.pendingCount > 0 }.count) 个等待")
            queueRow("最近任务", "\(model.jobs.count) 个")
            queueRow("本次导出", "\(model.jobs.reduce(0) { $0 + $1.doneCount }) 个文件")
            queueRow("保留策略", "30 天")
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
            Text("修改本机密码").font(.system(size: DS.textTitle, weight: .semibold)).foregroundStyle(DS.foreground)
            Text("本地单用户模式，密码只保存在本机。").font(.system(size: DS.text2xs)).foregroundStyle(DS.mutedForeground)
            TextField("原密码（首次可留空）", text: $old)
                .textFieldStyle(.plain).padding(.horizontal, 9).frame(height: 32)
                .background(DS.surfaceControl).clipShape(RoundedRectangle(cornerRadius: DS.radiusMd))
                .overlay(RoundedRectangle(cornerRadius: DS.radiusMd).strokeBorder(DS.input, lineWidth: 1))
            SecureField("新密码（至少 6 位）", text: $new)
                .textFieldStyle(.plain).padding(.horizontal, 9).frame(height: 32)
                .background(DS.surfaceControl).clipShape(RoundedRectangle(cornerRadius: DS.radiusMd))
                .overlay(RoundedRectangle(cornerRadius: DS.radiusMd).strokeBorder(DS.input, lineWidth: 1))
            if !model.passwordStatus.isEmpty {
                Text(model.passwordStatus).font(.system(size: DS.text2xs))
                    .foregroundStyle(model.passwordStatus.contains("已") ? DS.inkGreen : DS.destructive)
            }
            HStack {
                Spacer()
                DSButton(title: "取消", variant: .outline) { dismiss() }
                DSButton(title: "保存", variant: .primary) {
                    if model.changePassword(newPassword: new, oldPassword: old) { dismiss() }
                }
            }
        }
        .padding(20)
        .frame(width: 360)
    }
}
