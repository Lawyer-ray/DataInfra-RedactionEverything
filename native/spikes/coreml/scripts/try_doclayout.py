"""Attempt PP-DocLayoutV3 ONNX -> Core ML and record blockers."""
from __future__ import annotations
import time, traceback, json
from pathlib import Path
import onnx
import coremltools as ct

ROOT = Path(__file__).resolve().parents[4]
SPIKE = ROOT / "native/spikes/coreml"
src = ROOT / "backend/models/vision/pp_doclayoutv3/PP-DocLayoutV3.onnx"
report = {}
# 1) direct coremltools ONNX attempt (expected unsupported source)
try:
    ct.convert(str(src), convert_to="mlprogram")
    report["direct_onnx"] = "unexpected success"
except Exception as e:
    report["direct_onnx_error"] = f"{type(e).__name__}: {str(e).splitlines()[0][:300]}"

# 2) onnx2torch route
try:
    from onnx2torch import convert
    from onnx2torch.utils.safe_shape_inference import safe_shape_inference
    t0 = time.time()
    m = onnx.load(str(src), load_external_data=True)
    report["load_s"] = round(time.time()-t0, 2)
    report["opset"] = [(o.domain, o.version) for o in m.opset_import]
    report["inputs"] = [(i.name, [d.dim_value or d.dim_param for d in i.type.tensor_type.shape.dim]) for i in m.graph.input]
    report["outputs"] = [(o.name, [d.dim_value or d.dim_param for d in o.type.tensor_type.shape.dim]) for o in m.graph.output]
    try:
        import onnxslim
        t0 = time.time(); m = onnxslim.slim(m); report["slim_s"] = round(time.time()-t0, 2)
        report["slim_nodes"] = len(m.graph.node)
    except Exception as e:
        report["slim_error"] = f"{type(e).__name__}: {str(e)[:300]}"
    try:
        t0 = time.time(); tm = convert(m); tm.eval(); report["onnx2torch_s"] = round(time.time()-t0, 2)
        import torch
        x = torch.zeros(1, 3, 800, 800)
        with torch.no_grad(): y = tm(x)
        report["forward"] = "ok " + str([tuple(o.shape) if hasattr(o,'shape') else type(o) for o in y])
    except Exception as e:
        report["onnx2torch_error"] = f"{type(e).__name__}: {str(e)[:500]}"
except Exception as e:
    report["outer_error"] = f"{type(e).__name__}: {str(e)[:500]}"
print(json.dumps(report, indent=2))
(SPIKE / "outputs/doclayout_attempt.json").write_text(json.dumps(report, indent=2))
