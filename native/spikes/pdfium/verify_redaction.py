#!/usr/bin/env python3
"""Verify PDFium content-level redaction of the contract fixture with PyMuPDF.

Checks:
  1. Page count preserved; fixture extraction contains targets; redacted extraction
     contains none; page.search_for finds no target rects.
  2. Decoded page content-stream text (ToUnicode CMap + TJ/Tj hex strings) contains
     the targets in the fixture and none in the redacted PDF.
  3. Raw bytes, every decompressed xref stream, and every xref object contain no
     target encoding (UTF-8, UTF-16LE/BE, hex UTF-16 code units).
  4. PDF metadata is unchanged and leak-free.
  5. Every non-target line is intact and every inline target was replaced by '*'.
  6. Redacted pages open, render, are non-blank, and differ from the fixture render.
"""

from __future__ import annotations

import argparse
import json
import re
import sys
from pathlib import Path

import fitz

DEFAULT_TARGETS = [
    "张建国",
    "王丽娜",
    "13811112222",
    "wanglina@shulian.com",
    "李文博",
    "陈晓东",
    "13922223333",
    "310101198803124567",
    "6222021001112223334",
]


def normalize_line(line: str) -> str:
    return line.replace("\xa0", " ").strip()


def decode_tounicode_hex(hex_text: str) -> str:
    if len(hex_text) % 2 == 0:
        try:
            return bytes.fromhex(hex_text).decode("utf-16-be", errors="replace")
        except Exception:
            pass
    try:
        return chr(int(hex_text, 16))
    except Exception:
        return ""


def parse_tounicode_cmap(data: bytes) -> dict[int, str]:
    text = data.decode("latin-1")
    mapping: dict[int, str] = {}
    for block in re.findall(r"beginbfchar(.*?)endbfchar", text, re.S):
        for src, dst in re.findall(r"<([0-9A-Fa-f]+)>\s*<([0-9A-Fa-f]+)>", block):
            mapping[int(src, 16)] = decode_tounicode_hex(dst)
    for block in re.findall(r"beginbfrange(.*?)endbfrange", text, re.S):
        array_pattern = re.compile(r"<([0-9A-Fa-f]+)>\s*<([0-9A-Fa-f]+)>\s*\[(.*?)\]", re.S)
        for lo, hi, array_body in array_pattern.findall(block):
            lo_int, hi_int = int(lo, 16), int(hi, 16)
            values = re.findall(r"<([0-9A-Fa-f]+)>", array_body)
            for offset, dst in enumerate(values):
                if lo_int + offset <= hi_int:
                    mapping[lo_int + offset] = decode_tounicode_hex(dst)
        simple_block = array_pattern.sub("", block)
        for lo, hi, dst in re.findall(r"<([0-9A-Fa-f]+)>\s*<([0-9A-Fa-f]+)>\s*<([0-9A-Fa-f]+)>", simple_block):
            lo_int, hi_int = int(lo, 16), int(hi, 16)
            if len(dst) % 2 != 0:
                base_codepoint = int(dst, 16)
                for code in range(lo_int, hi_int + 1):
                    mapping[code] = chr(base_codepoint + (code - lo_int))
                continue
            dst_bytes = bytes.fromhex(dst)
            if len(dst_bytes) < 2:
                continue
            prefix = dst_bytes[:-2]
            base = int.from_bytes(dst_bytes[-2:], "big")
            for code in range(lo_int, hi_int + 1):
                value = prefix + ((base + (code - lo_int)) & 0xFFFF).to_bytes(2, "big")
                mapping[code] = value.decode("utf-16-be", errors="replace")
    return mapping


def document_cmaps(doc: fitz.Document) -> dict[int, str]:
    merged: dict[int, str] = {}
    seen_font_xrefs: set[int] = set()
    for page in doc:
        for font in page.get_fonts(full=True):
            font_xref = font[0]
            if font_xref in seen_font_xrefs:
                continue
            seen_font_xrefs.add(font_xref)
            try:
                font_obj = doc.xref_object(font_xref, compressed=False)
            except Exception:
                continue
            match = re.search(r"/ToUnicode\s+(\d+)\s+0\s+R", font_obj)
            if not match:
                continue
            try:
                cmap_stream = doc.xref_stream(int(match.group(1)))
            except Exception:
                continue
            if cmap_stream:
                merged.update(parse_tounicode_cmap(cmap_stream))
    return merged


def page_content_streams(doc: fitz.Document, page: fitz.Page) -> list[bytes]:
    contents = page.get_contents()
    streams = []
    for xref in contents:
        try:
            stream = doc.xref_stream(xref)
        except Exception:
            stream = None
        if stream:
            streams.append(stream)
    return streams


def decode_text_showing_ops(stream: bytes, cmap: dict[int, str]) -> list[str]:
    results: list[str] = []
    operator_pattern = re.compile(rb"\[(.*?)\]\s*TJ|<([0-9A-Fa-f]+)>\s*Tj", re.S)
    for match in operator_pattern.finditer(stream):
        body = match.group(1) if match.group(1) is not None else match.group(2)
        text_parts: list[str] = []
        for token in re.findall(rb"<([0-9A-Fa-f]+)>", body):
            hex_text = token.decode("ascii")
            if len(hex_text) % 4 != 0:
                continue
            for index in range(0, len(hex_text), 4):
                code = int(hex_text[index:index + 4], 16)
                mapped = cmap.get(code)
                if mapped:
                    text_parts.append(mapped)
        results.append("".join(text_parts))
    if not results:
        # Fallback for unexpected encodings: decode every hex token in the stream.
        text_parts = []
        for token in re.findall(rb"<([0-9A-Fa-f]+)>", stream):
            hex_text = token.decode("ascii")
            if len(hex_text) % 4 != 0:
                continue
            for index in range(0, len(hex_text), 4):
                mapped = cmap.get(int(hex_text[index:index + 4], 16))
                if mapped:
                    text_parts.append(mapped)
        if text_parts:
            results.append("".join(text_parts))
    return results


def target_byte_patterns(target: str) -> list[tuple[str, bytes]]:
    patterns: list[tuple[str, bytes]] = [
        ("utf-8", target.encode("utf-8")),
        ("utf-16-le", target.encode("utf-16-le")),
        ("utf-16-be", target.encode("utf-16-be")),
    ]
    code_units = [int.from_bytes(target.encode("utf-16-be")[i:i + 2], "big") for i in range(0, len(target.encode("utf-16-be")), 2)]
    hex_units = "".join(f"{unit:04X}" for unit in code_units)
    patterns.append(("hex-utf16be-lower", hex_units.lower().encode("ascii")))
    patterns.append(("hex-utf16be-upper", hex_units.encode("ascii")))
    return patterns


def scan_blob_for_targets(blob: bytes, targets: list[str]) -> list[dict[str, str]]:
    hits: list[dict[str, str]] = []
    for target in targets:
        for encoding, pattern in target_byte_patterns(target):
            if pattern and pattern in blob:
                hits.append({"target": target, "encoding": encoding})
    return hits


def expected_redacted_lines(fixture: fitz.Document, targets: list[str]) -> list[list[str]]:
    masks = {target: "*" * len(target) for target in targets}
    pages: list[list[str]] = []
    for page in fixture:
        lines = [normalize_line(line) for line in page.get_text().splitlines()]
        expected: list[str] = []
        for line in lines:
            if not line:
                continue
            updated = line
            for target in targets:
                updated = updated.replace(target, masks[target])
            if line in targets:  # whole-object removal
                continue
            expected.append(updated)
        pages.append(expected)
    return pages


def rendered_page_stats(doc: fitz.Document, dpi: int) -> list[dict[str, object]]:
    stats: list[dict[str, object]] = []
    for page in doc:
        pix = page.get_pixmap(dpi=dpi, alpha=False)
        samples = pix.samples
        stride = max(1, len(samples) // 5000)
        sampled = samples[::stride]
        non_white = sum(1 for value in sampled if value < 245)
        stats.append({
            "width": pix.width,
            "height": pix.height,
            "sampled_values": len(sampled),
            "non_white_sampled_values": non_white,
            "samples_len": len(samples),
        })
    return stats


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--fixture", type=Path, required=True)
    parser.add_argument("--redacted", type=Path, required=True)
    parser.add_argument("--targets", default=",".join(DEFAULT_TARGETS))
    parser.add_argument("--render-dpi", type=int, default=144)
    parser.add_argument("--render-dir", type=Path, default=None)
    args = parser.parse_args()

    targets = [item for item in args.targets.split(",") if item]
    # PDFium leaves deleted xrefs (e.g. 32/33 after whole-object removal) as free
    # sparse-table gaps; PyMuPDF walks them while scanning. Keep stdout JSON-clean.
    fitz.TOOLS.mupdf_display_errors(False)
    fixture = fitz.open(args.fixture)
    redacted = fitz.open(args.redacted)

    checks: dict[str, bool] = {}
    details: dict[str, object] = {}

    checks["page_count_equal"] = fixture.page_count == redacted.page_count
    details["page_count"] = {"fixture": fixture.page_count, "redacted": redacted.page_count}

    fixture_text_raw = "\n".join(page.get_text() for page in fixture)
    redacted_text_raw = "\n".join(page.get_text() for page in redacted)
    fixture_text_norm = fixture_text_raw.replace("\xa0", " ")
    redacted_text_norm = redacted_text_raw.replace("\xa0", " ")

    details["fixture_target_hits_in_text"] = {target: fixture_text_norm.count(target) for target in targets}
    details["redacted_target_hits_in_text"] = {target: redacted_text_norm.count(target) for target in targets}
    checks["fixture_contains_all_targets"] = all(fixture_text_norm.count(target) > 0 for target in targets)
    checks["redacted_text_free_of_targets"] = all(redacted_text_norm.count(target) == 0 for target in targets)

    fixture_search: dict[str, int] = {target: 0 for target in targets}
    redacted_search: dict[str, int] = {target: 0 for target in targets}
    for page in fixture:
        for target in targets:
            fixture_search[target] += len(page.search_for(target))
    for page in redacted:
        for target in targets:
            redacted_search[target] += len(page.search_for(target))
    details["fixture_search_hits"] = fixture_search
    details["redacted_search_hits"] = redacted_search
    checks["redacted_search_free_of_targets"] = all(count == 0 for count in redacted_search.values())

    # Decode page content-stream text via embedded ToUnicode CMaps.
    fixture_cmap = document_cmaps(fixture)
    redacted_cmap = document_cmaps(redacted)
    details["fixture_cmap_entries"] = len(fixture_cmap)
    details["redacted_cmap_entries"] = len(redacted_cmap)

    fixture_decoded_pages: list[list[str]] = []
    for page in fixture:
        ops: list[str] = []
        for stream in page_content_streams(fixture, page):
            ops.extend(decode_text_showing_ops(stream, fixture_cmap))
        fixture_decoded_pages.append(ops)
    redacted_decoded_pages: list[list[str]] = []
    for page in redacted:
        ops = []
        for stream in page_content_streams(redacted, page):
            ops.extend(decode_text_showing_ops(stream, redacted_cmap))
        redacted_decoded_pages.append(ops)

    fixture_decoded_all = "\n".join(text for ops in fixture_decoded_pages for text in ops)
    redacted_decoded_all = "\n".join(text for ops in redacted_decoded_pages for text in ops)
    details["fixture_encoded_target_hits"] = {target: fixture_decoded_all.count(target) for target in targets}
    details["redacted_encoded_target_hits"] = {target: redacted_decoded_all.count(target) for target in targets}
    checks["fixture_content_streams_contain_targets"] = all(
        fixture_decoded_all.count(target) > 0 for target in targets
    )
    checks["redacted_content_streams_free_of_targets"] = all(
        redacted_decoded_all.count(target) == 0 for target in targets
    )

    # Raw bytes, xref objects, and all decompressed xref streams.
    raw_blob = args.redacted.read_bytes()
    raw_hits = scan_blob_for_targets(raw_blob, targets)
    object_hits: list[dict[str, object]] = []
    stream_hits: list[dict[str, object]] = []
    streams_scanned = 0
    objects_scanned = 0
    for xref in range(1, redacted.xref_length()):
        try:
            obj_text = redacted.xref_object(xref, compressed=False)
        except Exception:
            obj_text = None
        if obj_text:
            objects_scanned += 1
            hits = scan_blob_for_targets(obj_text.encode("latin-1", errors="ignore"), targets)
            if hits:
                object_hits.append({"xref": xref, "hits": hits})
        try:
            stream = redacted.xref_stream(xref)
        except Exception:
            stream = None
        if stream is not None:
            streams_scanned += 1
            hits = scan_blob_for_targets(stream, targets)
            if hits:
                stream_hits.append({"xref": xref, "hits": hits})
    details["raw_bytes_scanned"] = len(raw_blob)
    details["xref_objects_scanned"] = objects_scanned
    details["xref_streams_scanned"] = streams_scanned
    details["raw_target_hits"] = raw_hits
    details["xref_object_target_hits"] = object_hits
    details["xref_stream_target_hits"] = stream_hits
    checks["redacted_raw_and_streams_free_of_target_bytes"] = not raw_hits and not object_hits and not stream_hits

    # Metadata equality and leak check.
    fixture_meta = fixture.metadata or {}
    redacted_meta = redacted.metadata or {}
    checks["metadata_equal"] = fixture_meta == redacted_meta
    meta_blob = json.dumps(redacted_meta, ensure_ascii=False)
    xml_meta = redacted.get_xml_metadata() or ""
    meta_hits = [target for target in targets if target in meta_blob or target in xml_meta]
    meta_bytes_hits = scan_blob_for_targets(meta_blob.encode("utf-8"), targets) + scan_blob_for_targets(xml_meta.encode("utf-8"), targets)
    details["fixture_metadata"] = fixture_meta
    details["redacted_metadata"] = redacted_meta
    details["metadata_target_hits"] = meta_hits + meta_bytes_hits
    details["xmp_metadata_len"] = len(xml_meta)
    checks["metadata_free_of_targets"] = not meta_hits and not meta_bytes_hits

    # Exact line-level expected text (other text intact + masked replacements).
    expected_pages = expected_redacted_lines(fixture, targets)
    actual_pages: list[list[str]] = []
    for page in redacted:
        actual_pages.append([normalize_line(line) for line in page.get_text().splitlines() if normalize_line(line)])
    details["expected_lines_per_page"] = expected_pages
    details["actual_lines_per_page"] = actual_pages
    checks["other_text_intact_and_masked"] = expected_pages == actual_pages
    details["masked_marker_count"] = redacted_text_norm.count("*")

    # Render both documents and compare.
    fixture_render = rendered_page_stats(fixture, args.render_dpi)
    redacted_render = rendered_page_stats(redacted, args.render_dpi)
    details["fixture_render"] = fixture_render
    details["redacted_render"] = redacted_render
    checks["redacted_pages_render_nonblank"] = all(
        page["width"] > 0 and page["height"] > 0 and page["non_white_sampled_values"] > 0
        for page in redacted_render
    )

    diff_checked = 0
    diff_pixels = 0
    for fixture_page, redacted_page in zip(fixture, redacted):
        pix_before = fixture_page.get_pixmap(dpi=args.render_dpi, alpha=False)
        pix_after = redacted_page.get_pixmap(dpi=args.render_dpi, alpha=False)
        stride = max(1, len(pix_before.samples) // 5000)
        diff_pixels += sum(
            1 for before, after in zip(pix_before.samples[::stride], pix_after.samples[::stride]) if before != after
        )
        diff_checked += len(pix_before.samples[::stride])
    details["render_diff_sampled_values"] = {"different": diff_pixels, "checked": diff_checked}
    checks["render_differs_from_fixture"] = diff_pixels > 0

    if args.render_dir:
        args.render_dir.mkdir(parents=True, exist_ok=True)
        for index, page in enumerate(redacted):
            pix = page.get_pixmap(dpi=args.render_dpi, alpha=False)
            pix.save(args.render_dir / f"redacted_page{index + 1}.png")

    result = {
        "fixture": str(args.fixture),
        "redacted": str(args.redacted),
        "targets": targets,
        "all_passed": all(checks.values()),
        "checks": checks,
        "details": details,
    }
    print(json.dumps(result, ensure_ascii=False, indent=2))
    return 0 if result["all_passed"] else 1


if __name__ == "__main__":
    sys.exit(main())
