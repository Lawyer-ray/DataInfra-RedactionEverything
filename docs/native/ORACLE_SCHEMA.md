# ORACLE_SCHEMA — Python oracle 与 Swift 原生版共享的 golden JSON 格式

> 版本：**oracle-v1**（2026-12-16）。任何字段变更须版本号递增并在 `DECISIONS.md` 记录。
> 生成器：`native/oracle/oracle_dump.py`（Python oracle，dev-only）。
> 消费/生成（Swift）：`native/Sources/RedactionCore/Golden.swift`（`GoldenArtifact` Codable，producer=`swift-native`）。
> 对比器：`native/oracle/diff_golden.py`（参考实现；Swift 侧用 `redactctl golden*` 产出 JSON 后交给该脚本 diff）。

## 1. 顶层结构

```json
{
  "schema_version": "oracle-v1",
  "producer": "python-oracle | swift-native",
  "generated_at": "2026-12-16T22:00:00+08:00",
  "artifact": {
    "name": "scanned_10p.pdf",
    "kind": "txt | docx | pdf_text | pdf_scanned | image",
    "sha256": "<hex>",
    "bytes": 3346920,
    "pages": 10,
    "page_size_px": [1240, 1753]
  },
  "parse": {
    "file_type": "pdf_scanned",
    "is_scanned": true,
    "page_count": 10,
    "pages_text": ["..."]            // 仅文本型文件/文本层；扫描件为 null
  },
  "ocr_boxes": [
    {
      "page": 1,
      "text": "法定代表人：张建国",
      "x": 0.123, "y": 0.204, "width": 0.31, "height": 0.021,   // 归一化 [0,1]，左上角原点
      "confidence": 0.91,
      "chars": [{"c": "法", "x": 0.0, "y": 0.0, "w": 0.0, "h": 0.0}]   // 可空
    }
  ],
  "entities": [
    {
      "page": 1,
      "id": "entity_1",
      "type": "PERSON",
      "text": "张建国",
      "start": 30, "end": 33,                 // 文本偏移（文本类文件；图像类为 0）
      "confidence": 0.95,
      "source": "has | regex | visual | rule | manual",
      "coref_id": "coref_002",
      "box": {"x": 0.40, "y": 0.12, "width": 0.10, "height": 0.03}   // OCR/图像类实体有；纯文本为 null
    }
  ],
  "regions": [
    {
      "page": 1,
      "id": "bbox_0",
      "type": "official_seal",
      "x": 0.62, "y": 0.78, "width": 0.24, "height": 0.17,
      "confidence": 0.82,
      "source": "visual_features | ocr_has | manual",
      "source_detail": "pp_doclayout | yoloworld | opencv | vision_face | ...",
      "text": null
    }
  ],
  "redaction": {
    "replacement_mode": "smart",
    "entity_types": ["PERSON", "PHONE", "ID_CARD"],
    "entity_map": {"张建国": "[姓名一]"},
    "redacted_count": 16,
    "deleted_pages": [],
    "output_page_count": null
  },
  "export": {
    "output_name": "redacted_scanned_10p.pdf",
    "sha256": "<hex>",
    "bytes": 3123456,
    "residual_check": {
      "checked_strings": ["张建国", "13811112222", "310101198803124567"],
      "leaks": []                             // 必须为空；任何命中 = 硬失败
    }
  }
}
```

### 字段约定

- 坐标：全部为**左上角原点归一化** [0,1]（与现有 `ocr_has_vision_service`/`mac_ocr_server` 一致；Vision 原生 bottom-left 由生成器转换）。
- `entities[].source`：`has`（LLM NER）、`regex`（用户自定义正则）、`rule`（原生确定性规则，如身份证校验/手机号/银行卡 Luhn —— 原生超集召回，oracle 不产出此值）、`visual`、`manual`。
- `regions` 是图像/扫描页的视觉框（`BoundingBox`），`entities` 是文本型实体或映射到 OCR 框的文本实体；同一页面两者可并存。
- `redaction.entity_map` 与 Python `POST /api/v1/redaction/preview-map` 输出完全同构（`{"原文": "替换"}`）。
- `export.residual_check.checked_strings` 由语料 manifest 的 identity 列表 + oracle 检出的全部 identity 文本合并去重生成；`leaks` 为在任何抽取通道（输出文本、PDF 文本层、解压后的内容流、元数据、docx XML、图像 OCR）中检出的原始字符串。
- `sha256` 用于确认输入一致；**导出文件 sha256 不要求相等**（PDF 重写引擎不同产生字节差异属预期），但导出内容的所有文本/字段必须等价。

## 2. 对比规则（`diff_golden`，Python 与 Swift 实现必须一致）

按严重度从高到低：

| 级别 | 规则 | 判定 |
|---|---|---|
| **HARD-FAIL** | identity 类实体漏检（oracle 有、native 无）：类型 ∈ {PERSON, PHONE, ID_CARD, BANK_CARD, EMAIL, ADDRESS, PASSPORT, CREDIT_CODE, INSTITUTION_NAME?} — 以 `corpus_manifest.json` 的 identity 列表为准；`oracle` 检出集合 | 任何一条 = 失败 |
| **HARD-FAIL** | 导出 `residual_check.leaks` 非空（原生导出物中检出原始敏感串） | 任何一条 = 失败 |
| **HARD-FAIL** | 实体文本定位错误（native 报出的 `start/end` 在原文中不等于 `text`，或 OCR 框与实体文本无关） | 任何一条 = 失败 |
| **FAIL** | 实体文本集合差异：oracle 有、native 无（非 identity 类），native 无 `source=rule` 超集解释 | 任何一条 = 失败（除非记录在 `DECISIONS.md` 的允许差异表） |
| **REVIEW** | native 有、oracle 无（`source=rule` 或更好的召回） | 进入 diff 报告，逐条 reviewer 分类：`accepted-superset` / `bug` |
| **REVIEW** | OCR 文本差异（经规范化后仍不同） | 进 diff 报告；每条分类：`normalization` / `engine-difference` / `bug` |
| **REVIEW** | OCR 框/实体框坐标差异（匹配到同一文本后 IoU < 0.5） | 进 diff 报告 |
| **INFO** | 类型标注不同、置信度差异、`coref_id` 不同、`regions` 数量差异 | 进报告，不阻塞 |

### 2.1 OCR 文本规范化（`normalize_text`）

依次执行：Unicode NFKC（全角→半角、兼容字符）→ 去首尾空白 → 折叠连续空白为单空格 → 删除所有空白（用于"内容等价"比较的第二通道）。
两条文本"等价"当且仅当：`norm1 == norm2`（第一通道）或 `norm_nospace1 == norm_nospace2`（第二通道）。
每条仅经规范化相等的差异记 `normalization`（不算漏检）；连无空白比较都不等的进 REVIEW。

### 2.2 坐标匹配容差（`match_boxes`）

同一页上按文本规范化相等（或互为包含）匹配 OCR box / entity box；匹配后计算 IoU。**IoU ≥ 0.5** 视为对齐；IoU < 0.5 记为坐标差异。不匹配的 box 进 REVIEW。禁止在实现中悄悄放宽容差；阈值只在此文件定义。
（备选度量：中心点距离 ≤ 0.02 且宽高相对误差 ≤ 25% 也视为对齐——仅在 IoU 因行合并导致框差异时使用，须在 diff 报告中注明两条度量中哪条命中。）

### 2.3 identity 集合

`corpus_manifest.json` 中每个文件的 identity 类别真值文本构成**必填集合**；oracle 检出的 identity 类实体构成**参考集合**。原生版的 identity 召回必须覆盖两者的并集，漏一条即 HARD-FAIL。

### 2.4 允许差异表（必须在 DECISIONS.md 登记具体规则与理由）

- `source=rule` 超集召回（原生确定性规则命中 oracle NER 没报的合法 PII）→ accepted-superset，前提是文本确实符合该类型规则且不误伤正常文本。
- OCR `engine-difference`：同一引擎（Apple Vision）同参数下理论无差；任何文本差异先怀疑实现 bug，经 reviewer 分类后才可接受。
- `DATE`/`AMOUNT` 类型标注差异、`INSTITUTION_NAME` 拆分差异（如同句子机构名拆分）→ INFO 或 accepted-type-diff。

## 3. 运行方式

```bash
# 生成 oracle golden（TXT / DOCX / 扫描 PDF / 图片）
.venv/bin/python native/oracle/oracle_dump.py native/corpus/text_contract.txt --out native/corpus/golden/text_contract.oracle.json
.venv/bin/python native/oracle/oracle_dump.py native/corpus/scanned_10p.pdf --out native/corpus/golden/scanned_10p.oracle.json
# 对比（Python 参考实现；Swift 版在 GoldenTests 里）
python3 native/oracle/diff_golden.py native/corpus/golden/scanned_10p.oracle.json native/.artifacts/scanned_10p.swift.json
```
