"""Signature YOLO11n: raw numeric parity + NMS pipeline + latency (lean)."""
from __future__ import annotations
import json, time
from pathlib import Path
import numpy as np
from PIL import Image
import onnxruntime as ort
import coremltools as ct
import torch
from ultralytics import YOLO
from ultralytics.data.augment import LetterBox

ROOT = Path(__file__).resolve().parents[4]
SPIKE = ROOT / "native/spikes/coreml"
IMG = ROOT / "native/corpus/image_contract.png"

def letterbox_1024(pil: Image.Image) -> np.ndarray:
    lb = LetterBox((1024, 1024), auto=False, scaleup=True, stride=32)
    return np.ascontiguousarray(lb(image=np.asarray(pil.convert("RGB"))))

report = {}
pil = Image.open(IMG).convert("RGB")
rgb = letterbox_1024(pil)
pil_lb = Image.fromarray(rgb)
x_nchw = np.ascontiguousarray((rgb.astype(np.float32) / 255.0).transpose(2, 0, 1)[None])

sess = ort.InferenceSession(str(SPIKE / "models/signature_yolo11n_1024.onnx"), providers=["CPUExecutionProvider"])
in_name = sess.get_inputs()[0].name
y_ort = sess.run(None, {in_name: x_nchw})[0]
raw_ml = ct.models.MLModel(str(SPIKE / "models/signature_yolo11n_1024_raw_fp32.mlpackage"), compute_units=ct.ComputeUnit.ALL)
spec_raw = raw_ml.get_spec()
raw_in = spec_raw.description.input[0].name
raw_out = spec_raw.description.output[0].name
out_raw = raw_ml.predict({raw_in: pil_lb})[raw_out]
report["raw"] = {
    "onnx_shape": list(y_ort.shape), "coreml_shape": list(out_raw.shape),
    "coreml_in_name": raw_in, "coreml_out_name": raw_out,
    "onnx_vs_coreml_max_abs_diff": float(np.max(np.abs(y_ort.reshape(-1) - out_raw.reshape(-1)))),
    "onnx_vs_coreml_mean_abs_diff": float(np.mean(np.abs(y_ort.reshape(-1) - out_raw.reshape(-1)))),
    "onnx_max_class_score": float(np.max(y_ort[0, 4])),
}
yolo = YOLO(str(SPIKE / "models/signature_yolo11n.pt"))
model = yolo.model.eval()
with torch.no_grad():
    y_pt = model(torch.from_numpy(x_nchw))
    if isinstance(y_pt, (tuple, list)): y_pt = y_pt[0]
    y_pt = y_pt.numpy()
report["raw"]["pt_vs_onnx_max_abs_diff"] = float(np.max(np.abs(y_pt.reshape(-1) - y_ort.reshape(-1))))

# Core ML NMS pipeline; check outputs at conf 0.2 and 0.01
nms_ml = ct.models.MLModel(str(SPIKE / "models/signature_yolo11n_1024_nms.mlpackage"), compute_units=ct.ComputeUnit.ALL)
pipe = {}
for cthr in (0.2, 0.05, 0.01):
    out = nms_ml.predict({"image": pil_lb, "iouThreshold": 0.7, "confidenceThreshold": cthr})
    confs = np.asarray(out["confidence"]).reshape(-1)
    coords = np.asarray(out["coordinates"]).reshape(-1, 4)
    pipe[str(cthr)] = {"confidence_shape": list(np.asarray(out["confidence"]).shape), "coordinates_shape": list(coords.shape),
                       "n_det": int(len(coords)), "top_conf": [float(v) for v in np.sort(confs)[::-1][:5]]}
report["pipeline"] = pipe
# random input raw parity (20 samples)
rng = np.random.default_rng(1)
diffs = []
for _ in range(10):
    rnd = rng.integers(0, 256, (1024, 1024, 3), dtype=np.uint8)
    xr = np.ascontiguousarray((rnd.astype(np.float32)/255.0).transpose(2,0,1)[None])
    yo = sess.run(None, {in_name: xr})[0]
    yc = raw_ml.predict({raw_in: Image.fromarray(rnd)})[raw_out]
    diffs.append(float(np.max(np.abs(yo.reshape(-1) - yc.reshape(-1)))))
report["raw"]["random10_max_abs_diff"] = max(diffs)

def bench(fn, n=12):
    for _ in range(2): fn()
    ts = []
    for _ in range(n):
        t0 = time.perf_counter(); fn(); ts.append((time.perf_counter()-t0)*1000)
    return {"median": float(np.median(ts)), "min": float(min(ts)), "p90": float(np.percentile(ts, 90))}
report["latency_ms"] = {}
report["latency_ms"]["ort_cpu"] = bench(lambda: sess.run(None, {in_name: x_nchw})[0])
report["latency_ms"]["coreml_raw_fp32_all"] = bench(lambda: raw_ml.predict({raw_in: pil_lb}))
report["latency_ms"]["coreml_nms_fp16_all"] = bench(lambda: nms_ml.predict({"image": pil_lb, "iouThreshold": 0.7, "confidenceThreshold": 0.2}))
for uname, units in [("coreml_raw_cpu_only", ct.ComputeUnit.CPU_ONLY), ("coreml_raw_cpu_and_ne", ct.ComputeUnit.CPU_AND_NE), ("coreml_raw_cpu_and_gpu", ct.ComputeUnit.CPU_AND_GPU)]:
    m = ct.models.MLModel(str(SPIKE / "models/signature_yolo11n_1024_raw_fp32.mlpackage"), compute_units=units)
    report["latency_ms"][uname] = bench(lambda m=m: m.predict({raw_in: pil_lb}))
xt = torch.from_numpy(x_nchw)
report["latency_ms"]["pt_cpu_forward"] = bench(lambda: model(xt), n=8)
try:
    if torch.backends.mps.is_available():
        mm = YOLO(str(SPIKE / "models/signature_yolo11n.pt")).model.eval().to("mps").half()
        xm = xt.to("mps").half()
        with torch.no_grad():
            report["latency_ms"]["pt_mps_half_forward"] = bench(lambda: mm(xm), n=8)
except Exception as e:
    report["latency_ms"]["pt_mps_error"] = str(e)
print(json.dumps(report, indent=2))
(SPIKE / "outputs/signature_eval.json").write_text(json.dumps(report, indent=2))
