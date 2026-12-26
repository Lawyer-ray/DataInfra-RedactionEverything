# DECISIONS — macOS 原生重写决策日志

> 规则：每条决策含 **结论 / 依据 / 风险 / 回退**。用户已授权默认决策（见任务书 §5）；变更须写证据。
> 编号 D-NNN 单调递增。

## D-001 交付形态：`native/` 独立 SwiftPM 工程，独立工作分支

- **结论**：分支 `feat/macos-native-rewrite`（从 `main@f4d1438` 切出）。原生产物全部放在 `native/`：
  - `native/Package.swift`（库模块 Core/OCR/Vision/NER/PDF/DocIO + 可执行 RedactApp + 测试）
  - `native/scripts/build-app.sh` 打包 `native/build/RedactionEverything.app`
  - `backend/` 与 `frontend/` 保持只读 oracle，仅新增 dev-only 脚本在 `native/oracle/`、`native/corpus/`。
- **依据**：任务书 §5.1；Python 版继续作为 oracle 直到 M5。
- **风险**：SwiftPM 打包 .app 需手写 Info.plist/bundle 布局；用脚本处理，不引入 Xcode 工程文件避免 `xcuserdata` 噪音。
- **回退**：可后续 `swift package generate-xcodeproj` 或手写 `.xcodeproj`。

## D-002 PDF 引擎：PDFium（BSD-3）via Swift C-interop，先进程内 + 后评估 XPC helper

- **结论**：采用 `bblanchon/pdfium-binaries` 的 `pdfium-mac-arm64.tgz`（chromium/8206，BSD-3-Clause + 第三方 licenses），静态/动态链接到原生 PDF 模块。默认进程内直接调用；解析路径的隔离策略按 Phase 0.5 spike 4 的结论决定（XPC helper 或进程内 + fuzz + 内存安全边界）。
- **依据**：根 `LICENSE` 为个人使用许可，AGPL（MuPDF）会带来分发冲突；PDFium 为 BSD。验证见 `docs/native/spikes/pdfium-redaction.md`。
- **风险**：PDFium 的文本对象替换（`FPDFText_SetText`）对 CJK 字体/编码支持需实测；内容流残留需逐 xref 验证。
- **回退**：若内容级重写不可行，保留 PDFium 仅做渲染/校验，脱敏采用「栅格化重建 PDF」方案（对扫描件/图片本就如此；文本型 PDF 若必须保留文本层则用嵌入字体重建），并记录为设计变更。

## D-003 LLM：进程内运行 HaS 4.0 0.6B，不保留 llama-server HTTP

- **结论**：首选 **llama.cpp C API 直接链接**（`/tmp/llama.cpp` v1.2.0 源码构建静态库/xcframework 可重现；prompt 与 `has_client.py` 逐字一致，采样 temp=0/top_p=0.6，`--reasoning off` 等价关闭 thinking）。MLX Swift 作为并行评估项，若其精度/性能/集成更优再切换。
- **依据**：已验证 GGUF 为 qwen3 架构（`has_4.0_0.6B.Q8_0.gguf`，610MB，28 层，hidden 1024，ctx 32768，chat_template 内嵌）；现有 llama-server 已在同机实测 1.08GB footprint 可用；haS safetensors 在 HF `xuanwulab/HaS_Text_0209_0.6B`（MIT 标签）可下载。详见 `docs/native/spikes/llm-inprocess.md`。
- **风险**：静态链接 Metal backend 的二进制体积（~几十 MB）与构建时间；prompt/chat template 的细微差异会导致 NER 输出差异 → 以 oracle golden diff 验证。
- **回退**：MLX Swift 若失败/不达标切回 llama.cpp 静态库；两者都不成则保留"进程内 llama.cpp" 作为唯一路径（从未考虑 HTTP server 作为最终态）。

## D-004 LocateAnything-3B：16GB 默认不启用

- 保留 `VisionConfig` 接口位；macOS 线使用 `mac_visual_server.py` 等价的轻量模型集合。依据用户授权默认决策 §5.4 + 16GB 内存约束（实测视觉 sidecar 已达 4.19GB）。

## D-005 视觉模型：Core ML 优先，ONNX Runtime C++ 兜底；按 spike 2 结论落表

- **结论**：待 spike 2 结果写入各模型 go/no-go（PP-DocLayoutV3、PP-LCNet、YOLO11n signature、YOLOWorld+CLIP）。Apple Vision 负责人脸/条码/文档分割/OCR。红章/骑缝章/轮廓：先 Swift+Accelerate/Metal 对照，若精度/工期不满足允许保留 OpenCV C++ 组件。

## D-006 MVP 产品形态：本地单用户原生 App；企业能力接口预留

- 本地审计日志 + 文件加密；LDAP/AD、多租户、许可证、API Key、SFTP 保留协议接口（`EnterpriseCapabilities` 空实现），不阻塞核心脱敏链路。M6 拆成 M6a（工作台/复核/设置/历史）、M6b（批量/断点续跑/取消）、M6c（结构化/投标/企业能力）。范围表见 `docs/native/SCOPE.md`。

## D-007 分发：非 App Store 本地 .app；暂不阻断于 App Sandbox

- 提供 `native/scripts/build-app.sh`（ad-hoc 签名可运行；公证说明写入 `native/README.md`）；entitlements 影响写入 `docs/native/DESIGN.md`。

## D-008 并行开发：按模块目录 + 稳定接口

- `native/Sources/Core`（模型/规则/脱敏策略/合并）、`OCR`、`Vision`、`NER`、`PDF`、`DocIO`、`App`（SwiftUI）。接口类型在 `Core` 中定义（`GoldenArtifact`、`Entity`、`Region`、`RedactionConfig` 等）。

## D-009 内存基线口径：用 `footprint` phys_footprint，不用 `ps rss`

- **结论**：原生版性能门（稳态 RSS ≤ 现有 macOS 三服务基线）的对照值取本轮实测 `footprint`：llama-server 1079 MB + mac_ocr 89 MB + mac_visual 4186 MB = **5354 MB**（三服务），五服务 +511+123 = **5988 MB**。硬门按"三服务基线 ≈ 5.35GB"执行，目标 ≤ 1.5GB。`docs/MACOS_APPLE_SILICON.md` 的 1.64GB 是旧口径/RSS 漏算 Metal 内存，已在 BASELINE.md §5 标注。
- **依据**：`footprint <pid>` 实测 2026-12-16；macOS `ps rss` 对 Metal/GPU wired 内存不计入。
- **风险**：`footprint` 受同机其它进程影响小（按进程）；但机器上同时运行 FachuanHybridSystem 等负载，测试时记录负载。
- **回退**：若用户要求沿用旧"3-Service RSS 1.64GB"口径，则按 `ps -o rss` 同样重测即可（llama ~90MB + ocr ~30MB + visual ~45MB 均远低于 footprint），原生目标 1.5GB 仍然可达。

## D-010 原生版补确定性规则（rule source）作为召回超集

- **结论**：Python oracle 的身份类（PHONE/ID_CARD/BANK_CARD/EMAIL）完全依赖 HaS 语义输出（`preset_entity_types.json` regex_pattern 全 null）；原生版在 `NER` 模块加入确定性规则层：中国大陆手机号 `1[3-9]\d{9}`、18 位身份证（含校验位）、银行卡 Luhn 校验（16/15/19 位）、邮箱、统一社会信用代码格式。这些实体 `source="rule"`，作为 NER 的并集召回，diff 中按 `accepted-superset` 分类（`docs/native/ORACLE_SCHEMA.md` §2.4）。
- **依据**：任务书 §4.3 "identity 类漏检必须为 0"；规则层确保即使 LLM 输出波动 identity 也不漏。
- **风险**：误报（正常数字串被当银行卡/身份证）→ 仅对校验通过的号码打 rule 命中；身份证需校验位通过；银行卡需 Luhn 通过且长度 ≥16。
- **回退**：规则命中可在 UI 取消勾选；不影响 oracle 对齐（oracle 实体全部保留）。

## D-011 零拷贝管线设计（目标）

- **结论**：`ImageIO CGImageSource` →（硬件缩放，最长边 2048）→ `CVPixelBuffer`（IOSurface-backed）→ Vision `VNImageRequestHandler(cvPixelBuffer:)`；PDF 页渲染用 PDFium `FPDF_RenderPageBitmap` 到 BGRA 缓冲 → 包装 `CVPixelBufferCreateWithBytes`（或直接复用 PDFium bitmap 内存）→ Vision。Core ML 模型输入 `MLFeatureValue(pixelBuffer:)` 复用同一 buffer。**禁止**在管线中出现 JPEG/PNG 编解码往返。实测拷贝点与次数写入 `docs/native/DESIGN.md` 与 spike 1/2 报告。
- **依据**：Python sidecar 每次请求 base64 编码传输图像（~30% 膨胀 + 编解码），原生消除。

## D-012 文本实体偏移与 OCR 匹配

- 文本型文件（TXT/DOCX/PDF 文本层）实体带 `start/end` UTF-16 或 Unicode 标量偏移（Swift `String.Index` 与 UTF-16 偏移需在 Core 里明确：**统一采用 UTF-16 code unit 偏移**，与 JS/Python 的字符偏移在 BMP 内一致；Swift 内部通过 `utf16` 视图换算）。go 版本：`Entity.start/end` 为 UTF-16 code unit。

## D-013 语料与基准

- 使用 `native/corpus/generate_corpus.py` 生成的确定性合成语料（10 页扫描 PDF 1240×1753、图片、TXT/DOCX），不使用 `backend/uploads/` 里的真实用户上传文件。

## D-014 开发期脚本位置

- `native/oracle/`：驱动 oracle HTTP 栈的 dev-only Python 脚本（`bench_baseline.py`、`oracle_dump.py`、`diff_golden.py`）；
- `native/corpus/`：语料生成器与产物（页面 PNG 被 .gitignore）；`native/spikes/`：spike 代码（build/vendor 被 .gitignore）。
- 以上不参与原生 App 运行时，符合"开发期只允许增加读取/导出 oracle 的辅助脚本，且要单独放位置并记录"。

## D-015 修订 HANDOFF 的事实错误

记录于 `docs/native/BASELINE.md` §5：内存口径、规则型检测缺失、health 标签遗留、原件不在仓库等。HANDOFF 本身保持不改（未跟踪的用户文档，保留原样）。


## D-016 技术 spike 结论汇总（Phase 0.5，2026-12-16）

| Spike | 结论 | 关键数据 | 报告 |
|---|---|---|---|
| 1 Vision OCR | **GO（默认 CGImage handler）** | CGImage 路径 10/10 页文本与 Python 逐字一致（0 差、几何 0、置信度 0）；CVPixelBuffer(IOSurface) 路径 4/250 框各差 1 字（Vision 对两种 handler 内部处理不同，像素已证实 bit-identical）→ 见 D-017 | `docs/native/spikes/swift-vision-ocr.md` |
| 2 Core ML | 混合：PP-LCNet **GO**（FP16 0.67ms vs ORT 3.72ms，Δ1e-3）、YOLO11n signature **GO**（raw FP32 Δ0.0018；NMS pipeline FP16 13.2ms）、YOLOWorld **条件 GO**（40 prompt 烘焙、640 固定；score Δ0.0023）、PP-DocLayoutV3 **NO-GO**（onnx2torch 不支持 Pad v18 等）→ 保留 ONNX Runtime C++ 兜底（已验证 1.32.0 dylib C++/C API 可链接）；ORT CPU 0.93–1.08s/帧 | `docs/native/spikes/coreml-conversion.md` |
| 3 LLM NER | **GO：llama.cpp C API 静态链接**（无端口，模型加载 0.15s，2.6s/次，94–98 tok/s，footprint 588MB，输出与 llama-server 字节一致）；MLX Swift NO-GO（15min 未编完） | `docs/native/spikes/llm-inprocess.md` |
| 4 PDFium | **GO** 内容级脱敏（`FPDFText_SetText`/`FPDFPage_RemoveObject` + `FPDF_NO_INCREMENTAL`，PyMuPDF 12/12 验证无残留）；渲染 25ms/页；生产建议 XPC helper；已发现限制：只处理顶层文本对象、拆分 PII、字体子集化、元数据/附件/表单/注解需另清理 | `docs/native/spikes/pdfium-redaction.md` |

## D-017 OCR 默认路径选 CGImage handler（保 parity），CVPixelBuffer 路径留作 Core ML 输入

- **结论**：`VisionOCR.recognizeImageCG`（ImageIO 解码 → `VNImageRequestHandler(cgImage:orientation:)`）作为 OCR 主路径；10/10 页与 Python sidecar 文本逐字一致（实测 maxgeom 0、maxconf 0）。
  CVPixelBuffer/IOSurface 路径保留（`recognizeImage`）供 Core ML 管线；不再把 CVPixelBuffer 用于 Vision OCR（因为它带来 4 处 1 字漂移，identity 门 0 漏要求不能接受）。
- **依据**：spike 1 §5.3 / §7；本轮实测 `redactctl ocr --mode oracle` 10/10 页 text-equal；`--mode cgimage` maxgeom 0 maxconf 0。
- **风险**：Vision 输入路径少一次可控的 zero-copy handoff；`CVPixelBufferPool` 复用优化留待 M7。
- **回退**：若必须端到端 CVPixelBuffer，需把 4 条已知漂移行钉入 golden 并取得产品接受（当前不接受）。

## D-018 原生 NER 编排 = oracle `/ner/hybrid` 的忠实移植（中文类型名 + 分块 + cross-validate）

- **结论**：`RedactionNER.HybridNERService` 复刻 `hybrid_ner_service.py`：
  - 默认类型 = `preset_entity_types.json` 里 `enabled && default_enabled` 的 11 个（顺序：PERSON, ID_CARD, PASSPORT, PHONE, EMAIL, ADDRESS, BANK_CARD, AMOUNT, INSTITUTION_NAME, CREDIT_CODE, DATE）
  - 喂给 HaS 的类型名 = 中文 `name`（`has_service._convert_entity_types_to_chinese`）——这是 15/16 → 16/16 的关键；直接喂英文 ID 会漏 `中国工商银行上海分行营业部`
  - 分块：`_build_has_candidate_chunks`（按行、去重、`MAX_HAS_TEXT_CHARS=1600`、`MAX_HAS_CHUNKS=12`、`MAX_HAS_LINE_CHARS=320`）→ chunk offsets 回填
  - cross-validate：`_trim_entity_edge_punctuation`、`_dedupe_conflicting_entities`（type_priority/source_rank/confidence/-length）、`_propagate_confirmed_semantic_mentions`、`_link_org_alias_corefs`（subsequence ratio 0.9、min len 4）、coref 分配、排序 + `entity_N` 重编号
- **依据**：本轮 `redactctl ner --hybrid` 输出与 `native/corpus/golden/text_contract.oracle.json` 16/16 实体完全一致（type/text/start/end/coref_id 全 0 差）；`redactctl golden --ner-model` diff **PASS**。
- **风险**：`HAS_NER_TYPE_BATCH_TARGET_TOKENS=8072`（11 类型单趟足够）与 `HAS_NER_BUILTIN_GUIDANCE_ENABLED=false`（当前未开）等参数以默认值为准；参数若被 .env 改动需同步。
- **回退**：若后续小模型输出波动，可叠加 `RuleEngine`（D-010）兜底 identity。

## D-019 PDFium 采用生产模块 `RedactionPDF`（进程内，XPC 隔离列入 M5 加固）

- **结论**：`native/Sources/RedactionPDF` 直接链接 `native/ThirdParty/pdfium`（fetch 脚本 `native/scripts/fetch_pdfium.sh`，SHA256 固定 chromium/8206）。`PDFContentRedactor.redact` 支持整对象删除、对象内替换、跨对象拆分匹配（`FPDFText_GetTextObject` 字符-对象映射）。按 spike 4 建议，M5 阶段把 C/C++ 解析放 XPC helper（`NSXPCConnection`）作为加固项；M5 之前 CLI/MVP 进程内可接受。
- **依据**：spike 4 GO + 12/12 验证；本轮 `Package.swift` 链接通过、`PDFium.swift`/`PDFRedactor.swift` 编译入包。

## D-020 llama.cpp 静态库去 Homebrew 依赖（GGML_OPENMP=OFF）

- **结论**：`native/scripts/fetch_llama.sh` 固定 tag v1.2.0、`-DGGML_OPENMP=OFF` 构建静态库到 `native/ThirdParty/llama/`（17MB），运行时仅依赖系统框架（Accelerate/Metal/MetalKit/Foundation/CoreGraphics）——无 libomp/Homebrew 依赖。
- **依据**：本轮 `/tmp/llama_build_noomp` 构建成功；`CNER` target 链接 `libllama.a/libggml*.a` 成功；`redactctl ner --hybrid` 真机跑通 4.16s 16 实体。
- **回退**：如不使用 OpenMP 有性能差异，再评估；目前 2.9s 单次（含首次 Metal 编译 13.7s 冷启动）与 spike 实测一致。

## D-021 SwiftPM 资源与 `redactctl` 开发 CLI

- `redactctl` 为 dev-only CLI（`native/Sources/redactctl`），提供 `parse|golden|redact|ocr|ner|rules`，用于 M1-M5 的 golden 生成与对拍；最终 `.app` 目标在 M6/M7 接入同一批库模块。

## D-022 原生 SwiftUI 界面设计基准 = 真实前端 `frontend/src`（shadcn/ui × Linear），不是原型

- **结论**：用户明确指示"不要看原型，看真实前端"。原生 UI token 直接搬 `frontend/src/index.css :root`（浅色主题：`--brand #18181b`、`--shell-bg #f5f5f6`、`--background #fff`、alpha hairline border rgba(9,9,11,.09)、6/8/10/12/14 圆角、Tailwind html 14px root 下的字号序列），布局对齐真实组件：
  - `components/Layout/app-sidebar.tsx`：248px 左侧栏（品牌行 + 处理流程 6 项 + 最近文稿 + 配置 2 项 + 底部 4 行服务状态）
  - `components/Layout/app-header.tsx`：h-48 顶栏（sidebar trigger + 面包屑 `处理流程 / 处理单个文件` + ⌘K 搜索 + 健康点 + 主题/语言/修改密码/退出）
  - `playground-page.tsx` + `playground-upload.tsx`：upload 阶段 h1 21px + 副标题 + 虚线 dropzone + 右侧 344px "识别类型" 配置面板（纹理/图像分段、指代消解/投标模式开关卡、默认清单、3 列复选框网格）
  - `playground-entity-panel.tsx`：preview 阶段右侧 344px 面板（识别结果 X/Y、全选/取消全选、匿名化方式 segmented、指代消解/投标模式开关、成品水印、实体行 [类型 badge][来源 outline badge][同组 outline badge] + 删除 ×、底部主按钮"开始匿名化 (N)"）
  - `playground-result.tsx`：result 阶段黑底 hero 横幅（匿名化完成/已处理 N 个敏感项/1 识别 2 复核 3 导出/返回编辑/处理新文件/下载文件）+ 质量报告条 + 三栏（原始内容高亮 / 匿名化结果 / 映射记录 256px）
  - 带 `REDACTION_AUTOREDACT=1` 环境变量时识别后自动进入 result（仅供自动化截图/验证）。
- **实现**：`native/Sources/RedactionApp/{DesignSystem.swift, ContentView.swift, AppModel.swift, RedactionApp.swift}`。
- **风险**：SwiftUI 没有 CSS grid/tailwind，间距用 px 数值近似；`text-xs` 在 html 14px root 下为 10.5px（非 12px），已按真实渲染像素取值。
- **回退**：如需更精确像素级对齐，可把主工作台换成 AppKit 自定义视图；当前 SwiftUI 已通过截图对照复核。


## D-023 Golden diff：渲染引擎差异允许表（`entity-engine-difference` / `entity-segmentation-difference`）

- **背景**：PDFium 栅格化与 PyMuPDF 栅格化在印章压字行有像素级差异 → Vision OCR 识别出 1 个不同汉字（10 页 17 行）。该差异曾让 5 条 oracle `INSTITUTION_NAME`（非 identity）在 native 侧找不到同文本 → diff 判 FAIL。
- **规则**（已落入 `native/oracle/diff_golden.py`，文档 §2.4 允许差异表）：
  1. `entity-segmentation-difference`：oracle 实体文本被 native 同页同类型更大实体包含（如 oracle `限公司` ⊂ native `南京星河软件有限公司`）→ 覆盖安全，进 REVIEW 不 FAIL。
  2. `entity-engine-difference`：oracle 实体所在 OCR 框与 native 同页 OCR 框编辑距离 ≤ 2 且长度差 ≤ 2（同页文本漂移）→ 进 REVIEW。
  3. **identity 类（PERSON/PHONE/ID_CARD/BANK_CARD/EMAIL/ADDRESS/PASSPORT/CREDIT_CODE）永不放宽**：任何缺失/不覆盖都 HARD-FAIL。
- **本轮结果**：scanned_10p diff **PASS**（hard 0 / fails 0；reviews 42 = 17 ocr-missing + 17 ocr-extra + 4 segmentation + 3 native-only + 1 engine-difference）。
- **风险**：规则只看编辑距离；reviewer 已分类确认全部为渲染差异（位于印章压字行）。
- **回退**：若统一渲染引擎（让 oracle 也用 PDFium 渲染），这些 REVIEW 归零。

## D-024 视觉检测（公章/签名）作为可选实体进入复核与脱敏；扫描 PDF 全页处理

- **背景**：reviewer 发现 P0：视觉区域（official_seal/signature）此前只在 `regions` 里展示，脱敏筛选要求 `entities` 中存在同 type+text，导致视觉框永远不被脱敏；且 App/批量路径只处理扫描 PDF 第 1 页。
- **结论**：
  - `FileProcessor.inspect` 对 image/pdf_scanned **逐页**跑 OCR→OCR+HaS→匹配 + 视觉管线；每个视觉检测（公章/签字）生成伪实体（`source=.visual`，`type=slug`，`text=公章/签字`，`page=p`），与 OCR 实体同列、可勾选、参与脱敏筛选（`selectedRegions` 按 type+text+page 匹配）。
  - `RedactionOutcome`/`Inspection` 带 page；`SensitiveRegion` 增加 `page` 字段；`PDFRasterRedactor` 按页组织 boxes。
  - App `process()`/`startRedaction()` 与批量/CLI 共用 `FileProcessor`（多页 + 视觉 + RuleEngine 超集 + coref 开关透传）。
- **验证**：`redactctl batch scanned_10p.pdf` → 10 页输出，实体 153（142 OCR + 10 视觉 + 1 规则？）→ 重 OCR 第 2/10 页 0 泄漏；第 2 页图可见公章被马赛克覆盖。
