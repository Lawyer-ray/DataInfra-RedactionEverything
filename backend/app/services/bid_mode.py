"""投标模式（bid mode）：页面裁剪 + 乙方律所豁免。

规则：
1. PDF 第 1 页（封面）直接删除；
2. 末页文本像「监督评价卡」时直接删除；
3. 正文页整页遮盖（不依赖 NER 是否识别出敏感项），仅按 OCR/文本坐标保留
   乙方律所名称（全称/简称）区域可读。
"""
from __future__ import annotations

import logging
import os
import re
from collections.abc import Iterable
from datetime import UTC, datetime
from typing import Any

from pydantic import BaseModel, Field

from app.core.config import settings
from app.core.persistence import load_json, save_json
from app.core.tenant_config import store_lock, tenant_store_path

logger = logging.getLogger(__name__)

# 末页「监督评价卡」识别关键字（OCR 文本常带空格/换行，先压缩再匹配）。
SUPERVISION_CARD_KEYWORDS = (
    "监督评价卡",
    "监督评价表",
    "监督评价单",
    "监督评价记录",
)
_SUPERVISION_TITLE_PREFIX = "监督评价"
_SUPERVISION_TITLE_HEAD_CHARS = 60

# 名称归一化：去掉空白与常见标点/括号，英文统一小写，避免全/半角差异。
_NAME_NOISE_RE = re.compile(r"[\s\u3000，。；;、（）()\[\]【】《》“”\"'·.,:：]+")

# 部分包含/子序列匹配要求最短长度，避免两三个字的短词误豁免整页内容。
_BID_NAME_MIN_PARTIAL_LEN = 4
_BID_NAME_SUBSEQUENCE_RATIO = 0.9

# 通用机构后缀/法律词：仅由这些词组成的片段（如「律师事务所」「有限公司」）
# 不能作为同一主体的证据，否则合同里任何泛称都会被误豁免。
_GENERIC_ORG_TOKEN_RE = re.compile(
    r"(?:股份有限公司|有限责任公司|律师事务所|有限公司|事务所|分公司|分所|公司|集团|银行|分行|支行|中心|医院|学校|研究院|委员会"
    r"|law\s*firms?|law\s*offices?|llp|llc|ltd\.?|limited|inc\.?|corp\.?|company|firm|office)",
    re.IGNORECASE,
)

_MIN_MASK_RECT = 1e-4

_ROLE_TOKEN_RE = re.compile(r"(甲方\s*\d*|乙方\s*\d*|丙方\s*\d*|丁方\s*\d*|委托方|受托方)")
_ROLE_SIGN_LABEL_RE = re.compile(
    r"(甲方\s*\d*|乙方\s*\d*|丙方\s*\d*|丁方\s*\d*|委托方|受托方)\s*[（(]?\s*(?:盖章|签章)"
)
_VISUAL_KEEP_TYPES = {"official_seal", "signature", "stamp", "seal", "公章", "签字", "签章"}


class BidConfig(BaseModel):
    """全局投标模式配置（按用户存放，可在单次流程中覆盖）。"""

    law_firm_names: list[str] = Field(
        default_factory=list,
        description="乙方律所名称列表（全称及常用简称，命中后不打码）",
    )
    updated_at: str | None = None


class BidConfigUpdateRequest(BaseModel):
    """保存全局投标模式配置请求。"""

    law_firm_names: list[str] = Field(default_factory=list)


def _store_path(owner_id: str | None = None) -> str:
    return tenant_store_path(owner_id, settings.BID_CONFIG_STORE_PATH, "bid_config.json")


def clean_bid_keep_names(names: Iterable[Any] | None) -> list[str]:
    """Trim, drop empty duplicates (normalized) while preserving input order."""
    result: list[str] = []
    seen: set[str] = set()
    for raw in names or []:
        value = str(raw or "").strip()
        if not value:
            continue
        key = normalize_bid_text(value)
        if not key or key in seen:
            continue
        seen.add(key)
        result.append(value)
    return result


def get_bid_config(owner_id: str | None = None) -> BidConfig:
    raw = load_json(_store_path(owner_id), default={})
    if not isinstance(raw, dict):
        raw = {}
    return BidConfig(
        law_firm_names=clean_bid_keep_names(raw.get("law_firm_names") or []),
        updated_at=raw.get("updated_at") if isinstance(raw.get("updated_at"), str) else None,
    )


def update_bid_config(
    law_firm_names: list[str],
    owner_id: str | None = None,
) -> BidConfig:
    path = _store_path(owner_id)
    config = BidConfig(
        law_firm_names=clean_bid_keep_names(law_firm_names),
        updated_at=datetime.now(UTC).isoformat(),
    )
    with store_lock(path):
        save_json(path, config.model_dump())
    return config


def normalize_bid_text(value: Any) -> str:
    return _NAME_NOISE_RE.sub("", str(value or "")).casefold()


def _subsequence_ratio(short_text: str, long_text: str) -> float:
    if not short_text:
        return 0.0
    cursor = 0
    matched = 0
    for ch in short_text:
        found = long_text.find(ch, cursor)
        if found < 0:
            continue
        matched += 1
        cursor = found + 1
    return matched / len(short_text)


def _name_forms(value: Any) -> list[str]:
    """Compact form plus a CJK-only form (so "XHY某星云达" can match 某星云达)."""
    compact = normalize_bid_text(value)
    if not compact:
        return []
    forms = [compact]
    cjk = "".join(ch for ch in compact if "\u4e00" <= ch <= "\u9fff")
    if cjk and cjk != compact:
        forms.append(cjk)
    return forms


def _distinctive_len(text: str) -> int:
    return len(_GENERIC_ORG_TOKEN_RE.sub("", text))


def _forms_match(value_forms: list[str], keep_forms_list: list[list[str]]) -> bool:
    if not value_forms:
        return False
    for keep_forms in keep_forms_list:
        for value_form in value_forms:
            for keep_form in keep_forms:
                if value_form == keep_form:
                    return True
                shorter, longer = (
                    (value_form, keep_form)
                    if len(value_form) <= len(keep_form)
                    else (keep_form, value_form)
                )
                if len(shorter) < _BID_NAME_MIN_PARTIAL_LEN:
                    continue
                if _distinctive_len(shorter) < _BID_NAME_MIN_PARTIAL_LEN:
                    continue
                if shorter in longer:
                    return True
                if _subsequence_ratio(shorter, longer) >= _BID_NAME_SUBSEQUENCE_RATIO:
                    return True
    return False


def _keep_forms_list(keep_names: Iterable[str] | None) -> list[list[str]]:
    forms_list: list[list[str]] = []
    for raw_name in keep_names or []:
        forms = _name_forms(raw_name)
        if forms:
            forms_list.append(forms)
    return forms_list


def matches_bid_keep_name(value: Any, keep_names: Iterable[str] | None) -> bool:
    """True when *value* refers to one of the kept law firm names.

    Matching tolerates whitespace/punctuation, latin brand prefixes
    ("XHY某星云达" ≈ 北京某星云达（广州）律师事务所) and registered-suffix
    variants, but refuses generic fragments such as "律师事务所" / "有限公司".
    """
    return _forms_match(_name_forms(value), _keep_forms_list(keep_names))


def _is_structured_tag(coref_id: Any) -> bool:
    text = str(coref_id or "")
    return text.startswith("<") and text.endswith(">")


def collect_bid_keep_coref_ids(
    entities: Iterable[Any],
    keep_names: Iterable[str] | None,
) -> set[str]:
    """Coref groups whose mention matches the firm name are kept as a whole."""
    kept: set[str] = set()
    for entity in entities or []:
        if not matches_bid_keep_name(getattr(entity, "text", ""), keep_names):
            continue
        coref_id = getattr(entity, "coref_id", None)
        if coref_id and not _is_structured_tag(coref_id):
            kept.add(str(coref_id))
    return kept


def is_bid_exempt_entity(
    entity: Any,
    keep_names: Iterable[str] | None,
    keep_coref_ids: set[str] | None = None,
) -> bool:
    if matches_bid_keep_name(getattr(entity, "text", ""), keep_names):
        return True
    coref_id = getattr(entity, "coref_id", None)
    return bool(keep_coref_ids and coref_id and str(coref_id) in keep_coref_ids)


def mark_bid_exempt_entities(
    entities: Iterable[Any],
    keep_names: Iterable[str] | None,
) -> int:
    """Deselect (keep unredacted) entities that refer to the law firm."""
    entity_list = list(entities or [])
    if not entity_list or not clean_bid_keep_names(keep_names):
        return 0
    keep_coref_ids = collect_bid_keep_coref_ids(entity_list, keep_names)
    exempted = 0
    for entity in entity_list:
        if getattr(entity, "selected", True) is False:
            continue
        if is_bid_exempt_entity(entity, keep_names, keep_coref_ids):
            try:
                entity.selected = False
                exempted += 1
            except Exception:  # pragma: no cover - read-only stubs
                logger.debug("failed to deselect bid-exempt entity", exc_info=True)
    return exempted


def is_bid_exempt_box(box: Any, keep_names: Iterable[str] | None) -> bool:
    text = getattr(box, "text", None)
    if not text:
        return False
    return matches_bid_keep_name(text, keep_names)


# ---------------------------------------------------------------------------
# 框选遮罩：非乙方律所的框选区域遮盖；与乙方律所框重叠的其它框按区域差集切分
# ---------------------------------------------------------------------------

def _subtract_rect_from_pieces(
    pieces: list[tuple[float, float, float, float]],
    cut: tuple[float, float, float, float],
) -> list[tuple[float, float, float, float]]:
    cx, cy, cw, ch = cut
    cx0, cy0 = max(0.0, cx), max(0.0, cy)
    cx1, cy1 = min(1.0, cx + cw), min(1.0, cy + ch)
    if cx1 <= cx0 or cy1 <= cy0:
        return pieces
    next_pieces: list[tuple[float, float, float, float]] = []
    for rx, ry, rw, rh in pieces:
        rx1, ry1 = rx + rw, ry + rh
        ix0, iy0 = max(rx, cx0), max(ry, cy0)
        ix1, iy1 = min(rx1, cx1), min(ry1, cy1)
        if ix1 <= ix0 or iy1 <= iy0:
            next_pieces.append((rx, ry, rw, rh))
            continue
        if cy0 > ry:
            next_pieces.append((rx, ry, rw, cy0 - ry))
        if cy1 < ry1:
            next_pieces.append((rx, cy1, rw, ry1 - cy1))
        top, bottom = max(ry, cy0), min(ry1, cy1)
        if cx0 > rx:
            next_pieces.append((rx, top, cx0 - rx, bottom - top))
        if cx1 < rx1:
            next_pieces.append((cx1, top, rx1 - cx1, bottom - top))
    return [p for p in next_pieces if p[2] > _MIN_MASK_RECT and p[3] > _MIN_MASK_RECT]


def serialize_ocr_blocks_rects(
    blocks: Iterable[Any] | None,
    page_size: tuple[int, int] | None,
) -> list[dict[str, Any]]:
    """Persist OCR block text + normalized rect (used for signing-block roles)."""
    if not blocks or not page_size:
        return []
    try:
        width, height = int(page_size[0]), int(page_size[1])
    except (TypeError, ValueError, IndexError):
        return []
    if width <= 0 or height <= 0:
        return []
    out: list[dict[str, Any]] = []
    for block in list(blocks)[:600]:
        text = str(getattr(block, "text", "") or "")
        if not text.strip():
            continue
        bbox = getattr(block, "bbox", None)
        if not bbox:
            polygon = getattr(block, "polygon", None)
            if polygon:
                try:
                    xs = [float(pt[0]) for pt in polygon]
                    ys = [float(pt[1]) for pt in polygon]
                    bbox = (min(xs), min(ys), max(xs), max(ys))
                except (TypeError, ValueError, IndexError):
                    bbox = None
        if not bbox:
            continue
        try:
            x1, y1, x2, y2 = (float(v) for v in bbox)
        except (TypeError, ValueError):
            continue
        if x2 <= x1 or y2 <= y1:
            continue
        out.append({
            "text": text,
            "x": round(x1 / width, 5),
            "y": round(y1 / height, 5),
            "width": round((x2 - x1) / width, 5),
            "height": round((y2 - y1) / height, 5),
        })
    return out


def _normalize_role(raw: Any) -> str:
    return re.sub(r"\s+", "", str(raw or ""))


def _kept_party_roles(
    file_info: dict[str, Any] | None,
    keep_names: Iterable[str] | None,
) -> set[str]:
    """Find party roles (e.g. 乙方1) whose body line names the kept law firm."""
    keep_list = clean_bid_keep_names(keep_names)
    if not keep_list:
        return set()
    texts = resolve_bid_page_texts(file_info)
    roles: set[str] = set()
    for page_text in texts.values():
        for raw_line in str(page_text or "").splitlines():
            line = raw_line.strip()
            if not line or not matches_bid_keep_name(line, keep_list):
                continue
            for match in _ROLE_TOKEN_RE.finditer(line):
                role = _normalize_role(match.group(1))
                if role:
                    roles.add(role)
    return roles


def _page_block_list(file_info: dict[str, Any] | None, page: int) -> list[dict[str, Any]]:
    info = file_info if isinstance(file_info, dict) else {}
    blocks_map = info.get("vision_page_blocks")
    if not isinstance(blocks_map, dict):
        return []
    blocks = blocks_map.get(str(int(page)))
    if blocks is None:
        blocks = blocks_map.get(int(page))
    if not isinstance(blocks, list):
        return []
    return [b for b in blocks if isinstance(b, dict)]


def _box_rect(box: Any) -> tuple[int, float, float, float, float] | None:
    try:
        page = int(getattr(box, "page", 1) or 1)
        x = float(getattr(box, "x", 0) or 0)
        y = float(getattr(box, "y", 0) or 0)
        width = float(getattr(box, "width", 0) or 0)
        height = float(getattr(box, "height", 0) or 0)
    except (TypeError, ValueError):
        return None
    if width <= 0 or height <= 0:
        return None
    return (page, x, y, width, height)


def bid_keep_box_ids(
    boxes: Iterable[Any] | None,
    keep_names: Iterable[str] | None,
    file_info: dict[str, Any] | None = None,
) -> set[int]:
    """Which boxes belong to the kept firm (name matches + signing-block seals).

    On signing pages the firm name is often crushed by its own red seal, so OCR
    only reads a tail fragment.  We map party roles (乙方1) from the body text,
    then keep the seal/name boxes inside that role's signing block.
    """
    keep_list = clean_bid_keep_names(keep_names)
    box_list = list(boxes or [])
    if not keep_list:
        return set()
    keep_ids: set[int] = set()
    keep_coref_ids: set[str] = set()
    for box in box_list:
        text = getattr(box, "text", None)
        if text and matches_bid_keep_name(text, keep_list):
            keep_ids.add(id(box))
            coref_id = str(getattr(box, "coref_id", "") or "")
            if coref_id:
                keep_coref_ids.add(coref_id)
    # 其它页已存的同名框的 coref_id 也纳入（预览请求只带当前页框）
    if file_info:
        raw_map = file_info.get("bounding_boxes")
        if isinstance(raw_map, dict):
            for raw_list in raw_map.values():
                if not isinstance(raw_list, list):
                    continue
                for raw_box in raw_list:
                    if isinstance(raw_box, dict):
                        text = raw_box.get("text")
                        coref_id = str(raw_box.get("coref_id") or "")
                    else:
                        text = getattr(raw_box, "text", None)
                        coref_id = str(getattr(raw_box, "coref_id", "") or "")
                    if text and coref_id and matches_bid_keep_name(text, keep_list):
                        keep_coref_ids.add(coref_id)
    if keep_coref_ids:
        # 与乙方律所同属一个指代组的其它框（别名/重复提及）一并保留
        for box in box_list:
            coref_id = str(getattr(box, "coref_id", "") or "")
            if coref_id and coref_id in keep_coref_ids:
                keep_ids.add(id(box))
    roles = _kept_party_roles(file_info, keep_list)
    if not roles or not file_info:
        return keep_ids

    pages = set()
    for box in box_list:
        rect = _box_rect(box)
        if rect:
            pages.add(rect[0])
    for page in pages:
        blocks = _page_block_list(file_info, page)
        if not blocks:
            continue
        labels: list[tuple[str, float, float, float]] = []
        for block in blocks:
            text = str(block.get("text") or "")
            match = _ROLE_SIGN_LABEL_RE.search(text)
            if not match:
                continue
            role = _normalize_role(match.group(1))
            try:
                bx = float(block.get("x") or 0)
                by = float(block.get("y") or 0)
                bh = float(block.get("height") or 0)
            except (TypeError, ValueError):
                continue
            labels.append((role, bx, by, bh))
        if not labels:
            continue
        labels.sort(key=lambda item: item[2])
        page_boxes = []
        for box in box_list:
            rect = _box_rect(box)
            if rect and rect[0] == page:
                page_boxes.append((box, rect))
        for idx, (role, bx, by, bh) in enumerate(labels):
            if role not in roles:
                continue
            prev_y = labels[idx - 1][2] if idx > 0 else 0.0
            next_y = labels[idx + 1][2] if idx + 1 < len(labels) else 1.0
            band_top = (prev_y + by) / 2 if idx > 0 else 0.0
            band_bottom = (by + next_y) / 2 if idx + 1 < len(labels) else 1.0
            for box, (_page, x, y, width, height) in page_boxes:
                if id(box) in keep_ids:
                    continue
                cx = x + width / 2
                cy = y + height / 2
                if not (band_top <= cy <= band_bottom):
                    continue
                text = getattr(box, "text", None) or ""
                if text and matches_bid_keep_name(text, keep_list):
                    keep_ids.add(id(box))
                    continue
                box_type = str(getattr(box, "type", "") or "").strip().lower()
                source = str(getattr(box, "source", "") or "").strip().lower()
                if box_type in _VISUAL_KEEP_TYPES or source == "visual_features":
                    if cx >= bx - 0.05:
                        keep_ids.add(id(box))
                    continue
                # 盖章行的名称文本框（可能被章压住只识别出残片）
                if x >= bx - 0.05 and y < by + bh + 0.03 and y + height > by - 0.03:
                    keep_ids.add(id(box))
    return keep_ids


def bid_carve_boxes_around_kept(
    boxes: Iterable[Any] | None,
    keep_names: Iterable[str] | None,
    file_info: dict[str, Any] | None = None,
) -> list[Any]:
    """Drop kept-firm boxes and carve their rects out of other selected boxes.

    Paper seals/signatures are detected as independent boxes and often overlap
    the firm name stamped underneath; carving keeps the firm name/seal readable
    while everything else in overlapping boxes is still masked.
    """
    keep_list = clean_bid_keep_names(keep_names)
    box_list = list(boxes or [])
    if not keep_list:
        return [box for box in box_list if getattr(box, "selected", True) is not False]
    keep_ids = bid_keep_box_ids(box_list, keep_list, file_info)
    keep_by_page: dict[int, list[tuple[float, float, float, float]]] = {}
    for box in box_list:
        if id(box) not in keep_ids:
            continue
        rect = _box_rect(box)
        if rect is None:
            continue
        page, x, y, width, height = rect
        keep_by_page.setdefault(page, []).append((x, y, width, height))
    result: list[Any] = []
    for box in box_list:
        if getattr(box, "selected", True) is False:
            continue
        if id(box) in keep_ids:
            continue
        rect = _box_rect(box)
        if rect is None:
            result.append(box)
            continue
        page, x, y, width, height = rect
        pieces = [(x, y, width, height)]
        for cut in keep_by_page.get(page) or []:
            pieces = _subtract_rect_from_pieces(pieces, cut)
            if not pieces:
                break
        if not pieces:
            continue
        if len(pieces) == 1 and pieces[0] == (x, y, width, height):
            result.append(box)
            continue
        for idx, (px, py, pw, ph) in enumerate(pieces):
            try:
                result.append(
                    box.model_copy(
                        update={
                            "id": f"{getattr(box, 'id', 'box')}_keep{idx}",
                            "x": round(px, 6),
                            "y": round(py, 6),
                            "width": round(pw, 6),
                            "height": round(ph, 6),
                        }
                    )
                )
            except Exception:
                result.append(box)
                break
    return result


def is_supervision_evaluation_card_text(text: Any) -> bool:
    compact = re.sub(r"\s+", "", str(text or ""))
    if not compact:
        return False
    if any(keyword in compact for keyword in SUPERVISION_CARD_KEYWORDS):
        return True
    return compact[:_SUPERVISION_TITLE_HEAD_CHARS].startswith(_SUPERVISION_TITLE_PREFIX)


def resolve_bid_page_texts(file_info: dict[str, Any] | None) -> dict[int, str]:
    """Collect per-page text from parsed text pages and OCR page texts."""
    texts: dict[int, str] = {}
    info = file_info if isinstance(file_info, dict) else {}
    pages = info.get("pages")
    if isinstance(pages, list):
        for idx, page_text in enumerate(pages, start=1):
            if isinstance(page_text, str) and page_text.strip():
                texts[idx] = page_text
    vision_texts = info.get("vision_page_texts")
    if isinstance(vision_texts, dict):
        for raw_key, raw_text in vision_texts.items():
            try:
                page_no = int(raw_key)
            except (TypeError, ValueError):
                continue
            if isinstance(raw_text, str) and raw_text.strip():
                texts.setdefault(page_no, raw_text)
    return texts


def _read_pdf_page_texts(pdf_path: str) -> dict[int, str]:
    try:
        import fitz

        doc = fitz.open(pdf_path)
    except Exception:
        return {}
    texts: dict[int, str] = {}
    try:
        for idx in range(len(doc)):
            try:
                text = doc.load_page(idx).get_text()
            except Exception:
                continue
            if isinstance(text, str) and text.strip():
                texts[idx + 1] = text
    finally:
        doc.close()
    return texts


def compute_bid_deleted_pages(
    file_info: dict[str, Any] | None,
    *,
    page_count: int | None = None,
    source_pdf_path: str | None = None,
) -> list[int]:
    """Return 1-based page numbers to drop for bid mode (cover + supervision card)."""
    info = file_info if isinstance(file_info, dict) else {}
    count = int(page_count or info.get("page_count") or 0)
    texts = resolve_bid_page_texts(info)
    if source_pdf_path and os.path.isfile(source_pdf_path):
        if count <= 0:
            try:
                import fitz

                doc = fitz.open(source_pdf_path)
                try:
                    count = len(doc)
                finally:
                    doc.close()
            except Exception:
                count = 0
        if not texts:
            texts = _read_pdf_page_texts(source_pdf_path)
    if count <= 1:
        return []
    deleted = {1}
    if is_supervision_evaluation_card_text(texts.get(count, "")):
        deleted.add(count)
    if count - len(deleted) < 1:
        logger.info(
            "bid page deletion skipped: would remove all %d page(s) (deleted=%s)",
            count,
            sorted(deleted),
        )
        return []
    return sorted(deleted)


def apply_page_deletions(pdf_path: str, deleted_pages: Iterable[int]) -> int:
    """Delete 1-based pages in place; returns the remaining page count."""
    import fitz

    target = sorted({int(page) for page in deleted_pages if int(page) >= 1})
    if not target:
        return 0
    doc = fitz.open(pdf_path)
    tmp_path = f"{pdf_path}.bidtmp"
    try:
        original = len(doc)
        valid = [page for page in target if page <= original]
        if not valid or original - len(valid) < 1:
            return original
        for page_no in sorted(valid, reverse=True):
            doc.delete_page(page_no - 1)
        remaining = len(doc)
        doc.save(tmp_path, garbage=3, deflate=True)
    finally:
        doc.close()
    try:
        os.replace(tmp_path, pdf_path)
    finally:
        if os.path.exists(tmp_path):
            try:
                os.remove(tmp_path)
            except OSError:
                pass
    return remaining
