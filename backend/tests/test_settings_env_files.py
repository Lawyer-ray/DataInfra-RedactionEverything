"""配置装载：仓库根 .env 必须生效，否则 `make backend` 会落到内置默认 URL。

回归背景：settings 原先只读 backend/.env（本仓库不存在该文件），直接跑
`uvicorn app.main:app`（`make backend`、手工重启）时 VISUAL_FEATURES_BASE_URL
退回默认 127.0.0.1:9090，界面就把 8090 上的 mac 视觉服务报成「离线」。
"""

from __future__ import annotations

import os
import subprocess
import sys
from pathlib import Path

from app.core.config import BACKEND_DIR, REPO_ROOT, settings


def _read_env_value(path: Path, key: str) -> str | None:
    if not path.exists():
        return None
    for line in path.read_text(encoding="utf-8").splitlines():
        stripped = line.strip()
        if not stripped or stripped.startswith("#") or "=" not in stripped:
            continue
        name, _, value = stripped.partition("=")
        if name.strip() == key:
            return value.strip().strip('"').strip("'")
    return None


def test_env_file_includes_repo_root_then_backend_override():
    env_files = settings.model_config.get("env_file")
    paths = [str(Path(p).resolve()) for p in (env_files if isinstance(env_files, (list, tuple)) else [env_files])]

    assert str((REPO_ROOT / ".env").resolve()) in paths
    assert str((BACKEND_DIR / ".env").resolve()) in paths
    # 后者优先：backend/.env 用于单机覆盖仓库根 .env
    assert paths.index(str((BACKEND_DIR / ".env").resolve())) > paths.index(
        str((REPO_ROOT / ".env").resolve())
    )


def test_repo_root_env_is_loaded_regardless_of_cwd(tmp_path):
    expected = _read_env_value(REPO_ROOT / ".env", "VISUAL_FEATURES_BASE_URL")
    if not expected:
        # 仓库根没有 .env（CI/干净 checkout）：只验证结构性配置，跳过取值校验
        return

    env = {k: v for k, v in os.environ.items() if k != "VISUAL_FEATURES_BASE_URL"}
    env["PYTHONPATH"] = str(BACKEND_DIR)
    result = subprocess.run(
        [sys.executable, "-c", "from app.core.config import settings; print(settings.VISUAL_FEATURES_BASE_URL)"],
        cwd=tmp_path,
        env=env,
        capture_output=True,
        text=True,
        timeout=120,
        check=True,
    )
    assert result.stdout.strip() == expected
