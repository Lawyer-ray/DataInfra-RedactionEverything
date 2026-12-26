# RedactionEverything — macOS 原生版（Swift）

> 独立 SwiftPM 工程，单进程原生 App：Apple Vision OCR、Core ML 视觉模型、ONNX Runtime（PP-DocLayoutV3）、
> PDFium 内容级 PDF 脱敏、llama.cpp 进程内 HaS NER、纯 Swift DOCX/图片处理。
> 运行时**不依赖** Python / Node / Docker / Homebrew 服务，**不监听端口**。

## 构建

```bash
# 1. 取第三方二进制（本地 vendor，.gitignore）
bash native/scripts/fetch_pdfium.sh      # PDFium chromium/8206 (BSD-3 + third-party licenses)
bash native/scripts/fetch_ort.sh          # ONNX Runtime 1.32.0 macOS arm64 (MIT)
bash native/scripts/fetch_llama.sh        # llama.cpp v1.2.0 静态库 (GGML_OPENMP=OFF, MIT)

# 2. 转换并编译 Core ML 模型（backend/models/vision → .mlpackage → .mlmodelc）
#    权重不入库：先确保 backend/models/vision/ 下已有
#    doc_orientation/inference.onnx、signature_yolo11n.pt、yolov8s-worldv2.pt
#    （缺失先跑 python backend/scripts/download_mac_vision_models.py，yolov8s-worldv2.pt 需另取）
#    转换脚本需要 Python 环境（coremltools/onnx/onnx2torch/onnxslim/torch/ultralytics，
#    建法见 docs/native/spikes/coreml-conversion.md §0）；已编译过的直接跳过本步。
python native/scripts/convert_coreml_models.py   # 首次或模型更新时
bash native/scripts/compile-models.sh

# 3. 构建 .app（ad-hoc 签名，本地分发）
bash native/scripts/build-app.sh            # → native/build/RedactionEverything.app
# 可选把模型打入 bundle（默认从 backend/models 读取）：
bash native/scripts/build-app.sh --with-models
```

## 运行

```bash
open native/build/RedactionEverything.app
# 或带文件参数（开发/自动化）：
native/build/RedactionEverything.app/Contents/MacOS/RedactionApp native/corpus/text_contract.txt
REDACTION_AUTOREDACT=1 native/build/RedactionEverything.app/Contents/MacOS/RedactionApp native/corpus/scanned_10p.pdf
```

## 分发说明（Scheme B：模型不随 App 打包）

发布用的 `.app`（~104MB）不含大模型权重。首次启动如未找到模型，会弹出「首次运行：需要准备大模型」窗口：

- **一键下载**（约 520MB）：HaS 4.0 0.6B NER（Q4，397MB，必需）+ PP-DocLayoutV3（ONNX + data，142MB，可选）
- **选择已有模型目录…**：指向已放好模型文件的文件夹
- **打开模型目录**：手动放入文件后点「重新扫描」

模型默认存放于 `~/Library/Application Support/RedactionEverything/models/`（可在 设置 → 模型管理 更换目录/重新下载）。
下载走 `hf-mirror.com`，失败回退 `huggingface.co`；完成后按 SHA-256 校验（目录见 `native/Sources/RedactionCore/ModelStore.swift`）。
内置（已打包，无需下载）：Apple Vision OCR + Core ML 3 个视觉模型（方向/签名/YOLOWorld）。

模型路径解析优先级：`$REDACTION_NER_MODEL` → 模型目录（含别名 `has_4.0_0.6B.Q8_0.gguf`/`has_4.0_0.6B.gguf`）→ bundle `Contents/Resources/models/...`（`--with-models` 构建时）→ 仓库 `backend/models/...`（开发）。

## 开发 CLI（redactctl）

```bash
swift build --package-path native
native/.build/debug/redactctl --help   # 子命令: parse/golden/redact/ocr/ner/pagescan/golden-scan/golden-image/visual/seal/redact-scan/redact-pdf-text/batch/bench/rules
```

## 测试

```bash
cd native && swift test
```

## 公证说明（非 App Store 本地分发）

本地 ad-hoc 签名即可运行。若需分发：
1. `codesign --force --deep --options runtime --sign "Developer ID Application: ..." native/build/RedactionEverything.app`
2. `xcrun notarytool submit ... --wait`
3. `xcrun stapler staple native/build/RedactionEverything.app`
4. 第三方许可文件已随包放在 `Contents/Resources/{PDFIUM-LICENSE,ONNXRUNTIME-LICENSE,pdfium-licenses/}`，随应用分发须保留。

## 目录

```
native/
├── Package.swift
├── Sources/RedactionCore|DocIO|OCR|Vision|NER|PDF|Pipeline|App + redactctl + CNER(C++) + CORT(C) + CPDFium(modulemap)
├── scripts/           fetch_pdfium.sh fetch_ort.sh fetch_llama.sh convert_coreml_models.py compile-models.sh build-app.sh
├── models/vision/     *.mlpackage（generated，不入库）+ compiled/*.mlmodelc（不入库）+ yoloworld_prompts.json（入库）
├── ThirdParty/        pdfium / ort / llama（vendor，不入库）
├── corpus/            确定性合成语料 + golden/*.oracle.json
├── oracle/            dev-only oracle 脚本（bench/oracle_dump/diff_golden）
├── Tests/             RedactionCoreTests
└── build/             RedactionEverything.app（不入库）
```
