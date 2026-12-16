#!/usr/bin/env python3
"""Create a deterministic 2-page Chinese contract PDF fixture for the PDFium redaction spike.

Page 1 renders native/corpus/text_contract.txt line-by-line with an embedded
Hiragino Sans GB font. Each insert_text call becomes its own PDF text object.
Page 2 contains standalone PII objects to exercise whole-object removal.
"""

from __future__ import annotations

import argparse
from pathlib import Path

import fitz

FONT_PATH = "/System/Library/Fonts/Hiragino Sans GB.ttc"

PAGE2_TITLE = "补充页（整对象删除测试）"
PAGE2_STANDALONE_PII = ["张建国", "13811112222"]
PAGE2_FOOTER = "以上为补充信息，合同正文以第一页为准。"
PAGE2_DATE = "日期：2026年1月10日"

METADATA = {
    "title": "技术服务合同（脱敏测试夹具）",
    "author": "法务测试",
    "subject": "PDFium content-level redaction spike",
    "keywords": "contract, redaction-spike",
    "creator": "pdfium-spike/make_fixture.py",
    "producer": "PyMuPDF",
}


def default_contract_path() -> Path:
    repo_root = Path(__file__).resolve().parents[3]
    return repo_root / "native" / "corpus" / "text_contract.txt"


def build_fixture(contract_path: Path, output_path: Path) -> None:
    lines = [line.rstrip() for line in contract_path.read_text(encoding="utf-8").splitlines()]
    doc = fitz.open()

    page1 = doc.new_page(width=595, height=842)
    if page1.insert_font(fontname="F0", fontfile=FONT_PATH) <= 0:
        raise RuntimeError(f"failed to embed font {FONT_PATH}")
    y = 78.0
    for line_index, line in enumerate(lines):
        if not line:
            y += 12
            continue
        if line_index == 0:
            page1.insert_text((50, y), line, fontname="F0", fontsize=18)
            y += 30
        else:
            page1.insert_text((50, y), line, fontname="F0", fontsize=11)
            y += 21

    page2 = doc.new_page(width=595, height=842)
    page2.insert_font(fontname="F0", fontfile=FONT_PATH)
    page2.insert_text((50, 80), PAGE2_TITLE, fontname="F0", fontsize=18)
    y = 130.0
    for value in PAGE2_STANDALONE_PII:
        # Each call is a standalone text object whose whole text equals the PII.
        page2.insert_text((50, y), value, fontname="F0", fontsize=11)
        y += 24
    page2.insert_text((50, y + 20), PAGE2_FOOTER, fontname="F0", fontsize=11)
    page2.insert_text((50, y + 60), PAGE2_DATE, fontname="F0", fontsize=11)

    doc.set_metadata(METADATA)
    output_path.parent.mkdir(parents=True, exist_ok=True)
    doc.save(output_path, garbage=3, deflate=True)
    doc.close()


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--contract", type=Path, default=default_contract_path())
    parser.add_argument("--output", type=Path, default=Path(__file__).resolve().parent / "tmp" / "fixture_contract.pdf")
    args = parser.parse_args()
    build_fixture(args.contract, args.output)
    print(f"wrote {args.output} ({args.output.stat().st_size} bytes)")


if __name__ == "__main__":
    main()
