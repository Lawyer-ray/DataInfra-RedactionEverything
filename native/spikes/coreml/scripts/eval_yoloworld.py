"""Evaluate YOLOWorld v2 Core ML NMS pipeline vs PyTorch/ONNX on corpus image."""
from __future__ import annotations
import json, time
from pathlib import Path
import numpy as np
from PIL import Image
import torch
import coremltools as ct
from ultralytics import YOLOWorld
from ultralytics.data.augment import LetterBox
from ultralytics.utils.nms import non_max_suppression

ROOT = Path(__file__).resolve().parents[4]
SPIKE = ROOT / "native/spikes/coreml"
prompts = json.loads((SPIKE / "outputs/yoloworld_prompts.json").read_text())
pil = Image.open(ROOT / "native/corpus/image_contract.png").convert("RGB")
lb = LetterBox((640, 640), auto=False, scaleup=True, stride=32)
rgb = np.ascontiguousarray(lb(image=np.asarray(pil)))
pil_lb = Image.fromarray(rgb)
x = np.ascontiguousarray((rgb.astype(np.float32)/255.0).transpose(2,0,1)[None])

# PyTorch with cached text feats (same as exported model)
m = YOLOWorld(str(SPIKE / "models/yolov8s-worldv2.pt"))
feats = np.load(SPIKE / "artifacts/yoloworld_txt_feats_40.npy")
m.model.txt_feats = torch.from_numpy(feats)
m.model.model[-1].nc = len(prompts)
m.model.names = {i: p for i, p in enumerate(prompts)}
m.model.eval()
model = m.model
with torch.no_grad():
    y_pt = model(torch.from_numpy(x))
    if isinstance(y_pt, (tuple, list)): y_pt = y_pt[0]
    y_pt_np = y_pt.numpy()
report = {"pt_raw_shape": list(y_pt_np.shape), "pt_top_class_raw": int(y_pt_np[0, 4:].max(axis=1).argmax())}

# Core ML pipeline
ml = ct.models.MLModel(str(SPIKE / "models/yoloworld_v2_640_40p_nms.mlpackage"), compute_units=ct.ComputeUnit.ALL)
spec = ml.get_spec()
report["coreml_inputs"] = [(i.name, i.type.WhichOneof("Type")) for i in spec.description.input]
report["coreml_outputs"] = [(o.name, o.type.WhichOneof("Type")) for o in spec.description.output]
out = ml.predict({"image": pil_lb, "iouThreshold": 0.7, "confidenceThreshold": 0.18})
conf = np.asarray(out["confidence"])
coords = np.asarray(out["coordinates"])
report["coreml_shapes"] = {"confidence": list(conf.shape), "coordinates": list(coords.shape)}
def top_dets(conf, coords, k=8):
    if len(coords) == 0: return []
    cls = conf.argmax(axis=1); sc = conf.max(axis=1)
    order = np.argsort(-sc)[:k]
    return [{"cls": int(cls[i]), "prompt": prompts[int(cls[i])] if int(cls[i]) < len(prompts) else "?",
             "conf": float(sc[i]), "xywh": [round(float(v), 5) for v in coords[i][:4]]} for i in order]
report["pt_top_score"] = float(y_pt_np[0, 4:].max())
# PyTorch NMS predictions via ultralytics wrapper for full parity on class scores/boxes
res = m.predict(source=pil_lb, conf=0.18, iou=0.7, imgsz=640, device="cpu", verbose=False)[0]
pt_boxes = res.boxes
report["pt_nms_count"] = len(pt_boxes)
report["pt_nms_top"] = [{"cls": int(k), "prompt": prompts[int(k)], "conf": float(c),
                         "xywh": [round(float(v), 5) for v in (float(a[0]+a[2])/2, float(a[1]+a[3])/2, float(a[2]-a[0]), float(a[3]-a[1]))]}
                        for a, c, k in list(zip(pt_boxes.xyxy.cpu().numpy()/640.0, pt_boxes.conf.cpu().numpy(), pt_boxes.cls.cpu().numpy()))[:8]]
report["coreml_nms_count"] = len(coords)
report["coreml_nms_top"] = top_dets(conf, coords)
# Also low-threshold parity
for thr in (0.05, 0.01):
    o2 = ml.predict({"image": pil_lb, "iouThreshold": 0.7, "confidenceThreshold": thr})
    c2 = np.asarray(o2["confidence"]); b2 = np.asarray(o2["coordinates"])
    report[f"coreml_n_{thr}"] = len(b2)
    if len(b2):
        cls = c2.argmax(axis=1); sc = c2.max(axis=1); i = int(np.argmax(sc))
        report[f"coreml_top_{thr}"] = {"cls": int(cls[i]), "prompt": prompts[int(cls[i])] if int(cls[i]) < len(prompts) else "?", "conf": float(sc[i]), "xywh": [round(float(v),5) for v in b2[i][:4]]}
# Latency
def bench(fn, n=12):
    for _ in range(2): fn()
    ts = []
    for _ in range(n):
        t0 = time.perf_counter(); fn(); ts.append((time.perf_counter()-t0)*1000)
    return {"median": float(np.median(ts)), "min": float(min(ts)), "p90": float(np.percentile(ts, 90))}
report["latency_ms"] = {}
report["latency_ms"]["coreml_nms_all"] = bench(lambda: ml.predict({"image": pil_lb, "iouThreshold": 0.7, "confidenceThreshold": 0.18}))
for uname, units in [("coreml_nms_cpu_only", ct.ComputeUnit.CPU_ONLY), ("coreml_nms_cpu_and_ne", ct.ComputeUnit.CPU_AND_NE), ("coreml_nms_cpu_and_gpu", ct.ComputeUnit.CPU_AND_GPU)]:
    mm = ct.models.MLModel(str(SPIKE / "models/yoloworld_v2_640_40p_nms.mlpackage"), compute_units=units)
    report["latency_ms"][uname] = bench(lambda mm=mm: mm.predict({"image": pil_lb, "iouThreshold": 0.7, "confidenceThreshold": 0.18}))
xt = torch.from_numpy(x)
report["latency_ms"]["pt_cpu_forward"] = bench(lambda: model(xt), n=6)
try:
    if torch.backends.mps.is_available():
        mm2 = YOLOWorld(str(SPIKE / "models/yolov8s-worldv2.pt")).model
        mm2.txt_feats = torch.from_numpy(feats); mm2.model[-1].nc = len(prompts); mm2.eval().to("mps").half()
        xm = xt.to("mps").half()
        with torch.no_grad():
            report["latency_ms"]["pt_mps_half_forward"] = bench(lambda: mm2(xm), n=6)
except Exception as e:
    report["latency_ms"]["pt_mps_error"] = str(e)
print(json.dumps(report, indent=2))
(SPIKE / "outputs/yoloworld_eval.json").write_text(json.dumps(report, indent=2))
