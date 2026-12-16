#!/usr/bin/env python3
"""Fetch Apple Vision OCR boxes for the 10 scanned pages from the Python sidecar.

Sends base64-encoded PNG bytes to POST http://127.0.0.1:8082/structure using
only the Python standard library (urllib), and saves the per-page responses to
native/spikes/ocr/results_python.json for comparison with the Swift spike.
"""

from __future__ import annotations

import base64
import json
import time
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
PAGES_DIR = ROOT / "native/corpus/scanned_10p_pages"
OUTPUT = ROOT / "native/spikes/ocr/results_python.json"
ENDPOINT = "http://127.0.0.1:8082/structure"


def post_structure(image_bytes: bytes, timeout: float = 60.0) -> tuple[dict, float]:
    payload = json.dumps({"image": base64.b64encode(image_bytes).decode("ascii")}).encode("utf-8")
    request = urllib.request.Request(
        ENDPOINT,
        data=payload,
        headers={"Content-Type": "application/json"},
        method="POST",
    )
    started = time.perf_counter()
    with urllib.request.urlopen(request, timeout=timeout) as response:
        body = json.loads(response.read().decode("utf-8"))
    client_ms = (time.perf_counter() - started) * 1000.0
    return body, client_ms


def main() -> None:
    pages = sorted(PAGES_DIR.glob("*.png"))
    if not pages:
        raise SystemExit(f"no PNG pages found in {PAGES_DIR}")

    results = []
    model = None
    for page_path in pages:
        body, client_ms = post_structure(page_path.read_bytes())
        model = body.get("model", model)
        result = {
            "page": page_path.name,
            "model": body.get("model"),
            "elapsed": body.get("elapsed"),
            "client_ms": round(client_ms, 3),
            "boxes": body.get("boxes", []),
        }
        results.append(result)
        print(
            f"python {page_path.name}: boxes={len(result['boxes'])} "
            f"elapsed={result['elapsed']:.3f}s client={result['client_ms']:.1f}ms",
            flush=True,
        )

    payload = {
        "source": "python-sidecar",
        "endpoint": ENDPOINT,
        "model": model,
        "pages": results,
    }
    OUTPUT.parent.mkdir(parents=True, exist_ok=True)
    OUTPUT.write_text(json.dumps(payload, ensure_ascii=False, indent=2), encoding="utf-8")
    print(f"wrote {OUTPUT}", flush=True)


if __name__ == "__main__":
    main()
