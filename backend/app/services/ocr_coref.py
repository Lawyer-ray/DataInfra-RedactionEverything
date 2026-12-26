"""OCR 框指代消解：扫描件/图片文本链路的框级共指分组。

同一类型里，相同文本或组织简称/全称（子序列覆盖率规则）的多个 OCR 框归到
同一个类型内共指组，并写入确定性的 ``coref_id``（跨页、跨请求稳定）。
遵守实体类型的 ``coref_enabled`` 开关与本次运行级 ``coref_enabled`` 覆盖。
"""
from __future__ import annotations

import hashlib
import logging
from collections.abc import Iterable
from typing import Any

from app.models.type_mapping import canonical_type_id, linkage_groups_for_type
from app.services.bid_mode import _distinctive_len, _name_forms, _subsequence_ratio

logger = logging.getLogger(__name__)

_ORG_ALIAS_MIN_LEN = 4
_ORG_ALIAS_COVERAGE = 0.9

_ORG_LIKE_TYPE_IDS = {
    "ORG",
    "COMPANY_NAME",
    "INSTITUTION_NAME",
    "GOVERNMENT_AGENCY",
    "WORK_UNIT",
    "DEPARTMENT_NAME",
    "PROJECT_NAME",
    "LEGAL_COURT",
    "LEGAL_SERVICE_ORG",
    "FIN_INSTITUTION",
    "MED_INSTITUTION",
    "BANK_NAME",
}

_VISUAL_BOX_TYPES = {
    "official_seal",
    "seal",
    "stamp",
    "signature",
    "face",
    "fingerprint",
    "qr_code",
    "barcode",
    "id_card",
    "bank_card",
    "license_plate",
    "passport",
}


def _is_text_box(box: Any) -> bool:
    source = str(getattr(box, "source", "") or "").strip().lower()
    if source in {"visual_features", "visual_feature_model", "local_fallback"}:
        return False
    box_type = str(getattr(box, "type", "") or "").strip().lower()
    if box_type in _VISUAL_BOX_TYPES:
        return False
    return bool(str(getattr(box, "text", "") or "").strip())


def _org_alias_related(forms_a: list[str], forms_b: list[str]) -> bool:
    for form_a in forms_a:
        for form_b in forms_b:
            if form_a == form_b:
                return True
            shorter, longer = (
                (form_a, form_b) if len(form_a) <= len(form_b) else (form_b, form_a)
            )
            if len(shorter) < _ORG_ALIAS_MIN_LEN:
                continue
            if _distinctive_len(shorter) < _ORG_ALIAS_MIN_LEN:
                continue
            if shorter in longer or _subsequence_ratio(shorter, longer) >= _ORG_ALIAS_COVERAGE:
                return True
    return False


def _is_org_like(type_id: str, groups_by_type: dict[str, set[str]]) -> bool:
    canonical = canonical_type_id(type_id)
    if canonical in _ORG_LIKE_TYPE_IDS:
        return True
    groups = groups_by_type.get(canonical)
    if groups is None:
        groups = linkage_groups_for_type(canonical)
    return "organization_like" in groups


def _resolve_type_settings(
    type_configs: Iterable[Any] | None,
) -> tuple[set[str], dict[str, set[str]]]:
    disabled: set[str] = set()
    groups_by_type: dict[str, set[str]] = {}
    for type_config in type_configs or []:
        canonical = canonical_type_id(getattr(type_config, "id", ""))
        if not canonical:
            continue
        enabled = getattr(type_config, "coref_enabled", True)
        if enabled is not None and not bool(enabled):
            disabled.add(canonical)
        groups = getattr(type_config, "linkage_groups", None) or []
        if groups:
            groups_by_type[canonical] = {str(group) for group in groups}
    return disabled, groups_by_type


def compute_ocr_box_coref(
    boxes_by_page: dict[int, list[Any]],
    type_configs: Iterable[Any] | None,
    coref_enabled_override: bool | None = None,
) -> int:
    """Assign deterministic ``coref_id`` values to OCR text boxes in place."""
    disabled_types, groups_by_type = _resolve_type_settings(type_configs)
    entries: list[dict[str, Any]] = []
    for page_no in sorted(boxes_by_page):
        for box in boxes_by_page.get(page_no) or []:
            if not hasattr(box, "coref_id") and not isinstance(box, dict):
                continue
            if not _is_text_box(box):
                _set_coref_id(box, None)
                continue
            canonical = canonical_type_id(getattr(box, "type", ""))
            if coref_enabled_override is False or canonical in disabled_types:
                _set_coref_id(box, None)
                continue
            forms = _name_forms(getattr(box, "text", ""))
            if not forms:
                _set_coref_id(box, None)
                continue
            entries.append({
                "box": box,
                "page": page_no,
                "type": canonical,
                "forms": forms,
                "primary": forms[0],
            })

    if not entries:
        return 0

    parent = list(range(len(entries)))

    def find(index: int) -> int:
        while parent[index] != index:
            parent[index] = parent[parent[index]]
            index = parent[index]
        return index

    def union(a: int, b: int) -> None:
        root_a, root_b = find(a), find(b)
        if root_a != root_b:
            parent[root_b] = root_a

    # 1) 同类型 + 同文本（归一化后）直接成组
    buckets: dict[tuple[str, str], int] = {}
    for idx, entry in enumerate(entries):
        key = (entry["type"], entry["primary"])
        if key in buckets:
            union(idx, buckets[key])
        else:
            buckets[key] = idx

    # 2) 组织类：简称/全称子序列覆盖率归并（同类型内）
    by_type: dict[str, list[int]] = {}
    for idx, entry in enumerate(entries):
        by_type.setdefault(entry["type"], []).append(idx)
    for type_id, indices in by_type.items():
        if len(indices) < 2 or not _is_org_like(type_id, groups_by_type):
            continue
        for pos_i in range(len(indices)):
            idx_i = indices[pos_i]
            for pos_j in range(pos_i + 1, len(indices)):
                idx_j = indices[pos_j]
                if find(idx_i) == find(idx_j):
                    continue
                if _org_alias_related(entries[idx_i]["forms"], entries[idx_j]["forms"]):
                    union(idx_i, idx_j)

    # 3) 按组内最长文本（tie: 字典序）生成稳定 coref_id
    components: dict[int, list[int]] = {}
    for idx in range(len(entries)):
        components.setdefault(find(idx), []).append(idx)
    for members in components.values():
        canonical_entry = max(
            (entries[m] for m in members),
            key=lambda entry: (len(entry["primary"]), entry["primary"]),
        )
        digest = hashlib.sha1(
            f"{canonical_entry['type']}|{canonical_entry['primary']}".encode()
        ).hexdigest()[:8]
        coref_id = f"coref_ocr_{digest}"
        for member in members:
            _set_coref_id(entries[member]["box"], coref_id)

    logger.info(
        "OCR coref assigned: %d boxes in %d group(s), disabled_types=%d",
        len(entries),
        len(components),
        len(disabled_types),
    )
    return len(entries)


def _set_coref_id(box: Any, coref_id: str | None) -> None:
    try:
        if isinstance(box, dict):
            box["coref_id"] = coref_id
        else:
            box.coref_id = coref_id
    except Exception:
        logger.debug("failed to set coref_id on box", exc_info=True)
