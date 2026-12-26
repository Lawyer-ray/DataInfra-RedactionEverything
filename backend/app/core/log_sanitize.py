"""Runtime log redaction helpers.

This is a *safety net*: primary fix is never logging document text, entity
values, filenames or secrets in the first place. This module catches the
common shapes if a future call site (or a third-party exception) slips one
into a log message.

Patterns intentionally cover Chinese PII that this product processes (ID card,
mobile/landline, bank card, email) plus credentials (Bearer/API keys/JWT) and
developer home paths. Ordinary short numbers/dates are left untouched.
"""

from __future__ import annotations

import re
from typing import Any

_CN_ID_RE = re.compile(
    r"(?<![0-9A-Za-z])([1-9]\d{5}(?:18|19|20)\d{2}(?:0[1-9]|1[0-2])(?:0[1-9]|[12]\d|3[01])\d{3}[0-9Xx])(?![0-9A-Za-z])"
)
# 16-19 digits, optionally grouped with spaces or hyphens (bank cards).
_BANK_CARD_RE = re.compile(r"(?<!\d)(?:\d[ -]?){15,18}\d(?!\d)")
_CN_MOBILE_RE = re.compile(r"(?<!\d)(?:\+?86[-\s]?)?(1[3-9]\d{9})(?!\d)")
_CN_LANDLINE_RE = re.compile(r"(?<!\d)0\d{2,3}-\d{7,8}(?!\d)")
_EMAIL_RE = re.compile(r"\b[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}\b")
_BEARER_RE = re.compile(r"(?i)\b(bearer)\s+[A-Za-z0-9._~+/-]{12,}=*")
_JWT_RE = re.compile(r"\beyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\b")
_API_KEY_RE = re.compile(
    r"\b(?:sk-[A-Za-z0-9_-]{16,}|hf_[A-Za-z0-9]{16,}|gh[pousr]_[A-Za-z0-9]{16,}|AKIA[0-9A-Z]{16})\b"
)
_HOME_PATH_RE = re.compile(r"(/Users/|[A-Za-z]:\\\\?Users\\\\)([^/\s\\]+)")

_REPLACEMENTS: tuple[tuple[re.Pattern[str], str], ...] = (
    (_CN_ID_RE, "[REDACTED_ID]"),
    (_BANK_CARD_RE, "[REDACTED_BANK_CARD]"),
    (_CN_MOBILE_RE, "[REDACTED_PHONE]"),
    (_CN_LANDLINE_RE, "[REDACTED_PHONE]"),
    (_EMAIL_RE, "[REDACTED_EMAIL]"),
    (_BEARER_RE, r"\1 [REDACTED_TOKEN]"),
    (_JWT_RE, "[REDACTED_JWT]"),
    (_API_KEY_RE, "[REDACTED_KEY]"),
)


def redact_sensitive_text(value: str) -> str:
    """Mask common PII / secret shapes in a free-form text string."""
    if not value:
        return value
    text = value
    for pattern, replacement in _REPLACEMENTS:
        text = pattern.sub(replacement, text)
    return _HOME_PATH_RE.sub(r"\1<user>", text)


def sanitize_log_value(value: Any) -> Any:
    """Recursively redact string values inside structured log payloads."""
    if isinstance(value, str):
        return redact_sensitive_text(value)
    if isinstance(value, dict):
        return {key: sanitize_log_value(item) for key, item in value.items()}
    if isinstance(value, list):
        return [sanitize_log_value(item) for item in value]
    if isinstance(value, tuple):
        return tuple(sanitize_log_value(item) for item in value)
    return value


