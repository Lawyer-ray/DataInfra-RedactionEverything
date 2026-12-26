# SPIKE 1 — Swift Vision OCR zero-copy (`ImageIO → CVPixelBuffer → VNRecognizeTextRequest`)

> 状态：**完成**（2026-12-16）。结论摘要：SwiftPM 可执行文件跑通，10 页盒数 100% 对齐，文本 246/250 一致（98.4%），差 4 处各 1 字符；**自认为 GO（带条件）**，细节见 §7。
>
> 产物目录：`native/spikes/ocr/`
> - `Package.swift`、`Sources/VisionOCRSpike/{VisionOCR.swift,App.swift}` — SwiftPM 可执行 target
> - `results_python.json` — Python sidecar `POST /structure` 参考输出（10 页，**不入库**，可重新生成）
> - `results_swift.json` — Swift CVPixelBuffer 路径输出 + benchmark + memory（**不入库**，可重新生成）
> - `compare_report.json` — 逐页对比明细（**不入库**，可重新生成）
> - `fetch_python_results.py`、`compare_results.py` — stdlib-only 复现脚本
> - `run_stdout.txt`、`time_l.txt` — 最终一次运行的 stdout / `/usr/bin/time -l` 原始记录
>
> 上述三个 JSON 为 spike 运行输出，已加入 `.gitignore`；需要时按 §2 命令重跑 `fetch_python_results.py`、
> `VisionOCRSpike`（写 `results_swift.json`）与 `compare_results.py` 即可。

---

## 1. 环境

| 项 | 值 |
|---|---|
| 主机 | macOS 26.7.3（Build 25G342），Apple M1 Pro，16 GB（`hw.memsize=17179869184`），arm64 |
| 工具链 | Xcode 27.2（Build 27B52），Apple Swift 6.4.2（`swift-driver 1.168.6`，`swiftlang-6.4.2.1.9`，target `arm64-apple-macosx26.0`） |
| 语料 | `native/corpus/scanned_10p_pages/p01.png…p10.png`，1240×1753，8-bit RGB PNG（约 285–296 KB/页） |
| Python 参考 sidecar | 运行中的 `scripts/mac_ocr_server.py`（`.venv-ocr`，PID 29918，`127.0.0.1:8082`）；进程环境：`MAC_OCR_BACKEND=apple_vision`、`MAC_OCR_CONCURRENCY=2`、`OCR_MAX_IMAGE_SIDE=2048`，未设 `MAC_OCR_LANG_CORRECTION`（默认 true）；模型 `Apple Vision (VNRecognizeTextRequest)` |

**语料快照说明**：本次 spike 进行中（22:16）`native/corpus/scanned_10p_pages/*.png` 被并行工作流刷新过（文件 mtime 均为 22:16，MD5 与最初取数时不同）。§3–§6 的最终 `results_python.json`、`results_swift.json`、`compare_report.json` 全部针对下面这一版快照；对比前已核对 MD5 未再变化：

```
p01 91fd05a84536fc8fee49a5551aa11356   p06 a86c76b9a2ccba49e8e84103510ac20a
p02 0c68311b2f2a73c3b5295bb8ca6f1240   p07 8d4a760ec6f8f023cfcca1ef1be142cc
p03 38f0406b97d9e408e2a58001f904f055   p08 a8598a795b89f88b6dfe0404e93aae80
p04 5eb6f1399001d2cce9a4c43d2b79885a   p09 fa8e1aa0699903ef303bf3228aac0012
p05 d8f5780c4158aa3f6e6818306e943292   p10 4c3d88053236a477bfeaac7e4002e78c
```

**负载告警（影响 §4 绝对值）**：最终计时运行期间主机与其他并行 spike 共享（大量 `clang` 编译、coreml spike 进程等），`uptime` load average 从约 78 升到约 115（22:23）。下表的毫秒数受严重争用影响，绝对值仅作本次现场记录；同窗口 Python sidecar 也同步变慢（总 27.9s，平时约 4.7s），可作相对参考。空闲主机上应重测。作为量级参考：在 22:16 之前的旧语料快照、当时主机争用明显较低（未采样 load）时，同一 Swift 程序温启动顺序 10 页为 **4.1–5.0s 总 / 0.41–0.50s 每页**；该数据与当前语料不可直接对比。

---

## 2. 构建 / 运行命令（可复现）

所有命令均在仓库根目录 `DataInfra-RedactionEverything/` 下执行，带 `timeout 120` 前缀：

```bash
# 1) 构建 release 可执行文件
timeout 120 swift build -c release --package-path native/spikes/ocr

# 2) 抓 Python sidecar 参考结果（需 127.0.0.1:8082 已就绪）
timeout 120 python3 native/spikes/ocr/fetch_python_results.py

# 3) 运行 Swift（warmup ×2 → 顺序 10 页 → TaskGroup 并发 4 跑 10 页；写 results_swift.json）
timeout 120 /usr/bin/time -l native/spikes/ocr/.build/release/VisionOCRSpike \
  --input-dir native/corpus/scanned_10p_pages \
  --output native/spikes/ocr/results_swift.json \
  > native/spikes/ocr/run_stdout.txt 2> native/spikes/ocr/time_l.txt

# 4) 对比并生成 compare_report.json
timeout 120 python3 native/spikes/ocr/compare_results.py
```

也可用 `swift run -c release --package-path native/spikes/ocr VisionOCRSpike --help` 查看全部参数（`--max-side`、`--languages`、`--no-language-correction`、`--no-chars`、`--concurrency`、`--warmup`）。

**请求配置对齐**（对应 `mac_ocr_server.py::_extract_vision_boxes`）：
- `VNRecognizeTextRequest`：`recognitionLevel = .accurate`；`recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US"]`；`usesLanguageCorrection = true`；`topCandidates(1)`。
- 图像准备：ImageIO 读 `CGImagePropertyPixelWidth/Height/Orientation`；仅当 `max(width,height) > 2048` 才走 `CGImageSourceCreateThumbnailAtIndex`（`CreateThumbnailFromImageAlways` + `MaxPixelSize=2048` + `WithTransform=true`，orientation 置 1），否则 `CGImageSourceCreateImageAtIndex`。本语料 1240×1753（最长边 1753 ≤ 2048）**不会触发**缩略图分支，仅保留与 Python 相同的分支语义。
- 坐标：`vision_rect_to_top_left` 同 Python（clamp 后 `y1 = 1-(origin_y+height)`），6 位小数；confidence 4 位小数；丢弃空文本与 `w/h <= 1e-5` 的框。
- 逐字框：遍历 candidate 字符串的 unicode scalars，按 UTF-16 offset（>0xFFFF 记 2）构造 `Range<String.Index>`，跳过空白字符后调 `candidate.boundingBox(for:)`，逐字框按 x 排序；字段 `c,x,y,w,h` 与 Python `chars` 完全一致。
- 框排序：与 Python 一致，按 `(round(y / 0.012), x)` 的行桶排序。

**输出 schema**：`results_swift.json` 的每页 `boxes[]` 元素与 Python sidecar `OCRBox` 同形：
`{"text","x","y","width","height","confidence","label":"text","chars":[{"c","x","y","w","h"}]}`。Swift 页面外额外带 `width/height/inputWidth/inputHeight/usedThumbnail/orientation/pixelFormat/iosurfaceBacked/decodeMs/blitMs/visionMs/elapsedMs` 及顶层 `benchmark`（Python 页面保留 sidecar 原始 `model/elapsed` 并加 `client_ms`）。

---

## 3. 延迟测量

### 3.1 流程
1. Warmup：对 `p01.png` 连跑 2 次（`3809.9 ms`、`2883.4 ms`；第 1 次含 Vision 模型/管线加载，第 2 次仍受主机负载影响）。
2. **顺序 warm 10 页**：逐页计时，记录 `decodeMs`（ImageIO CGImage 创建）、`blitMs`（`CVPixelBufferCreate(IOSurface)` + `CGContext` 绘制）、`visionMs`（`VNImageRequestHandler.perform` 到框产出），同时写出 `results_swift.json`。
3. **并发 warm 10 页**：`withTaskGroup` 限制 4 个在飞任务，页级计时为任务内 `processPage` 完整耗时，墙钟从启动 TaskGroup 到全部完成；并发跑只校验每页盒数，不落盘 boxes。

### 3.2 顺序（warm，单页；同窗口 Python sidecar 参考）

| 页 | decode ms | blit ms | vision ms | Swift total ms | Python sidecar elapsed s | boxes |
|---|---:|---:|---:|---:|---:|---:|
| p01 | 0.845 | 120.655 | 2903.338 | 3025.589 | 3.663 | 25 |
| p02 | 1.296 | 37.297 | 2224.573 | 2263.354 | 4.556 | 25 |
| p03 | 20.460 | 111.515 | 2020.736 | 2152.946 | 2.290 | 25 |
| p04 | 1.119 | 55.415 | 1514.802 | 1571.727 | 1.346 | 25 |
| p05 | 1.880 | 37.891 | 1420.832 | 1461.341 | 1.951 | 25 |
| p06 | 0.602 | 36.125 | 1669.925 | 1706.831 | 2.507 | 25 |
| p07 | 2.461 | 64.313 | 2043.278 | 2110.538 | 2.259 | 25 |
| p08 | 3.621 | 35.156 | 1680.882 | 1723.179 | 3.341 | 25 |
| p09 | 1.424 | 79.201 | 1069.049 | 1150.075 | 3.057 | 25 |
| p10 | 0.616 | 19.824 | 1128.884 | 1149.584 | 2.902 | 25 |

| 阶段 | 墙钟 total | mean/页 | median/页 | min/页 | max/页 |
|---|---:|---:|---:|---:|---:|
| Swift 顺序（10 页） | 18318.7 ms | 1831.5 ms | 1715.0 ms | 1149.6 ms | 3025.6 ms |
| Python sidecar（10 页，同窗口顺序） | 27871.0 ms | 2787.1 ms | 2704.5 ms | 1345.6 ms | 4555.8 ms |

> 注：Python `elapsed` 来自 sidecar 响应（服务端含 base64 解码+Vision），`client_ms` 含 HTTP/JSON，窗口见 `results_python.json`。上述绝对耗时受 load average ~78–115 的主机争用支配；旧快照量级见 §1 告警。

### 3.3 并发（TaskGroup，4 tasks）

| 页 | decode ms | blit ms | vision ms | total ms | boxes |
|---|---:|---:|---:|---:|---:|
| p01 | 1.231 | 29.481 | 1803.871 | 1835.700 | 25 |
| p02 | 1.082 | 60.975 | 2696.762 | 2758.910 | 25 |
| p03 | 0.711 | 192.970 | 4476.260 | 4670.077 | 25 |
| p04 | 2.003 | 56.408 | 3467.616 | 3526.157 | 25 |
| p05 | 0.687 | 37.228 | 4079.638 | 4117.933 | 25 |
| p06 | 0.466 | 42.516 | 4329.426 | 4372.836 | 25 |
| p07 | 0.595 | 32.426 | 4457.359 | 4490.755 | 25 |
| p08 | 0.678 | 25.541 | 4482.443 | 4508.796 | 25 |
| p09 | 3.567 | 88.753 | 6231.506 | 6324.369 | 25 |
| p10 | 1.550 | 40.505 | 8542.267 | 8584.818 | 25 |

| 指标 | 值 |
|---|---:|
| 并发度 | 4 |
| 墙钟 total（10 页） | **15720.7 ms**（顺序 18318.7 ms，约 −14%） |
| 页级 mean / median / min / max | 4519.0 / 4431.8 / 1835.7 / 8584.8 ms |
| 每页盒数与顺序一致 | **是**（10/10 页均 25 框，`boxCountsMatchSequential=true`） |

**观察**：4 并发在本次高负载运行中墙钟仅比顺序快约 14%，但页级延迟膨胀 2.5×（尾部到 8.6s）；在低负载旧快照的 3 次运行里并发 4 没有稳定收益（总耗时 3.75–5.35s vs 顺序 4.12–4.99s 波动，甚至更慢）。Apple Vision OCR 在多并发下对 ANE/GPU 的并行扩展性有限/受系统争用影响大；**不建议把 4 并发当作默认加速手段**，推荐顺序处理或实测 1–2 并发。

---

## 4. 内存

最终运行 `/usr/bin/time -l` 原始结果（`native/spikes/ocr/time_l.txt`）：

| 指标 | 字节 | 约合 |
|---|---:|---:|
| `maximum resident set size` | 188,612,608 | 179.9 MiB |
| `peak memory footprint`（time -l） | 385,156,200 | 367.3 MiB |
| 进程结束 `task_vm_info.phys_footprint`（in-process，`results_swift.json.benchmark.memory`） | 305,529,936 | 291.4 MiB |
| `getrusage.ru_maxrss`（in-process） | 188,612,608 | 179.9 MiB |

- 该峰值覆盖「顺序 10 页 + 并发 4 任务 10 页」全过程；并发阶段同时驻留 4 个 1240×1753×4B ≈ 8.70 MB 的 BGRA 像素缓冲（约 35 MB）+ Vision 工作集/模型。
- 早期旧语料快照的 3 次运行中，`time -l` peak memory footprint 为 398.2–398.9 MB（约 380 MiB），`maximum resident set size` 在 364–460 MB 间波动；**以 peak memory footprint ≈ 367–380 MiB 作为保守上界**。
- 单进程常驻 300–400 MiB 属于 Apple Vision OCR 的典型体量；若原生进程还需并行其他任务，需注意与后端服务的总内存预算。

---

## 5. 与 Python sidecar 的差异（基于当前语料快照）

总览（`native/spikes/ocr/compare_report.json`）：

| 指标 | 值 |
|---|---:|
| 对比页数 | 10 |
| 盒数（Python / Swift） | 250 / 250（每页均 25，10/10 页盒数相等） |
| 归一化文本（trim + 折叠空白）匹配 | 246 / 250 = **98.4%** |
| 原文完全相等匹配 | 246 / 250 = 98.4%（无纯空白类差异） |
| 缺失文本数（Python 有、Swift 无） | **4** |
| 多余文本数（Swift 有、Python 无） | 4 |
| confidence：非零差异框数 / 匹配框数 | 24 / 246（222 个完全一致；直方图：7×0.2，17×0.5） |
| confidence 平均 / 最大绝对差 | **0.040244 / 0.5** |
| 坐标/尺寸最大绝对差（归一化） | **0.003662**（约 4.5px 宽或 6.4px 高；逐页各分量均值 ≤ 0.0008） |
| 逐字框总数（Python / Swift） | 3727 / 3726（仅 p03 差 1 字；其余 9 页逐字框数相等） |

### 5.1 缺失文本清单（必须列全：共 4 条，全部为 1 字符级差异）

| 页 | Python（缺失方）文本 | Python conf | Swift 对应文本（extra） | Swift conf | 位置 (x, y) |
|---|---|---:|---|---:|---|
| p02 | `协商不成的，提交合同签订地人民法院诉讼解满云图信息技` | 1.0 | `协商不成的，提交合同签订地人民法院诉讼解涛云图信息技` | 1.0 | 0.069815, 0.827035 |
| p03 | `协商不成的，提交合同签订地人民法院诉讼解决启明数据服` | 0.5 | `协商不成的，提交合同签订地人民法院诉讼解启明数据服` | 0.5 | 0.069815, 0.827035 |
| p06 | `协商不成的，提交合同签订地人民法院诉讼解冰锦程咨询有` | 0.5 | `协商不成的，提交合同签订地人民法院诉讼解嘟锦程咨询有` | 0.5 | 0.069815, 0.827035 |
| p09 | `协商不成的，提交合同签订地人民法院诉讼解遗古都智能有` | 0.5 | `协商不成的，提交合同签订地人民法院诉讼解麦古都智能有` | 1.0 | 0.069815, 0.827035 |

说明：
- 4 条都在每页 `y≈0.827` 的同一条长行（“三、争议解决”条款、跨行/公司名处），bbox 与置信度位置一致；Swift 与 Python 的框检测 **完全一致**，仅该行识别出的 1 个汉字不同（p03 少 1 字：`解决` → `解`；其余 3 页为同位置换字：满↔涛、冰↔嘟、遗↔麦）。
- 其余 246 框的原始文本与归一化文本均逐字相等，无额外缺失/多余框。

### 5.2 confidence 差异
- 246 个匹配框中 222 个 confidence 完全相等；24 个有差：其中 7 个差 0.2、17 个差 0.5（Vision 置信度呈离散档位 1.0/0.5/0.3 抖动）。
- 典型差异（不改变文本）：`三、争议解决`、`乙方（盖章）：`、`第N页/共10页` 等短标题/页脚，例如 Python 0.5 → Swift 1.0（或 0.3）。完整前 10 条见 `compare_report.json.top_confidence_diffs`，逐页均值/最大值见 `compare_report.json.pages[].confidence`。

### 5.3 差异归因（诊断实验）
在最终 run 之前做过一次性诊断探针（代码已删除，未遗留到产物目录）：
- 对 p01/p02 做**全帧逐像素**比较：ImageIO 解码出的 CGImage 字节（32bpp sRGB）与 `CGContext` 画入 `CVPixelBufferCreate(32BGRA, IOSurface)` 后的像素字节 **0 像素差异**（sRGB 与 DeviceRGB 两种 context 均如此；该 blit 只做通道重排，不改色值）。
- 但 Vision 在 Swift 里用 `VNImageRequestHandler(cvPixelBuffer:)` 与用 `VNImageRequestHandler(cgImage:)` 对同一像素内容会给出轻微不同的 confidence/文本（诊断探针在 p02 复现了差异；`cgImage` 路径与 Python sidecar 一致）。因此 §5.1 的 4 处文本差异和 24 处 confidence 差异来自 **Vision 对 `cvPixelBuffer` 与 `cgImage` 两种输入 handler 的内部处理差异**，不是本次像素 blit 有损或请求参数不一致。

---

## 6. 零拷贝评估（copy 点清单）

实际数据通路（`VisionOCR.swift::decodeImageToPixelBuffer` → `recognizeText`）：

```
PNG bytes
  └─[ImageIO CGImageSourceCreateWithData + CGImageSourceCreateImageAtIndex]─> CGImage
       （copy/解码 #1：ImageIO 解码出 1240×1753 sRGB 32bpp 位图，约 8.7 MB；
         PNG 压缩数据必须先解码，此步无法省；若最长边 >2048 则改走
         CGImageSourceCreateThumbnailAtIndex 硬件缩放，本语料未触发）
  └─[CGContext(sRGB, 32BGRA little-endian) draw]─> CVPixelBuffer
       （copy #2：显式整帧 blit 约 8.7 MB；实测 blitMs 在负载下 19.8–120.7 ms，
         低负载量级约 16–22 ms/页 ≈ 总耗时 4%–5%；这是本方案唯一额外整帧拷贝）
  └─[CVPixelBufferCreate: kCVPixelBufferIOSurfacePropertiesKey + Metal/Image/CGContext compatibility, 32BGRA]
       └─> VNImageRequestHandler(cvPixelBuffer:orientation:options:)
            （zero-copy handoff：10/10 页 CVPixelBufferGetIOSurface != nil
              ⇒ iosurfaceBacked=true；像素缓冲是 IOSurface-backed 且声明 Metal 兼容，
              Vision/Metal 可通过 IOSurface 直接映射，避免 Vision 再从 CPU 缓冲拷贝一份输入。
              注：Vision 内部仍可能拷贝做预处理，仅凭公开 API 无法观测/保证其内部零拷贝。）
```

**结论**：
- **并非端到端零拷贝**：仍有 ImageIO 解码（#1）与 CGImage→CVPixelBuffer 的 CPU blit（#2）两次像素级工作；其中 #2 是真正的内存拷贝，约 8.7 MB/页。
- **Vision 输入边界达成 zero-copy handoff**：`CVPixelBufferCreate` 带 IOSurface 属性并实测每页都是 IOSurface-backed，`VNImageRequestHandler(cvPixelBuffer:orientation:options:)` 直接消费该缓冲；相比 Python sidecar 的 `VNImageRequestHandler(cgImage:)`（Vision 需自行处理 CGImage/内部拷贝）少一次可控的中间拷贝路径。
- 若要进一步逼近零拷贝，可探索复用 `CVPixelBufferPool`/IOSurface（避免每页 `CVPixelBufferCreate` 的 ~16–20ms 固定成本）或让解码器直接把 PNG 解到目标缓冲；但先要验证 Vision 对不同 pixel format/色彩附件的文本一致性（见 §5）。

---

## 7. GO / NO-GO 与 fallback

### 判定
- **GO（带条件）**：SwiftPM + Apple Vision 原生 OCR 路径可行。构建/运行稳定，无第三方依赖（仅系统框架 Vision/ImageIO/CoreVideo/CoreGraphics）；box 检测 250/250 完全一致，文本框 98.4% 逐字一致，几何最大偏差 0.0037（<0.4% 归一化），逐字框 schema 与 Python sidecar 完全同形，10 页峰值内存 footprint ≈ 367 MiB（保守上界 ~380 MiB）。
- **NO-GO（仅针对两个更强主张）**：
  1. 不能宣称端到端 zero-copy——仍有 ImageIO 解码 + CGImage→CVPixelBuffer blit 一次显式整帧拷贝（约 8.7 MB/页，约总耗时 4–5%）。
  2. 不能宣称与现有 Python sidecar 文本 bit-identical——当前语料有 4/250 框各 1 字符差异（p02/p03/p06/p09 同一长行）以及 24/246 框 confidence 档位差异；对需要严格 entity 原文匹配的脱敏链路，这 4 处可能影响公司名/条款实体命中，必须由产品/验收方明确是否接受该漂移。

### Fallback
1. **要求文本与 Python oracle 完全一致时**：改回 Swift 内 `VNImageRequestHandler(cgImage:orientation:options:)` 路径（仍为纯 Swift、无 sidecar，只是放弃 CVPixelBuffer 的 IOSurface handoff；诊断显示该路径与 Python 结果对齐）。
2. **暂不接收任何差异时**：保留现有 Python sidecar 作为 OCR 服务（`POST /structure` 契约不变），Swift 侧仅做客户端/原型；等 golden 对比阈值和回归用例（把上述 4 行、24 个 confidence 差异固化进 `native/oracle` 对比）确认后再切 CVPixelBuffer 路径。
3. **并发策略**：默认顺序执行（concurrency=1）；若需要吞吐，先在空闲主机上实测 1/2/4 并发，当前证据不足以支持 4 并发作为默认。

### 建议下一步
1. 在空闲主机上复测 §3 延迟（尤其顺序 warm 单页与 4 并发），并固定语料快照版本（当前快照 MD5 见 §1）。
2. 由主会话/产品确认 OCR 文本漂移验收阈值：若接受 98.4% + 4 条已知 1 字差异 → 采用 CVPixelBuffer 路径并把这 4 条加入 golden 回归；若要求 100% 对齐 → 走 fallback #1（CGImage handler）后复测延迟与内存。
3. 实现层可优化 `CVPixelBufferCreate` 复用（Pool）以压缩 blit 固定成本，但需与 Vision 文本一致性回归一起验证。
