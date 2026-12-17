#!/usr/bin/env python3
"""Convert the backend vision models to Core ML `.mlpackage` bundles for the native app.

Outputs (under native/models/vision/):
  doc_orientation_fp16.mlpackage          <- backend/models/vision/doc_orientation/inference.onnx
  signature_yolo11n_1024_nms.mlpackage    <- backend/models/vision/signature_yolo11n.pt
  yoloworld_v2_640_40p_nms.mlpackage      <- backend/models/vision/yolov8s-worldv2.pt
  yoloworld_prompts.json                  <- 40 prompts extracted from backend/scripts/mac_visual_server.py

Requires a Python env with coremltools, onnx, onnxruntime, onnx2torch, onnxslim, torch,
ultralytics==8.4.236, numpy<=2.3.5 (see docs/native/spikes/coreml-conversion.md §0).
The weights themselves are NOT in git; fetch them first with
`python backend/scripts/download_mac_vision_models.py` (plus yolov8s-worldv2.pt in
backend/models/vision/). Then:

    native/spikes/coreml/.venv-coreml/bin/python native/scripts/convert_coreml_models.py
    bash native/scripts/compile-models.sh
"""
from __future__ import annotations

import argparse
import ast
import json
import os
import shutil
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SRC_DIR = ROOT / "backend" / "models" / "vision"
OUT_DIR = ROOT / "native" / "models" / "vision"


def convert_orientation() -> None:
    """PP-LCNet_x1_0_doc_ori ONNX (opset 7, IR 3, 156 Constant nodes) -> Core ML FP16.

    coremltools 9 has no ONNX frontend, so: fold constants -> static batch -> opset 13
    -> onnxslim -> onnx2torch -> TorchScript -> ct.convert(mlprogram, FP16).
    """
    import numpy as np
    import onnx
    import onnxslim
    import torch
    import coremltools as ct
    from onnx import helper, numpy_helper
    from onnx2torch import convert as onnx2torch_convert

    src = SRC_DIR / "doc_orientation" / "inference.onnx"
    m = onnx.load(str(src))
    g = m.graph
    for n in [n for n in g.node if n.op_type == "Constant"]:
        t = n.attribute[0].t
        g.initializer.append(numpy_helper.from_array(numpy_helper.to_array(t), name=n.output[0]))
    nodes = [n for n in g.node if n.op_type != "Constant"]
    del g.node[:]
    g.node.extend(nodes)
    existing = {i.name for i in g.input}
    for init in g.initializer:
        if init.name not in existing:
            g.input.append(helper.make_tensor_value_info(init.name, init.data_type, list(init.dims)))
    for vi in list(g.input) + list(g.output):
        for d in vi.type.tensor_type.shape.dim:
            if d.dim_param:
                d.dim_value = 1
    onnx.checker.check_model(m)
    m = onnx.version_converter.convert_version(m, 13)
    m = onnx.shape_inference.infer_shapes(m)
    m = onnxslim.slim(m)
    tm = onnx2torch_convert(m)
    tm.eval()
    with torch.no_grad():
        traced = torch.jit.trace(tm, torch.randn(1, 3, 224, 224))
    ml = ct.convert(
        traced,
        convert_to="mlprogram",
        minimum_deployment_target=ct.target.macOS13,
        inputs=[ct.TensorType(name="x", shape=(1, 3, 224, 224))],
        outputs=[ct.TensorType(name="scores", dtype=np.float32)],
        compute_precision=ct.precision.FLOAT16,
    )
    out = OUT_DIR / "doc_orientation_fp16.mlpackage"
    shutil.rmtree(out, ignore_errors=True)
    ml.save(str(out))
    print(f"[ok] {out.relative_to(ROOT)}")


def _extract_prompts() -> list[str]:
    src = (ROOT / "backend" / "scripts" / "mac_visual_server.py").read_text(encoding="utf-8")
    tree = ast.parse(src)
    for node in tree.body:
        targets = node.targets if isinstance(node, ast.Assign) else [node.target] if isinstance(node, ast.AnnAssign) else []
        if any(getattr(t, "id", "") == "_ZH_OR_SLUG_TO_PROMPTS" for t in targets):
            d = ast.literal_eval(node.value)
            prompts: list[str] = []
            for v in d.values():
                for p in v:
                    if p not in prompts:
                        prompts.append(p)
            return prompts
    raise RuntimeError("_ZH_OR_SLUG_TO_PROMPTS not found in mac_visual_server.py")


def _export_yolo(pt: Path, imgsz: int, out_name: str, set_classes_prompts: list[str] | None) -> None:
    from ultralytics import YOLO, YOLOWorld

    # ultralytics writes the export next to the .pt; stage a symlink in a temp dir
    # so backend/models/vision stays untouched.
    with tempfile.TemporaryDirectory() as td:
        staged = Path(td) / pt.name
        os.symlink(pt, staged)
        model = (YOLOWorld if set_classes_prompts is not None else YOLO)(str(staged))
        if set_classes_prompts is not None:
            model.model.set_classes(set_classes_prompts, cache_clip_model=True)
            model.model.names = {i: p for i, p in enumerate(set_classes_prompts)}
        exported = model.export(format="coreml", imgsz=imgsz, nms=True, device="cpu")
        out = OUT_DIR / out_name
        shutil.rmtree(out, ignore_errors=True)
        shutil.move(str(exported), str(out))
    print(f"[ok] {out.relative_to(ROOT)}")


def convert_signature() -> None:
    _export_yolo(SRC_DIR / "signature_yolo11n.pt", 1024, "signature_yolo11n_1024_nms.mlpackage", None)


def convert_yoloworld() -> None:
    prompts = _extract_prompts()
    (OUT_DIR / "yoloworld_prompts.json").write_text(json.dumps(prompts, indent=2), encoding="utf-8")
    _export_yolo(SRC_DIR / "yolov8s-worldv2.pt", 640, "yoloworld_v2_640_40p_nms.mlpackage", prompts)


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--only", choices=["orientation", "signature", "yoloworld"], action="append",
                    help="only convert the named model (repeatable; default: all)")
    args = ap.parse_args()
    OUT_DIR.mkdir(parents=True, exist_ok=True)
    todo = args.only or ["orientation", "signature", "yoloworld"]
    for name in todo:
        if name == "orientation":
            convert_orientation()
        elif name == "signature":
            convert_signature()
        elif name == "yoloworld":
            convert_yoloworld()
    return 0


if __name__ == "__main__":
    sys.exit(main())
