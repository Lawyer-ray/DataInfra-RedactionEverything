#!/usr/bin/env python3
"""PyMuPDF render-latency comparison for native/corpus/scanned_10p.pdf."""

from __future__ import annotations

import argparse
import concurrent.futures
import json
import statistics
import time
from pathlib import Path

import fitz


def default_pdf() -> Path:
    repo_root = Path(__file__).resolve().parents[3]
    return repo_root / "native" / "corpus" / "scanned_10p.pdf"


def measure(
    path: Path,
    max_side: int | None,
    dpi: float | None,
    iterations: int,
    warmup: int,
    oracle_style: bool,
    concurrency: int,
) -> dict:
    doc = fitz.open(path)
    page_count = doc.page_count

    def render_page(index: int) -> dict:
        start = time.perf_counter()
        if oracle_style:
            # Mirrors FileParser.get_pdf_page_image: open per page, 150 dpi,
            # render, and encode PNG (what oracle pdf_render_ms measured).
            local_doc = fitz.open(path)
            try:
                page = local_doc.load_page(index)
                effective_dpi = dpi if dpi is not None else 150.0
                zoom = effective_dpi / 72.0
                width = int(round(page.rect.width * zoom))
                height = int(round(page.rect.height * zoom))
                pix = page.get_pixmap(matrix=fitz.Matrix(zoom, zoom))
                png_blob = pix.tobytes("png")
                png_len = len(png_blob)
            finally:
                local_doc.close()
        else:
            page = doc.load_page(index)
            if dpi is not None:
                zoom = dpi / 72.0
                width = int(round(page.rect.width * zoom))
                height = int(round(page.rect.height * zoom))
            else:
                longest = max(page.rect.width, page.rect.height)
                zoom = max_side / longest
                width = int(round(page.rect.width * zoom))
                height = int(round(page.rect.height * zoom))
            pix = page.get_pixmap(matrix=fitz.Matrix(zoom, zoom), alpha=False)
            png_len = 0
        elapsed_ms = (time.perf_counter() - start) * 1000.0
        samples = pix.samples
        step = max(1, len(samples) // 5000)
        non_white = sum(1 for value in samples[::step] if value < 245)
        return {
            "page": index,
            "width": pix.width,
            "height": pix.height,
            "ms": elapsed_ms,
            "png_bytes": png_len,
            "non_white_sampled_values": non_white,
        }

    def render_batch() -> tuple[list[dict], float]:
        start = time.perf_counter()
        if concurrency > 1:
            with concurrent.futures.ThreadPoolExecutor(max_workers=concurrency) as pool:
                samples = list(pool.map(render_page, range(page_count)))
        else:
            samples = [render_page(index) for index in range(page_count)]
        wall_ms = (time.perf_counter() - start) * 1000.0
        return samples, wall_ms

    for _ in range(warmup):
        render_batch()

    runs = []
    for _ in range(iterations):
        samples, wall_ms = render_batch()
        runs.append({
            "total_ms": sum(sample["ms"] for sample in samples),
            "batch_wall_ms": wall_ms,
            "pages": samples,
        })

    all_ms = [sample["ms"] for run in runs for sample in run["pages"]]
    per_page = []
    for index in range(page_count):
        values = [run["pages"][index]["ms"] for run in runs]
        first = runs[0]["pages"][index]
        per_page.append({
            "page": index,
            "width": first["width"],
            "height": first["height"],
            "mean_ms": statistics.mean(values),
            "min_ms": min(values),
            "max_ms": max(values),
            "png_bytes": first["png_bytes"],
            "non_white_sampled_values": first["non_white_sampled_values"],
        })

    result = {
        "input": str(path),
        "mode": {
            "max_side": max_side,
            "dpi": dpi,
            "oracle_style": oracle_style,
            "concurrency": concurrency,
        },
        "page_count": page_count,
        "iterations": iterations,
        "warmup": warmup,
        "mean_ms_per_page": statistics.mean(all_ms),
        "median_ms_per_page": statistics.median(all_ms),
        "min_ms_per_page": min(all_ms),
        "max_ms_per_page": max(all_ms),
        "mean_iteration_total_ms": statistics.mean(run["total_ms"] for run in runs),
        "mean_iteration_wall_ms": statistics.mean(run["batch_wall_ms"] for run in runs),
        "pages": per_page,
    }
    doc.close()
    return result


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("pdf", nargs="?", type=Path, default=default_pdf())
    parser.add_argument("--max-side", type=int, default=1500)
    parser.add_argument("--dpi", type=float, default=None)
    parser.add_argument("--iterations", type=int, default=3)
    parser.add_argument("--warmup", type=int, default=1)
    parser.add_argument("--oracle-style", action="store_true")
    parser.add_argument("--concurrency", type=int, default=1)
    args = parser.parse_args()
    result = measure(
        args.pdf,
        None if args.dpi is not None else args.max_side,
        args.dpi,
        args.iterations,
        args.warmup,
        args.oracle_style,
        args.concurrency,
    )
    print(json.dumps(result, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
