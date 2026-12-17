# ISSUES — 风险与问题登记（最新 2026-12-17）

| # | 状态 | 严重度 | 描述 | 处置 |
|---|---|---|---|---|
| 1 | closed | 高 | 旧文档内存基线 1.64GB 与实测 footprint 5.35GB 不符 | D-009 已用 footprint 口径；原生实测 1375MB |
| 2 | open | 中 | Python oracle 无确定性身份号码规则 | 原生 RuleEngine 超集（D-010） |
| 3 | closed | 中 | mac_visual 4.19GB | 原生视觉管线单进程 ~1.4GB |
| 4 | open | 低 | PDFium `FPDFText_SetText` CJK 字体限制（mask 字形/字体子集） | spike4 验证通过（Hiragino）；跟进：字体子集/元数据清理 |
| 5 | closed | 中 | MLX Swift vs llama.cpp | D-003 选 llama.cpp（spike3 GO） |
| 6 | closed | 中 | Core ML 转换可行性 | spike2：PP-LCNet/YOLO11n/YOLOWorld GO，DocLayout NO-GO→ORT |
| 7 | closed | 低 | backend/uploads 真实文件不外用 | 合成语料（D-013） |
| 8 | closed | 低 | Swift 偏移单位 | D-012 UTF-16 |
| 9 | open | 低 | 同机其它项目负载（load 3–6）影响 benchmark | 交替复测记录；M7 报告写入 |
| 10 | open | 中 | **冷启动首轮 10 页 11–13s > 9.12s 硬门**（Metal kernel 首次编译 ~4–6s） | 热稳态 6.4–7.1s 达标；优化方向：Metal 预热/warmup 一次后测量 or kernel 缓存；记录为已知 |
| 11 | open | 中 | **XPC helper 隔离未实现**（PDFium/llama.cpp 进程内 + 全局 API 锁） | 已修并发崩溃（PDFium 单次初始化+锁；llama 单上下文批处理）；XPC 列为 M5 加固待办 |
| 12 | open | 中 | **渲染引擎差异**：PDFium vs PyMuPDF → 印章压字行 1 字 OCR 漂移（17 行/10 页，非 identity） | 已分类 engine-difference；identity 70/70；若需 100% 文本一致统一渲染引擎 |
| 13 | open | 中 | **视觉 /detect 性能**：原生 warm 0.88s，DocLayout ORT 1.07s/页为主；oracle 0.73–1.0s | 并发页下 1.1–1.4s；M7 可选：pruned ONNX / HF PyTorch→CoreML / 预生成（见 spike2） |
| 14 | open | 中 | 批量 runner cancel 在 App 内未传 runner 实例（CLI 用 job.cancelled）；`batchRunning` 单任务 | App 取消需持有 runner；CLI cancel 可用；列为 M6b 待办 |
| 15 | open | 低 | YOLOWorld 固定 40 prompt 烘焙，不支持运行时自定义标签（spike2 条件 GO） | 保留接口；需 CLIP text encoder 转换或 ORT 路径；M6c |
| 16 | open | 低 | 签名模型在合成语料 0 检出（真实签署件需验证） | spike2 条件；真实样例验证待办 |
| 17 | open | 低 | 结构化库脱敏/投标完整流程/预设管理/企业能力（LDAP/多租户/许可证/SFTP/审计导出）未实现 | 按 D-006 MVP 裁剪，接口预留；M6c |
| 18 | open | 低 | `.app` 未公证（本地 ad-hoc 签名） | native/README.md 公证步骤 |
| 19 | open | 低 | 并发 >6（如 8）时 llama 池/PDFium 会挂起（nParallel 超配） | 默认 c=6；bench 显式限制；App 单文件并发 1 |
| 20 | closed | 中 | llama_backend_free 在静态析构时 abort（ggml_metal_device_free 双重释放） | CNER 不再调用 backend_free / 确定性 shutdown |
| 21 | closed | 中 | PDFium 并发 FPDF_InitLibraryWithConfig 崩溃 | 进程级单次 init + 递归 API 锁 |
| 22 | open | 低 | `redactctl` CLI 未暴露 `--n-parallel` 等细调；调试输出（ggml_metal 日志）较多 | 可加 log level 静默 |
| 23 | open | 中 | 扫描 10 页全量 App 流程 footprint 2.28–2.36GB（> 1.5GB 目标；单页/文本 213MB；bench 页流水 1375MB） | 视觉/ORT/llama 池常驻同时多页缓冲；M7 后续优化（释放 ORT session、懒加载 vis、流式 OCR） |
| 24 | closed | 低 | 水印/投标模式仅 UI 配置预留 | 已实现：Watermark（图像/PDF 文本层/扫描栅格）+ BidMode（封面/监督评价卡删除 + 律所豁免）；CLI batch --watermark/--bid-keep |
| 25 | open | 低 | **结构化库表**：支持 CSV/JSONL/SQLite；XLSX 与 MySQL/PostgreSQL 连接未实现 | M6c 后续 |
