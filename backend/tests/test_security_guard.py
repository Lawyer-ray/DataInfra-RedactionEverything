"""敏感信息闸门（backend/devtools/security_guard.py）的回归测试。

闸门本身也是一段「只许更严、不许更松」的代码：这里钉住四类行为——
真号码要拦、形状像真号码的假数据要放、脱敏写法要放、看了会漏的模式（案名里裹着机构名）要拦。
"""

from __future__ import annotations

import importlib.util
from pathlib import Path

_GUARD_PATH = Path(__file__).resolve().parents[1] / "devtools" / "security_guard.py"
_spec = importlib.util.spec_from_file_location("security_guard", _GUARD_PATH)
assert _spec and _spec.loader
guard = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(guard)


def _hit(line: str) -> bool:
    return guard._privacy_hit(line) is not None


def _with_valid_uscc_check(body: str) -> str:
    """现场算校验位——测试里不存任何真实号码。"""
    total = sum(guard.USCC_CHARSET.index(c) * w for c, w in zip(body, guard.USCC_WEIGHTS, strict=True))
    return body + guard.USCC_CHARSET[(31 - total % 31) % 31]


def _with_valid_id_check(body: str) -> str:
    total = sum(int(c) * w for c, w in zip(body, guard.CN_ID_BODY_WEIGHTS, strict=True))
    return body + guard.CN_ID_CHECK_CHARS[total % 11]


def test_credit_code_is_flagged_only_when_checksum_is_valid() -> None:
    real_looking = _with_valid_uscc_check("91440101000000000")
    assert _hit(f'CODE = "{real_looking}"')
    fake = "91440101000000000X"
    assert not guard._valid_uscc_checksum(fake)
    assert not _hit(f'CODE = "{fake}"')


def test_placeholder_credit_code_is_not_flagged() -> None:
    # 91310000XXXXXXXXXX 的校验位有 1/31 概率恰好合法，靠占位符判据放行
    assert not _hit('"91310000XXXXXXXXXX"')


def test_id_card_is_flagged_only_when_checksum_is_valid() -> None:
    real_looking = _with_valid_id_check("11010119900101000")
    assert _hit(f'ID = "{real_looking}"')
    assert not _hit('"11010119900101000X"')


def test_fake_phone_whitelist_vs_unknown_number() -> None:
    assert not _hit('PHONE = "13800138000"')
    assert _hit('PHONE = "13812345678"')  # privacy-allow：测的就是这条规则


def test_company_inside_case_name_is_still_flagged() -> None:
    # 「张三」是示例名，但被案名前缀裹住的机构名不能因此一起被豁免
    assert _hit("张三诉深圳市甲汇五金制品有限公司借款合同纠纷")  # privacy-allow：虚构机构名，测的是「案名里裹着机构名」
    assert not _hit("某某诉某某科技有限公司借款合同纠纷")


def test_anonymized_entity_and_document_ref_are_allowed() -> None:
    assert not _hit("住所地：某省某市某园区")
    assert not _hit("某某律所某诉字（2026）第号")


def test_court_case_number_and_address_need_concrete_values() -> None:
    assert _hit("（2024）粤0305民初12345号")  # privacy-allow：虚构案号
    assert not _hit("（20XX）某01民初某某号")
    assert _hit("住广东省深圳市宝安区福永街道和平社区永和路 88 号 3 栋 1201")  # privacy-allow：虚构地址
    assert not _hit("签约地：广东省深圳市宝安区")


def test_home_path_flags_personal_user_but_not_container_users() -> None:
    assert _hit('P = "/Users/someone/Downloads/secret.docx"')  # privacy-allow：虚构路径
    assert not _hit('P = "/home/ubuntu/.cache/deps"')


def test_allowlist_marker_releases_deliberate_fixtures() -> None:
    assert guard._has_allowlist_marker('PHONE = "13812345678"  # privacy-allow：客服号段')
    assert not guard._has_allowlist_marker('PHONE = "13812345678"')  # privacy-allow：测的就是「没有标记」


def _with_valid_luhn_check(body: str) -> str:
    """补齐 Luhn 校验位——测试里不存任何真实卡号。"""
    for check in "0123456789":
        candidate = body + check
        if guard._valid_bank_card_checksum(candidate):
            return candidate
    raise AssertionError("Luhn 校验位补不齐")


def test_bank_card_is_flagged_only_when_luhn_is_valid() -> None:
    real_looking = _with_valid_luhn_check("622200000000000")
    assert _hit(f'CARD = "{real_looking}"')
    assert not _hit('CARD = "6222000000000000000"')  # 全零尾号，Luhn 不过
