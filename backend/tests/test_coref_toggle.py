"""Per-type coreference switch wiring + stable grouping across chunks."""
from types import SimpleNamespace

import pytest

from app.core.config import settings
from app.models.schemas import Entity
from app.services import entity_type_service
from app.services.entity_type_service import UpdateEntityTypeRequest
from app.services.hybrid_ner_service import HybridNERService


def _entity(text, type_id, start, end, *, source="has", coref_id=None):
    return Entity(
        id=f"e_{start}",
        text=text,
        type=type_id,
        start=start,
        end=end,
        confidence=0.95,
        source=source,
        coref_id=coref_id,
    )


def test_resolve_coref_settings_reads_switch_and_groups():
    disabled, groups = HybridNERService._resolve_coref_settings([
        SimpleNamespace(id="org", coref_enabled=True, linkage_groups=["organization_like"]),
        SimpleNamespace(id="PHONE", coref_enabled=False, linkage_groups=[]),
        SimpleNamespace(id="custom_vendor", coref_enabled=True, linkage_groups=["organization_like"]),
        SimpleNamespace(id="PERSON"),
    ])
    assert disabled == {"PHONE"}
    assert groups["ORG"] == {"organization_like"}
    assert groups["CUSTOM_VENDOR"] == {"organization_like"}


def test_org_alias_coref_links_when_enabled_and_skips_when_disabled():
    service = HybridNERService()
    full = "某市甲科技有限公司"
    short = "某市甲科技公司"
    text = f"{full}与{short}签约"
    entities = [
        _entity(full, "ORG", 0, len(full)),
        _entity(short, "ORG", text.index(short), text.index(short) + len(short)),
    ]

    enabled_result = service._cross_validate(
        [item.model_copy() for item in entities], text, {"ORG"}
    )
    assert len({item.coref_id for item in enabled_result}) == 1

    disabled_result = service._cross_validate(
        [item.model_copy() for item in entities],
        text,
        {"ORG"},
        coref_disabled_types={"ORG"},
    )
    assert all(item.coref_id is None for item in disabled_result)


def test_semantic_mention_propagation_skips_disabled_types():
    service = HybridNERService()
    text = "张三出席，张三发言。"
    source = _entity("张三", "PERSON", 0, 2)

    enabled = service._cross_validate([source.model_copy()], text, {"PERSON"})
    assert len(enabled) == 2
    assert enabled[0].coref_id == enabled[1].coref_id

    disabled = service._cross_validate(
        [source.model_copy()],
        text,
        {"PERSON"},
        coref_disabled_types={"PERSON"},
    )
    assert len(disabled) == 1
    assert disabled[0].coref_id is None


def test_custom_org_like_type_participates_via_linkage_groups():
    service = HybridNERService()
    full = "某市乙贸易有限公司"
    short = "某市乙贸易公司"
    text = f"{full}与{short}签约"
    entities = [
        _entity(full, "custom_vendor", 0, len(full), source="regex"),
        _entity(short, "custom_vendor", text.index(short), text.index(short) + len(short), source="regex"),
    ]
    groups = {"CUSTOM_VENDOR": {"organization_like"}}

    linked = service._cross_validate(
        [item.model_copy() for item in entities],
        text,
        {"CUSTOM_VENDOR"},
        linkage_groups_by_type=groups,
    )
    assert len({item.coref_id for item in linked}) == 1

    without_groups = service._cross_validate(
        [item.model_copy() for item in entities],
        text,
        {"CUSTOM_VENDOR"},
    )
    assert len({item.coref_id for item in without_groups}) == 2


def test_chunk_local_coref_ids_do_not_collide_and_same_text_groups():
    service = HybridNERService()
    text = "张三与李四，张三。"
    entities = [
        _entity("张三", "PERSON", 0, 2, source="regex", coref_id="coref_0"),
        _entity("李四", "PERSON", 3, 5, source="regex", coref_id="coref_0"),
        _entity("张三", "PERSON", 6, 8, source="regex", coref_id="coref_1"),
    ]

    result = service._cross_validate(entities, text, {"PERSON"})

    by_text: dict[str, set[str]] = {}
    for item in result:
        by_text.setdefault(item.text, set()).add(item.coref_id)
    assert by_text["张三"] != by_text["李四"]
    assert len(by_text["张三"]) == 1


def test_preset_coref_toggle_persists_and_keeps_other_fields_locked(monkeypatch, tmp_path):
    monkeypatch.setattr(settings, "DATA_DIR", str(tmp_path))
    monkeypatch.setattr(settings, "ENTITY_TYPES_STORE_PATH", str(tmp_path / "entity_types.json"))
    monkeypatch.setattr(
        entity_type_service,
        "entity_types_db",
        {key: value.model_copy(deep=True) for key, value in entity_type_service.entity_types_db.items()},
    )

    updated = entity_type_service.update_type(
        "ORG",
        UpdateEntityTypeRequest(coref_enabled=False),
        owner_id=None,
    )
    assert updated is not None
    assert updated.coref_enabled is False
    assert updated.linkage_groups == []

    reloaded = entity_type_service._load_entity_types()
    assert reloaded["ORG"].coref_enabled is False
    assert reloaded["ORG"].linkage_groups == []

    reenabled = entity_type_service.update_type(
        "ORG",
        UpdateEntityTypeRequest(coref_enabled=True),
        owner_id=None,
    )
    assert reenabled is not None
    assert reenabled.coref_enabled is True
    assert reenabled.linkage_groups == list(
        entity_type_service.PRESET_ENTITY_TYPES["ORG"].linkage_groups
    )

    with pytest.raises(ValueError):
        entity_type_service.update_type(
            "ORG",
            UpdateEntityTypeRequest(name="改名"),
            owner_id=None,
        )


def test_custom_type_coref_toggle_clears_linkage_groups(monkeypatch, tmp_path):
    monkeypatch.setattr(settings, "DATA_DIR", str(tmp_path))
    monkeypatch.setattr(settings, "ENTITY_TYPES_STORE_PATH", str(tmp_path / "entity_types.json"))
    monkeypatch.setattr(
        entity_type_service,
        "entity_types_db",
        {key: value.model_copy(deep=True) for key, value in entity_type_service.entity_types_db.items()},
    )

    created = entity_type_service.create_type(
        entity_type_service.CreateEntityTypeRequest(
            name="供应商名称",
            data_domain="organization_subject",
            generic_target="GEN_ORGANIZATION_SUBJECT",
            coref_enabled=True,
        ),
        owner_id=None,
    )
    assert created.linkage_groups == ["organization_like"]

    updated = entity_type_service.update_type(
        created.id,
        UpdateEntityTypeRequest(coref_enabled=False),
        owner_id=None,
    )
    assert updated is not None
    assert updated.coref_enabled is False
    assert updated.linkage_groups == []


def test_run_level_coref_override_disables_all_types():
    from app.models.vision_schemas import HybridNERRequest
    from app.services.file_processing_service import _apply_coref_override
    from app.services.entity_type_service import EntityTypeConfig

    types = [
        EntityTypeConfig(id="PERSON", name="姓名", coref_enabled=True),
        EntityTypeConfig(id="ORG", name="组织", coref_enabled=True),
    ]
    effective = _apply_coref_override(types, False)
    assert all(item.coref_enabled is False for item in effective)
    # 原对象不被修改（避免污染共享预置）
    assert all(item.coref_enabled is True for item in types)
    # True/None 表示按实体类型配置（不覆盖）
    assert _apply_coref_override(types, True) is types
    assert _apply_coref_override(types, None) is types

    assert HybridNERRequest().coref_enabled is None
    assert HybridNERRequest(coref_enabled=False).coref_enabled is False
