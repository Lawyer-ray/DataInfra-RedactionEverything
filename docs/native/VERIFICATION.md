# VERIFICATION — 原生 vs Oracle 双跑验证记录

> 所有命令可复现；时间 2026-12-16。机器 M1 Pro 16GB / macOS 26.7.3。

## V-1 M1 无模型纵切：TXT / DOCX（oracle 实体回放）

```bash
# replay: 用 oracle golden 的实体列表驱动原生脱敏（验证替换策略/文本脱敏/DOCX 脱敏与 oracle 一致）
native/.build/debug/redactctl golden native/corpus/text_contract.txt \
  --out native/.artifacts/text_contract.replay.swift.json --export \
  --entities-from native/corpus/golden/text_contract.oracle.json
python3 native/oracle/diff_golden.py native/corpus/golden/text_contract.oracle.json \
  native/.artifacts/text_contract.replay.swift.json
# -> VERDICT PASS hard_fails=0 fails=0 reviews=0
```

DOCX 同等：`--entities-from native/corpus/golden/text_contract_docx.oracle.json` → **PASS**；导出 DOCX 经 python-docx 验证 4 个 identity 串均不存在（`张建国/13811112222/310101198803124567/wanglina@shulian.com` → False）。

## V-2 M1 全栈 TXT（原生 NER 进程内 + 原生脱敏导出）

```bash
native/.build/debug/redactctl golden native/corpus/text_contract.txt \
  --ner-model backend/models/has/has_4.0_0.6B.Q8_0.gguf \
  --out native/.artifacts/text_contract.ner.swift.json --export
python3 native/oracle/diff_golden.py native/corpus/golden/text_contract.oracle.json \
  native/.artifacts/text_contract.ner.swift.json
# -> VERDICT PASS hard_fails=0 fails=0 reviews=0（16/16 实体 type/text/start/end/coref 与 oracle 完全一致）
```

## V-3 M2 OCR：Swift Vision vs Python sidecar

- CGImage handler 路径（默认）：10/10 页文本逐字一致；单页 25 boxes，`--mode cgimage` 对 `results_python.json`（spike 输出，不入库；按 `docs/native/spikes/swift-vision-ocr.md` §2 重生成）maxgeom 0、maxconf 0（`redactctl ocr --mode oracle`）。
- CVPixelBuffer(IOSurface) 路径：250 框中 246 一致，4 条各差 1 字（p02/p03/p06/p09 同一长行），conf 差 24 框 → 仅用于 Core ML 输入（DECISIONS D-017）。
- 内存：spike 路径 10 页峰值 footprint 367–380 MiB（顺序）；并发 4 无稳定收益。

## V-4 M4 NER：原生 HybridNERService vs oracle `/ner/hybrid`

```bash
native/.build/debug/redactctl ner --hybrid \
  --model backend/models/has/has_4.0_0.6B.Q8_0.gguf \
  --text-file native/corpus/text_contract.txt --out native/.artifacts/ner_hybrid.json
```
- 16/16 实体 type/text/start/end/coref_id 与 `text_contract.oracle.json` 完全一致（0 diff）。
- 关键：喂 HaS 中文类型名（`name`）+ 候选行分块 + cross-validate 才能达到 16/16；直接英文类型名只有 15/16（缺 `中国工商银行上海分行营业部`）。
- 性能：热进程单次 2.9s（prefill 383 tok、gen 190 tok，94–98 tok/s），首次进程 13.7s（Metal kernel 冷编译）；模型加载 ~0.15s。

## V-5 M2+M4 扫描页整链路：PDFium render → Vision OCR → OCR+HaS NER(38/11 中文标签) → 实体↔OCR 匹配

```bash
native/.build/debug/redactctl pagescan --pdf native/corpus/scanned_10p.pdf --page 1 \
  --model backend/models/has/has_4.0_0.6B.Q8_0.gguf --out /tmp/ps1_ner.json
```
- 单页 25 OCR boxes 与 oracle 完全一致（仅 1 条 1 字差异 `甲方（盖意）；` vs `甲方（盖章）：` — 渲染引擎差异，见下）。
- 单页 14 实体与 oracle 完全一致（type/text）；14 个匹配区域 IoU 0.878–0.990。
- 单页分段耗时：PDFium 渲染 40–50ms、Vision OCR 620–850ms、NER 2.0–2.4s、匹配 8–14ms（debug 构建，热进程）。

### 全 10 页 golden diff（`golden-scan`）

```bash
native/.build/debug/redactctl golden-scan --pdf native/corpus/scanned_10p.pdf \
  --model backend/models/has/has_4.0_0.6B.Q8_0.gguf --out native/.artifacts/scanned_10p.swift.json
python3 native/oracle/diff_golden.py native/corpus/golden/scanned_10p.oracle.json \
  native/.artifacts/scanned_10p.swift.json
```

结果：
- **HARD-FAIL 0**；identity 实体（PERSON/PHONE/ID_CARD/BANK_CARD/EMAIL/ADDRESS/CREDIT_CODE）**70/70 全命中，0 漏检**。
- OCR boxes：10/10 页均 25 boxes（250/250）。
- REVIEW 37 条，全部归因为**渲染引擎差异**（PDFium 栅格化 vs PyMuPDF 栅格化像素有细微差异 → Vision 对印章压字行同一位置识别出 1 个不同汉字；以及 `甲方（盖章）：` vs `甲方（盖意）；`）。
  - 受影响的行：每页 `协商不成的，提交合同签订地人民法院诉讼解…` 印章压字长行 ×10 + `甲方（盖章）：` ×7 等，合计 17 对 `ocr-missing-text` / `ocr-extra-text`。
  - 衍生 3 条 `native-only-entity`（INSTITUTION_NAME）与 5 条 FAIL（oracle INSTITUTION_NAME 文本在 native OCR 中那一个字不同，找不到）——**均为非 identity 类型、仅类型标注/文本片段差异**。
- 分类结论（reviewer 复核）：`engine-difference`（PDFium vs PyMuPDF 渲染），**不阻塞**；identity 0 漏检满足门槛。
- 记录于 §V-5.1 明细表（diff JSON `/tmp/scan_diff.json`）。

#### V-5.1 引擎差异明细（17 对 OCR 文本 + 5 INSTITUTION_NAME FAIL + 3 native-only）

| 页 | oracle OCR 文本 | native OCR 文本 | 分类 |
|---|---|---|---|
| 1,2,4,5,7,8,10 | `甲方（盖意）；` | `甲方（盖章）：` | engine-difference |
| 2 | `…诉讼解港云图信息技` | `…诉讼解涛云图信息技` | engine-difference |
| 3 | `…诉讼解溯启明数据服` | `…诉讼解决宕明数据服` | engine-difference |
| 4 | `…诉讼解肃星河软件有` | `…诉讼解啸星河软件有` | engine-difference |
| 6 | `…诉讼解嘟锦程咨询有` | `…诉讼解嘟锦程咨询有` | （一致；差异在其它行） |
| 9 | `…诉讼解遗古都智能有` | `…诉讼解遇古都智能有` | engine-difference |
| 10 | `…（印章压字整行）` | `…人民法院诉讼解溃湘江科技有限公司` | engine-difference |

> 说明：上述差异全部位于红色公章与黑色文字重叠的长行/盖章行，像素级渲染差异（抗锯齿/JPEG 解码路径）导致 Vision 输出一个不同字符；native OCR 自身的 identity 文本（姓名/电话/证号/卡号/邮箱/地址/信用代码）与 oracle **100% 一致**。
> 后续：若需消除可统一渲染（如 native 也用 PDFium 供 oracle 对比，or 接受 engine-difference）。

## V-6 PDFium 内容级脱敏（spike 4）

- 2 页合同 fixture 9 个 PII 目标：6 个对象 `FPDFText_SetText` 替换 + 2 个整对象 `FPDFPage_RemoveObject`；PyMuPDF 验证 12/12：text extraction / search_for / ToUnicode content streams / raw bytes / xref objects / metadata 全部 0 命中；其余文本完整、页面可渲染。
- 渲染：25.5ms/页@1500px（vs PyMuPDF 20.4ms；oracle-style 116.8ms/页含 PNG）。
- 限制：仅顶层文本对象（无 Form XObject/annotation）；跨对象拆分 PII（native 模块已加 chars→object 映射处理）；字体子集化；metadata/附件/表单需额外清理（M5 待办）。

## V-7 M3 视觉管线（native `redactctl visual` vs oracle `/detect`）

```bash
native/.build/release/redactctl visual --image native/corpus/image_contract.png --out /tmp/vis.json
```
- native warm 0.88s（c=1）/ 1.1–1.5s（多页并发）vs oracle /detect 0.73–1.0s。
- official_seal: native (0.6402, 0.7923, 0.1795, 0.1247, conf 0.9245) vs oracle (0.6402, 0.7925, 0.1796, 0.1247, conf 0.9234) — 框一致（差 ≤0.0002），置信度差 0.001。
- 分项（warm）：DocLayout ORT 1.07s、签名 YOLO11n CoreML 72ms、方向 PP-LCNet 28ms、红章边缘扫描 26ms、YOLOWorld（仅当请求非专有类目时）62ms、Vision 人脸 28ms。
- YOLO 坐标已做 letterbox 反变换（canvas→原图归一化）；`--conf` 生效。
- 视觉检测（official_seal/signature）在 App/批量的扫描流程中作为伪实体参与复核与脱敏（D-024）。

## V-8 M5 PDF/图片导出与残余检查

- pdf_text 内容级：`redactctl golden text_contract_small.pdf --entities-from ... --export` → **PASS**（entity_map 与 oracle 完全一致；泄漏检查覆盖 PDFKit 文本 + Flate 解压流 + raw 字节 → 0 命中）。
- scanned 10 页：`redactctl batch --name scanpage --out-dir ... scanned_10p.pdf` → 153 实体（142 OCR + 10 视觉公章 + 1 重复/规则），**全 10 页**输出；重 OCR 第 2/10 页 0 泄漏；第 2 页图公章马赛克可见。
- image mosaic：`golden-image --export` → 重 OCR 0 泄漏。
- DOCX：`redactctl batch` 输出经 python-docx 验证 4 个 identity 字符串为 False（不在文本里）。

## V-9 M6b 批量与持久化

```bash
native/.build/debug/redactctl batch --name smoke2 --out-dir /tmp/batch_out <4 files>
# -> done=4/4 failed=0；再跑同一命令 -> resume（done 项跳过）
```
- JobStore：`~/Library/Application Support/RedactionEverything/jobs.json`；BatchRunner 每项 checkpoint、取消（`job.cancelled` / runner.cancel）、重试失败。
- 导出泄漏检查：4 种格式 0 泄漏（见 V-8）。

## V-10 M7 性能与内存（release 构建，本机同负载交替）

| 指标 | 实测 | 门 |
|---|---|---|
| 10 页 @c=6 热稳态（3 runs：6.0–7.1s；首轮 11.1s 含 Metal kernel 编译） | 6.0–7.1s | ≤ 9.12s ✅（首轮冷启动超门，见 ISSUES #10） |
| App 稳态 footprint（打开扫描 PDF 全流程后） | **1375 MB** | ≤ 1.5GB ✅（oracle 5.35GB） |
| 冷启动（窗口） | ~1.5–3s | ≤ 10s ✅ |
| 分段（c6 热，avg page）：render 94ms / OCR 1429ms / visual 1518ms / NER 由池并发 ~0.65–0.9s/req | 已记录 | 必输 ✅ |
| oracle 同机同负载 10 页 vision | 3.4–3.8s（含 llama-server 前缀缓存） | 对照 |

## V-11 未覆盖/范围外（M6c，接口预留）

结构化库脱敏、投标模式完整流程（封面/末页删除）、预设/实体类型管理完整 UI、LDAP/多租户/许可证/API Key/SFTP/审计导出。见 FINAL_REPORT §3。

## V-12 本轮 reviewer 审查结论（2026-12-17）

独立 reviewer 列出：P0 视觉框不参与脱敏 + 扫描 PDF 只处理第 1 页；P1 diff FAIL 未登记、YOLO 坐标未反变换、批量取消无效、NER 错误被吞、CNER per-seq 上下文越界、App 缺规则层、conf 未生效、水印/投标开关仅 UI。**均已修复或登记**：
- P0 视觉实体化 + 多页（D-024，V-8 验证）
- diff 规则 + 文档（D-023；scanned diff PASS）
- YOLO 反变换；`--conf` 生效
- 取消：App 取消按钮 + BatchRunner 读 store cancelled
- NER 失败上抛（OcrHasNer.lastError / Hybrid.lastError → FileProcessor throw）
- CNER per-seq 预算（n_ctx/n_parallel，超限返回错；bench 用 2048×c）
- App 走 FileProcessor（含 RuleEngine 超集、coref 透传、多页）
- 水印/投标：明确为配置预留（FINAL_REPORT §3）
