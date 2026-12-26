# 交接文档：macOS 原生高性能重写（Swift 重写路线）

> 写给接手此任务的 AI。本文档记录已达成一致的背景、技术路线决策、现有系统盘点、约束与验收标准。
> 文档基于 2026-12-16 的仓库主分支（`main`，`f4d1438`）。**动手前请先核验仓库当前状态，不要盲信本文档中的行号/数字。**
> 本任务拥有无限 token 预算，但**人工审查与真机验收不可省略**；任何关键决策变更请先与用户确认。

---

## 1. 背景与目标

- 项目：**DataInfra · RedactionEverything**——本地化、面向隐私合规的文档脱敏工作台（TXT / DOCX / PDF / 图片 → 文本 + OCR + 视觉检测 → NER → 人工复核 → 脱敏导出 / 批量任务 / 结构化库脱敏 / 投标模式）。
- 当前实现：Python FastAPI 后端 + React 前端 + 多个 Python 模型 sidecar，在 macOS 上通过 PyObjC 借用 Apple Vision、通过 llama.cpp/ONNX/MPS 跑本地模型（详见 §3）。
- 用户目标：**原生长在 macOS 上，发挥 Apple Silicon 的全部性能**（ANE / GPU / unified memory / 硬件编解码），去掉 Python/Node/多进程/HTTP 带来的开销。
- 范围约定：**大模型（LLM）不重写**，只负责在原生架构内接入运行（见 §4）。其余组件以原生实现为准。

## 2. 技术路线决策（已定，勿擅自推翻）

**结论：Swift 单进程原生 App + Vision / Core ML / MLX 三引擎按硬件分工 + PDF 深度编辑走 C/C++ 引擎的 Swift C-interop。**

| 层 | 选型 | 利用的硬件/系统能力 |
|---|---|---|
| UI | SwiftUI + AppKit | 原生渲染，无 WebView |
| OCR / 人脸 / 条码 / 文档检测 | Apple `Vision`（Swift 直连 `VNRecognizeTextRequest` 等，不经 PyObjC） | ANE |
| 版式 / 印章 / 签名等小视觉模型 | 转 **Core ML**（`computeUnits: .all`）；ONNX→CoreML 不兼容时兜底 ONNX Runtime C++ | ANE / GPU |
| LLM（HaS 4.0 0.6B）、LocateAnything-3B | **MLX Swift** 同进程（权重转 MLX）；GGUF 可直接走 llama.cpp 的 Swift/SPM 集成 | GPU + unified memory |
| 图像预处理 / 后处理 | Accelerate（vImage/vDSP）、Metal Compute；替代 Pillow/OpenCV 热路径 | AMX / GPU |
| PDF 渲染与预览 | PDFKit + CoreGraphics | 原生 |
| **PDF 脱敏重写（内容级清除）** | 保留成熟 C/C++ 引擎：**PDFium（BSD）或 MuPDF**，经 Swift C-interop 静态链接 | 唯一不建议纯 Swift 重写的部分 |
| DOCX / XLSX / 图片 IO | 纯 Swift（zip + XML、ImageIO）+ 系统 libz | 零第三方运行时 |
| 网络 / DB / LDAP / SFTP / 加密 | Swift 生态（如 PostgresNIO、MySQLKit、swift-crypto 等）按需保留 | CryptoKit 硬件加速 |
| 整体架构 | **单进程原生 App**，Swift Concurrency（actor）编排；**不保留 FastAPI / Node / HTTP / sidecar** | 模型常驻内存、加载一次复用 |

**三条性能铁律（实现时逐条对照）**

1. **零拷贝管线**：解码 → Vision → Core ML → Metal 全程用 `CVPixelBuffer` / IOSurface 传递，禁止任何图像格式往返（numpy/PIL/JPEG 二次编解码）。
2. **按硬件分活**：OCR/小模型压 ANE（省电、不占 GPU），LLM/大视觉模型走 GPU + unified memory，CPU 只做编排。
3. **去进程/去网络**：不做 HTTP、不做 sidecar 启动；模型权重常驻且只驻留一份（当前 macOS 方案是 3 个 venv + 5 个进程各一份）。

**明确排除的选项**

- Electron / Tauri / WebView 套壳；Go 或 C++ 写 UI（原生 UI 只有 Swift/ObjC）。
- 保留 Python 或 Node 作为“临时后端”——每多一个运行时，就多启动延迟和一份模型内存。
- 纯 Swift 重写 PDF 内容级脱敏引擎（安全关键路径，见 §5）。
- macOS 26 的 Foundation Models：可试跑低敏感辅助任务，**不进脱敏主链路**（判定必须确定性可复现）。

## 3. 现状盘点（2026-12-16）

### 3.1 代码规模

- 后端：`backend/app` 约 143 个 Python 文件 / ~4.1 万行；依赖见 `backend/requirements*.txt`（FastAPI、Pydantic、PyMuPDF、python-docx、openpyxl、Pillow、numpy、SQLAlchemy、PyJWT、ldap3、paramiko、cryptography、prometheus-client 等）。
- 前端：`frontend/src` 约 245 个 TS/TSX 文件 / ~5.4 万行；React 19 + TypeScript + Vite + Tailwind + Radix UI + TanStack Query + Zustand + axios。
- 后端路由（`backend/app/api/`）：`auth` `audit` `license` `files` `files_resumable` `redaction` `entity_types` `vision_pipeline` `model_config` `ner_backend` `presets` `bid` `jobs` `structured` `safety`，统一挂载在 `settings.API_PREFIX` 下（`backend/app/main.py:446+`）。
- 核心服务（`backend/app/services/`）：`pipeline_service`、`ocr_service`、`ocr_has_vision_service`、`vision_service` + `vision/`（框合并、坐标/信用代码/表格语义、印章颜色级联、缓存、tile 重试等）、`hybrid_ner_service`、`redaction_orchestrator` / `redactor` / `redaction/{image_redactor,text_redactor,watermark,replacement_strategy}`、`export_service`、`file_parser`、`structured_*`（库连接/掩码/交付/配置）、`bid_mode`、`batch_mode_validation`、`preset_service`、`entity_type_service`、`job_management_service` / `job_store` / `task_queue*`、`retention_service`、`sftp_import`、`model_config_service`、`runtime_profile_service`。
- 核心基础设施（`backend/app/core/`）：认证/API Key/CSRF/限流/幂等、LDAP、许可证、租户配置、审计、指标、GPU 门控与内存、病毒扫描、安全响应头等。

### 3.2 当前 macOS 运行形态（要被替换的基线）

| 服务 | 端口 | macOS 实现 | 典型 RSS |
|---|---:|---|---:|
| HaS Text NER | 8080 | Homebrew `llama-server`（Metal，`-ngl -1 -np 4 -cb -fa on -ctk q8_0 -ctv q8_0`）+ `has_4.0_0.6B.Q8_0.gguf` | ~0.9–1.1 GB |
| OCR | 8082 | `.venv-ocr`，`backend/scripts/mac_ocr_server.py`（Apple Vision，零拷贝 Quartz ImageIO，`MAC_OCR_CONCURRENCY=2`） | ~0.12 GB |
| 视觉特征 | 8090 | `.venv-vision`，`backend/scripts/mac_visual_server.py`：YOLOWorld-MPS FP16 + CLIP、Vision 人脸/二维码、PP-DocLayoutV3 ONNX 印章布局、OpenCV 骑缝章/红章、PP-LCNet 方向校正、YOLO11n 签名检测 | ~0.45–0.6 GB（+~0.2 GB ONNX） |
| FastAPI 后端 | 8000 | `.venv`（`requirements-ci.txt`），PyMuPDF 异步线程池 + P-core 并行脱敏 | ~0.2 GB |
| Vite 前端 | 3000 | Node + Vite | ~0.15 GB |

启动入口：`npm run dev`（darwin 自动分发到 `scripts/dev-mac.mjs`），停止 `npm run stop`；环境模板 `.env.mac.example`；详细说明 `docs/MACOS_APPLE_SILICON.md`。

### 3.3 现有性能基线（M1 Pro 8C/14C GPU/16GB，10 页扫描件 1240×1753，9 类 NER + official_seal + signature，冷缓存）

| 档位 | 10 页耗时 | 备注 |
|---|---:|---|
| Apple Vision + 串行 B=1 | 40.78s | 单页串行 |
| Apple Silicon Turbo（Q8_0, B=4/6, 全量残差） | 15.94s（c4 均值 9.65s → c6 均值 8.22s） | 默认，0 召回损失 |
| Apple Silicon Ultra（`HAS_VISION_SMART_RESIDUAL_GATE=true`） | 9.12s | 可选快档 |
| 6 P-core 并行 PDF 脱敏（10 页 80 框） | 0.82s | PyMuPDF 栅格化 + 马赛克 |

> 这些数字是“要显著超越”的对照基线，但整栈 wall-clock 受机器负载影响，验收时须**同机交替重复测试**。

### 3.4 本地模型资产（`backend/models/`）

- `has/has_4.0_0.6B.Q8_0.gguf`（~639 MB）、`has/has_4.0_0.6B.gguf`（~1.2 GB）
- `vision/doc_orientation/`（PP-LCNet）、`vision/pp_doclayoutv3/`（ONNX 印章布局）、`vision/signature_yolo11n.pt`（~5.5 MB）、`vision/yolov8s-worldv2.pt`（~26 MB，开放词表 22 类）
- LocateAnything-3B（MoonViT 视觉塔 + Qwen2 主干）仅在 32GB+ Mac 可选（`LOCATE_ANYTHING_DEVICE=mps`，`backend/scripts/locate_anything_server.py`）；16GB 默认走 `mac_visual_server.py`

### 3.5 现有验证资产（迁移期必须保留并扩充）

- `e2e/`：`golden_single.py`、`golden_batch.py`、`golden_export.py`、`golden_structured.py`、`golden_password.py`、`perm_matrix.py`、`smoke_routes.py`、`industry_recall.py`、`concurrent_users.py`、`longevity_scan.py`、`verify_bigjob_resume.py`、`repro_continue_review.py`、`license_panel.py`、`en_locale_scan.py` 等（说明见 `e2e/README.md`）。
- 其他文档：`README_zh.md`、`docs/PRIVACY_GUARD.md`、`docs/性能与质量白皮书.md`、`docs/操作手册.md`、`docs/UI-REDESIGN.md`。

### 3.6 许可证注意

项目根 `LICENSE` 为自定义的 **DataInfra RedactionEverything Personal Use License 1.0**（source-available，个人免费，商业部署见 README「商业部署的第三方授权」）。选择 PDF 引擎时务必先核对：**PDFium（BSD）** vs **MuPDF（AGPL）** 与项目分发方式的兼容性，并向用户确认。

## 4. 目标模块映射（Python 服务 → 原生组件）

| 现有模块 | 原生归属 | 说明 |
|---|---|---|
| 文本/OCR 管线（`ocr_service`、`ocr_has_vision_service`、`services/vision/ocr_*`） | Swift 核心 + Vision | OCR 框提取、行合并、CJK 几何、表格语义、信用代码识别等后处理逻辑需逐条翻译并回归 |
| 视觉特征（`vision_service`、`services/vision/*`） | Swift 核心 + Core ML + Vision + Metal | YOLOWorld/CLIP、PP-DocLayoutV3、方向校正、签名、印章颜色级联、框合并去重 |
| 文本 NER（`hybrid_ner_service`） | Swift 编排 + MLX Swift / llama.cpp（HaS） | LLM 不重写，只做进程内推理接入与 prompt/解析逻辑迁移 |
| 坐标合并 / 去重 / 复核数据 | Swift 核心 | `region_merger` 等 |
| 脱敏（`redaction_orchestrator`、`redactor`、`redaction/*`、`image_redactor`、`watermark`） | Swift 核心 + PDF 引擎 C-interop | 文本/图片/PDF 脱敏、替换策略、水印、导出（TXT/DOCX/PDF/批量打包） |
| 文件解析（`file_parser`）、TXT/DOCX/XLSX/PDF/IMG 导入 | Swift（PDF 渲染用 PDFKit，深编用 C 引擎） | 含 EXIF 快路径等现有优化语义 |
| 批量任务 / 队列（`job_management_service`、`job_store`、`task_queue*`、`batch_mode_validation`） | Swift 并发 + 本地持久化 | 断点续跑、进度、取消 |
| 结构化库脱敏（`structured_*`） | Swift + Swift DB 驱动 | MySQL/Postgres/SQLite 连接、掩码、交付 |
| 投标模式（`bid_mode`）、预设（`preset_service`）、实体类型（`entity_type_service`） | Swift 核心 + UI | 与现有功能等价 |
| 文件管理 / SFTP 接入 / 留存清理（`file_management_service`、`sftp_import`、`retention_service`、`file_store_db`） | Swift 核心 | 本地文件存储、安全清理 |
| 认证 / 租户 / 许可证 / 审计 / 安全（`core/*`、`api/auth|license|audit|safety`） | 按产品形态裁剪 | **开放问题，见 §6** |
| 前端工作台（单页/批量/复核/设置/结构化/历史等） | SwiftUI + AppKit | 功能与交互对齐现有 React 工作台，界面遵循“less is more” |

> 迁移期间 **Python 版是唯一 oracle（基准真值）**，不要删除、不要改动其行为；所有差异都要能在双跑对比中解释清楚。

## 5. 约束与红线

1. **脱敏是安全关键路径**：PDF/DOCX 脱敏必须真正移除底层内容（不是遮盖层），图片涂抹不可逆；任何可能“漏删一条”的改动都必须过全量 golden 回归 + 人工抽查。宁可慢，不可漏。
2. **不要纯 Swift 重写 PDF 内容级编辑引擎**；链接成熟 C/C++ 引擎（先做许可证确认）。
3. **未信任文件解析必须有隔离与模糊测试**：原生实现优先内存安全（Swift）；C/C++ 解析路径保留沙盒/子进程隔离与 fuzz 测试，不允许核心崩溃带倒整个 App。
4. **16GB 内存预算**：继承现有约束，模型按需加载、共享常驻一份，避免同时驻留超大权重造成 swap。LocateAnything-3B 在 16GB 上默认不启用。
5. **不做运行时倒退**：最终产物不得依赖 Python、Node、Docker、Homebrew 服务或本机端口；模型随 App 管理。
6. **改动纪律**：不猜测仓库现状；涉及删除/覆盖/跨仓库分发前先向用户确认；每完成一个里程碑先跑回归再推进。
7. **性能验收方法**：与 §3.3 基线同机交替重复测（数据/页数/类别保持相同），并记录 RSS 与冷启动时间。

## 6. 开放问题（接手后优先与用户确认，不要自行拍板）

1. **产品形态与账号体系**：单机原生 App 是否还需要多租户、LDAP/AD、许可证、审计、API Key 等企业能力？裁剪还是全量保留？
2. **PDF 引擎选型**：PDFium（BSD）优先，还是沿用 MuPDF（AGPL）？与项目自定义许可证的分发关系如何？
3. **多平台**：本项目现有 Windows/WSL + Linux/Docker 部署；原生重写是否只服务 macOS（核心层可复用 C/C++，但需要预留接口），还是要同步考虑其他平台？
4. **LLM 接入方式**：HaS 0.6B 是转 MLX 权重（原生最佳）还是 GGUF 走 llama.cpp 集成？LocateAnything-3B 是否进入 macOS 范围（16GB 默认关闭，32GB+ 可选）？
5. **模型转换可行性**：PP-DocLayoutV3（ONNX opset 兼容性）与 YOLOWorld/CLIP、PP-LCNet 转 Core ML 的实测；失败时的兜底（ONNX Runtime C++ 或保留 Vision 替代方案）。
6. **分发方式**：是否签名/公证/上架 App Store（沙盒约束影响私有文件访问、模型体积、子进程使用）；模型权重随包还是首次下载。
7. **交付形态**：最终是替换现有仓库的一套新目录（例如原生工程）/新分支，还是独立仓库？

## 7. 建议里程碑（可按并行度调整）

- **M0 侦察与基线锁定**：复核本文件事实；通读 `docs/MACOS_APPLE_SILICON.md`、`backend/app/services/pipeline_service.py`、`redaction_orchestrator.py`、`hybrid_ner_service.py`、`vision_service.py` 及 `backend/scripts/mac_*.py`；跑通现有 `npm run dev` 与 `e2e/` 黄金用例，记录同机基线数字，建立“Python oracle vs 原生”双跑对比脚手架。
- **M1 无模型纵切**：Swift 工程骨架（SwiftUI 壳 + 核心包 + 测试目标）；TXT/DOCX/IMG 导入 → 文本规则脱敏 → 导出 端到端跑通，逐项对齐 golden。
- **M2 原生 OCR**：Vision OCR 接入，零拷贝 `CVPixelBuffer` 管线；对齐 OCR 框输出与现有后处理语义（行合并、CJK 几何、信用代码等）。
- **M3 原生视觉特征**：小模型转 Core ML（YOLO11n 签名、PP-DocLayoutV3、PP-LCNet、YOLOWorld 按可行性），失败项兜底 ONNX Runtime C++；对齐框合并/去重/颜色级联。
- **M4 LLM 同进程**：HaS 4.0 0.6B（MLX Swift 或 llama.cpp 集成）接入 `hybrid_ner_service` 等价逻辑；LocateAnything-3B 按开放问题结论决定范围。
- **M5 PDF 脱敏与导出**：PDFKit 渲染 + C 引擎内容级重写；图片脱敏（水印/替换策略）；PDF/DOCX/批量打包导出；跑全量 `golden_*` + `perm_matrix` 等价回归。
- **M6 工作台与批量能力**：SwiftUI 工作台（单页/批量/复核/设置/结构化/历史）、任务持久化与断点续跑、SFTP/留存等外围能力。
- **M7 性能冲刺与交付**：对照 §3.3 基线做同机对比；内存/冷启动/并发调优；签名、公证、打包、首启引导；产出对比报告。

**验收口径（最低）**：M5 结束时核心链路输出与 Python 版在现有 golden 集上逐项一致或差异有合理解释；M7 结束时 10 页样例整栈耗时与 RSS 均不劣于现有“Apple Silicon Turbo/Ultra”档位且目标明显更优（作为性能指标写入报告）。

## 8. 关键文件索引

- 现有 macOS 指南：`docs/MACOS_APPLE_SILICON.md`
- 启动器：`scripts/dev-mac.mjs`、`scripts/dev.mjs`、`scripts/stop-dev.mjs`、`Makefile`
- macOS sidecar：`backend/scripts/mac_ocr_server.py`、`backend/scripts/mac_visual_server.py`、`backend/scripts/download_mac_vision_models.py`、`backend/scripts/locate_anything_server.py`
- 环境模板：`.env.mac.example`、`.env.example`
- 后端入口：`backend/app/main.py`；核心逻辑：`backend/app/services/`、`backend/app/core/`、`backend/app/api/`
- 前端入口：`frontend/src/main.tsx`、`frontend/src/router.tsx`
- 回归资产：`e2e/`（见 `e2e/README.md`）
- 模型目录：`backend/models/has/`、`backend/models/vision/`（权重不入库，按现有脚本/文档下载）

> 接手第一步建议：向用户确认 §6 开放问题（至少 1、2、3、4、5），然后从 M0 开始，并把确认结果与本文件一起更新。
