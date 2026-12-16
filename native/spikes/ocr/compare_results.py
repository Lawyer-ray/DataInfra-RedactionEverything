#!/usr/bin/env python3
"""Compare Swift Vision OCR spike output against the Python sidecar reference.

Reads native/spikes/ocr/results_python.json and results_swift.json, compares
per-page box counts, normalized text multisets (trim/collapse whitespace),
missing/extra texts, confidence diffs, geometry deltas and char-box parity,
prints a summary, and writes compare_report.json.
"""

from __future__ import annotations

import json
from collections import Counter, defaultdict
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
SPIKE_DIR = ROOT / "native/spikes/ocr"
PYTHON_RESULTS = SPIKE_DIR / "results_python.json"
SWIFT_RESULTS = SPIKE_DIR / "results_swift.json"
REPORT = SPIKE_DIR / "compare_report.json"


def normalize(text: str) -> str:
    return " ".join(str(text).split())


def round6(value: float) -> float:
    return round(float(value), 6)


def summarize_diffs(values: list[float]) -> dict[str, float]:
    if not values:
        return {"mean": 0.0, "max": 0.0}
    return {
        "mean": round6(sum(values) / len(values)),
        "max": round6(max(values)),
    }


def compare_pages(py_boxes: list[dict], sw_boxes: list[dict]) -> dict:
    py_by_norm: dict[str, list[dict]] = defaultdict(list)
    sw_by_norm: dict[str, list[dict]] = defaultdict(list)
    for box in py_boxes:
        py_by_norm[normalize(box.get("text", ""))].append(box)
    for box in sw_boxes:
        sw_by_norm[normalize(box.get("text", ""))].append(box)

    missing: list[dict] = []
    extra: list[dict] = []
    confidence_diffs: list[dict] = []
    geometry_diffs: list[dict] = []
    matched = 0
    exact_raw_matches = 0
    char_total_py = 0
    char_total_sw = 0

    for box in py_boxes:
        char_total_py += len(box.get("chars", []))
    for box in sw_boxes:
        char_total_sw += len(box.get("chars", []))

    for key in sorted(set(py_by_norm) | set(sw_by_norm)):
        py_group = sorted(py_by_norm.get(key, []), key=lambda b: (b.get("y", 0), b.get("x", 0)))
        sw_group = sorted(sw_by_norm.get(key, []), key=lambda b: (b.get("y", 0), b.get("x", 0)))
        pair_count = min(len(py_group), len(sw_group))
        for index in range(pair_count):
            py_box = py_group[index]
            sw_box = sw_group[index]
            matched += 1
            if str(py_box.get("text", "")) == str(sw_box.get("text", "")):
                exact_raw_matches += 1
            conf_diff = abs(float(py_box.get("confidence", 0.0)) - float(sw_box.get("confidence", 0.0)))
            confidence_diffs.append(
                {
                    "text": key,
                    "python": float(py_box.get("confidence", 0.0)),
                    "swift": float(sw_box.get("confidence", 0.0)),
                    "abs_diff": round6(conf_diff),
                }
            )
            dx = abs(float(py_box.get("x", 0.0)) - float(sw_box.get("x", 0.0)))
            dy = abs(float(py_box.get("y", 0.0)) - float(sw_box.get("y", 0.0)))
            dw = abs(float(py_box.get("width", 0.0)) - float(sw_box.get("width", 0.0)))
            dh = abs(float(py_box.get("height", 0.0)) - float(sw_box.get("height", 0.0)))
            geometry_diffs.append(
                {"dx": dx, "dy": dy, "dw": dw, "dh": dh}
            )
        for py_box in py_group[pair_count:]:
            missing.append(
                {
                    "text": str(py_box.get("text", "")),
                    "normalized": key,
                    "x": py_box.get("x"),
                    "y": py_box.get("y"),
                    "confidence": py_box.get("confidence"),
                    "chars": len(py_box.get("chars", [])),
                }
            )
        for sw_box in sw_group[pair_count:]:
            extra.append(
                {
                    "text": str(sw_box.get("text", "")),
                    "normalized": key,
                    "x": sw_box.get("x"),
                    "y": sw_box.get("y"),
                    "confidence": sw_box.get("confidence"),
                    "chars": len(sw_box.get("chars", [])),
                }
            )

    conf_values = [item["abs_diff"] for item in confidence_diffs]
    top_conf = sorted(confidence_diffs, key=lambda item: item["abs_diff"], reverse=True)[:5]
    geometry_summary = {
        "dx": summarize_diffs([item["dx"] for item in geometry_diffs]),
        "dy": summarize_diffs([item["dy"] for item in geometry_diffs]),
        "dw": summarize_diffs([item["dw"] for item in geometry_diffs]),
        "dh": summarize_diffs([item["dh"] for item in geometry_diffs]),
        "max_component_abs_diff": round6(
            max(
                [max(item["dx"], item["dy"], item["dw"], item["dh"]) for item in geometry_diffs],
                default=0.0,
            )
        ),
    }

    return {
        "python_boxes": len(py_boxes),
        "swift_boxes": len(sw_boxes),
        "confidence_diffs": confidence_diffs,
        "box_count_diff": len(sw_boxes) - len(py_boxes),
        "box_counts_equal": len(py_boxes) == len(sw_boxes),
        "matched_by_normalized_text": matched,
        "exact_raw_text_matches": exact_raw_matches,
        "normalized_match_ratio": round6(matched / len(py_boxes)) if py_boxes else 1.0,
        "exact_raw_match_ratio": round6(exact_raw_matches / len(py_boxes)) if py_boxes else 1.0,
        "missing_from_swift": missing,
        "extra_in_swift": extra,
        "confidence": {
            "matched": len(confidence_diffs),
            "mean_abs_diff": summarize_diffs(conf_values)["mean"],
            "max_abs_diff": summarize_diffs(conf_values)["max"],
            "top_diffs": top_conf,
        },
        "geometry": geometry_summary,
        "chars": {
            "python": char_total_py,
            "swift": char_total_sw,
            "diff": char_total_sw - char_total_py,
        },
    }


def main() -> None:
    python_data = json.loads(PYTHON_RESULTS.read_text(encoding="utf-8"))
    swift_data = json.loads(SWIFT_RESULTS.read_text(encoding="utf-8"))
    py_pages = {page["page"]: page for page in python_data["pages"]}
    sw_pages = {page["page"]: page for page in swift_data["pages"]}
    page_names = sorted(set(py_pages) | set(sw_pages))

    page_reports = []
    all_missing = []
    all_extra = []
    all_confidence = []
    all_geometry = []
    for name in page_names:
        py_boxes = py_pages.get(name, {}).get("boxes", [])
        sw_boxes = sw_pages.get(name, {}).get("boxes", [])
        report = compare_pages(py_boxes, sw_boxes)
        report["page"] = name
        page_reports.append(report)
        for item in report["missing_from_swift"]:
            all_missing.append({"page": name, **item})
        for item in report["extra_in_swift"]:
            all_extra.append({"page": name, **item})
        all_confidence.extend(
            [
                {
                    "page": name,
                    "text": item["text"],
                    "python": item["python"],
                    "swift": item["swift"],
                    "abs_diff": item["abs_diff"],
                }
                for item in report["confidence_diffs"]
            ]
        )
        report.pop("confidence_diffs")
        all_geometry.append(
            {
                "page": name,
                "max_component_abs_diff": report["geometry"]["max_component_abs_diff"],
                "dx_mean": report["geometry"]["dx"]["mean"],
                "dy_mean": report["geometry"]["dy"]["mean"],
                "dw_mean": report["geometry"]["dw"]["mean"],
                "dh_mean": report["geometry"]["dh"]["mean"],
            }
        )

    total_py = sum(report["python_boxes"] for report in page_reports)
    total_sw = sum(report["swift_boxes"] for report in page_reports)
    total_matched = sum(report["matched_by_normalized_text"] for report in page_reports)
    total_exact = sum(report["exact_raw_text_matches"] for report in page_reports)
    conf_mean = round6(sum(item["abs_diff"] for item in all_confidence) / len(all_confidence)) if all_confidence else 0.0
    conf_max = round6(max((item["abs_diff"] for item in all_confidence), default=0.0))
    conf_hist = Counter(round(item["abs_diff"], 4) for item in all_confidence)
    top_conf = sorted(all_confidence, key=lambda item: item["abs_diff"], reverse=True)[:10]

    overall = {
        "pages_compared": len(page_reports),
        "pages_with_equal_box_counts": sum(1 for report in page_reports if report["box_counts_equal"]),
        "python_boxes": total_py,
        "swift_boxes": total_sw,
        "box_count_diff": total_sw - total_py,
        "matched_by_normalized_text": total_matched,
        "missing_count": len(all_missing),
        "extra_count": len(all_extra),
        "normalized_text_equality": total_matched == total_py == total_sw and not all_missing and not all_extra,
        "normalized_match_ratio": round6(total_matched / total_py) if total_py else 1.0,
        "exact_raw_match_ratio": round6(total_exact / total_py) if total_py else 1.0,
        "confidence_compared": len(all_confidence),
        "confidence_nonzero_diff_count": sum(
            1 for item in all_confidence if item["abs_diff"] > 1e-9
        ),
        "confidence_diff_histogram": {str(key): value for key, value in sorted(conf_hist.items())},
        "confidence_mean_abs_diff": conf_mean,
        "confidence_max_abs_diff": conf_max,
        "geometry_max_component_abs_diff": round6(
            max((item["max_component_abs_diff"] for item in all_geometry), default=0.0)
        ),
        "chars_python": sum(report["chars"]["python"] for report in page_reports),
        "chars_swift": sum(report["chars"]["swift"] for report in page_reports),
    }

    output = {
        "python_model": python_data.get("model"),
        "swift_model": swift_data.get("model"),
        "overall": overall,
        "missing_texts": all_missing,
        "extra_texts": all_extra,
        "top_confidence_diffs": top_conf,
        "geometry_by_page": all_geometry,
        "pages": page_reports,
    }
    REPORT.write_text(json.dumps(output, ensure_ascii=False, indent=2), encoding="utf-8")

    print("=== Python vs Swift Vision OCR ===")
    print(f"pages={overall['pages_compared']} py_boxes={total_py} swift_boxes={total_sw} "
          f"matched={total_matched} missing={len(all_missing)} extra={len(all_extra)}")
    print(f"normalized_text_equality={overall['normalized_text_equality']} "
          f"normalized_match_ratio={overall['normalized_match_ratio']} "
          f"exact_raw_match_ratio={overall['exact_raw_match_ratio']}")
    print(f"confidence mean_abs_diff={conf_mean} max_abs_diff={conf_max}")
    print(f"geometry max_component_abs_diff={overall['geometry_max_component_abs_diff']}")
    print(f"chars python={overall['chars_python']} swift={overall['chars_swift']}")
    print("\nper-page:")
    print("page      py   sw  matched  missing  extra  conf_mean  conf_max  geom_max  chars_py  chars_sw")
    for report in page_reports:
        print(
            f"{report['page']:<8} {report['python_boxes']:>4} {report['swift_boxes']:>4} "
            f"{report['matched_by_normalized_text']:>8} {len(report['missing_from_swift']):>8} "
            f"{len(report['extra_in_swift']):>6} {report['confidence']['mean_abs_diff']:>10} "
            f"{report['confidence']['max_abs_diff']:>9} {report['geometry']['max_component_abs_diff']:>9} "
            f"{report['chars']['python']:>9} {report['chars']['swift']:>9}"
        )
    if all_missing:
        print("\nMISSING FROM SWIFT:")
        for item in all_missing:
            print(f"  [{item['page']}] {item['text']!r} conf={item['confidence']} x={item['x']} y={item['y']}")
    else:
        print("\nMISSING FROM SWIFT: none")
    if all_extra:
        print("\nEXTRA IN SWIFT:")
        for item in all_extra:
            print(f"  [{item['page']}] {item['text']!r} conf={item['confidence']} x={item['x']} y={item['y']}")
    else:
        print("\nEXTRA IN SWIFT: none")
    if top_conf:
        print("\ntop confidence diffs:")
        for item in top_conf:
            print(
                f"  [{item['page']}] {item['text']!r} py={item['python']} sw={item['swift']} diff={item['abs_diff']}"
            )
    print(f"\nwrote {REPORT}")


if __name__ == "__main__":
    main()
