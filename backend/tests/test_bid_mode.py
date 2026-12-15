"""Bid-mode rules: firm-name exemption + cover/supervision-card page deletion."""
from __future__ import annotations

import asyncio
import io

import fitz
from PIL import Image

from app.core.config import settings
from app.models.entity_schemas import BoundingBox
from app.models.redaction_schemas import RedactionConfig
from app.models.schemas import Entity, FileType
from app.services.bid_mode import (
    apply_page_deletions,
    clean_bid_keep_names,
    compute_bid_deleted_pages,
    get_bid_config,
    is_bid_exempt_box,
    is_supervision_evaluation_card_text,
    mark_bid_exempt_entities,
    matches_bid_keep_name,
    update_bid_config,
)
from app.services.redactor import Redactor


def test_bid_config_store_roundtrip(tmp_path, monkeypatch):
    monkeypatch.setattr(settings, "BID_CONFIG_STORE_PATH", str(tmp_path / "bid_config.json"))
    assert get_bid_config().law_firm_names == []
    saved = update_bid_config(["北京某星云达（广州）律师事务所", " 律 所 ", "律所"])
    assert saved.law_firm_names == ["北京某星云达（广州）律师事务所", "律 所"]
    assert get_bid_config().law_firm_names == ["北京某星云达（广州）律师事务所", "律 所"]


def _entity(text, type_id, start, end, *, coref_id=None, selected=True):
    return Entity(
        id=f"e_{start}",
        text=text,
        type=type_id,
        start=start,
        end=end,
        confidence=0.95,
        source="has",
        selected=selected,
        coref_id=coref_id,
    )


def test_matches_bid_keep_name_handles_punctuation_and_aliases():
    keep = ["北京某星云达（广州）律师事务所", "XHY某星云达"]
    assert matches_bid_keep_name("北京某星云达(广州)律师事务所", keep)
    assert matches_bid_keep_name("某星云达", keep)
    assert matches_bid_keep_name("XHY某星云达", keep)
    # 短片段/无关主体/个人姓名不能豁免
    assert not matches_bid_keep_name("北京", keep)
    assert not matches_bid_keep_name("北京某帆科技有限公司", keep)
    assert not matches_bid_keep_name("张三", keep)


def test_matches_bid_keep_name_brand_alias_and_generic_suffix_guard():
    keep = ["北京某星云达（广州）律师事务所"]
    # 只配全称时，品牌简称也应识别为乙方律所
    assert matches_bid_keep_name("XHY某星云达", keep)
    assert matches_bid_keep_name("某星云达律师事务所", keep)
    # 通用机构泛称不能误豁免，其他律所也不能
    assert not matches_bid_keep_name("律师事务所", keep)
    assert not matches_bid_keep_name("某某律师事务所", keep)
    assert not matches_bid_keep_name("深圳某远（广州）律师事务所", keep)
    assert not matches_bid_keep_name("某远律师事务所", keep)


def test_bid_carve_boxes_drops_firm_and_carves_overlapping_seal():
    from app.services.bid_mode import bid_carve_boxes_around_kept

    firm = BoundingBox(
        id="firm", x=0.2, y=0.2, width=0.4, height=0.1,
        type="COMPANY_NAME", text="北京某星云达（广州）律师事务所", selected=True,
    )
    seal = BoundingBox(
        id="seal", x=0.3, y=0.15, width=0.2, height=0.3,
        type="official_seal", text="公章", selected=True,
    )
    party2 = BoundingBox(
        id="party2", x=0.1, y=0.6, width=0.3, height=0.05,
        type="COMPANY_NAME", text="深圳某远（广州）律师事务所", selected=True,
    )
    result = bid_carve_boxes_around_kept([firm, seal, party2], ["北京某星云达（广州）律师事务所"])
    # 乙方律所框自身不再打码
    assert all(b.id != "firm" and b.text != firm.text for b in result)
    # 同行其他主体照常打码
    assert any(b.id == "party2" for b in result)
    # 公章框与公司名重叠部分被挖空，其余部分仍遮住
    seal_pieces = [b for b in result if b.id.startswith("seal")]
    assert seal_pieces
    for piece in seal_pieces:
        ix = min(piece.x + piece.width, firm.x + firm.width) - max(piece.x, firm.x)
        iy = min(piece.y + piece.height, firm.y + firm.height) - max(piece.y, firm.y)
        assert ix <= 1e-9 or iy <= 1e-9
    # 挖空后总面积小于原公章框面积
    area = sum(b.width * b.height for b in seal_pieces)
    assert area < seal.width * seal.height


def test_bid_signing_block_keeps_firm_seal_and_partial_name():
    from app.services.bid_mode import bid_carve_boxes_around_kept, bid_keep_box_ids

    keep = ["北京某星云达（广州）律师事务所"]
    file_info = {
        "vision_page_texts": {
            "2": "乙方1：北京某星云达（广州）律师事务所\n乙方2：深圳某远（广州）律师事务所",
        },
        "vision_page_blocks": {
            "7": [
                {"text": "甲方（盖章）：", "x": 0.10, "y": 0.25, "width": 0.15, "height": 0.02},
                {"text": "乙方1（盖章）：", "x": 0.10, "y": 0.42, "width": 0.15, "height": 0.02},
                {"text": "乙方2（盖章）：", "x": 0.10, "y": 0.60, "width": 0.15, "height": 0.02},
            ]
        },
    }

    def box(bid, x, y, w, h, type_id, text):
        return BoundingBox(
            id=bid, x=x, y=y, width=w, height=h, page=7,
            type=type_id, text=text, selected=True,
        )

    seal_party_a = box("seal_a", 0.30, 0.20, 0.15, 0.10, "official_seal", "公章")
    seal_firm = box("seal_firm", 0.28, 0.40, 0.18, 0.12, "official_seal", "公章")
    seal_party2 = box("seal_p2", 0.30, 0.58, 0.18, 0.12, "official_seal", "公章")
    partial_name = box("partial", 0.35, 0.421, 0.12, 0.02, "INSTITUTION_NAME", "某星云达律师事务所")
    party2_name = box("p2_name", 0.35, 0.601, 0.20, 0.02, "INSTITUTION_NAME", "深圳某远（广州）律师事务所")
    lawyer_name = box("lawyer", 0.20, 0.48, 0.05, 0.02, "PERSON", "某律师")
    boxes = [seal_party_a, seal_firm, seal_party2, partial_name, party2_name, lawyer_name]

    keep_ids = bid_keep_box_ids(boxes, keep, file_info)
    assert id(seal_firm) in keep_ids
    assert id(partial_name) in keep_ids
    assert id(seal_party_a) not in keep_ids
    assert id(seal_party2) not in keep_ids
    assert id(party2_name) not in keep_ids
    assert id(lawyer_name) not in keep_ids

    masked = bid_carve_boxes_around_kept(boxes, keep, file_info)
    masked_ids = {b.id for b in masked}
    assert "seal_firm" not in masked_ids
    assert "partial" not in masked_ids
    assert "seal_a" in masked_ids
    assert "seal_p2" in masked_ids
    assert "p2_name" in masked_ids
    assert "lawyer" in masked_ids


def test_mark_bid_exempt_entities_keeps_coref_group_and_others_redacted():
    text = "甲方：北京某星云达（广州）律师事务所，乙方：某星云达，联系人张三"
    entities = [
        _entity("北京某星云达（广州）律师事务所", "ORG", 3, 18, coref_id="coref_001"),
        _entity("某星云达", "ORG", 23, 27, coref_id="coref_001"),
        _entity("张三", "PERSON", 32, 34, coref_id="coref_002"),
    ]
    keep = ["北京某星云达（广州）律师事务所"]
    exempted = mark_bid_exempt_entities(entities, keep)
    assert exempted == 2
    assert [e.selected for e in entities] == [False, False, True]


def test_is_bid_exempt_box_matches_text_only():
    firm_box = BoundingBox(
        id="b1", x=0, y=0, width=1, height=1, type="ORG", text="XHY某星云达", selected=True
    )
    date_box = BoundingBox(
        id="b2", x=0, y=0, width=1, height=1, type="DATE", text="(2026)", selected=True
    )
    seal_box = BoundingBox(
        id="b3", x=0, y=0, width=1, height=1, type="official_seal", text="公章", selected=True
    )
    keep = ["北京某星云达（广州）律师事务所", "XHY某星云达"]
    assert is_bid_exempt_box(firm_box, keep)
    assert not is_bid_exempt_box(date_box, keep)
    assert not is_bid_exempt_box(seal_box, keep)


def test_supervision_card_detection():
    assert is_supervision_evaluation_card_text("监督评价卡\n案件名称：xxx")
    assert is_supervision_evaluation_card_text("  监 督 评 价 表 ")
    assert is_supervision_evaluation_card_text("监督评价\n请对本次服务打分")
    assert not is_supervision_evaluation_card_text("本合同履行完毕后，甲方有权监督评价乙方服务质量")
    assert not is_supervision_evaluation_card_text("")


def test_compute_bid_deleted_pages_cover_and_last_card():
    info = {"page_count": 9, "vision_page_texts": {9: "监督评价卡\n评价内容"}}
    assert compute_bid_deleted_pages(info) == [1, 9]

    info_no_card = {"page_count": 9, "vision_page_texts": {9: "签署页"}}
    assert compute_bid_deleted_pages(info_no_card) == [1]

    text_pdf_info = {"page_count": 3, "pages": ["封面", "正文", "监督评价卡"]}
    assert compute_bid_deleted_pages(text_pdf_info) == [1, 3]

    assert compute_bid_deleted_pages({"page_count": 1}) == []
    # 2 页且末页是评价卡 -> 删除后无内容，跳过删除
    assert compute_bid_deleted_pages({"page_count": 2, "vision_page_texts": {2: "监督评价卡"}}) == []


def test_clean_bid_keep_names_dedupes_normalized_values():
    assert clean_bid_keep_names([" 律所 ", "律 所", "", "OTHER"]) == ["律所", "OTHER"]


def test_apply_page_deletions_on_pdf(tmp_path):
    pdf_path = tmp_path / "doc.pdf"
    doc = fitz.open()
    for _ in range(4):
        doc.new_page()
    doc.save(str(pdf_path))
    doc.close()

    remaining = apply_page_deletions(str(pdf_path), [1, 4])
    assert remaining == 2
    doc = fitz.open(str(pdf_path))
    assert len(doc) == 2
    doc.close()


def _build_scanned_pdf(path: str, page_count: int) -> None:
    doc = fitz.open()
    for _ in range(page_count):
        page = doc.new_page(width=400, height=300)
        img = Image.new("RGB", (400, 300), "white")
        buf = io.BytesIO()
        img.save(buf, format="PNG")
        page.insert_image(page.rect, stream=buf.getvalue())
    doc.save(path)
    doc.close()


def test_preview_entity_map_exempts_firm_entities():
    from app.services.redaction_orchestrator import preview_entity_map

    text = "甲方：北京某星云达（广州）律师事务所，联系人张三"
    entities = [
        _entity("北京某星云达（广州）律师事务所", "ORG", 3, 18, coref_id="coref_001"),
        _entity("某星云达", "ORG", 23, 27, coref_id="coref_001"),
        _entity("张三", "PERSON", 32, 34, coref_id="coref_002"),
    ]
    config = RedactionConfig(
        replacement_mode="structured",
        bid_mode=True,
        bid_keep_names=["北京某星云达（广州）律师事务所"],
    )
    response = preview_entity_map(entities, config)
    assert "张三" in response.entity_map
    assert "北京某星云达（广州）律师事务所" not in response.entity_map
    assert "某星云达" not in response.entity_map
    assert text  # keep linter quiet


def test_redactor_txt_bid_mode_keeps_firm_but_masks_others(tmp_path, monkeypatch):
    monkeypatch.setattr(settings, "OUTPUT_DIR", str(tmp_path / "out"))
    (tmp_path / "out").mkdir()
    source = tmp_path / "contract.txt"
    content = "甲方：张三，乙方：北京某星云达（广州）律师事务所，分支：某星云达"
    source.write_text(content, encoding="utf-8")
    entities = [
        _entity("北京某星云达（广州）律师事务所", "ORG", 8, 23, coref_id="coref_001"),
        _entity("某星云达", "ORG", 28, 32, coref_id="coref_001"),
        _entity("张三", "PERSON", 3, 5, coref_id="coref_002"),
    ]
    config = RedactionConfig(
        replacement_mode="mask",
        bid_mode=True,
        bid_keep_names=["北京某星云达（广州）律师事务所"],
    )
    file_info = {"file_type": FileType.TXT, "file_path": str(source)}
    result = asyncio.run(
        Redactor().redact(
            file_info=file_info,
            entities=entities,
            bounding_boxes=[],
            config=config,
        )
    )
    assert entities[0].selected is False
    assert entities[1].selected is False
    assert entities[2].selected is True
    out_text = open(result["output_path"], encoding="utf-8").read()
    assert "北京某星云达（广州）律师事务所" in out_text
    assert "某星云达" in out_text
    assert "张*" in out_text
    assert result["deleted_pages"] == []


def test_redactor_bid_mode_exempts_firm_and_deletes_pages(tmp_path, monkeypatch):
    monkeypatch.setattr(settings, "OUTPUT_DIR", str(tmp_path / "out"))
    (tmp_path / "out").mkdir()
    source = tmp_path / "scan.pdf"
    _build_scanned_pdf(str(source), 3)

    boxes = [
        BoundingBox(
            id="firm", x=0.05, y=0.05, width=0.4, height=0.1,
            page=2, type="ORG", text="北京某星云达（广州）律师事务所", selected=True,
        ),
        BoundingBox(
            id="date", x=0.5, y=0.5, width=0.2, height=0.1,
            page=2, type="DATE", text="(2026)", selected=True,
        ),
    ]
    config = RedactionConfig(
        replacement_mode="structured",
        image_redaction_method="blackout",
        bid_mode=True,
        bid_keep_names=["北京某星云达（广州）律师事务所"],
    )
    file_info = {
        "file_type": FileType.PDF_SCANNED,
        "file_path": str(source),
        "page_count": 3,
        "vision_page_texts": {3: "监督评价卡"},
    }
    result = asyncio.run(
        Redactor().redact(
            file_info=file_info,
            entities=[],
            bounding_boxes=boxes,
            config=config,
        )
    )

    assert result["deleted_pages"] == [1, 3]
    assert result["output_page_count"] == 1
    assert boxes[0].selected is False  # firm box exempted (kept unredacted)
    assert boxes[1].selected is True  # date box still redacted

    doc = fitz.open(result["output_path"])
    try:
        assert len(doc) == 1
        page = doc.load_page(0)
        pix = page.get_pixmap()
        img = Image.frombytes("RGB", [pix.width, pix.height], pix.samples)
        w, h = img.size
        # date box (0.5-0.7 x, 0.5-0.6 y) is black; firm box area stays white
        assert img.getpixel((int(w * 0.6), int(h * 0.55))) == (0, 0, 0)
        assert img.getpixel((int(w * 0.2), int(h * 0.1))) == (255, 255, 255)
        # 只打码被框选的区域：其余页面保持原样
        assert img.getpixel((int(w * 0.8), int(h * 0.8))) == (255, 255, 255)
    finally:
        doc.close()
