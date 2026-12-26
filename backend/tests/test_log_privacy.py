"""Runtime log privacy regressions.

Locks three things:
1. Log output formatters mask common PII/secret shapes (safety net for third
   party tracebacks and future call sites).
2. The HaS NER result log line records bucket names/counts only — never entity
   values.
3. The security guard refuses to let any log file into git.
"""

from __future__ import annotations

import asyncio
import importlib.util
import io
import json
import logging
from pathlib import Path

from app.core.logging_config import RedactingTextFormatter, RequestIdJsonFormatter
from app.core.log_sanitize import redact_sensitive_text
from app.services.ocr_has_vision_service import OCRTextBlock
from app.services.vision.ocr_pipeline import run_has_text_analysis


class _StubHaSClient:
    def __init__(self, result):
        self.result = result

    def ner(self, text, entity_types=None, **kwargs):
        return dict(self.result)


class _NameType:
    id = "PERSON"
    name = "姓名"


class _IdType:
    id = "ID_CARD"
    name = "身份证号"


def _blocks():
    lines = ["姓名 张三", "身份证号 110101199001010011", "电话 13800138000"]
    return [
        OCRTextBlock(
            text=line,
            polygon=[[0, 40 * i], [400, 40 * i], [400, 40 * i + 30], [0, 40 * i + 30]],
        )
        for i, line in enumerate(lines)
    ]


def test_has_text_ner_result_log_never_contains_entity_values(caplog):
    client = _StubHaSClient({
        "姓名": ["张三"],
        "身份证号": ["110101199001010011"],
    })
    logger_name = "app.services.vision.has_text_analysis"
    with caplog.at_level(logging.INFO, logger=logger_name):
        asyncio.run(
            run_has_text_analysis(_blocks(), client, vision_types=[_NameType(), _IdType()])
        )

    result_lines = [r.getMessage() for r in caplog.records if "HaS NER result" in r.getMessage()]
    assert result_lines, "expected the bucket-summary log line"
    payload = "\n".join(result_lines)
    # Bucket names and counts are fine; the values must not be.
    assert "姓名" in payload and "身份证号" in payload
    assert "张三" not in payload
    assert "110101199001010011" not in payload


def test_redact_sensitive_text_masks_pii_and_secrets():
    raw = (
        "id=110101199001010011 phone=13800138000 card=6222021001112223330 "
        "mail=a.b@example.com Authorization: Bearer abcdefghijklmnop "
        "key=sk-abcdefghijklmnopqrstuvwxyz path=/Users/someone/Downloads/x.docx"  # privacy-allow：虚构路径，测的是脱敏正则
    )
    masked = redact_sensitive_text(raw)
    for secret in ("110101199001010011", "13800138000", "6222021001112223330", "a.b@example.com"):
        assert secret not in masked
    assert "abcdefghijklmnop" not in masked
    assert "sk-abcdefghijklmnop" not in masked
    assert "/Users/someone" not in masked  # privacy-allow：虚构路径，测的是脱敏正则
    assert "/Users/<user>/Downloads/x.docx" in masked


def test_json_formatter_masks_pii_in_message():
    formatter = RequestIdJsonFormatter(fmt="%(timestamp)s %(level)s %(logger)s %(message)s")
    record = logging.LogRecord(
        name="app.test",
        level=logging.INFO,
        pathname=__file__,
        lineno=1,
        msg="leaked id 110101199001010011",
        args=(),
        exc_info=None,
    )
    out = formatter.format(record)
    data = json.loads(out)
    assert "110101199001010011" not in data["message"]
    assert "[REDACTED_ID]" in data["message"]


def test_text_formatter_masks_pii_in_message():
    formatter = RedactingTextFormatter(fmt="%(name)s %(message)s")
    record = logging.LogRecord(
        name="app.test",
        level=logging.INFO,
        pathname=__file__,
        lineno=1,
        msg="leaked phone 13800138000",
        args=(),
        exc_info=None,
    )
    buf = io.StringIO()
    handler = logging.StreamHandler(buf)
    handler.setFormatter(formatter)
    handler.handle(record)
    out = buf.getvalue()
    assert "13800138000" not in out
    assert "[REDACTED_PHONE]" in out


def _load_guard():
    guard_path = Path(__file__).resolve().parents[1] / "devtools" / "security_guard.py"
    spec = importlib.util.spec_from_file_location("security_guard_log_privacy", guard_path)
    assert spec and spec.loader
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def test_guard_blocks_log_files_from_being_committed():
    guard = _load_guard()
    assert guard._is_log_file("logs/backend.log")
    assert guard._is_log_file("backend/data/audit/audit.log")
    assert guard._is_log_file("backend/data/docx_font_trace.jsonl")
    assert guard._is_log_file("foo.log.1")
    assert guard._is_log_file("foo.log.gz")
    assert guard._is_log_file("nohup.out")
    # Executable source files are never mistaken for logs.
    assert not guard._is_log_file("backend/app/core/logging_config.py")
    assert not guard._is_log_file("frontend/src/features/auth/auth-context.tsx")

    errors = guard.check_sensitive(["logs/backend.log"], "all", None, None)
    assert errors and "日志文件不允许入库" in errors[0]


def test_filename_audit_detail_never_stores_real_filename():
    from app.core.audit import filename_audit_detail

    detail = filename_audit_detail("2-律师事务所介绍信（某某公司诉某某买卖合同纠纷一案）V1.docx")
    assert "filename" not in detail
    assert detail["ext"] == ".docx"
    assert detail["name_chars"] > 0

    detail2 = filename_audit_detail("scan.png", resumable=True)
    assert detail2 == {"ext": ".png", "name_chars": 8, "resumable": True}
