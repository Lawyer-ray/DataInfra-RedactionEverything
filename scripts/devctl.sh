#!/usr/bin/env bash
# 本地开发控制脚本：Makefile 目标的实现（bash，macOS / Linux）。
# 只做编排与状态展示，不修改 scripts/dev.mjs / dev-mac.mjs / stop-dev.mjs 的启动逻辑。
set -u

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR" || exit 1

RUN_DIR="$ROOT_DIR/.run"
PID_FILE="$RUN_DIR/dev.pid"
LOG_DIR="$ROOT_DIR/logs"
STACK_LOG="$LOG_DIR/dev-stack.log"
DEV_PORTS="3000 8000 8080 8082 8090"
PROTO_PORT="${PROTO_PORT:-8898}"
# make tracy 的三个旋钮：目标地址、等待就绪的上限秒数、是否自动开浏览器。
TRACY_URL="${TRACY_URL:-http://localhost:3000}"
TRACY_TIMEOUT="${TRACY_TIMEOUT:-900}"
TRACY_OPEN="${TRACY_OPEN:-1}"

info() { printf '%s\n' "$1"; }
die() { printf '错误: %s\n' "$1" >&2; exit 1; }
have() { command -v "$1" >/dev/null 2>&1; }

check_unix() {
  case "$(uname -s)" in
    Darwin | Linux) ;;
    *) die "仅支持 macOS / Linux；Windows 请用 WSL，见 README_zh.md 的 Windows 启动流程。" ;;
  esac
}

port_pid() {
  lsof -nP -iTCP:"$1" -sTCP:LISTEN 2>/dev/null | awk 'NR==2 {print $2}'
}

port_open() { [ -n "$(port_pid "$1")" ]; }

cmd_up() {
  check_unix
  have node || die "未找到 node，请先安装 Node.js 24（见 docs/LOCAL_DEV.md）。"
  info "前台启动全栈（Ctrl+C 停止）：node scripts/dev.mjs"
  exec node scripts/dev.mjs
}

cmd_up_bg() {
  check_unix
  have node || die "未找到 node，请先安装 Node.js 24（见 docs/LOCAL_DEV.md）。"
  umask 077
  mkdir -p "$RUN_DIR" "$LOG_DIR"
  if [ -f "$PID_FILE" ] && kill -0 "$(cat "$PID_FILE" 2>/dev/null || echo 0)" 2>/dev/null; then
    info "已在运行（pid $(cat "$PID_FILE")）；如需重启先 make down。"
    return 0
  fi
  info "后台启动全栈，日志: logs/dev-stack.log"
  # setsid 让 pid 同时成为进程组组长，down 时可以整组回收；没有 setsid 就退回 nohup。
  if have setsid; then
    setsid node scripts/dev.mjs >"$STACK_LOG" 2>&1 &
  else
    nohup node scripts/dev.mjs >"$STACK_LOG" 2>&1 &
  fi
  echo "$!" >"$PID_FILE"
  info "PID $(cat "$PID_FILE") 已写入 .run/dev.pid"
  info "前端 http://localhost:3000   后端 http://127.0.0.1:8000"
  info "看日志：make logs   看端口：make status   停止：make down"
}

kill_tree() {
  local pid="$1"
  # 先杀进程组（up-bg 经 setsid 时 pid 即组长），失败再单杀，最后 KILL 兜底。
  kill -TERM -"$pid" 2>/dev/null || kill -TERM "$pid" 2>/dev/null || true
  sleep 2
  kill -KILL -"$pid" 2>/dev/null || kill -KILL "$pid" 2>/dev/null || true
}

cmd_down() {
  check_unix
  if [ -f "$PID_FILE" ]; then
    local pid
    pid="$(cat "$PID_FILE" 2>/dev/null || true)"
    if [ -n "${pid:-}" ] && kill -0 "$pid" 2>/dev/null; then
      info "停止 dev 进程组 pid=$pid"
      kill_tree "$pid"
    else
      info "pidfile 里的进程已不存在，跳过。"
    fi
    rm -f "$PID_FILE"
  else
    info "未发现 .run/dev.pid（可能前台启动或已停止）。"
  fi
  # 兑底：stop-dev.mjs 按端口与进程特征清理残留服务。
  if have node && [ -f scripts/stop-dev.mjs ]; then
    node scripts/stop-dev.mjs || true
  fi
  info "已停止。"
}

cmd_status() {
  printf '%-6s %-6s %s\n' "端口" "状态" "监听进程"
  local p owner
  for p in $DEV_PORTS; do
    owner="$(lsof -nP -iTCP:"$p" -sTCP:LISTEN 2>/dev/null | awk 'NR==2 {print $1" pid="$2}')"
    if [ -n "$owner" ]; then
      printf '%-6s %-6s %s\n' "$p" "占用" "$owner"
    else
      printf '%-6s %-6s %s\n' "$p" "空闲" "-"
    fi
  done
}

cmd_logs() {
  local target="$STACK_LOG"
  if [ -n "${SERVICE:-}" ]; then
    target="$LOG_DIR/${SERVICE}.log"
  fi
  [ -f "$target" ] || die "日志不存在: ${target}（先 make up-bg）"
  info "tail -f $target"
  exec tail -f "$target"
}

cmd_restart() {
  cmd_down
  cmd_up_bg
}

## make tracy 用到的三个探针与一个等待循环 -------------------------------

# 后端 /health/services 只有在 8080/8082/8090 全部上线后才 all_online=true，
# 所以它同时代表了「模型侧就绪」和「后端就绪」，比单探端口更严格。
backend_all_online() {
  curl -fsS -m 3 "http://127.0.0.1:8000/health/services" 2>/dev/null \
    | grep -Eq '"all_online"[[:space:]]*:[[:space:]]*true'
}

devctl_running() {
  [ -f "$PID_FILE" ] && kill -0 "$(cat "$PID_FILE" 2>/dev/null || echo 0)" 2>/dev/null
}

# 打印后端 /health/services 里每个服务的状态，用来解释「为什么还没就绪」：
# 例如视觉服务仍离线时，用户能直接看到是哪个服务、处于什么状态。
print_health_summary() {
  local json
  json="$(curl -fsS -m 5 "http://127.0.0.1:8000/health/services" 2>/dev/null)" || return 0
  [ -n "$json" ] || return 0
  printf '%s' "$json" | node -e '
let raw = "";
process.stdin.on("data", (chunk) => (raw += chunk)).on("end", () => {
  try {
    const data = JSON.parse(raw);
    for (const [key, value] of Object.entries(data.services || {})) {
      const state = value?.detail?.model_state ? ` (${value.detail.model_state})` : "";
      console.log(`  ${key}: ${value?.status ?? "unknown"}${state}`);
    }
  } catch {
    // 后端还没起来/响应不是 JSON：忽略
  }
});' 2>/dev/null || true
}

open_browser() {
  if [ "$TRACY_OPEN" = "0" ]; then
    info "TRACY_OPEN=0，跳过打开浏览器：$TRACY_URL"
    return 0
  fi
  case "$(uname -s)" in
    Darwin) open "$TRACY_URL" >/dev/null 2>&1 || info "自动打开失败，请手动访问 $TRACY_URL" ;;
    *) (xdg-open "$TRACY_URL" >/dev/null 2>&1 &) || info "自动打开失败，请手动访问 $TRACY_URL" ;;
  esac
  info "已在浏览器打开 $TRACY_URL"
}

print_endpoints() {
  info "  前端 $TRACY_URL"
  info "  后端 http://127.0.0.1:8000"
  info "  日志 make logs（单服务：make logs SERVICE=backend）"
  info "  端口 make status    停止 make down"
}

# 冷启动要加载 GGUF / OCR / 视觉模型，动辄几分钟；这里逐 3s 打点等待，
# 一旦发现 dev.mjs 自己退出了就立刻停等并打印日志尾巴，而不是空等到超时。
wait_stack() {
  local start now pid
  start="$(date +%s)"
  while :; do
    if backend_all_online && port_open 3000; then
      return 0
    fi
    now="$(date +%s)"
    pid="$(cat "$PID_FILE" 2>/dev/null || echo 0)"
    if [ -f "$PID_FILE" ] && ! kill -0 "$pid" 2>/dev/null; then
      printf '\n'
      info "启动进程已退出（pid $pid），logs/dev-stack.log 末尾："
      tail -n 30 "$STACK_LOG" 2>/dev/null | sed 's/^/  /'
      info "常见原因：端口被占（先 make down）、模型权重路径不对（make doctor）。"
      return 1
    fi
    if [ $((now - start)) -ge "$TRACY_TIMEOUT" ]; then
      printf '\n'
      info "等待 ${TRACY_TIMEOUT}s 仍未就绪，服务状态："
      print_health_summary
      info "当前端口："
      cmd_status
      info "看日志：make logs（或 SERVICE=ocr-server / has-llama-server / mac-visual）"
      info "如需更长等待：TRACY_TIMEOUT=1800 make tracy"
      return 1
    fi
    printf '.'
    sleep 3
  done
}

# 一条命令：补依赖 → 后台起全栈 → 等模型与前端都就绪 → 开浏览器。
# 幂等：已在跑就直接开门；依赖缺失才装（复用 install 的判据，不重复装）。
cmd_tracy() {
  check_unix
  have node || die "未找到 node，请先安装 Node.js 24（见 docs/LOCAL_DEV.md）。"
  have curl || die "未找到 curl（等待服务就绪需要它）。"
  info "make tracy：把本地全栈带到 $TRACY_URL"

  if [ ! -f "$ROOT_DIR/.env" ]; then
    info "未发现 .env，先从 .env.mac.example 复制。"
    cmd_env
  fi

  if [ ! -d "$ROOT_DIR/.venv" ] || [ ! -d "$ROOT_DIR/.venv-ocr" ] \
    || [ ! -d "$ROOT_DIR/.venv-vision" ] || [ ! -d "$ROOT_DIR/frontend/node_modules" ]; then
    info "依赖不完整，先执行安装（幂等，只补缺失项）。"
    cmd_install || die "依赖安装失败，修好后再跑 make tracy。"
  fi

  if devctl_running; then
    # 进程在跑不等于服务就绪（后端可能刚重启、模型还在加载），
    # 仍按同一套探针等待，避免「明明服务离线却直接开门」。
    if backend_all_online && port_open 3000; then
      info "全栈已在运行（pid $(cat "$PID_FILE")），服务全部在线。"
      print_endpoints
      open_browser
      return 0
    fi
    info "全栈进程在运行（pid $(cat "$PID_FILE")），但服务尚未全部在线，继续等待："
    print_health_summary
    printf '等待服务就绪（冷启动要加载模型，最长 %ss）' "$TRACY_TIMEOUT"
    if ! wait_stack; then
      info "若长时间离线：make restart 重启整栈，或 make logs SERVICE=mac-visual 看单个服务日志。"
      return 1
    fi
    printf '\n'
    info "就绪。"
    print_endpoints
    open_browser
    return 0
  fi

  local busy="" p
  for p in $DEV_PORTS; do
    port_open "$p" && busy="$busy $p"
  done
  if [ -n "$busy" ]; then
    info "端口被占用，但没有本仓库的 .run/dev.pid：$busy"
    cmd_status
    info "若是上次异常退出留下的：make down 清理；否则先关掉占用进程再跑 make tracy。"
    return 1
  fi

  cmd_up_bg || return 1
  printf '等待服务就绪（冷启动要加载模型，最长 %ss）' "$TRACY_TIMEOUT"
  if ! wait_stack; then
    return 1
  fi
  printf '\n'
  info "就绪。"
  print_endpoints
  open_browser
}

cmd_frontend() {
  check_unix
  [ -d frontend/node_modules ] || die "缺少 frontend/node_modules，先 make install。"
  info "只启动前端：http://localhost:3000"
  exec npm --prefix frontend run dev -- --host 127.0.0.1 --port 3000 --strictPort
}

cmd_backend() {
  check_unix
  local py="$ROOT_DIR/.venv/bin/python"
  [ -x "$py" ] || die "缺少 .venv/bin/python，先 make install。"
  info "只启动后端：http://127.0.0.1:8000"
  cd backend || die "缺少 backend/ 目录。"
  exec env PYTHONPATH="$ROOT_DIR/backend" "$py" -m uvicorn app.main:app \
    --host 127.0.0.1 --port 8000 --reload
}

cmd_proto() {
  check_unix
  if port_open "$PROTO_PORT"; then
    info "原型服务已在运行：http://127.0.0.1:$PROTO_PORT/ （pid $(port_pid "$PROTO_PORT")）"
    return 0
  fi
  have python3 || die "未找到 python3。"
  info "原型预览：http://127.0.0.1:$PROTO_PORT/"
  exec python3 -m http.server "$PROTO_PORT" --directory frontend/prototype
}

find_chrome() {
  local c
  for c in \
    "${CHROME_BIN:-}" \
    "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" \
    "/Applications/Chromium.app/Contents/MacOS/Chromium" \
    "$(command -v google-chrome 2>/dev/null || true)" \
    "$(command -v chromium 2>/dev/null || true)"; do
    if [ -n "$c" ] && [ -x "$c" ]; then
      printf '%s' "$c"
      return 0
    fi
  done
  return 1
}

cmd_proto_shots() {
  check_unix
  port_open "$PROTO_PORT" || die "原型服务未运行，先 make proto（或后台 python3 -m http.server $PROTO_PORT --directory frontend/prototype）。"
  local chrome out="$ROOT_DIR/frontend/prototype/_shots"
  chrome="$(find_chrome)" || die "未找到 Chrome/Chromium，可用 CHROME_BIN=/path/to/chrome 指定。"
  mkdir -p "$out"
  info "截图输出目录：frontend/prototype/_shots/"
  local page
  for page in index single batch wizard structured structured-files structured-policy \
    structured-delivery history compare jobs settings auth _kit; do
    if "$chrome" --headless=new --disable-gpu --hide-scrollbars --window-size=1440,900 \
      --screenshot="$out/$page.png" "http://127.0.0.1:$PROTO_PORT/$page.html" >/dev/null 2>&1; then
      info "  $page.png"
    else
      info "  失败：$page.html"
    fi
  done
  info "完成：$out"
}

ensure_venv() {
  local dir="$1" req="$2" probe="$3" py="$ROOT_DIR/$1/bin/python"
  if [ -x "$py" ] && "$py" -c "$probe" >/dev/null 2>&1; then
    info "  $dir 已就绪，跳过。"
    return 0
  fi
  have uv || die "未找到 uv，请先安装（brew install uv，见 docs/LOCAL_DEV.md）。"
  [ -f "$req" ] || die "缺少依赖清单：$req"
  info "  安装 ${dir}（来自 ${req}）..."
  [ -d "$ROOT_DIR/$dir" ] || uv venv --python 3.11 "$ROOT_DIR/$dir" || return 1
  uv pip install --python "$py" -r "$req" || return 1
  info "  $dir 安装完成。"
}

cmd_install() {
  check_unix
  info "install 计划："
  info "  1) 三个 venv（.venv / .venv-ocr / .venv-vision）缺失或关键依赖不全时用 uv 安装"
  info "  2) frontend/node_modules 缺失时执行 npm --prefix frontend install"
  info "  3) .env 缺失时提示执行 make env"
  ensure_venv .venv backend/requirements-ci.txt "import fastapi, uvicorn" || die ".venv 安装失败。"
  ensure_venv .venv-ocr backend/requirements-mac-ocr.txt "import fastapi, PIL" || die ".venv-ocr 安装失败。"
  ensure_venv .venv-vision backend/requirements-mac-vision.txt "import torch, cv2" || die ".venv-vision 安装失败。"
  if [ -d frontend/node_modules ]; then
    info "  frontend/node_modules 已存在，跳过 npm install。"
  else
    have npm || die "未找到 npm。"
    info "  npm --prefix frontend install ..."
    npm --prefix frontend install || die "前端依赖安装失败。"
  fi
  if [ -f .env ]; then
    info "  .env 已存在，跳过。"
  else
    info "  .env 缺失，运行 make env 从 .env.mac.example 复制。"
  fi
  info "install 完成。下一步：make doctor && make up"
}

cmd_env() {
  if [ -f "$ROOT_DIR/.env" ]; then
    info ".env 已存在，未覆盖。"
    return 0
  fi
  [ -f "$ROOT_DIR/.env.mac.example" ] || die "缺少 .env.mac.example 模板。"
  cp "$ROOT_DIR/.env.mac.example" "$ROOT_DIR/.env"
  info "已从 .env.mac.example 复制到 .env（按需修改，勿提交）。"
}

cmd_test() {
  check_unix
  local rc=0
  if [ -d frontend/node_modules ]; then
    (cd frontend && npm test) || rc=1
  else
    info "跳过前端测试（缺 frontend/node_modules，先 make install）。"
  fi
  if [ -x "$ROOT_DIR/.venv/bin/python" ]; then
    (cd backend && PYTHONPATH="$ROOT_DIR/backend" "$ROOT_DIR/.venv/bin/python" -m pytest -q) || rc=1
  else
    info "跳过后端测试（缺 .venv，先 make install）。"
  fi
  return "$rc"
}

cmd_lint() {
  check_unix
  local rc=0 ruff_bin=""
  if [ -d frontend/node_modules ]; then
    (cd frontend && npm run lint) || rc=1
  else
    info "跳过前端 lint（缺 frontend/node_modules）。"
  fi
  if [ -x "$ROOT_DIR/.venv/bin/ruff" ]; then
    ruff_bin="$ROOT_DIR/.venv/bin/ruff"
  elif have ruff; then
    ruff_bin="ruff"
  fi
  if [ -n "$ruff_bin" ]; then
    "$ruff_bin" check backend || rc=1
  else
    info "跳过后端 lint（未找到 ruff）。"
  fi
  return "$rc"
}

cmd_build() {
  check_unix
  [ -d frontend/node_modules ] || die "缺少 frontend/node_modules，先 make install。"
  npm --prefix frontend run build
}

case "${1:-}" in
  up) cmd_up ;;
  up-bg) cmd_up_bg ;;
  down) cmd_down ;;
  restart) cmd_restart ;;
  tracy) cmd_tracy ;;
  status) cmd_status ;;
  logs) cmd_logs ;;
  frontend) cmd_frontend ;;
  backend) cmd_backend ;;
  proto) cmd_proto ;;
  proto-shots) cmd_proto_shots ;;
  install) cmd_install ;;
  env) cmd_env ;;
  test) cmd_test ;;
  lint) cmd_lint ;;
  build) cmd_build ;;
  *)
    printf '用法: bash scripts/devctl.sh <tracy|up|up-bg|down|restart|status|logs|install|env|frontend|backend|proto|proto-shots|test|lint|build>\n' >&2
    exit 2
    ;;
esac
