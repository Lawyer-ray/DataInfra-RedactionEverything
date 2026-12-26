# STATE — macOS 原生重写进度状态（单一事实源）

> 每次阶段推进更新本文件。日期：2026-12-16（Phase 0 进行中）

## 当前阶段：Phase 0/0.5 完成 → M1/M2/M4 已通过 golden gate → M3 待做

> 更新：2026-12-16 23:xx CST（commit c6a7a3b + 后续工作区改动）

| 阶段 | 状态 | Gate 结果 |
|---|---|---|
| Phase 0 侦察/基线/oracle 脚手架 | **完成** | BASELINE/ORACLE_SCHEMA/DECISIONS/STATE/ISSUES；oracle_dump.py/bench_baseline.py/diff_golden.py；合成语料 + 全量 golden |
| Phase 0.5 spikes（4 个并行 + 2 个主会话） | **完成** | spike1 OCR GO（CGImage 10/10 文本一致；CVPixelBuffer 4 处 1 字差异）；spike2 CoreML 混合（PP-LCNet/YOLO11n/YOLOWorld GO，DocLayoutV3 NO-GO→ORT C++）；spike3 llama.cpp GO（MLX NO-GO）；spike4 PDFium GO；spike5 骨架 = 现有 Package.swift + redactctl；spike6 对比框架 = GoldenKit + diff_golden.py |
| Phase 1 M1 无模型纵切 | **完成（TXT/DOCX/ZIP/规则/替换/导出 + Core 单测 10/10）** | TXT replay PASS、DOCX replay PASS、TXT 全栈（原生 NER）PASS、0 漏删 |
| Phase 2 M2 原生 OCR | **完成（Vision CGImage 路径，零拷贝评估记录）** | 10/10 页文本一致（vs Python sidecar）；`redactctl ocr --mode oracle` |
| Phase 3 M3 原生视觉 | **完成（MVP 覆盖）** | VisualPipeline：Core ML 方向/签名/YOLOWorld + ORT DocLayout + Vision 人脸/条码/矩形/文档分割 + 红章位打包形态学；oracle /detect 对齐（0.6402,0.7923,0.1795,0.9245 vs 0.6402,0.7925,0.1796,0.9234） |
| Phase 4 M4 LLM 同进程 NER | **完成（llama.cpp C API 静态链接）** | 16/16 实体与 oracle 完全一致（含 coref/offset）；OCR+HaS 扫描页 70/70 identity 0 漏检；2.4–2.9s/页 |
| Phase 5 M5 PDF 脱敏与导出 | **完成（MVP）** | pdf_text 内容级 golden PASS（entity_map 一致，0 泄漏）；scan raster export（mosaic）重 OCR 0 泄漏；image mosaic 导出 0 泄漏；XPC 隔离仍为加固项 |
| Phase 6 M6a | **完成**：真实前端对齐 SwiftUI（upload/preview/result/批量/历史/设置）+ 复核 + 模式/水印/指代/投标开关 | 截图对照通过 |
| Phase 6 M6b | **完成（CLI+App）**：批量任务持久化/断点续跑/取消/重试失败；CLI batch 实测 4/4 + 续跑；App BatchPageView | 4/4 done，leak 检查 clean |
| Phase 6 M6c | **接口预留**（MVP 裁剪）：结构化库脱敏/投标完整流程/预设管理/企业能力（LDAP/SFTP/许可/多租户/审计）未实现 | 记录于 FINAL_REPORT §3，不阻塞核心链路 |
| Phase 7 M7 | **完成（报告级）**：10 页热稳态 6.4–7.1s @c6、冷首轮 11–13s（Metal 编译）、footprint 1375MB、冷启动 ~3–5s；FINAL_REPORT/README/VERIFICATION 更新 | 达标项与遗留项见 FINAL_REPORT §2.4 / ISSUES #10,11,13 |

## UI（D-022）

- `native/Sources/RedactionApp/`：DesignSystem.swift（index.css 浅色 token + shadcn 组件）、ContentView.swift（248px sidebar + h48 header + upload/preview/result 三态）、AppModel.swift（完整管线 + 用户偏好 + 导出）、`native/scripts/build-app.sh`（ad-hoc 签名 .app，拷贝 pdfium/ort dylib + 许可文件）。
- 截图验证：upload（识别类型 11 个文本语义项 + 文本 67 / 图像 89 分段）、preview（16/16 实体、标记下划线、右侧面板、开始匿名化按钮）、result（黑底横幅 + 三栏对比 + 映射记录）。

## 已完成（可复现命令见 VERIFICATION.md）

- **代码**：`native/Sources/RedactionCore`（Models/ReplacementStrategy/RuleEngine/TextRedactor/Golden/TypeRegistry 106 类）、`RedactionDocIO`（纯 Swift ZIP+XML DOCX 读/脱敏/写）、`RedactionOCR`（Vision OCR 双路径 + OCRGeometry 匹配 + 去重）、`RedactionNER`（CNER llama.cpp + HaSNerPrompt + HybridNERService + OcrHasNerService）、`RedactionPDF`（PDFium render/extract/content redact）、`redactctl`（parse/golden/redact/ocr/ner/pagescan/golden-scan/rules）。
- **测试**：`cd native && swift test` → 10 tests, 0 failures。
- **golden**：`native/corpus/golden/{text_contract,text_contract_docx,scanned_10p}.oracle.json`。
- **验证结果**：`docs/native/VERIFICATION.md` §V-1..§V-6。

## 接下来（主会话/下一 lane）

1. M5 收尾：文本型 PDF 脱敏 golden（PDFium 内容级 + 残余检查）、图片脱敏（mosaic）导出、扫描 PDF 脱敏导出（mosaic 框用 regions）、导出后泄漏检查全通道。
2. M3 原生视觉：Core ML 模型打包（doc_orientation FP16 0.67ms、signature_yolo11n NMS 13ms、yoloworld 40p 640 8ms）+ ONNX Runtime C++ 接 PP-DocLayoutV3（1s），Apple Vision faces/barcodes/docseg，红章/骑缝章 Swift+Accelerate/Metal；对齐 `vision_service` 输出与 golden。
3. M6a SwiftUI App 壳（打开文件→实体复核→导出→历史），M7 打包 .app/性能。
4. Reviewer subagent 审查每个阶段 gate。

## 已知风险（见 ISSUES.md）

- 渲染引擎差异：PDFium 渲染 + Vision OCR 在印章压字行产生 1 字差异（17 行/10 页）→ identity 不受影响（70/70）；若需 100% 文本一致统一渲染引擎。
- PP-DocLayoutV3 仅 ORT 路径（Core ML NO-GO）；YOLOWorld prompt 烘焙 40 个固定。
- XPC helper 隔离（PDFium）未实现（M5+加固）。
- `.app` 未建（M6/M7）。
- `redactctl` debug 构建性能数字（M7 用 release 复测）。

## 已完成（可复现）

- 分支 `feat/macos-native-rewrite`（基于 main f4d1438）；`.gitignore` 已加 native 构建产物规则。
- `docs/native/BASELINE.md`：机器环境 + 5 服务实测 footprint + 合成语料 + 基线数字。
- `docs/native/ORACLE_SCHEMA.md`：oracle-v1 共享 golden 格式 + diff 规则。
- `docs/native/DECISIONS.md` D-001..D-015。
- `native/corpus/`：确定性语料（scan_10p.pdf / image / txt / docx / manifest）。
- `native/oracle/bench_baseline.py`、`oracle_dump.py`、`diff_golden.py`。
- 基线：10 页扫描件 vision（并发6）3.64s（热缓存）；export 0.56s；footprint llama 1079MB / ocr 89MB / visual 4186MB / uvicorn 511MB / vite 123MB。
- oracle golden 已出：`native/corpus/golden/text_contract.oracle.json`（16 实体，导出泄漏 0）。

## 当前状态（2026-12-17 收尾）

全部 MVP phase 完成；M6c 企业能力接口预留；reviewer 发现的 P0/P1 已修。
- 构建：`bash native/scripts/build-app.sh` → `native/build/RedactionEverything.app`
- 测试：`cd native && swift test` → 10/10
- 性能：10 页热稳态 6.0–7.1s @c6；footprint 1375 MB；冷窗口 ~1.5–3s
- 详见 `FINAL_REPORT.md`、`VERIFICATION.md`、`ISSUES.md`。
