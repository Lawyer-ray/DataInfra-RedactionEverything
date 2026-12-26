"""Evaluate PP-LCNet doc-orientation ONNX vs Core ML on corpus images."""
from __future__ import annotations
import json, time, sys
from pathlib import Path
import cv2
import numpy as np
import onnxruntime as ort
import coremltools as ct
from PIL import Image

ROOT = Path(__file__).resolve().parents[4]
MODEL_DIR = ROOT / "backend/models/vision/doc_orientation"
SPIKE = ROOT / "native/spikes/coreml"
_MEAN = np.array([0.485, 0.456, 0.406], dtype=np.float32)
_STD = np.array([0.229, 0.224, 0.225], dtype=np.float32)

def preprocess(image: Image.Image, size: int = 224) -> np.ndarray:
    rgb = image.convert("RGB") if image.mode != "RGB" else image
    arr = np.asarray(rgb)
    h, w = arr.shape[:2]
    scale = 256.0 / float(min(h, w))
    nw, nh = max(1, int(round(w * scale))), max(1, int(round(h * scale)))
    resized = cv2.resize(arr, (nw, nh), interpolation=cv2.INTER_LINEAR)
    left, top = max(0, (nw - size) // 2), max(0, (nh - size) // 2)
    crop = resized[top:top+size, left:left+size]
    if crop.shape[0] < size or crop.shape[1] < size:
        padded = np.zeros((size, size, 3), dtype=np.uint8); padded[:crop.shape[0], :crop.shape[1]] = crop; crop = padded
    norm = (crop.astype(np.float32) / 255.0 - _MEAN) / _STD
    return np.ascontiguousarray(norm.transpose(2, 0, 1)[np.newaxis, ...])

def theta(scores):
    a = np.asarray(scores, dtype=np.float32).reshape(-1)[:4]
    e = np.exp(a - a.max()); p = e / e.sum()
    return (0, 90, 180, 270)[int(p.argmax())], float(p.max())

images = [ROOT / "native/corpus/image_contract.png"] + sorted((ROOT / "native/corpus/scanned_10p_pages").glob("p0[1-3].png"))
sess = ort.InferenceSession(str(MODEL_DIR / "inference.onnx"), providers=["CPUExecutionProvider"])
in_name = sess.get_inputs()[0].name
models = {}
for name, p in [("fp16", "doc_orientation_fp16.mlpackage"), ("fp32", "doc_orientation_fp32.mlpackage")]:
    models[name] = ct.models.MLModel(str(SPIKE / "models" / p), compute_units=ct.ComputeUnit.ALL)

report = {"inputs": {}, "diff": {}, "latency_ms": {}}
inputs = []
for p in images:
    x = preprocess(Image.open(p))
    inputs.append(x)
    y_ort = sess.run(None, {in_name: x})[0]
    row = {"ort": y_ort.reshape(-1).tolist(), "ort_angle": theta(y_ort)}
    for name, m in models.items():
        out = m.predict({"x": x})["scores"]
        row[name] = {"out": out.reshape(-1).tolist(), "angle": theta(out),
                     "max_abs_diff": float(np.max(np.abs(out.reshape(-1) - y_ort.reshape(-1))))}
    report["inputs"][p.name] = row
# deterministic random diff over 20 inputs
rng = np.random.default_rng(0)
diffs = {"fp16": [], "fp32": []}
for i in range(20):
    x = rng.standard_normal((1,3,224,224)).astype(np.float32)
    y = sess.run(None, {in_name: x})[0].reshape(-1)
    for name, m in models.items():
        out = m.predict({"x": x})["scores"].reshape(-1)
        diffs[name].append(float(np.max(np.abs(out - y))))
report["diff"] = {k: {"max": max(v), "mean": float(np.mean(v))} for k, v in diffs.items()}
# latency: 30 runs after 3 warmups on first corpus input
x = inputs[0]
for name, fn in [
    ("ort_cpu_2threads", lambda: sess.run(None, {in_name: x})[0]),
    ("coreml_fp16_all", lambda: models["fp16"].predict({"x": x})["scores"]),
    ("coreml_fp32_all", lambda: models["fp32"].predict({"x": x})["scores"]),
]:
    for _ in range(3): fn()
    ts = []
    for _ in range(30):
        t0 = time.perf_counter(); fn(); ts.append((time.perf_counter()-t0)*1000)
    report["latency_ms"][name] = {"median": float(np.median(ts)), "p90": float(np.percentile(ts, 90)), "min": float(min(ts))}
# CPU_ONLY latency
for units_name, units in [("coreml_fp16_cpu_only", ct.ComputeUnit.CPU_ONLY), ("coreml_fp16_cpu_and_ne", ct.ComputeUnit.CPU_AND_NE), ("coreml_fp16_cpu_and_gpu", ct.ComputeUnit.CPU_AND_GPU)]:
    m = ct.models.MLModel(str(SPIKE / "models/doc_orientation_fp16.mlpackage"), compute_units=units)
    for _ in range(3): m.predict({"x": x})
    ts = []
    for _ in range(30):
        t0 = time.perf_counter(); m.predict({"x": x}); ts.append((time.perf_counter()-t0)*1000)
    report["latency_ms"][units_name] = {"median": float(np.median(ts)), "p90": float(np.percentile(ts, 90)), "min": float(min(ts))}
print(json.dumps(report, indent=2))
(SPIKE / "outputs/orientation_eval.json").write_text(json.dumps(report, indent=2))
