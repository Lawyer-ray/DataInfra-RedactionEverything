# STATE — macOS 原生重写进度状态（单一事实源）

> 每次阶段推进更新本文件。日期：2026-12-16（Phase 0 进行中）

## 当前阶段：Phase 0 完成基本盘 → Phase 0.5 spikes 进行中

| 阶段 | 状态 | Gate |
|---|---|---|
| Phase 0 侦察/基线/oracle 脚手架 | **进行中（~80%）** | 基线文档 + oracle schema + 脚本已建；待 golden 全量导出 |
| Phase 0.5 技术 spikes（6 个） | **运行中**：spike1 OCR / spike2 CoreML / spike3 LLM / spike4 PDFium 已发；spike5 App 骨架 / spike6 oracle 对比框架与主会话并行做 | 每篇 go/no-go |
| Phase 1 M1 无模型纵切 | 未开始 | |
| Phase 2 M2 原生 OCR | 未开始 | |
| Phase 3 M3 原生视觉 | 未开始 | |
| Phase 4 M4 LLM NER | 未开始 | |
| Phase 5 M5 PDF 脱敏与导出 | 未开始 | |
| Phase 6 M6a/b/c | 未开始 | |
| Phase 7 M7 性能/加固/交付 | 未开始 | |

## 已完成（可复现）

- 分支 `feat/macos-native-rewrite`（基于 main f4d1438）；`.gitignore` 已加 native 构建产物规则。
- `docs/native/BASELINE.md`：机器环境 + 5 服务实测 footprint + 合成语料 + 基线数字。
- `docs/native/ORACLE_SCHEMA.md`：oracle-v1 共享 golden 格式 + diff 规则。
- `docs/native/DECISIONS.md` D-001..D-015。
- `native/corpus/`：确定性语料（scan_10p.pdf / image / txt / docx / manifest）。
- `native/oracle/bench_baseline.py`、`oracle_dump.py`、`diff_golden.py`。
- 基线：10 页扫描件 vision（并发6）3.64s（热缓存）；export 0.56s；footprint llama 1079MB / ocr 89MB / visual 4186MB / uvicorn 511MB / vite 123MB。
- oracle golden 已出：`native/corpus/golden/text_contract.oracle.json`（16 实体，导出泄漏 0）。

## 接下来（主会话）

1. 收 4 个 spike 报告 → 写 spike5（App 骨架）/spike6（对比框架）结论 → 全部写入 `docs/native/spikes/*.md`。
2. 生成 `scanned_10p`/`image_contract` 全量 oracle golden。
3. 建 `native/Package.swift` 工程骨架（Core + 最小可执行 + 测试）→ M1 纵切。
4. 每阶段：更新 STATE → 测试/golden diff → reviewer → Gate。
