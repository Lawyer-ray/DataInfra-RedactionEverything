#!/usr/bin/env python3
"""Compare in-process HaS NER output (native/spikes/llm/output_inprocess.txt)
against the Python oracle golden entities (native/corpus/golden/text_contract.oracle.json)."""

import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
out_path = Path(sys.argv[1]) if len(sys.argv) > 1 else Path(__file__).with_name("output_inprocess.txt")
oracle_path = ROOT / "native/corpus/golden/text_contract.oracle.json"

raw = out_path.read_text(encoding="utf-8")
data = json.loads(raw)

has_pairs: set[tuple[str, str]] = set()
empty_buckets: list[str] = []
for etype, values in data.items():
    if not isinstance(values, list):
        raise SystemExit(f"non-list bucket for {etype}: {type(values)}")
    if not values:
        empty_buckets.append(etype)
    for v in values:
        if not isinstance(v, str) or not v:
            raise SystemExit(f"bad value under {etype}: {v!r}")
        has_pairs.add((etype, v))

oracle = json.loads(oracle_path.read_text(encoding="utf-8"))
oracle_pairs = {(e["type"], e["text"]) for e in oracle["entities"]}

matched = has_pairs & oracle_pairs
oracle_only = oracle_pairs - has_pairs
has_only = has_pairs - oracle_pairs

print(f"json_valid: true")
print(f"has_buckets: {len(data)} empty_buckets: {empty_buckets}")
print(f"has_entities: {len(has_pairs)} oracle_entities: {len(oracle_pairs)}")
print(f"matched: {len(matched)}")
print("oracle_only:")
for t, v in sorted(oracle_only):
    print(f"  - {t}\t{v}")
print("has_only:")
for t, v in sorted(has_only):
    print(f"  + {t}\t{v}")
recall = len(matched) / len(oracle_pairs) if oracle_pairs else 1.0
precision = len(matched) / len(has_pairs) if has_pairs else 1.0
print(f"recall_vs_oracle: {recall:.4f} precision_vs_oracle: {precision:.4f}")
