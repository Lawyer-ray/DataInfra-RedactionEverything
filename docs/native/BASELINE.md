# BASELINE — macOS 原生重写基线（Phase 0 实测）

> 采集时间：2026-12-16 ~21:45–22:05 CST（本机）。所有数字为本轮实测；与旧 docs 不一致处在 §5 标注。

## 1. 机器与环境

| 项 | 值 |
|---|---|
| 机型 | MacBook Pro (Apple M1 Pro) |
| CPU | 8 核（6 Performance + 2 Efficiency） |
| GPU | 14-core (M1 Pro) |
| 内存 | 16 GB unified |
| macOS | 26.7.3 (25G342) |
| Xcode | 27.2 (27B52) |
| Swift | 6.4.2 (swiftlang-6.4.2.1.9, target arm64-apple-macosx26.0) |
| 仓库 | `main` @ `f4d1438`（工作分支 `feat/macos-native-rewrite`） |
| 网络 | github/huggingface/pypi 均可达（GitHub REST API 匿名额度耗尽，可用 raw/releases HTML） |

## 2. 现有 Python macOS 栈（oracle，实测运行中）

5 服务都已在线（`GET http://127.0.0.1:8000/health/services` → `all_online: true`）：

| 服务 | 端口 | PID | 进程 | `footprint` phys_footprint |
|---|---:|---:|---|---:|
| HaS NER (`llama-server`) | 8080 | 29664 | `/opt/homebrew/bin/llama-server -m ...Q8_0.gguf -ngl -1 -c 8192 -np 4 -cb -fa on -ctk q8_0 -ctv q8_0 -t 6 --reasoning off` | **1079 MB** |
| OCR (`mac_ocr_server.py`) | 8082 | 29918 | `.venv-ocr` Apple Vision (`VNRecognizeTextRequest`, PyObjC) | **89 MB** |
| Visual (`mac_visual_server.py`) | 8090 | 29752 | `.venv-vision` YOLOWorld-MPS FP16 + CLIP + Vision + PP-DocLayoutV3 ONNX + OpenCV + PP-LCNet + YOLO11n | **4186 MB**（进程峰值 footprint；见 §5） |
| FastAPI 后端 | 8000 | 29927 | `.venv` uvicorn `app.main:app` | **511 MB** |
| Vite 前端 | 3000 | 30136 | node vite | **123 MB** |

**o 三服务合计（llama + ocr + visual）：≈ 5.35 GB footprint**
**o 五服务合计：≈ 5.99 GB footprint**（同机还有 FachuanHybridSystem 等其它项目进程占 ~1.3GB，16GB 机器内存吃紧、swap 活跃）

> 旧文档 `docs/MACOS_APPLE_SILICON.md` 的 "3-Service RSS ~1.64 GB" 与实测严重不符（实测 phys_footprint 5.35GB）。RSS/`ps rss` 在 macOS 对 Metal 内存不计入，导致旧口径偏差；本文件统一改用 `footprint <pid>` 的 `phys_footprint`（包含 GPU wired/compressed）。

## 3. 合成语料（`native/corpus/`，确定性生成）

`native/corpus/generate_corpus.py`（用 oracle `.venv` 里的 PyMuPDF/Pillow 生成，dev-only）：

| 文件 | 说明 |
|---|---|
| `scanned_10p.pdf` | 10 页扫描 PDF（每页 1240×1753 图像，无文本层；转存 595×842pt 页面） |
| `scanned_10p_pages/pXX.png` | 逐页 PNG（1240×1753） |
| `image_contract.png` / `.jpg` | 单页图片（含 PII、红章、签名） |
| `text_contract.txt` | 取自 `e2e/corpus/legal/contract_01.txt`（含姓名/电话/身份证/银行卡/邮箱/地址/机构） |
| `text_contract.docx` | 同文本 DOCX |
| `corpus_manifest.json` | 每页 identity 类真值文本（PERSON/PHONE/ID_CARD/BANK_CARD/EMAIL/ADDRESS/INSTITUTION_NAME） |

每页固定 PII：姓名、手机号、身份证号（18位）、银行卡号（19位）、邮箱、地址、机构名、统一社会信用代码（91310115MA1H7X8K2P）、合同编号；页面右下有红色圆形公章、左下有手写签名笔画。

## 4. 同机基线测量（`native/oracle/bench_baseline.py`）

命令：`.venv/bin/python native/oracle/bench_baseline.py --concurrency 6`
结果文件：`native/oracle/baseline_result.json`、`native/oracle/oracle_vision_10p.json`（146 个 box，含逐 box 类型/坐标/来源）

**热缓存（进程内 OCR/NER/视觉缓存已热）**：

| 阶段 | 实测 |
|---|---:|
| 上传 + parse（`/parse` 10 页扫描件，识别为 `pdf_scanned`） | 8 ms |
| 10 页 vision（`POST /redaction/{id}/vision?page=N&force=true`，并发 6） | **3.644 s wall** |
| └ 后端上报 `duration_ms.ocr_has`（含 PDF 渲染 + OCR + HaS NER + 匹配） | mean 507.6 ms / max 870 ms |
| └ 后端上报 `duration_ms.visual_features`（视觉 sidecar） | mean 1675.9 ms / max 2320 ms |
| └ 后端上报 `duration_ms.pdf_render_ms`（PyMuPDF 渲染页图） | mean 268.6 ms / max 477 ms |
| 10 页扫描件脱敏导出（mosaic/75，146 boxes 传给 execute） | **0.559 s wall** |
| 每页 box 数 / 类型 | 14–15/页：PERSON 10, PHONE 10, ID_CARD 10, BANK_CARD 10, EMAIL 10, ADDRESS 10, CREDIT_CODE 10, INSTITUTION_NAME 36, DATE 20, AMOUNT 10, official_seal 10 |
| box 来源 | ocr_has 136 + visual_features 10 |

**单页冷（force 重跑、无缓存）**：首跑 page1 5.22s（ocr_has 5.19s 含 HaS 首次请求冷启动）；随后逐页串行每页 3.6–3.9s（ocr_has ~3.7s 是 HaS 单页 NER 主耗时 + 视觉 0.4–1.8s 与之并行）。

> 基线可比数字口径：**10 页整栈 ≤ 9.12s（旧文档 Ultra 档）**是历史测量；本机当前脚本实测热缓存 3.64s、单页冷 ~3.7s×10 → 冷缓存整栈预期 ~6–9s。`docs/native/STATE.md` 记录后续同口径冷/热交替复测。
> 说明：本轮同时跑着其它项目进程（FachuanHybridSystem、Chrome、Orca 等），负载偏高（load avg ~5–6），数字只作基线起点。

## 5. 与旧文档的偏差（需在 DECISIONS/ISSUES 跟踪）

1. **内存基线口径错误**：`docs/MACOS_APPLE_SILICON.md` / HANDOFF §3.3 "3-Service RSS ~1.64GB" 与 `footprint` 实测（llama 1.08GB + ocr 0.09GB + visual 4.19GB = 5.35GB）差 3 倍以上。原生版 16GB 内存硬门应以实测 `footprint` 为准（详见 `DECISIONS.md` D-009）。
2. **视觉 sidecar 实际是最大内存方**（4.19GB footprint；含 YOLOWorld-MPS FP16 + CLIP + PP-DocLayoutV3 ONNX + OpenCV + PP-LCNet + YOLO11n）。
3. **Python 侧无内置规则型身份号码检测**：`preset_entity_types.json` 的 `regex_pattern` 全为 `null`，`hybrid_ner_service` 身份类（PHONE/ID_CARD/BANK_CARD/EMAIL/ADDRESS）完全来自 HaS 语义输出；仅自定义类型/`CREDIT_CODE`（OCR credit-code label recall）有确定性规则。原任务说的"文本走规则 + NER"在 Python oracle 中只有 NER + 可选自定义正则。原生版应补确定性规则（银行 Luhn / 手机号 / 身份证校验）作为超集召回（绝不漏删），差异按 `native-only(rule)` 分类记录。
4. **`/health/services` 返回的 `has_ner`/`visual_features` 名称是遗留标签**（`HaS_Text_0209_0.6B` 实际加载 `has_4.0_0.6B.Q8_0.gguf`；`LocateAnything-3B` 标签实际是 `yoloworld-mps`），不依赖这些名称做判断。
5. **`llama-server` 进程 RSS 在 `ps` 只有 15–92MB**（Metal 内存不在 RSS），`footprint` 才是 1.08GB。
6. 旧文档提到的 "10 页扫描件 1240×1753" 原语料不在仓库内（`backend/uploads/` 有真实用户上传，不外用）；本轮以 `native/corpus/scanned_10p.pdf` 合成语料作为可复现基准。

## 6. 可复现命令

```bash
# 1. 启动 Python oracle 栈（若未运行）
npm run dev        # 等待 /health/services all_online=true
# 2. 生成合成语料
.venv/bin/python native/corpus/generate_corpus.py
# 3. 基线基准
.venv/bin/python native/oracle/bench_baseline.py --concurrency 6
# 4. 导出 oracle golden JSON（见 docs/native/ORACLE_SCHEMA.md）
.venv/bin/python native/oracle/oracle_dump.py native/corpus/text_contract.txt --out native/corpus/golden/text_contract.oracle.json
```
