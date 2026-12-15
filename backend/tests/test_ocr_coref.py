"""OCR box coreference: cross-page same entity / org alias grouping."""
from types import SimpleNamespace

from app.models.entity_schemas import BoundingBox
from app.services.bid_mode import bid_keep_box_ids
from app.services.ocr_coref import compute_ocr_box_coref


def _box(bid, text, type_id, page=1, source="ocr_has"):
    return BoundingBox(
        id=bid, x=0.1, y=0.1, width=0.2, height=0.02,
        page=page, type=type_id, text=text, selected=True, source=source,
    )


def _cfg(type_id, enabled=True, groups=None):
    return SimpleNamespace(id=type_id, coref_enabled=enabled, linkage_groups=groups or [])


def test_org_alias_and_repeat_mentions_group_across_pages():
    full = _box("b1", "北京某星云达（广州）律师事务所", "INSTITUTION_NAME", page=1)
    short = _box("b2", "某星云达律师事务所", "INSTITUTION_NAME", page=5)
    alias = _box("b3", "XHY某星云达", "INSTITUTION_NAME", page=7)
    other = _box("b4", "深圳某远（广州）律师事务所", "INSTITUTION_NAME", page=2)
    generic = _box("b5", "律师事务所", "INSTITUTION_NAME", page=3)
    configs = [_cfg("INSTITUTION_NAME", True, ["organization_like"])]

    compute_ocr_box_coref({1: [full], 2: [other], 3: [generic], 5: [short], 7: [alias]}, configs)
    assert full.coref_id and full.coref_id == short.coref_id == alias.coref_id
    assert other.coref_id != full.coref_id
    assert generic.coref_id and generic.coref_id != full.coref_id


def test_person_repeats_group_across_pages():
    a = _box("p1", "张三", "PERSON", page=1)
    b = _box("p2", "张三", "PERSON", page=4)
    c = _box("p3", "李四", "PERSON", page=5)
    compute_ocr_box_coref({1: [a], 4: [b], 5: [c]}, [_cfg("PERSON", True, ["person_like"])])
    assert a.coref_id == b.coref_id
    assert c.coref_id != a.coref_id


def test_disabled_type_and_run_override_disable_coref():
    a = _box("d1", "13800000000", "PHONE", page=1)
    b = _box("d2", "13800000000", "PHONE", page=2)
    compute_ocr_box_coref({1: [a], 2: [b]}, [_cfg("PHONE", False)])
    assert a.coref_id is None and b.coref_id is None

    x = _box("p1", "张三", "PERSON", page=1)
    y = _box("p2", "张三", "PERSON", page=2)
    compute_ocr_box_coref({1: [x], 2: [y]}, [_cfg("PERSON", True)], coref_enabled_override=False)
    assert x.coref_id is None and y.coref_id is None


def test_visual_boxes_are_not_grouped():
    seal1 = _box("s1", "公章", "official_seal", page=1, source="visual_features")
    seal2 = _box("s2", "公章", "official_seal", page=2, source="visual_features")
    compute_ocr_box_coref({1: [seal1], 2: [seal2]}, [])
    assert seal1.coref_id is None and seal2.coref_id is None


def test_bid_keep_boxes_follow_coref_group():
    keep = ["北京某星云达（广州）律师事务所"]
    firm = _box("f1", "北京某星云达（广州）律师事务所", "INSTITUTION_NAME", page=2)
    linked_alias = _box("f2", "某别称不直接命中", "INSTITUTION_NAME", page=5)
    other = _box("o1", "深圳某远（广州）律师事务所", "INSTITUTION_NAME", page=2)
    firm.coref_id = "coref_ocr_abc"
    linked_alias.coref_id = "coref_ocr_abc"
    other.coref_id = "coref_ocr_xyz"
    keep_ids = bid_keep_box_ids([firm, linked_alias, other], keep, None)
    assert id(firm) in keep_ids and id(linked_alias) in keep_ids
    assert id(other) not in keep_ids
