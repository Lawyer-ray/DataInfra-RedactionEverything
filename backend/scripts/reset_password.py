"""本地账户密码重置（break-glass）：忘记密码时在服务器上直接改。

复用 app.core.auth 的本地存储（data/auth.json），不新增任何 HTTP 管理接口：

- 只重置**已存在**的账户，绝不新建（避免手滑造出一个 super_admin）
- 顺带递增该账户的 auth_version：旧 token 立即失效，所有设备需重新登录
- 需要能读 data/auth.json 的本地权限才能执行，等同服务器管理员权限

用法（在仓库根目录执行）：

    .venv/bin/python backend/scripts/reset_password.py --list
    .venv/bin/python backend/scripts/reset_password.py admin 'NewPassw0rd!'
"""

from __future__ import annotations

import argparse
import os
import sys
from pathlib import Path

BACKEND_DIR = Path(__file__).resolve().parents[1]
# settings.DATA_DIR 是相对 backend/ 解析的，先切目录再 import app.core.auth
os.chdir(BACKEND_DIR)
sys.path.insert(0, str(BACKEND_DIR))

from app.core import auth  # noqa: E402
from app.core.config import settings  # noqa: E402


def _print_users() -> None:
    users = auth.list_users()
    print(f"账户（{settings.DATA_DIR}/auth.json）：")
    if not users:
        print("  （空：首次启动请在登录页创建管理员密码）")
        return
    for user in users:
        flags = []
        if user.get("disabled"):
            flags.append("已禁用")
        if user.get("auth_source") == "ldap":
            flags.append("目录账号")
        suffix = f"  [{', '.join(flags)}]" if flags else ""
        print(f"  {user.get('username')}  role={user.get('role')}{suffix}")


def main() -> int:
    parser = argparse.ArgumentParser(description="本地重置账户密码（不新建账户）")
    parser.add_argument("username", nargs="?", help="要重置的账户名")
    parser.add_argument("password", nargs="?", help="新密码")
    parser.add_argument("--list", action="store_true", help="只列出账户，不修改密码")
    args = parser.parse_args()

    if args.list or not args.username:
        _print_users()
        return 0 if args.list else 1

    if not args.password:
        parser.error("缺少新密码（或用 --list 只查看账户）")

    user = auth.get_user(args.username)
    if not user:
        print(f"账户不存在：{args.username}（本脚本不会新建账户）", file=sys.stderr)
        _print_users()
        return 1

    errors = auth.validate_password_strength(args.password)
    if errors:
        print("密码强度不足：", file=sys.stderr)
        for message in errors:
            print(f"  - {message}", file=sys.stderr)
        return 1

    version = auth.set_password(
        args.password,
        username=args.username,
        invalidate_existing_tokens=True,
    )
    print(f"已重置 {user.get('username')} 的密码（auth_version={version}，旧 token 全部失效）。")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
