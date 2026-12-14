#!/bin/sh
# 大模型隐私复审（pre-commit 包装）。
#
# 正则层（security_guard.py --check sensitive）挡的是“有形状”的东西：证件号、
# 信用代码、案号、门牌地址、机构全称。挡不住的是“只有语义上才知道是真人”的东西：
# 孤立的人名、去掉后缀的机构简称、只写楼栋的门牌。
#
# 这一层把它们分片丢给律所大模型网关判定（配置见 docs/PRIVACY_GUARD.md）。
# 三条硬约束：
#   1. 模型没配置 / 连不上 → 打印提示后**放行**。隐私闸门不能变成“离线就提交不了”，
#      正则层永远生效，语义层是加成不是前提。
#   2. 本脚本一行文件都不写，避免 pre-commit 把别的进程的改动算到本钩子头上。
#   3. 只看暂存区的新增行，不碰存量——否则历史文件会把所有人的提交钉死。
set -u

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR" || exit 0

PYTHON_BIN="${PRIVACY_PYTHON:-python3}"
if ! command -v "$PYTHON_BIN" >/dev/null 2>&1; then
  echo "llm-privacy: 未找到 $PYTHON_BIN，跳过大模型复审（正则闸门仍然生效）" >&2
  exit 0
fi

exec "$PYTHON_BIN" backend/devtools/security_guard.py --check llm-privacy --mode staged
