#!/usr/bin/env python3
# Copyright 2026 DataInfra-RedactionEverything Contributors
"""Phase-0 baseline benchmark of the running Python oracle stack (macOS 5-service).

Dev-only helper. Measures:
  1. single-file 10-page scanned PDF: vision detection (OCR+NER+visual) across all pages
     with configurable page concurrency (default 6, matching frontend BATCH_RECOGNITION_PAGE_CONCURRENCY)
  2. per-page segment timings reported by the backend duration_ms
  3. redaction export wall-clock (PDF scanned)
  4. RSS footprints of the 5 services

Usage: .venv/bin/python native/oracle/bench_baseline.py [--pdf native/corpus/scanned_10p.pdf] [--concurrency 6]
Writes JSON result to native/oracle/baseline_result.json
"""
from __future__ import annotations

import argparse
import concurrent.futures
import json
import subprocess
import time
import urllib.error
import urllib.request
import uuid
from pathlib import Path

BASE = "http://127.0.0.1:8000"
USER = "e2e_user"
PASS = "E2eUser!2026"
SERVICE_PATTERNS = {
    "llama-server": "llama-server",
    "mac_ocr": "mac_ocr_server.py",
    "mac_visual": "mac_visual_server.py",
    "uvicorn": "uvicorn app.main:app",
    "vite": "vite --host",
}


def call(method: str, path: str, body: bytes | None = None, headers: dict | None = None, timeout: int = 600):
    req = urllib.request.Request(BASE + path, data=body, method=method, headers=headers or {})
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            return resp.status, resp.read()
    except urllib.error.HTTPError as exc:
        return exc.code, exc.read()


def login() -> dict:
    s, b = call("POST", "/api/v1/auth/login",
                json.dumps({"username": USER, "password": PASS}).encode(),
                {"Content-Type": "application/json"})
    if s != 200:
        raise SystemExit(f"login failed: {s} {b[:200]}")
    return {"Authorization": "Bearer " + json.loads(b)["access_token"]}


def upload(headers: dict, name: str, content: bytes, ctype: str) -> str:
    boundary = "----w" + uuid.uuid4().hex
    parts = [
        f'--{boundary}\r\nContent-Disposition: form-data; name="upload_source"\r\n\r\nplayground\r\n'.encode(),
        f'--{boundary}\r\nContent-Disposition: form-data; name="file"; filename="{name}"\r\n'
        f"Content-Type: {ctype}\r\n\r\n".encode() + content + b"\r\n",
        f"--{boundary}--\r\n".encode(),
    ]
    s, b = call("POST", "/api/v1/files/upload", b"".join(parts),
                {**headers, "Content-Type": f"multipart/form-data; boundary={boundary}",
                 "X-Idempotency-Key": "bench-" + uuid.uuid4().hex[:8]})
    if s != 200:
        raise SystemExit(f"upload failed: {s} {b[:200]}")
    return json.loads(b)["file_id"]


def footprints() -> dict:
    out = {}
    ps = subprocess.run(["ps", "-axo", "pid,command"], capture_output=True, text=True).stdout
    for name, pat in SERVICE_PATTERNS.items():
        for line in ps.splitlines():
            if pat in line and "grep" not in line:
                pid = line.strip().split()[0]
                fp = subprocess.run(["footprint", pid], capture_output=True, text=True).stdout
                mb = None
                for l in fp.splitlines():
                    if "phys_footprint:" in l:
                        try:
                            mb = int(l.split("phys_footprint:")[1].split("MB")[0].strip())
                        except Exception:
                            pass
                        break
                out[name] = {"pid": pid, "footprint_mb": mb}
                break
    return out


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--pdf", default=str(Path(__file__).resolve().parent.parent / "corpus" / "scanned_10p.pdf"))
    ap.add_argument("--concurrency", type=int, default=6)
    ap.add_argument("--out", default=str(Path(__file__).resolve().parent / "baseline_result.json"))
    args = ap.parse_args()

    h = login()
    pdf = Path(args.pdf).read_bytes()
    fid = upload(h, "scanned_10p.pdf", pdf, "application/pdf")

    t0 = time.perf_counter()
    s, b = call("GET", f"/api/v1/files/{fid}/parse", headers=h)
    parse_s = time.perf_counter() - t0
    parse = json.loads(b)
    page_count = int(parse.get("page_count") or 1)

    def vision_page(page: int):
        t = time.perf_counter()
        s, b = call("POST", f"/api/v1/redaction/{fid}/vision?page={page}&include_result_image=false&force=true",
                    json.dumps({}).encode(), {**h, "Content-Type": "application/json"})
        wall = time.perf_counter() - t
        try:
            d = json.loads(b)
        except Exception:
            d = {"error": b[:200].decode("utf-8", "replace")}
        return page, s, wall, d

    t0 = time.perf_counter()
    results = []
    with concurrent.futures.ThreadPoolExecutor(max_workers=args.concurrency) as ex:
        for r in ex.map(vision_page, range(1, page_count + 1)):
            results.append(r)
    vision_wall = time.perf_counter() - t0

    seg = {"ocr_has": [], "visual_features": [], "pdf_render_ms": [], "total": []}
    boxes = []
    for page, s, wall, d in results:
        if s != 200:
            print("vision page failed", page, s, d)
            continue
        dur = d.get("duration_ms") or {}
        for k in seg:
            if isinstance(dur.get(k), (int, float)):
                seg[k].append(dur[k])
        for bx in d.get("bounding_boxes") or []:
            bx["page"] = page
            boxes.append(bx)

    # Export: scanned PDF uses bounding boxes -> image mosaic path (one bbox list for all pages)
    t0 = time.perf_counter()
    s, b = call("POST", "/api/v1/redaction/execute",
                json.dumps({"file_id": fid, "entities": [], "bounding_boxes": boxes,
                            "config": {"replacement_mode": "smart", "entity_types": ["PERSON"],
                                       "image_redaction_method": "mosaic",
                                       "image_redaction_strength": 75}}).encode(),
                {**h, "Content-Type": "application/json"})
    export_wall = time.perf_counter() - t0

    # Save oracle vision output for later diffing
    oracle_out = Path(args.out).with_name("oracle_vision_10p.json")
    oracle_out.write_text(json.dumps({"file_id": fid, "page_count": page_count, "boxes": boxes},
                                     ensure_ascii=False, indent=1), encoding="utf-8")

    summary = {
        "timestamp": time.strftime("%Y-%m-%dT%H:%M:%S%z"),
        "pdf": str(args.pdf),
        "page_count": page_count,
        "concurrency": args.concurrency,
        "parse_s": round(parse_s, 3),
        "vision_wall_s": round(vision_wall, 3),
        "vision_per_page": [{"page": p, "status": s, "wall": round(w, 3)} for p, s, w, _ in results],
        "segment_ms": {k: {"mean": round(sum(v) / len(v), 1) if v else None,
                           "max": max(v) if v else None, "n": len(v)} for k, v in seg.items()},
        "boxes_total": len(boxes),
        "box_types": {},
        "export_status": s,
        "export_wall_s": round(export_wall, 3),
        "rss_footprint_mb": footprints(),
    }
    for bx in boxes:
        t = bx.get("type", "?")
        summary["box_types"][t] = summary["box_types"].get(t, 0) + 1
    Path(args.out).write_text(json.dumps(summary, ensure_ascii=False, indent=2), encoding="utf-8")
    print(json.dumps(summary, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
