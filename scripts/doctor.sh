#!/usr/bin/env bash
# 本地开发环境体检：只读检测，不修改文件，不打印 .env 的任何值。
set -u

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR" || exit 1

ok() { printf '  [ok]   %s\n' "$1"; }
warn() { printf '  [warn] %s\n' "$1"; }
fail() { printf '  [fail] %s\n' "$1"; }
section() { printf '\n%s\n' "$1"; }

section "平台"
printf '  OS: %s / %s\n' "$(uname -s)" "$(uname -m)"
case "$(uname -s)" in
  Darwin | Linux) ok "支持当前平台" ;;
  *) warn "仅支持 macOS / Linux；Windows 请用 WSL，见 README_zh.md" ;;
esac

section "工具链"
tool() {
  local label="$1"
  shift
  if command -v "$1" >/dev/null 2>&1; then
    ok "$label: $("$@" 2>&1 | head -n1)"
  else
    warn "$label: 未安装"
  fi
}
tool "node" node --version
# 仓库 package.json 声明 engines: node >=24 <25；更高版本一般可用但未经 CI 覆盖，
# 这里只提示、不阻断——真正阻断会让「换台机器就跑不起来」变成常态。
node_major="$(node -p 'process.versions.node.split(".")[0]' 2>/dev/null || echo 0)"
if [ "$node_major" -ge 24 ] 2>/dev/null && [ "$node_major" -le 24 ]; then
  :
elif [ "$node_major" -gt 24 ] 2>/dev/null; then
  warn "node 主版本 $node_major 超出 package.json 的 >=24 <25（CI 未覆盖，遇到构建异常先切回 24）"
fi
tool "npm" npm --version
tool "python3" python3 --version
tool "uv" uv --version

section "Python 虚拟环境（.venv / .venv-ocr / .venv-vision）"
check_venv() {
  local dir="$1" probe="$2" py="$ROOT_DIR/$1/bin/python"
  if [ ! -x "$py" ]; then
    fail "$dir 不存在"
    return
  fi
  if "$py" -c "$probe" >/dev/null 2>&1; then
    ok "$dir 可用（$("$py" -V 2>&1)）"
  else
    warn "$dir 存在但关键依赖缺失，运行 make install"
  fi
}
check_venv .venv "import fastapi, uvicorn"
check_venv .venv-ocr "import fastapi, PIL"
check_venv .venv-vision "import torch, cv2"

section "配置（仅检查是否存在，不显示内容）"
if [ -f .env ]; then
  ok ".env 存在"
else
  warn ".env 缺失，运行 make env（从 .env.mac.example 复制）"
fi
if [ -f .env.mac.example ]; then
  ok ".env.mac.example 模板存在"
else
  warn ".env.mac.example 模板缺失"
fi

section "端口占用（3000 前端 / 8000 后端 / 8080 文本 / 8082 OCR / 8090 视觉）"
for port in 3000 8000 8080 8082 8090; do
  owner="$(lsof -nP -iTCP:"$port" -sTCP:LISTEN 2>/dev/null | awk 'NR==2 {print $1" pid="$2}')"
  if [ -n "$owner" ]; then
    printf '  [busy] %-5s %s\n' "$port" "$owner"
  else
    printf '  [free] %-5s -\n' "$port"
  fi
done

section "磁盘剩余（仓库所在卷）"
df -h "$ROOT_DIR" 2>/dev/null | awk 'NR==1 || NR==2'

printf '\n体检完成（只读）。常见问题见 docs/LOCAL_DEV.md。\n'
