# 本地开发速查（make）

本仓库把本机开发收成根目录的 `Makefile`，实现在 `scripts/devctl.sh`（编排）与
`scripts/doctor.sh`（只读体检）。只支持 **macOS / Linux**；Windows 请走 README_zh.md 的
Windows + WSL 流程，或用 WSL 打开仓库。

macOS Apple Silicon 上，`node scripts/dev.mjs` 会自动路由到 `scripts/dev-mac.mjs`，
`make up / make up-bg` 沿用同一条路由，不需要另外指定脚本。

## 首次安装

```bash
make env       # 缺 .env 时从 .env.mac.example 复制（已有则不动）
make install   # 三个 venv + 前端依赖，幂等；先打印将要做什么
make doctor    # 体检：版本 / venv / .env 是否存在 / 端口 / 磁盘
```

`make install` 只补缺失项：

| 组件 | 判据 | 缺了会做什么 |
|---|---|---|
| `.venv` | `import fastapi, uvicorn` | `uv venv --python 3.11` + `requirements-ci.txt` |
| `.venv-ocr` | `import fastapi, PIL` | `requirements-mac-ocr.txt` |
| `.venv-vision` | `import torch, cv2` | `requirements-mac-vision.txt` |
| `frontend/node_modules` | 目录存在 | `npm --prefix frontend install` |

模型权重、`llama-server`（`brew install llama.cpp`）等一次性准备见
[docs/MACOS_APPLE_SILICON.md](./MACOS_APPLE_SILICON.md)。

## 启动与停止

### 只记一条：`make tracy`

```bash
make tracy
```

依次做四件事，全程幂等，可以反复跑：

1. `.env` 缺失时从 `.env.mac.example` 复制，三个 venv / `frontend/node_modules` 缺失时走 `make install` 的判据补齐（已就绪的跳过）；
2. 端口全空闲时用 `up-bg` 同款方式后台启动全栈；
3. 轮询等待：后端 `/health/services` 的 `all_online` 为真 **且** 3000 端口可连（即模型侧与前端都好了）才继续，每 3 秒打点；`dev.mjs` 中途退出会立刻停等并打印 `logs/dev-stack.log` 尾巴；
4. 打开 `http://localhost:3000`。

已在运行时不会重复起服务，直接打开页面。三个旋钮：

| 变量 | 默认 | 作用 |
|---|---|---|
| `TRACY_URL` | `http://localhost:3000` | 打开的地址 |
| `TRACY_TIMEOUT` | `900` | 等待就绪的上限秒数，冷启动慢就调大 |
| `TRACY_OPEN` | `1` | 设 `0` 则只启动不开浏览器（适合脚本/CI） |

端口被占用却找不到 `.run/dev.pid` 时**不会硬起**，而是打印 `make status` 并提示先 `make down`——避免在别人的进程上叠一层。

### 分步控制

```bash
make up        # 前台启动全栈；Ctrl+C 停止（各服务日志同时写 logs/
make up-bg     # 后台启动，输出 logs/dev-stack.log，PID 写 .run/dev.pid
make status    # 逐端口看谁在监听
make logs      # tail -f logs/dev-stack.log
make down      # 停 pidfile 进程组 + node scripts/stop-dev.mjs 兑底，幂等
make restart   # 等价于 make down && make up-bg
```

后台启动后按提示打开 `http://localhost:3000`。只看某一个服务的日志：

```bash
make logs SERVICE=backend   # 对应 logs/backend.log
```

`SERVICE=` 可选：`backend` / `frontend` / `ocr-server` / `mac-visual` /
`has-llama-server` / `warmup` 等，取决于本次启动了哪些子进程。

## 端口约定

| 端口 | 服务 | 备注 |
|---:|---|---|
| 3000 | Vite 前端 | `make frontend` 可单独起 |
| 8000 | FastAPI 后端 | `make backend` 可单独起（`--reload`） |
| 8080 | 文本 NER | macOS：`llama-server` + HaS GGUF |
| 8082 | OCR | macOS：Apple Vision；`MAC_OCR_BACKEND=paddle` 走 CPU |
| 8090 | 视觉特征 | YOLOWorld MPS（16GB 机型） |
| 8898 | 原型静态预览 | `make proto`，只在本地评审用，不参与构建 |

## 单独起服务与原型

```bash
make frontend     # 只起 Vite（3000）
make backend      # 只起 uvicorn（8000，PYTHONPATH=backend，--reload）
make proto        # python3 -m http.server 8898 --directory frontend/prototype（改版原型目录不入库，只在本机）
make proto-shots  # Chrome headless 逐页截图到 frontend/prototype/_shots/
```

`make proto` 若发现 8898 已被占用，直接提示「已在运行」并返回 0，不会重复起服务。
`make proto-shots` 需要原型服务在线；Chrome 不在默认路径时用
`CHROME_BIN=/path/to/chrome make proto-shots`。

## 校验与构建

```bash
make test    # 前端 vitest + 后端 pytest（缺 venv / node_modules 时跳过并提示）
make lint    # 前端 eslint + 后端 ruff（找到 ruff 才跑）
make build   # npm --prefix frontend run build
```

## 常见问题

- **`make up` 报端口被占用**：上一轮没退干净。先 `make down`，再 `make status` 确认
  3000/8000/8080/8082/8090 都是「空闲」。
- **`make doctor` 显示 venv 依赖缺失**：跑 `make install`；它只会重装缺依赖的那个环境。
- **`make install` 说找不到 uv**：`brew install uv`。
- **`.env` 相关**：`make doctor` 只报存在与否，从不打印值；`make env` 不覆盖已有文件。
  失败提示里的 `logs/<service>.log` 才是排查入口。
- **后台进程状态不一致**：以 `make status` 为准；`.run/dev.pid` 只是加速停止的线索，
  `make down` 无论如何都会再跑一次 `scripts/stop-dev.mjs`。
- **Windows**：`make` 相关目标未适配，请按 README_zh.md 的 Windows + WSL 说明操作。
