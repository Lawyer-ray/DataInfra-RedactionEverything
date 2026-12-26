#!/usr/bin/env python3
# Copyright 2026 DataInfra-RedactionEverything Contributors
"""Python oracle golden dumper (dev-only helper; never shipped in the native app).

Drives the running Python oracle stack over HTTP (default http://127.0.0.1:8000)
to produce an `oracle-v1` golden JSON for any corpus artifact (txt / docx / pdf / image).

Usage:
  .venv/bin/python native/oracle/oracle_dump.py native/corpus/text_contract.txt \
      --out native/corpus/golden/text_contract.oracle.json
  .venv/bin/python native/oracle/oracle_dump.py native/corpus/scanned_10p.pdf \
      --out native/corpus/golden/scanned_10p.oracle.json --vision-pages 1-10 --export
"""
from __future__ import annotations

import argparse
import hashlib
import json
import mimetypes
import sys
import time
import urllib.error
import urllib.request
import uuid
from pathlib import Path

BASE = "http://127.0.0.1:8000"
USER = "e2e_user"
PASS = "E2eUser!2026"

# Identity types used for the leak/recall hard gates (see docs/native/ORACLE_SCHEMA.md §2.3)
IDENTITY_TYPES = {
    "PERSON", "PHONE", "ID_CARD", "BANK_CARD", "EMAIL", "ADDRESS",
    "PASSPORT", "CREDIT_CODE",
}

CN_TYPE_TO_ID = {
    "姓名": "PERSON", "身份证号": "ID_CARD", "护照号": "PASSPORT",
    "电话": "PHONE", "邮箱": "EMAIL", "地址": "ADDRESS", "银行卡号": "BANK_CARD",
    "机构名称": "INSTITUTION_NAME", "公司名称": "COMPANY_NAME", "日期": "DATE",
    "金额": "AMOUNT", "统一社会信用代码": "CREDIT_CODE",
}


def call(method: str, path: str, body: bytes | None = None, headers: dict | None = None, timeout: int = 900):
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
        raise SystemExit(f"login failed: {s} {b[:300]}")
    return {"Authorization": "Bearer " + json.loads(b)["access_token"]}


def upload(headers: dict, path: Path) -> dict:
    content = path.read_bytes()
    boundary = "----w" + uuid.uuid4().hex
    ctype = mimetypes.guess_type(path.name)[0] or "application/octet-stream"
    parts = [
        f'--{boundary}\r\nContent-Disposition: form-data; name="upload_source"\r\n\r\nplayground\r\n'.encode(),
        f'--{boundary}\r\nContent-Disposition: form-data; name="file"; filename="{path.name}"\r\n'
        f"Content-Type: {ctype}\r\n\r\n".encode() + content + b"\r\n",
        f"--{boundary}--\r\n".encode(),
    ]
    s, b = call("POST", "/api/v1/files/upload", b"".join(parts),
                {**headers, "Content-Type": f"multipart/form-data; boundary={boundary}",
                 "X-Idempotency-Key": "oracle-" + uuid.uuid4().hex[:8]})
    if s != 200:
        raise SystemExit(f"upload failed: {s} {b[:300]}")
    return json.loads(b)


def fetch_vision(headers: dict, file_id: str, page: int) -> dict:
    s, b = call("POST", f"/api/v1/redaction/{file_id}/vision?page={page}&include_result_image=false&force=true",
                json.dumps({}).encode(), {**headers, "Content-Type": "application/json"})
    if s != 200:
        return {"bounding_boxes": [], "warnings": [f"vision status {s}: {b[:200].decode('utf-8','replace')}"], "duration_ms": {}}
    return json.loads(b)


def ocr_raw(image_bytes: bytes) -> list[dict]:
    """POST to OCR sidecar 8082 /structure (absolute URL)."""
    import base64
    b64 = base64.b64encode(image_bytes).decode()
    body = json.dumps({"image": b64}).encode()
    req = urllib.request.Request("http://127.0.0.1:8082/structure", data=body, method="POST",
                                 headers={"Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=300) as resp:
        data = json.loads(resp.read())
    return data.get("boxes") or []


def render_pdf_pages(pdf_path: Path, pages: list[int], dpi: int = 150) -> dict[int, bytes]:
    """Render pages to PNG with PyMuPDF (oracle venv). Returns {page: png_bytes}."""
    import fitz
    out = {}
    doc = fitz.open(pdf_path)
    try:
        for p in pages:
            if p < 1 or p > len(doc):
                continue
            page = doc.load_page(p - 1)
            zoom = dpi / 72
            pix = page.get_pixmap(matrix=fitz.Matrix(zoom, zoom))
            out[p] = pix.tobytes("png")
    finally:
        doc.close()
    return out


def find_pii_strings(entities: list[dict]) -> list[str]:
    seen = []
    for e in entities:
        t = str(e.get("text") or "").strip()
        if t and e.get("type") in IDENTITY_TYPES and t not in seen:
            seen.append(t)
    return seen


def extract_text_leaks(blob: bytes, kind: str, strings: list[str]) -> list[str]:
    """Brute residual check over an exported file's bytes/text/streams/metadata."""
    leaks = []
    lowered = blob.lower().decode("latin1")
    for s in strings:
        if s and s.lower() in lowered:
            leaks.append(s)
    if kind in ("pdf_text", "pdf_scanned", "pdf"):
        try:
            import fitz
            doc = fitz.open(stream=blob, filetype="pdf")
            try:
                text = "\n".join(pg.get_text() for pg in doc)
                meta = json.dumps(doc.metadata or {})
                raw_streams = []
                for xref in range(1, doc.xref_length()):
                    try:
                        raw_streams.append(doc.xref_stream(xref).decode("latin1"))
                    except Exception:
                        continue
                haystack = (text + meta + "\n".join(raw_streams)).lower()
                for s in strings:
                    if s and s.lower() in haystack and s not in leaks:
                        leaks.append(s)
            finally:
                doc.close()
        except Exception:
            pass
    return leaks


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("artifact", help="path to corpus file")
    ap.add_argument("--out", required=True)
    ap.add_argument("--vision-pages", default="1-10")
    ap.add_argument("--export", action="store_true", help="run redaction export and residual check")
    ap.add_argument("--replacement-mode", default="smart")
    args = ap.parse_args()

    path = Path(args.artifact).resolve()
    raw = path.read_bytes()
    h = login()
    up = upload(h, path)
    fid = up["file_id"]

    s, b = call("GET", f"/api/v1/files/{fid}/parse", headers=h)
    parse = json.loads(b) if s == 200 else {}
    ft = str(parse.get("file_type") or up.get("file_type") or "")
    page_count = int(parse.get("page_count") or up.get("page_count") or 1)
    is_scanned = bool(parse.get("is_scanned"))

    kind = "txt"
    if ft in ("pdf_scanned",):
        kind = "pdf_scanned"
    elif ft in ("pdf",):
        kind = "pdf_text"
    elif ft in ("image",):
        kind = "image"
    elif ft in ("docx",):
        kind = "docx"

    entities: list[dict] = []
    regions: list[dict] = []
    ocr_boxes: list[dict] = []
    duration_ms: dict = {}

    if kind in ("txt", "docx", "pdf_text"):
        s, b = call("POST", f"/api/v1/files/{fid}/ner/hybrid",
                    json.dumps({"entity_type_ids": None}).encode(),
                    {**h, "Content-Type": "application/json"})
        if s == 200:
            d = json.loads(b)
            for e in d.get("entities") or []:
                entities.append({
                    "page": 1,
                    "id": e.get("id"),
                    "type": e.get("type"),
                    "text": e.get("text"),
                    "start": e.get("start", 0),
                    "end": e.get("end", 0),
                    "confidence": e.get("confidence", 1.0),
                    "source": e.get("source") or "has",
                    "coref_id": e.get("coref_id"),
                    "box": None,
                })
        if kind == "pdf_text":
            # also OCR raw pages for box-level parity if requested
            pages = parse_pages(args.vision_pages, page_count)
            for p, png in render_pdf_pages(path, pages).items():
                for b0 in ocr_raw(png):
                    ocr_boxes.append({"page": p, "text": b0.get("text", ""),
                                      "x": b0.get("x"), "y": b0.get("y"),
                                      "width": b0.get("width"), "height": b0.get("height"),
                                      "confidence": b0.get("confidence"),
                                      "chars": b0.get("chars") or []})
    else:
        pages = parse_pages(args.vision_pages, page_count)
        rendered = {}
        if "pdf" in kind or ft in ("pdf", "pdf_scanned"):
            rendered = render_pdf_pages(path, pages)
        for p in pages:
            v = fetch_vision(h, fid, p)
            duration_ms[p] = v.get("duration_ms") or {}
            for bx in v.get("bounding_boxes") or []:
                item = {
                    "page": p,
                    "id": bx.get("id"),
                    "type": bx.get("type"),
                    "x": bx.get("x"), "y": bx.get("y"),
                    "width": bx.get("width"), "height": bx.get("height"),
                    "confidence": bx.get("confidence"),
                    "source": bx.get("source"),
                    "source_detail": bx.get("source_detail"),
                    "text": bx.get("text"),
                }
                if str(bx.get("source") or "") == "visual_features" or bx.get("type") in {
                    "official_seal", "signature", "face", "qr_code", "barcode", "id_card", "bank_card",
                    "fingerprint", "palmprint", "license_plate", "passport", "hk_macau_permit",
                    "employee_badge", "physical_key", "medical_wristband", "receipt", "shipping_label",
                    "whiteboard", "sticky_note", "mobile_screen", "monitor_screen", "paper",
                }:
                    regions.append(item)
                if str(bx.get("source") or "") in ("ocr_has", "ocr") or bx.get("type") not in {
                    "official_seal", "signature", "face", "qr_code", "barcode"} and bx.get("text") is not None:
                    entities.append({
                        "page": p,
                        "id": bx.get("id"),
                        "type": bx.get("type"),
                        "text": bx.get("text"),
                        "start": 0, "end": 0,
                        "confidence": bx.get("confidence", 1.0),
                        "source": "visual" if bx.get("source") == "visual_features" else "has",
                        "coref_id": bx.get("coref_id"),
                        "box": {k: bx.get(k) for k in ("x", "y", "width", "height")},
                    })
            if p in rendered:
                for b0 in ocr_raw(rendered[p]):
                    ocr_boxes.append({"page": p, "text": b0.get("text", ""),
                                      "x": b0.get("x"), "y": b0.get("y"),
                                      "width": b0.get("width"), "height": b0.get("height"),
                                      "confidence": b0.get("confidence"),
                                      "chars": b0.get("chars") or []})

    # Redaction export + residual check
    export = None
    redaction = None
    if args.export:
        req_entities = [{
            "id": e["id"] or f"e{i}", "text": e["text"], "type": e["type"],
            "start": e.get("start") or 0, "end": e.get("end") or (len(e["text"]) if e["text"] else 0),
            "page": e["page"], "confidence": e.get("confidence", 1.0),
            "source": e.get("source") if e.get("source") in ("regex", "llm", "manual", "has") else "has",
            "selected": True,
        } for i, e in enumerate(entities) if e.get("text")]
        req_boxes = [{
            "id": r["id"] or f"b{i}", "x": r["x"], "y": r["y"], "width": r["width"], "height": r["height"],
            "page": r["page"], "type": r["type"], "selected": True,
            "confidence": r.get("confidence", 1.0), "source": "visual_features",
        } for i, r in enumerate(regions)]
        # cap map size for hubs: preview-map first
        s, b = call("POST", "/api/v1/redaction/preview-map",
                    json.dumps({"entities": req_entities,
                                "config": {"replacement_mode": args.replacement_mode,
                                           "entity_types": sorted({e["type"] for e in req_entities})}}).encode(),
                    {**h, "Content-Type": "application/json"})
        entity_map = json.loads(b).get("entity_map", {}) if s == 200 else {}
        s, b = call("POST", "/api/v1/redaction/execute",
                    json.dumps({"file_id": fid, "entities": req_entities, "bounding_boxes": req_boxes,
                                "config": {"replacement_mode": args.replacement_mode,
                                           "entity_types": sorted({e["type"] for e in req_entities}),
                                           "image_redaction_method": "mosaic",
                                           "image_redaction_strength": 75}}).encode(),
                    {**h, "Content-Type": "application/json"})
        if s == 200:
            res = json.loads(b)
            redaction = {
                "replacement_mode": args.replacement_mode,
                "entity_types": sorted({e["type"] for e in req_entities}),
                "entity_map": res.get("entity_map", {}),
                "redacted_count": res.get("redacted_count", 0),
                "deleted_pages": res.get("deleted_pages", []),
                "output_page_count": res.get("output_page_count"),
            }
            s2, blob = call("GET", f"/api/v1/files/{fid}/download?redacted=true", headers=h)
            if s2 == 200:
                strings = sorted(set(find_pii_strings(entities) + find_pii_strings([
                    {"type": e["type"], "text": e["text"]} for e in entities])))
                leaks = extract_text_leaks(blob, kind, strings)
                export = {
                    "output_name": "redacted_" + path.name,
                    "sha256": hashlib.sha256(blob).hexdigest(),
                    "bytes": len(blob),
                    "residual_check": {"checked_strings": strings, "leaks": leaks},
                }

    artifact_meta = {
        "name": path.name,
        "kind": kind,
        "sha256": hashlib.sha256(raw).hexdigest(),
        "bytes": len(raw),
        "pages": page_count,
        "page_size_px": None,
    }
    if kind in ("image",) or (path.suffix.lower() in (".png", ".jpg", ".jpeg")):
        try:
            from PIL import Image
            with Image.open(path) as im:
                artifact_meta["page_size_px"] = [im.width, im.height]
        except Exception:
            pass
    out = {
        "schema_version": "oracle-v1",
        "producer": "python-oracle",
        "generated_at": time.strftime("%Y-%m-%dT%H:%M:%S%z"),
        "artifact": artifact_meta,
        "parse": {
            "file_type": ft,
            "is_scanned": is_scanned,
            "page_count": page_count,
            "pages_text": parse.get("pages") if kind in ("txt", "docx", "pdf_text") else None,
        },
        "ocr_boxes": ocr_boxes,
        "entities": entities,
        "regions": regions,
        "redaction": redaction,
        "export": export,
        "diagnostics": {"vision_duration_ms_by_page": duration_ms},
    }
    out_path = Path(args.out)
    out_path.parent.mkdir(parents=True, exist_ok=True)
    out_path.write_text(json.dumps(out, ensure_ascii=False, indent=1), encoding="utf-8")
    print(f"wrote {out_path} entities={len(entities)} regions={len(regions)} ocr_boxes={len(ocr_boxes)}")


def parse_pages(expr: str, page_count: int) -> list[int]:
    pages = []
    for part in expr.split(","):
        part = part.strip()
        if not part:
            continue
        if "-" in part:
            a, b = part.split("-", 1)
            pages.extend(range(int(a), min(int(b), page_count) + 1))
        else:
            pages.append(min(int(part), page_count))
    return sorted(set(pages))


if __name__ == "__main__":
    main()
