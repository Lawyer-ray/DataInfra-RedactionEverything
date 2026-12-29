# RedactionEverything — macOS 原生版（Swift）

> 独立 SwiftPM 工程，单进程原生 App：Apple Vision OCR、Core ML 视觉模型、ONNX Runtime（PP-DocLayoutV3）、
> PDFium 内容级 PDF 脱敏、llama.cpp 进程内 HaS NER、纯 Swift DOCX/图片处理。
> 运行时**不依赖** Python / Node / Docker / Homebrew 服务，**不监听端口**。

## Mac 上的复核流程

- 支持 Apple Silicon，部署目标 macOS 14 起。构建需要 Swift 6 工具链、CMake 和 Git。第三方二进制使用 arm64。
- 单文件选择扫描 PDF 或图片后，按页查看标注。用 ⌥← / ⌥→ 翻页。右侧“选中列表”和“取消列表选择”只作用于当前列表，顶部计数覆盖全篇。相同文字在一页中出现多次时，一条记录可控制多个矩形。
- 签字、印章、竖排文字等可能漏检。在“手动框选”模式中拖动鼠标补框，点“完成框选”结束。可撤销、重做，也可在右侧取消单个矩形。投标保留名单不会移除手动框。
- B 切换黑框示意。实际效果由右侧的马赛克、涂黑或模糊决定。对需要完全遮盖的内容建议选涂黑。先在结果页逐页对照，再保存。图片输出为 PNG。批量导出没有手动补框步骤。
- 按可用设备的物理内存限制同时处理的页数。小于 12 GiB 为 1 页，12 至不足 32 GiB 为 2 页，其余为 3 页。文本识别共享一个 8192 token 上下文。扫描 PDF 逐页重建，单张渲染缓冲区上限为 256 MiB。

## 构建

```bash
# 1. 取第三方二进制（本地 vendor，.gitignore）
bash native/scripts/fetch_pdfium.sh      # PDFium chromium/8206 (BSD-3 + third-party licenses)
bash native/scripts/fetch_ort.sh          # ONNX Runtime 1.32.0 macOS arm64 (MIT)
bash native/scripts/fetch_llama.sh        # llama.cpp v1.2.0 静态库 (GGML_OPENMP=OFF, MIT)

# 2. 转换并编译 Core ML 模型（backend/models/vision → .mlpackage → .mlmodelc）
#    权重不入库：先确保 backend/models/vision/ 下已有
#    doc_orientation/inference.onnx、signature_yolo11n.pt。可选 YOLOWorld 需单独准备。
#    若已具备编译好的模型，可直接放到 native/models/vision/compiled/ 并跳过转换。
#    转换脚本需要 Python 环境（coremltools/onnx/onnx2torch/onnxslim/torch/ultralytics，
#    建法见 docs/native/spikes/coreml-conversion.md §0）；已编译过的直接跳过本步。
python "native/scripts/convert_coreml_models.py" --only orientation --only signature
bash "native/scripts/compile-models.sh"   # 无完整 Xcode 时使用系统 Core ML 接口

# 3. 按需二选一。默认输出 native/build/RedactionEverything.app，保留已有包。
bash "native/scripts/build-app.sh"
# 打入 HaS（优先 Q8_0，其次 Q4）及 PP-DocLayoutV3 的 onnx 和 data 文件
APP_OUTPUT="$PWD/native/build/RedactionEverything-Offline.app" bash "native/scripts/build-app.sh" --with-models
```

## 运行

```bash
open native/build/RedactionEverything.app
# 或带文件参数（开发/自动化）：
native/build/RedactionEverything.app/Contents/MacOS/RedactionApp native/corpus/text_contract.txt
REDACTION_AUTOREDACT=1 native/build/RedactionEverything.app/Contents/MacOS/RedactionApp native/corpus/scanned_10p.pdf
```

## 离线模型与首次运行

`--with-models` 从仓库的 `backend/models/has` 和 `backend/models/vision/pp_doclayoutv3` 复制权重。两种构建都会复制已编译的 Core ML 模型。默认不带 HaS 和版面模型的构建在找不到 HaS 时会提示准备模型。

- **一键下载**（约 520MB）：HaS 4.0 0.6B NER（Q4，397MB，必需）+ PP-DocLayoutV3（ONNX + data，142MB，可选）
- **选择已有模型目录…**：指向已放好模型文件的文件夹
- **打开模型目录**：手动放入文件后点「重新扫描」

模型默认存放于 `~/Library/Application Support/RedactionEverything/models/`（可在 设置 → 模型管理 更换目录/重新下载）。
下载走 `hf-mirror.com`，失败回退 `huggingface.co`；完成后按 SHA-256 校验（目录见 `native/Sources/RedactionCore/ModelStore.swift`）。
Apple Vision OCR 由系统提供。文档默认使用方向与签字两种 Core ML 模型，YOLOWorld 为可选项。相关版本与声明见 [MODEL-SOURCES.md](MODEL-SOURCES.md)。

模型路径解析优先级：`$REDACTION_NER_MODEL` → 模型目录（含别名 `has_4.0_0.6B.Q8_0.gguf`/`has_4.0_0.6B.gguf`）→ bundle `Contents/Resources/models/...`（`--with-models` 构建时）→ 仓库 `backend/models/...`（开发）。

## 开发 CLI（redactctl）

```bash
swift build --package-path native
native/.build/debug/redactctl --help   # 子命令: parse/golden/redact/ocr/ner/pagescan/golden-scan/golden-image/visual/seal/redact-scan/redact-pdf-text/batch/bench/rules
```

## 测试

```bash
# 从仓库根目录运行，兼容 Xcode 16+ 和带 Swift Testing 的 Command Line Tools
bash "native/scripts/test.sh"
bash "native/scripts/test.sh" -c release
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
