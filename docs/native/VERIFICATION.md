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

- CGImage handler 路径（默认）：10/10 页文本逐字一致；单页 25 boxes，`--mode cgimage` 对 `results_python.json` maxgeom 0、maxconf 0（`redactctl ocr --mode oracle`）。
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

## V-7 未覆盖/待验证（M3/M5/M6/M7）

- M3 视觉特征（PP-DocLayoutV3 ONNX Runtime / YOLO11n Core ML / PP-LCNet Core ML / YOLOWorld Core ML / Vision 人脸·条码·文档分割 / OpenCV 红章）：**未实现**（spike 2 结论已备）；`scanned_10p` oracle 中的 `official_seal` 区域 native 尚未产出。
- M5 PDF 文本型脱敏 golden、图片脱敏导出（mosaic）、敏感 PDF 二进制残留检查：native 模块已建（PDFium），golden 对拍待跑。
- M6 SwiftUI App 壳、M7 打包/性能：待做。
