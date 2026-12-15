"""「记住我」登录：勾选后签发长有效期 token + 持久 cookie，未勾选沿用默认 TTL。"""

from __future__ import annotations

import time

import jwt
import pytest
from fastapi.testclient import TestClient

from app.api import auth as auth_api
from app.core import auth
from app.core.config import settings
from app.core.rate_limit import RateLimiter
from app.main import app

client = TestClient(app)

USERNAME = "remember_user"
PASSWORD = "Passw0rd!2026"
NEW_PASSWORD = "NewPassw0rd!2026"


@pytest.fixture(autouse=True)
def _scoped(monkeypatch, tmp_path):
    monkeypatch.setattr(settings, "AUTH_ENABLED", True)
    monkeypatch.setattr(settings, "DATA_DIR", str(tmp_path))
    monkeypatch.setattr(auth, "_AUTH_FILE", str(tmp_path / "auth.json"))
    monkeypatch.setattr(auth_api, "_auth_limiter", RateLimiter(max_requests=10_000, window_seconds=60))
    auth.create_user(USERNAME, PASSWORD, role="super_admin")
    yield


def _login(remember: bool):
    response = client.post(
        "/api/v1/auth/login",
        json={"username": USERNAME, "password": PASSWORD, "remember": remember},
    )
    assert response.status_code == 200, response.text
    return response


def _access_token_cookie_max_age(response) -> int | None:
    """返回 access_token cookie 的 Max-Age；会话 cookie（无 Max-Age）返回 None。"""
    for value in response.headers.get_list("set-cookie"):
        if not value.startswith("access_token="):
            continue
        for part in value.split(";"):
            name, _, raw = part.strip().partition("=")
            if name.lower() == "max-age":
                return int(raw)
        return None
    raise AssertionError("access_token cookie was not set")


def _token_lifetime_seconds(token: str) -> float:
    payload = jwt.decode(token, options={"verify_signature": False})
    return float(payload["exp"]) - time.time()


def test_login_without_remember_keeps_default_ttl():
    response = _login(remember=False)
    default_ttl = settings.JWT_EXPIRE_MINUTES * 60

    assert response.json()["expires_in"] == default_ttl
    # 未勾选「记住我」→ 会话 cookie：关浏览器即失效，不写 Max-Age
    assert _access_token_cookie_max_age(response) is None
    assert _token_lifetime_seconds(response.json()["access_token"]) == pytest.approx(default_ttl, abs=120)


def test_login_with_remember_issues_long_lived_token_and_cookie():
    response = _login(remember=True)
    remember_ttl = settings.AUTH_REMEMBER_DAYS * 86400

    assert response.json()["expires_in"] == remember_ttl
    assert _access_token_cookie_max_age(response) == remember_ttl
    assert _token_lifetime_seconds(response.json()["access_token"]) == pytest.approx(remember_ttl, abs=120)


def test_remember_ttl_follows_config(monkeypatch):
    monkeypatch.setattr(settings, "AUTH_REMEMBER_DAYS", 7)

    response = _login(remember=True)

    assert response.json()["expires_in"] == 7 * 86400
    assert _access_token_cookie_max_age(response) == 7 * 86400


def test_remember_flag_is_optional_and_defaults_to_short_ttl():
    response = client.post(
        "/api/v1/auth/login",
        json={"username": USERNAME, "password": PASSWORD},
    )

    assert response.status_code == 200, response.text
    assert response.json()["expires_in"] == settings.JWT_EXPIRE_MINUTES * 60
    assert _access_token_cookie_max_age(response) is None


def test_change_password_without_remember_keeps_session_cookie():
    login = _login(remember=False)
    headers = {"Authorization": f"Bearer {login.json()['access_token']}"}

    response = client.post(
        "/api/v1/auth/change-password",
        json={"old_password": PASSWORD, "new_password": NEW_PASSWORD},
        headers=headers,
    )

    assert response.status_code == 200, response.text
    assert _access_token_cookie_max_age(response) is None


def test_change_password_keeps_remember_ttl():
    login = _login(remember=True)
    headers = {"Authorization": f"Bearer {login.json()['access_token']}"}

    response = client.post(
        "/api/v1/auth/change-password",
        json={"old_password": PASSWORD, "new_password": NEW_PASSWORD, "remember": True},
        headers=headers,
    )

    assert response.status_code == 200, response.text
    assert response.json()["expires_in"] == settings.AUTH_REMEMBER_DAYS * 86400
    assert _access_token_cookie_max_age(response) == settings.AUTH_REMEMBER_DAYS * 86400


def test_remembered_token_still_authenticates_status():
    token = _login(remember=True).json()["access_token"]

    status = client.get("/api/v1/auth/status", headers={"Authorization": f"Bearer {token}"})

    assert status.status_code == 200
    assert status.json()["authenticated"] is True
    assert status.json()["username"] == USERNAME
