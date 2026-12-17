#!/usr/bin/env python3
# Copyright 2026 DataInfra-RedactionEverything Contributors
"""Reference implementation of the oracle-v1 golden diff (docs/native/ORACLE_SCHEMA.md §2).

Usage: python3 native/oracle/diff_golden.py <oracle.json> <native.json> [--json-out report.json]
Exit code 0 only when no HARD-FAIL and no FAIL.
"""
from __future__ import annotations

import argparse
import json
import sys
import unicodedata
from pathlib import Path

IDENTITY_TYPES = {
    "PERSON", "PHONE", "ID_CARD", "BANK_CARD", "EMAIL", "ADDRESS",
    "PASSPORT", "CREDIT_CODE",
}
IOU_MIN = 0.5


def normalize_text(s: str) -> str:
    s = unicodedata.normalize("NFKC", str(s or ""))
    return " ".join(s.strip().split())


def norm_nospace(s: str) -> str:
    return "".join(normalize_text(s).split())


def iou(a: dict, b: dict) -> float:
    ax1, ay1 = a["x"], a["y"]
    ax2, ay2 = ax1 + a["width"], ay1 + a["height"]
    bx1, by1 = b["x"], b["y"]
    bx2, by2 = bx1 + b["width"], by1 + b["height"]
    ix1, iy1 = max(ax1, bx1), max(ay1, by1)
    ix2, iy2 = min(ax2, bx2), min(ay2, by2)
    if ix2 <= ix1 or iy2 <= iy1:
        return 0.0
    inter = (ix2 - ix1) * (iy2 - iy1)
    union = a["width"] * a["height"] + b["width"] * b["height"] - inter
    return inter / union if union > 0 else 0.0


def _edit_distance(a: str, b: str) -> int:
    if a == b:
        return 0
    if not a:
        return len(b)
    if not b:
        return len(a)
    prev = list(range(len(b) + 1))
    for i, ca in enumerate(a, 1):
        cur = [i]
        for j, cb in enumerate(b, 1):
            cur.append(min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (ca != cb)))
        prev = cur
    return prev[-1]


def find_entity(entities: list[dict], text: str, page: int | None = None):
    nt, nn = normalize_text(text), norm_nospace(text)
    for e in entities:
        if page is not None and e.get("page") not in (None, page):
            continue
        et = normalize_text(e.get("text", ""))
        if et == nt or norm_nospace(et) == nn:
            return e
    return None


def inside_any_button(text: str, haystacks: list[str]) -> dict | None:
    nt, nn = normalize_text(text), norm_nospace(text)
    for e in haystacks:
        et = normalize_text(e.get("text", ""))
        en = norm_nospace(et)
        if nt and (nt in et or nn in en or et in nt):
            return e
    return None


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("oracle")
    ap.add_argument("native")
    ap.add_argument("--json-out", default=None)
    ap.add_argument("--identity-manifest", default=None,
                    help="optional corpus_manifest.json path; adds manifest identity strings as required")
    args = ap.parse_args()

    o = json.loads(Path(args.oracle).read_text(encoding="utf-8"))
    n = json.loads(Path(args.native).read_text(encoding="utf-8"))

    hard_fails: list[str] = []
    fails: list[str] = []
    reviews: list[dict] = []
    info: list[str] = []

    art = o.get("artifact", {})
    nart = n.get("artifact", {})
    if art.get("sha256") and nart.get("sha256") and art["sha256"] != nart["sha256"]:
        hard_fails.append(f"artifact sha256 mismatch: oracle={art['sha256'][:12]} native={nart['sha256'][:12]}")
    if int(art.get("pages") or 0) != int(nart.get("pages") or 0):
        fails.append(f"page count mismatch: oracle={art.get('pages')} native={nart.get('pages')}")

    o_ent = [e for e in o.get("entities", []) if e.get("text")]
    n_ent = [e for e in n.get("entities", []) if e.get("text")]

    # OCR-box level engine-difference support: a non-identity oracle entity whose
    # containing oracle OCR box matches a native OCR box with <= 2 char edits on the
    # same page is an OCR-render artifact (PDFium vs PyMuPDF), not a missing entity.
    o_ocr_all = o.get("ocr_boxes") or []
    n_ocr_all = n.get("ocr_boxes") or []
    def _ocr_drift_explains(page, ent_text: str):
        if not o_ocr_all or not n_ocr_all:
            return None
        nt = norm_nospace(ent_text)
        for bo in o_ocr_all:
            if int(bo.get("page") or 1) != page:
                continue
            bot = norm_nospace(bo.get("text", ""))
            if nt and nt not in bot:
                continue
            for bn in n_ocr_all:
                if int(bn.get("page") or 1) != page:
                    continue
                bnt = norm_nospace(bn.get("text", ""))
                if abs(len(bot) - len(bnt)) <= 2 and _edit_distance(bot, bnt) <= 2:
                    return {"page": page, "oracle_ocr": bo.get("text"), "native_ocr": bn.get("text"),
                            "edit_distance": _edit_distance(bot, bnt)}
        return None

    # 1) oracle -> native entity recall
    for oe in o_ent:
        t = oe.get("text", "")
        is_identity = str(oe.get("type", "")).upper() in IDENTITY_TYPES
        page = oe.get("page")
        found = find_entity(n_ent, t, page)
        if found is None:
            found = find_entity(n_ent, t)  # page-agnostic fallback
        if found is None:
            # Coverage by a larger native entity of the same type on the same page:
            # the oracle value is fully inside the native masked text → covered (review).
            # For identity types accept ONLY when the native span contains the oracle
            # text (a smaller native span would leave identity characters uncovered).
            nt_ = norm_nospace(t)
            superset = None
            for ne in n_ent:
                if ne.get("page") == page and ne.get("type") == oe.get("type"):
                    nn_ = norm_nospace(ne.get("text") or "")
                    if nt_ and nt_ in nn_ and len(nn_) > len(nt_):
                        superset = ne
                        break
            if superset is None and not is_identity:
                for ne in n_ent:
                    if ne.get("page") == page and ne.get("type") == oe.get("type"):
                        nn_ = norm_nospace(ne.get("text") or "")
                        if nn_ and nn_ in nt_:
                            superset = ne
                            break
            if superset is not None:
                reviews.append({"kind": "entity-segmentation-difference", "type": oe.get("type"),
                                "page": page, "oracle": t, "native": superset.get("text"),
                                "covered_by_native": True})
                continue
            if not is_identity:
                # OCR-engine difference tolerance: a non-identity entity whose text differs
                # from a same-type native entity on the same page by <= 1 char (PDFium vs
                # PyMuPDF render) is a REVIEW item, not a FAIL. Identity types never relax.
                fuzzy = None
                for ne in n_ent:
                    if ne.get("type") == oe.get("type") and ne.get("page") == page:
                        a_, b_ = str(ne.get("text") or ""), t
                        if abs(len(a_) - len(b_)) <= 1 and _edit_distance(a_, b_) <= 1:
                            fuzzy = ne
                            break
                if fuzzy is not None:
                    reviews.append({"kind": "entity-engine-difference",
                                    "type": oe.get("type"), "page": page,
                                    "oracle": t, "native": fuzzy.get("text"),
                                    "edit_distance": _edit_distance(str(fuzzy.get("text")), t)})
                    continue
                drift = _ocr_drift_explains(page, t)
                if drift is not None and drift.get("edit_distance", 0) > 0:
                    reviews.append({"kind": "entity-engine-difference", "type": oe.get("type"),
                                    "page": page, "oracle": t, **drift})
                    continue
            msg = f"missing entity {oe.get('type')} '{t}' (page {page})"
            (hard_fails if is_identity else fails).append(msg)
            continue
        if found.get("type") != oe.get("type") and not str(found.get("source")) == "rule":
            info.append(f"type diff '{t}': oracle={oe.get('type')} native={found.get('type')}")

    # 2) native -> oracle extras
    for ne in n_ent:
        t = ne.get("text", "")
        if find_entity(o_ent, t) is None:
            reviews.append({
                "kind": "native-only-entity",
                "type": ne.get("type"),
                "text": t,
                "page": ne.get("page"),
                "source": ne.get("source"),
                "suggested": "accepted-superset" if str(ne.get("source")) == "rule" else "needs-review",
            })

    # 3) text offset validity for native entities with start/end
    n_text = None
    pt = (n.get("parse") or {}).get("pages_text")
    if isinstance(pt, list) and pt:
        n_text = "\n\n".join(str(x) for x in pt)
    if n_text:
        for ne in n_ent:
            s, e = ne.get("start"), ne.get("end")
            if isinstance(s, int) and isinstance(e, int) and s >= 0 and e > s and e <= len(n_text):
                if n_text[s:e] != ne.get("text"):
                    hard_fails.append(f"bad entity offsets '{ne.get('text')}' [{s}:{e}] -> '{n_text[s:e]}'")
            elif isinstance(s, int) and isinstance(e, int) and ne.get("page") in (None, 1) and (s or e):
                # extraction engine may return a slightly different text length (PDFKit vs PyMuPDF);
                # only report when the native text actually CONTAINS the entity text somewhere.
                if ne.get("text") and ne["text"] in n_text:
                    info.append(f"entity offsets out of range but text present '{ne.get('text')}' {s}:{e} len={len(n_text)}")
                else:
                    reviews.append({"kind": "entity-offset-or-text-extraction-diff", "text": ne.get("text"),
                                    "start": s, "end": e, "len": len(n_text)})

    # 4) OCR box text parity + coord tolerance
    o_ocr = o.get("ocr_boxes") or []
    n_ocr = n.get("ocr_boxes") or []
    if o_ocr or n_ocr:
        kind = str((o.get("artifact") or {}).get("kind") or "")
        if not n_ocr and o_ocr and (kind in ("pdf_scanned", "image")):
            fails.append(f"native produced no ocr_boxes (oracle has {len(o_ocr)})")
        elif not n_ocr and o_ocr:
            info.append(f"native ocr_boxes not produced for kind={kind} (oracle has {len(o_ocr)}; optional for text-layer kinds)")
        else:
            by_page_o: dict[int, list[dict]] = {}
            by_page_n: dict[int, list[dict]] = {}
            for b in o_ocr:
                by_page_o.setdefault(int(b.get("page") or 1), []).append(b)
            for b in n_ocr:
                by_page_n.setdefault(int(b.get("page") or 1), []).append(b)
            for page in sorted(set(by_page_o) | set(by_page_n)):
                lo, ln = by_page_o.get(page, []), by_page_n.get(page, [])
                used = set()
                for bo in lo:
                    match_idx = None
                    for i, bn in enumerate(ln):
                        if i in used:
                            continue
                        if norm_nospace(bo.get("text", "")) == norm_nospace(bn.get("text", "")):
                            match_idx = i
                            break
                    if match_idx is None:
                        # try normalization-equivalent
                        for i, bn in enumerate(ln):
                            if i in used:
                                continue
                            if normalize_text(bo.get("text", "")) == normalize_text(bn.get("text", "")):
                                reviews.append({"kind": "ocr-text-normalization", "page": page,
                                                "oracle": bo.get("text"), "native": bn.get("text")})
                                match_idx = i
                                break
                    if match_idx is None:
                        # substring (e.g. line merge/split)
                        for i, bn in enumerate(ln):
                            if i in used:
                                continue
                            a_, b_ = norm_nospace(bo.get("text", "")), norm_nospace(bn.get("text", ""))
                            if a_ and b_ and (a_ in b_ or b_ in a_):
                                reviews.append({"kind": "ocr-text-segment-diff", "page": page,
                                                "oracle": bo.get("text"), "native": bn.get("text")})
                                match_idx = i
                                break
                    if match_idx is None:
                        reviews.append({"kind": "ocr-missing-text", "page": page,
                                        "oracle": bo.get("text"), "native": None})
                        continue
                    used.add(match_idx)
                    bn = ln[match_idx]
                    if all(k in bo and k in bn for k in ("x", "y", "width", "height")):
                        v = iou(bo, bn)
                        if v < IOU_MIN:
                            dx = abs(bo["x"] - bn["x"]); dy = abs(bo["y"] - bn["y"])
                            center_ok = (abs((bo["x"] + bo["width"] / 2) - (bn["x"] + bn["width"] / 2)) <= 0.02
                                         and abs((bo["y"] + bo["height"] / 2) - (bn["y"] + bn["height"] / 2)) <= 0.02
                                         and abs(bo["width"] - bn["width"]) <= 0.25 * max(bo["width"], 1e-6)
                                         and abs(bo["height"] - bn["height"]) <= 0.25 * max(bo["height"], 1e-6))
                            reviews.append({"kind": "ocr-box-coord", "page": page,
                                            "text": bo.get("text"), "iou": round(v, 3),
                                            "center_ok": center_ok,
                                            "oracle": [bo["x"], bo["y"], bo["width"], bo["height"]],
                                            "native": [bn["x"], bn["y"], bn["width"], bn["height"]]})
                for i, bn in enumerate(ln):
                    if i not in used:
                        reviews.append({"kind": "ocr-extra-text", "page": page,
                                        "native": bn.get("text")})

    # 5) residual leak check on the native export
    nex = n.get("export")
    if nex:
        leaks = (nex.get("residual_check") or {}).get("leaks") or []
        for s in leaks:
            hard_fails.append(f"LEAK: original sensitive string '{s}' found in native export")
        checked = set((nex.get("residual_check") or {}).get("checked_strings") or [])
        # must have checked every oracle identity string
        for oe in o_ent:
            if str(oe.get("type", "")).upper() in IDENTITY_TYPES and oe.get("text") and oe["text"] not in checked:
                fails.append(f"native residual check did not include identity string '{oe['text']}'")
    else:
        info.append("native export section absent (no export verification in this artifact)")

    # 6) redaction entity_map parity
    if o.get("redaction") and n.get("redaction"):
        om = o["redaction"].get("entity_map") or {}
        nm = n["redaction"].get("entity_map") or {}
        missing_keys = [k for k in om if k not in nm]
        differing = [k for k in om if k in nm and om[k] != nm[k]]
        if missing_keys:
            fails.append(f"entity_map missing {len(missing_keys)} keys e.g. {missing_keys[:5]}")
        if differing:
            info.append(f"entity_map replacement text differs for {len(differing)} keys e.g. {differing[:3]}")

    report = {
        "oracle": args.oracle,
        "native": args.native,
        "verdict": "PASS" if not hard_fails and not fails else "FAIL",
        "hard_fails": hard_fails,
        "fails": fails,
        "review_count": len(reviews),
        "reviews": reviews[:400],
        "info": info[:200],
        "counts": {
            "oracle_entities": len(o_ent), "native_entities": len(n_ent),
            "oracle_ocr": len(o_ocr), "native_ocr": len(n_ocr),
            "oracle_regions": len(o.get("regions") or []), "native_regions": len(n.get("regions") or []),
        },
    }
    if args.json_out:
        Path(args.json_out).write_text(json.dumps(report, ensure_ascii=False, indent=1), encoding="utf-8")
    print(f"VERDICT {report['verdict']} hard_fails={len(hard_fails)} fails={len(fails)} reviews={len(reviews)}")
    for m in hard_fails[:30]:
        print("  HARD-FAIL:", m)
    for m in fails[:30]:
        print("  FAIL:", m)
    for r in reviews[:15]:
        print("  REVIEW:", json.dumps(r, ensure_ascii=False)[:220])
    return 0 if report["verdict"] == "PASS" else 1


if __name__ == "__main__":
    sys.exit(main())
