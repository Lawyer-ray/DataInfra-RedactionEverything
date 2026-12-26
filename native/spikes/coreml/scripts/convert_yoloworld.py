"""Export YOLOWorld v2 (40 server prompts) to Core ML (NMS pipeline) and ONNX."""
from __future__ import annotations
import ast, json, os, time
from pathlib import Path
import numpy as np
from ultralytics import YOLOWorld

ROOT = Path(__file__).resolve().parents[4]
SPIKE = ROOT / "native/spikes/coreml"
src = (ROOT / "backend/scripts/mac_visual_server.py").read_text(encoding="utf-8")
tree = ast.parse(src)
prompts = None
for node in tree.body:
    targets = node.targets if isinstance(node, ast.Assign) else [node.target] if isinstance(node, ast.AnnAssign) else []
    if any(getattr(t, "id", "") == "_ZH_OR_SLUG_TO_PROMPTS" for t in targets):
        d = ast.literal_eval(node.value); prompts = []
        for v in d.values():
            for p in v:
                if p not in prompts: prompts.append(p)
        break
(SPIKE / "outputs/yoloworld_prompts.json").write_text(json.dumps(prompts, indent=2))
print("prompts", len(prompts), flush=True)
m = YOLOWorld(str(SPIKE / "models/yolov8s-worldv2.pt"))
t0 = time.time(); m.model.set_classes(prompts, cache_clip_model=True)
m.model.names = {i: p for i, p in enumerate(prompts)}
print("set_classes", round(time.time()-t0, 2), "s", tuple(m.model.txt_feats.shape), flush=True)
t0 = time.time()
out = m.export(format="coreml", imgsz=640, nms=True, device="cpu")
print("coreml export", out, round(time.time()-t0, 2), "s", flush=True)
os.replace(out, SPIKE / "models/yoloworld_v2_640_40p_nms.mlpackage")
sz = sum(os.path.getsize(os.path.join(dp, f)) for dp, _, fs in os.walk(SPIKE / "models/yoloworld_v2_640_40p_nms.mlpackage") for f in fs)
print("size", sz, flush=True)
