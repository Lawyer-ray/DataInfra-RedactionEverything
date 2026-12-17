# SPIKE 2 — Core ML conversion feasibility (macOS native rewrite)

> Date: 2026-12-16 · Machine: MacBook Pro M1 Pro 16 GB, macOS 26.7.3 (25G342), arm64 · Repo branch: `feat/macos-native-rewrite`
> Scope: evaluate Core ML conversion and runtime fallbacks for the four vision models currently used by
> `backend/scripts/mac_visual_server.py`. Read-only model sources in `backend/models/vision/`; all artifacts
> under `native/spikes/coreml/`.

## 0. Environment & toolchain

| Item | Value |
|---|---|
| Isolated venv | `native/spikes/coreml/.venv-coreml` (Python 3.11.14, `uv venv --python 3.11`) |
| coremltools | 9.0 |
| onnx / onnxruntime | 1.23.2 / 1.32.0 (same version as `.venv-vision`) |
| torch / ultralytics | 2.15.0 / 8.4.236 (installed in spike venv for export; `.venv-vision` untouched) |
| numpy | 2.3.5 (pinned because ultralytics coreml export requires `<=2.3.5`; coremltools 9 issue #2633 with 2.4.x) |
| Other packages | onnx2torch 1.5.15, onnxslim 0.1.100, opencv-python-headless 5.1.0, pillow 13.0.0 |
| Note | coremltools warns "Torch 2.15.0 has not been tested"; conversion succeeded for orientation/signature/YOLOWorld |
| Network | PyPI, GitHub, Ultralytics CLIP (`git+https://github.com/ultralytics/CLIP.git`, cached `~/.cache/clip/ViT-B-32.pt` 354 MB) reachable |

Setup commands:

```bash
cd /Users/huangsong21/Downloads/Coding/AI/DataInfra-RedactionEverything
uv venv --python 3.11 native/spikes/coreml/.venv-coreml
uv pip install --python native/spikes/coreml/.venv-coreml/bin/python \
  coremltools onnx onnxruntime numpy pillow onnx2torch
uv pip install --python native/spikes/coreml/.venv-coreml/bin/python "numpy==2.3.5" \
  "ultralytics==8.4.236" opencv-python-headless onnxslim
# ultralytics auto-installed clip (from git) on first set_classes() call
```

`.venv-vision` lacks the `onnx` Python package (`import onnx` fails); to keep it read-only I did `.pt -> ONNX`
exports in `.venv-coreml` (same torch 2.15.0 / ultralytics 8.4.236). `.venv-vision` was only read for inspection.

Artifacts/dirs (all under `native/spikes/coreml/`):
`scripts/` (reproducible conversion/eval scripts), `models/` (`.pt` copies, ONNX, `.mlpackage`), `artifacts/`
(intermediate ONNX/TorchScript/txt_feats), `outputs/*.json` (raw eval JSON), `ort-fallback/` (ORT release).

> **Not tracked in git** (`.gitignore`, reproducible from the scripts here): `models/`, `artifacts/`,
> `ort-fallback/onnxruntime-osx-arm64-1.32.0/` + `*.tgz` + compiled `test_ort`/`test_ort_swift` +
> `ORTModule/onnxruntime_c_api.h`. The `.pt` sources live in `backend/models/vision/`
> (`python backend/scripts/download_mac_vision_models.py`); `yolov8s-worldv2.pt` comes from the
> backend weights setup. For the app pipeline use `native/scripts/convert_coreml_models.py`
> (writes the three tracked-config `.mlpackage` to `native/models/vision/`, also untracked).

---

## 1. doc_orientation — PP-LCNet_x1_0_doc_ori (`inference.onnx`) — **GO**

Source: `backend/models/vision/doc_orientation/inference.onnx` (6.79 MB, opset 7, IR 3, 307 nodes,
**0 initializers, 156 Constant nodes**; input `x` = `[DynamicDimension.0,3,224,224]`, output
`fetch_name_0` = `[DynamicDimension.1,4]`).

Conversion path (all in `.venv-coreml`): coremltools 9 has **no ONNX frontend**, so:
1. Load ONNX → fold 156 `Constant` nodes into initializers → add initializers as graph inputs (needed for IR 3)
   → make batch dim static 1 → `onnx.version_converter.convert_version(m, 13)` → save + `shape_inference`.
2. `onnxslim.slim` → 102 nodes / 67 initializers (folds Paddle `Cast`/`Reshape` shape constants; without slimming
   `onnx2torch` fails: `BatchNorm spatial_rank == -2` because shape inference loses shapes after Cast→Reshape).
3. `onnx2torch.convert` → TorchScript trace `(1,3,224,224)` → `ct.convert(..., convert_to="mlprogram",
   minimum_deployment_target=ct.target.macOS13, inputs=[ct.TensorType(name="x", shape=(1,3,224,224))],
   outputs=[ct.TensorType(name="scores", dtype=np.float32)])` with FP16 and FP32 `compute_precision`,
   `compute_units=ct.ComputeUnit.ALL`.

Output artifacts:
- `models/doc_orientation_fp16.mlpackage` (3.43 MB)
- `models/doc_orientation_fp32.mlpackage` (6.76 MB)

Accuracy vs original ONNX Runtime (CPU, 2 threads), 4 corpus inputs + 20 random inputs:

| Variant | Corpus max abs diff | Random max abs diff | Top-1 / angle |
|---|---:|---:|---|
| Core ML FP16 | 0.001114 | 0.000854 (mean 0.00046) | angle 0°, conf 0.44973 vs ORT 0.45001 (same) |
| Core ML FP32 | 1.3e-8 | 2.1e-7 (mean 1.1e-7) | identical |

Latency (30 runs after warmup, median): ORT CPU 2 threads **3.72 ms**; Core ML FP16 ALL **0.67 ms**
(CPU_ONLY 1.92 ms, CPU_AND_NE 0.69 ms, CPU_AND_GPU 1.92 ms); Core ML FP32 ALL 7.04 ms.
(All 4 synthetic corpus pages classify as 0°/0.45; no rotated fixture was used — see risks.)

Verdict: **GO** — small, ~5x faster than ORT, FP16 diff ~1e-3. Keep FP32 if exact logits matter.

---

## 2. signature_yolo11n.pt (ultralytics YOLO11n, 1 class "signature") — **GO (conditional)**

Source: `backend/models/vision/signature_yolo11n.pt` (5.46 MB, `nc=1`, `names={0:'signature'}`, trained imgsz 640;
server uses `imgsz=1024`, `conf=0.2`).

ONNX export (`.venv-coreml`):
```bash
YOLO("native/spikes/coreml/models/signature_yolo11n.pt").export(   # copy of backend/models/vision/signature_yolo11n.pt
  format="onnx", imgsz=1024, opset=17, simplify=False, nms=False, device="cpu")
```
→ `models/signature_yolo11n_1024.onnx` (10.83 MB; opset 17, IR 8, 355 nodes; input `images` `[1,3,1024,1024]`;
output `output0` `[1,5,21504]`; ops Conv/Mul/Sigmoid/Concat/Add/Reshape/Split/MaxPool/Transpose/MatMul/Softmax/
Resize/Div/Slice/Sub/Shape/Gather).

Core ML (ultralytics 8.4.236 exporter in `.venv-coreml`, `coremltools 9.0`):
```python
m = YOLO("native/spikes/coreml/models/signature_yolo11n.pt")   # copy of backend/models/vision/signature_yolo11n.pt
m.export(format="coreml", imgsz=1024, nms=False, device="cpu")  # raw FP32, output renamed var_1222
m.export(format="coreml", imgsz=1024, nms=True,  device="cpu")  # NMS pipeline, FP16 (quantize=16)
```
Artifacts:
- `models/signature_yolo11n_1024_raw_fp32.mlpackage` (10.75 MB; ImageType input `image` 1024×1024 RGB
  scale 1/255; output `var_1222` `[1,5,21504]`)
- `models/signature_yolo11n_1024_nms.mlpackage` (5.47 MB; Pipeline inputs `image`, `iouThreshold`,
  `confidenceThreshold`; outputs `confidence` `[N,80]` padded from 1 class, `coordinates` `[N,4]` normalized xywh)

Accuracy (same letterboxed 1024×1024 corpus image; PIL uint8/255 input so both see identical pixels):
- Raw FP32 Core ML vs ONNX: **max abs diff 0.001831**, mean 1.71e-5 (random 10 images max 0.001770).
- PyTorch `.pt` vs exported ONNX: max abs diff 0.003418 (export/fusion rounding).
- Pipeline NMS (FP16): on `image_contract.png`, `onnx_max_class_score = 0.0157`; both ONNX NMS and Core ML
  pipeline give **0 detections at conf 0.2 and 0.05** (the synthetic corpus signature is not detected by this
  model), and **1 detection at conf 0.01** (Core ML confidence 0.0149). Detection-count parity holds at
  thresholds tested, but there is no high-confidence positive fixture (see risks).

Latency (median, 12 runs after warmup):
| Backend | ms |
|---|---:|
| Core ML raw FP32, ALL | **15.29** |
| Core ML NMS pipeline FP16, ALL | **13.24** |
| Core ML raw FP32, CPU_ONLY | 74.24 |
| Core ML raw FP32, CPU_AND_NE | 75.50 (no ANE gain → GPU/CPU path) |
| PyTorch MPS FP16 forward | 19.45 |
| ONNX Runtime CPU (default threads) | 151.38 (observed 151–275 across runs) |
| PyTorch CPU forward | 259.77 |

Verdict: **GO (conditional)** — conversion is clean and ~1.5–15x faster than PyTorch MPS/CPU, FP16 pipeline
works. Condition: validate against a real signature-bearing fixture; remember Core ML NMS pipeline is fixed input
1024×1024 (letterbox + coordinate unmap must be done in Swift; `image` is already-scaled pixels, not letterboxed
by CoreML). For NMS parity keep `iouThreshold`/`confidenceThreshold` explicit.

---

## 3. yolov8s-worldv2.pt (YOLOWorld + CLIP ViT-B/32) — **CONDITIONAL GO**

Source: `backend/models/vision/yolov8s-worldv2.pt` (25.92 MB, `WorldModel`, 80 COCO classes placeholder,
`txt_feats` `(1,80,512)`, `clip_model=None` until `get_text_pe` loads cached `~/.cache/clip/ViT-B-32.pt`, 354 MB).
Server behavior (`mac_visual_server.py`): maps 65 Chinese/slug categories to **40 unique English prompts**
(`_ZH_OR_SLUG_TO_PROMPTS`), computes `txt_feats = model.model.get_text_pe(prompts, cache_clip_model=True)`,
sets `model.txt_feats`, `head.nc = len(prompts)`, runs on MPS FP16 with `_bucket_imgsz` = 640 / 896 / 1024.
Custom unknown labels are passed through as raw prompt strings (open vocabulary).

ONNX export (`.venv-coreml`, cached CLIP, 40 prompts; prompt order saved in
`outputs/yoloworld_prompts.json`, features in `artifacts/yoloworld_txt_feats_40.npy`):
```python
m = YOLOWorld("native/spikes/coreml/models/yolov8s-worldv2.pt")   # copy of backend/models/vision/yolov8s-worldv2.pt
m.model.set_classes(prompts, cache_clip_model=True)   # 23.3 s incl CLIP load/encode; txt_feats (1,40,512)
m.model.names = {i: p for i, p in enumerate(prompts)}
m.export(format="onnx", imgsz=640, opset=17, simplify=False, nms=False, device="cpu")
```
→ `models/yolov8s-worldv2_640_40p.onnx` (51.31 MB; opset 17, IR 8, 506 nodes; input `images` `[1,3,640,640]`;
output `output0` `[1,44,8400]` = 4 box + 40 class; ops include `ReduceL2`, `Exp`, `Where`, `ConstantOfShape`,
`Equal` from contrastive head).

Core ML export (ultralytics exporter; 40 prompt embeddings baked into the traced graph):
```python
m.export(format="coreml", imgsz=640, nms=True, device="cpu")
```
Warning emitted but export succeeded (v2):
`WARNING ⚠️ YOLOWorld (original version) export is not supported to any format. YOLOWorldv2 models ... support export to (torchscript, onnx, openvino, engine, coreml)`.
→ `models/yoloworld_v2_640_40p_nms.mlpackage` (25.20 MB; 8.04 s export; Pipeline inputs `image` 640×640 RGB,
`iouThreshold`, `confidenceThreshold`; outputs `confidence` `[N,80]` — 40 classes padded to multiple of 80 —
and `coordinates` `[N,4]` normalized xywh; FP16 via `quantize=16`).

Accuracy (corpus `image_contract.png`, letterboxed 640, conf 0.05, iou 0.7):
| Backend | top class | score | count@0.05 | xywh |
|---|---|---:|---:|---|
| PyTorch (cached `txt_feats`) | 34 `qr code` | 0.10711 | 1 | 0.66034, 0.85581, 0.12730, 0.12342 |
| Core ML pipeline FP16 | 34 `qr code` | 0.109375 | 1 | 0.66016, 0.85547, 0.12732, 0.12305 |
| Δ | same class | +0.00227 | same | ≤0.0004 normalized |

At conf 0.18 both give 0 detections (corpus max score 0.107); at conf 0.01 Core ML returns 3 vs PyTorch 2
(extra low-confidence FP16/NMS edge box). Raw ONNX export produced identical PyTorch output shape `(1,44,8400)`.

Latency (median): Core ML ALL **8.02 ms** (CPU_ONLY 65.72 ms; CPU_AND_NE 8.72 ms; CPU_AND_GPU 18.31 ms);
PyTorch MPS FP16 forward 23.63 ms; PyTorch CPU forward 135.62 ms.

Verdict: **CONDITIONAL GO** — the detector + NMS converts and runs ~3x faster than MPS, but:
1. **Prompt set is baked**: `txt_feats` `(1,40,512)` is a constant in the graph; runtime open vocabulary
   (custom labels outside the 40 table prompts) requires either re-exporting per prompt set or converting the
   CLIP ViT-B/32 text encoder separately (not attempted; 354 MB checkpoint). For the current server's fixed
   `_ZH_OR_SLUG_TO_PROMPTS` map this is acceptable: bake all 40 and select class indices in Swift.
2. **Fixed 640×640 input**: server buckets by image size (`640/896/1024`). Either export 3 fixed-shape models
   (simple, +2×25 MB) or try ultralytics `dynamic=True` (`ct.RangeDim` image shape; not tested in this spike).
3. Output class vector is padded 80; map indices `<40` via `yoloworld_prompts.json`; `confidence` class labels
   are available in pipeline NMS model metadata (and `yoloworld_prompts.json` order).
4. Primary fallback if dynamic prompts/shapes become mandatory: ONNX Runtime C++ (below) on the 51 MB ONNX
   still requires fixed 40-class export for fixed prompt sets; dynamic CLIP text encoder remains the missing
   piece in either runtime.

---

## 4. pp_doclayoutv3 / PP-DocLayoutV3.onnx (+ `.onnx.data`) — **NO-GO (via tested path; keep ONNX Runtime)**

Source: `backend/models/vision/pp_doclayoutv3/PP-DocLayoutV3.onnx` (5.09 MB) + `PP-DocLayoutV3.onnx.data`
(136.77 MB external weights); config `d_model=256`, 6 decoder layers, 300 queries, 25 classes,
`seal=label 20`. ONNX: opset 18, IR 10, input `pixel_values` `['batch',3,800,800]`, outputs `logits` `[1,300,25]`,
`pred_boxes` `[1,300,4]`, `out_masks` `[1,300,200,200]` (48 MB unused by seal detector), `order_logits`
`[1,300,300]`. Op histogram includes `GridSample` (18), `ScatterElements` (4), `Trilu` (6), `TopK` (1),
`GatherND` (1), `GatherElements` (1), `Range` (1), `Where` (8), `LayerNormalization` (28), `Resize` (8).

Conversion attempts:
1. **Direct coremltools 9.0 ONNX input**:
   `ct.convert(".../PP-DocLayoutV3.onnx", convert_to="mlprogram")` →
   `ValueError: Unable to determine the type of the model ... source ... from one of ["tensorflow","pytorch","milinternal"]`.
   coremltools 9.0 has no ONNX frontend (docstring confirms only TF/PyTorch).
2. **ONNX → onnxslim → onnx2torch → TorchScript**:
   - load external data: 0.80 s; `onnxslim.slim` took **19.26 s** (kept 1338 nodes).
   - `onnx2torch.convert` → `NotImplementedError: Converter is not implemented
     (OperationDescription(domain='', operation_type='Pad', version=18))` — stops at the first unsupported op;
     remaining DETR ops (`GridSample`, `Trilu`, `ScatterElements`, `TopK`, `GatherND`, multi-output `LayerNorm`)
     are also high-risk/unsupported in onnx2torch and some in Core ML MIL.
3. **Alternative not tested**: convert the HuggingFace PyTorch `PPDocLayoutV3ForObjectDetection` directly
   (coremltools PyTorch frontend) and slice outputs to `logits`/`pred_boxes` only. Worth a follow-up spike if
   Core ML is required for this model; also consider dropping `out_masks`/`order_logits` from ONNX graph to cut
   latency/output memory (seal postprocess uses only `logits` + `pred_boxes`).

ONNX Runtime CPU baseline (Python ORT 1.32.0, 4 threads, 800×800 zeros, 3 runs): session load 0.44 s;
inference **0.93–1.08 s** (1.08, 1.00, 0.93 s). This is the slowest model by far; native app must run it
off-main / overlap like the Python sidecar (`ThreadPoolExecutor`), and ideally prune unused outputs.

Verdict: **NO-GO for Core ML via current ONNX** — use **ONNX Runtime C++ fallback** (validated below) or
re-attempt via HF PyTorch route. Apple Vision has no drop-in 25-class document-layout model; existing native
Vision path covers faces/barcodes/doc-segmentation only, not semantic seal layout.

---

## 5. Fallback: ONNX Runtime from Swift / C++ on macOS arm64 — **GO**

Homebrew: `brew info onnxruntime` → stable **1.32.0**, bottled (`arm64_tahoe` bottle URL
`https://ghcr.io/v2/homebrew/core/onnxruntime/blobs/sha256:4d1a1a90456c57cb4ec6a8a2aabaef4ffe14995dde54de10a0c75e9ee21e0135`),
**not installed** (avoided modifying host). GitHub Releases asset:

- URL: `https://github.com/microsoft/onnxruntime/releases/download/v1.32.0/onnxruntime-osx-arm64-1.32.0.tgz`
- HTTP 200, **Content-Length 38,721,388 bytes (~36.9 MiB)**; extracted 148 MB
  (includes `lib/*.dSYM` debug symbols and `testdata/`; `lib` 146 MB, `include` 1.1 MB)
- Contents include `lib/libonnxruntime.dylib` → `libonnxruntime.1.32.0.dylib` (47,589,736 bytes,
  `lipo -info`: arm64), `include/onnxruntime_c_api.h`, `include/onnxruntime_cxx_api.h`,
  `include/coreml_provider_factory.h`, `include/cpu_provider_factory.h`, `lib/cmake/onnxruntime/*.cmake`,
  `lib/pkgconfig/libonnxruntime.pc`, `testdata/libcustom_op_library.dylib`.

C++ validation (compiled & ran in `native/spikes/coreml/ort-fallback/`; the ORT release itself is untracked —
fetch it with `bash native/scripts/fetch_ort.sh` and extract under `native/spikes/coreml/ort-fallback/onnxruntime-osx-arm64-1.32.0/`, then copy `include/onnxruntime_c_api.h` to `ORTModule/`):
```bash
clang++ -std=c++17 -O2 test_ort.cc -I$DIR/include -L$DIR/lib -lonnxruntime \
  -Wl,-rpath,$PWD/$DIR/lib -o test_ort
./test_ort ../../../../backend/models/vision/doc_orientation/inference.onnx
# input=x output=fetch_name_0
# output_elems=4 first=0.254596
```
`otool -L test_ort`: `@rpath/libonnxruntime.1.dylib (compatibility version 1.0.0, current version 1.32.0)` —
C++/C API works on macOS 26.7.3 arm64.

Swift validation (C API via bridging header, compiled & ran):
```bash
swiftc -O swift_ort_c.swift -import-objc-header bridge.h -Xcc -I$DIR/include \
  -L$DIR/lib -lonnxruntime -Xlinker -rpath -Xlinker $PWD/$DIR/lib -o test_ort_swift
./test_ort_swift ../../../../backend/models/vision/doc_orientation/inference.onnx
# CreateEnv status=ok env=true
# CreateSession status=ok session=true
# input0=x
```
(`bridge.h` just `#include "onnxruntime_c_api.h"`; alternatively a modulemap exposing `onnxruntime_c_api.h`
with `-I include` works — direct `import` requires shipping headers in module map. SwiftPM binary target can
vendor the dylib + header; C++ wrapper header (`onnxruntime_cxx_api.h`) is header-only over the same dylib.)

Notes: the release `lib/` is 146 MB mostly dSYM; strip to the 47.6 MB dylib (or use Homebrew's bottle / SwiftPM
binary artifact) in a real app. `coreml_provider_factory.h` is present if an ORT CoreML EP is ever desired
(not needed for these models; CPU EP runs all four ONNX models, and Core ML native is faster where converted).
No additional system deps beyond macOS dylibs (`libc++`, `libSystem`).

---

## 6. Summary — GO/NO-GO table

| Model | Source | Core ML conversion | Accuracy vs reference | Core ML latency (ms, ALL) | Reference latency (ms) | Verdict |
|---|---|---|---|---|---|---|
| PP-LCNet doc orientation | `inference.onnx` (opset 7) | via fold + opset13 + onnxslim + onnx2torch → TorchScript → mlprogram (FP16/FP32) | FP16 max Δ 0.0011; FP32 1.3e-8; top-1 identical | **0.67** (FP16) / 7.04 (FP32) | ORT CPU 3.72 | **GO** (prefer FP16; validate rotated pages) |
| signature_yolo11n | `.pt` → ONNX opset17 1024 → Core ML NMS pipeline FP16 (raw FP32 also exported) | clean, ultralytics exporter | raw max Δ 0.00183 (FP32); pipeline count parity at tested thresholds | **13.24** (NMS FP16) / 15.29 raw FP32 | MPS 19.45; CPU 259.8; ORT 151.4 | **GO (conditional on real positive fixture)** |
| yolov8s-worldv2 (40 prompts) | `.pt` + CLIP text feats → ONNX opset17 640 → Core ML NMS pipeline FP16 | clean with ultralytics exporter; warning re "original version" export but succeeds | top class 34 same, score 0.1094 vs 0.1071 (Δ 0.0023), box Δ ≤0.0004; count 1 vs 1 @0.05 | **8.02** | MPS 23.63; CPU 135.6 | **CONDITIONAL GO** — fixed 40 prompts + fixed 640; dynamic prompts need CLIP encoder or re-export |
| PP-DocLayoutV3 | `PP-DocLayoutV3.onnx` + 136.8 MB `.data`, opset 18 | **NO** — coremltools no ONNX frontend; onnx2torch fails at `Pad` v18 (plus GridSample/Trilu/Scatter/TopK risk) | n/a (not converted) | n/a | ORT CPU 4 threads 930–1080 ms | **NO-GO via ONNX path** — use ORT C++ fallback; retry HF PyTorch route if needed |
| ONNX Runtime fallback | v1.32.0 `onnxruntime-osx-arm64` tgz (36.9 MiB, 47.6 MB arm64 dylib + C/C++ headers) | n/a | exact ONNX semantics | n/a | C++ & Swift link/run verified | **GO** — viable for DocLayoutV3 (and any uncoverted ONNX) |

## 7. Recommendation

1. **Native app default**: ship **Core ML** for doc orientation (FP16), signature YOLO11n (NMS pipeline, FP16,
   1024×1024), and YOLOWorld v2 (NMS pipeline, FP16, 640×640 with the 40 server prompts baked; add 896/1024
   exports or test `dynamic=True` for other buckets). This eliminates Python/torch/MPS and gives 2–5x lower
   latency on M1 Pro; all three convert with coremltools 9.0 + ultralytics 8.4.236.
2. **Keep an ONNX Runtime C++ (or Swift C-API) path** in the app for **PP-DocLayoutV3** (seal detection), since
   its ONNX conversion is blocked by onnx2torch/Core ML MIL constraints and ORT gives exact semantics (0.93–1.08 s
   CPU; run in background, overlap with other detectors as the Python sidecar does). Vendor the 1.32.0 arm64
   dylib + headers or use Homebrew bottle; no conversion needed.
3. **Do not replace with Apple Vision**: Vision already covers faces/barcodes/doc-segmentation/OCR, but has no
   equivalent for 25-class document layout/seal semantics, YOLOWorld open-vocabulary detection, signature YOLO,
   or PP-LCNet orientation; keep Vision as complement, not replacement.
4. **Follow-ups / risks**:
   - Core ML models need Swift-side preprocessing parity: doc orientation = short-side 256 + center crop 224 +
     ImageNet mean/std (not a Core ML ImageType config); signature/YOLOWorld = letterbox to fixed 1024/640 with
     pad 114, RGB, scale 1/255, then unmap xywh coordinates.
   - Signature model yielded **0 detections** on synthetic corpus at conf≥0.05 (max score 0.0157); validate
     with real signed documents before relying on it. YOLOWorld corpus is also weak (top prompt `qr code` at
     0.107); prompt-padding (80) and FP16 NMS edge cases need production thresholds/retests.
   - YOLOWorld dynamic/open-vocabulary labels remain unresolved for a fully native app: baked 40 prompts cover
     the current `_ZH_OR_SLUG_TO_PROMPTS` table only; custom labels need CLIP ViT-B/32 text encoder conversion
     (untested) or an ONNX/ORT path with runtime `txt_feats`.
   - PP-DocLayoutV3 ONNX outputs include a 48 MB `out_masks` tensor unused by seal detection; pruning it from the
     ONNX graph / ORT output list is recommended before native integration.
   - The orientation corpus has no rotated examples (all predict 0°); add rotated fixture tests before acceptance.
   - coremltools 9.0 with torch 2.15 prints an untested-version warning; conversions succeeded, but pin torch
     2.7/2.8 or re-verify if reproducibility issues arise. numpy must stay ≤2.3.5 for the ultralytics exporter.
   - `.venv-vision` was left read-only (it has no `onnx` package); all exports used the isolated `.venv-coreml`.

## 8. Reproduction scripts (under `native/spikes/coreml/scripts/`)

| Script | Purpose |
|---|---|
| `eval_orientation.py` | ORT vs Core ML FP16/FP32 accuracy, latency across compute units |
| `eval_signature.py` | ONNX export vs PyTorch raw parity, Core ML raw FP32/NMS FP16 parity, latency |
| `convert_yoloworld.py` | Extract 40 prompts from `mac_visual_server.py`, CLIP `txt_feats`, Core ML NMS export |
| `eval_yoloworld.py` | PyTorch vs Core ML detection parity + latency |
| `try_doclayout.py` | Records coremltools direct-ONNX and onnxslim/onnx2torch failures |
| `../ort-fallback/test_ort.cc`, `swift_ort_c.swift` | C++ and Swift link/run checks against ONNX Runtime 1.32.0 dylib |

Raw result JSON: `native/spikes/coreml/outputs/{orientation_eval,signature_eval,yoloworld_eval,doclayout_attempt}.json`.
