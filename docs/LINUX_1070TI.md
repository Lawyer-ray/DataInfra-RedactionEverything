# Ubuntu Linux + NVIDIA GTX 1070 Ti (8GB) 原生启动指南

本页说明如何在 **Ubuntu（22.04 / 24.04）+ NVIDIA GTX 1070 Ti 8GB（Pascal，sm_61）** 上原生跑起五服务栈，
不依赖 Docker，也不依赖 Windows/WSL。启动器是 `scripts/dev-linux-1070ti.mjs`，配置模板是 `.env.1070ti.example`。

## 五服务与端口

| 服务 | 端口 | 运行时 | 备注 |
|---|---:|---|---|
| HaS Text NER | `8080` | `llama-server`（CUDA，`-ngl -1`）+ `has_4.0_0.6B_q4.gguf` | Q8_0 KV cache、1 个连续批处理槽、ctx 4096 |
| OCR | `8082` | `.venv-ocr`，`backend/scripts/ocr_server.py`（PaddleOCR PP-StructureV3） | `paddlepaddle-gpu==3.3.0` cu126 wheel |
| 视觉特征 | `8090` | `.venv-vision`，`backend/scripts/locate_anything_server.py`（LocateAnything-3B，HF 后端） | `LOCATE_ANYTHING_LOAD_IN_4BIT=1`（bnb nf4）、长边 640 |
| FastAPI 后端 | `8000` | `.venv`，`python -m uvicorn app.main:app` | 仅 CPU，轻量依赖 |
| Vite 前端 | `3000` | `npm run dev` | 仅 CPU |

## 硬件与取舍

- **为什么要用 `.venv-ocr` + PaddlePaddle cu126 wheel**：PaddleOCR 与后端依赖在同环境会打架，所以单独建 venv。
  `paddlepaddle-gpu==3.3.0` 的 **cu129 wheel 没有 sm_61 kernel**（拆 fatbin 验证过：只带 75/80/86/90 cubin + 70/75/80 PTX），
  在 1070 Ti 上会报 `no kernel image`；**cu126 wheel 每个 kernel 含 sm_61 cubin**（61/70/75/80/86/89/90），
  实测 `paddle.utils.run_check()` 通过、PP-StructureV3 正常跑 GPU。所以安装时用 cu126 索引，
  不要直接用 `backend/requirements-ocr.lock`（它指向 cu129）。`OCR_ALLOW_CPU=0` 保证没有静默退回 CPU：
  8GB 单卡上 CPU OCR 会长时间占住处理队列，宁可启动阶段直接报错。
- **为什么 HaS Text 用 llama.cpp 而不是 vLLM**：vLLM 依赖 flash-attn / bf16 内核，Pascal(sm_61) 既没有 bf16
  也没有张量核，跑 vLLM 要么编译不过、要么极慢。0.6B 的 HaS GGUF 用 `llama-server` 全层 offload 到 GPU，
  启动几秒内完成，用 `-cb`（连续批处理）+ `q8_0` KV cache 拿到并发能力。
- **为什么视觉用 bitsandbytes 4bit**：LocateAnything-3B 的权重共 7.66GB（fp16/bf16 都是），8GB 卡单是权重就放不下；
  Pascal 也没有 bf16 硬件（`locate_anything_eval.py` 会在 capability < 8 时自动把 bfloat16 回退 float16）。
  bnb nf4 量化后显存约 2.3GB 权重 + ~0.7GB context；`LOCATE_ANYTHING_LOAD_IN_4BIT=1` /
  `LOCATE_ANYTHING_4BIT_QUANT_TYPE=nf4` / `LOCATE_ANYTHING_4BIT_DOUBLE_QUANT=1` 由
  `backend/scripts/locate_anything_eval.py` 消费（默认关闭时行为与上游一致）。
  8GB 全栈里还需要把 `LOCATE_ANYTHING_MAX_IMAGE_SIDE` 压到 **640**（1024 会 OOM）并把
  `VISUAL_TILE_RETRY` / `VISUAL_EDGE_SEAL_REFINE` 关掉（否则后处理 tile retry 单页 ~60s）。
- **为什么并发全部压到 1**：单卡只有 8GB，两个大模型并行会互相抢占显存并放大延迟。
  所以 `JOB_CONCURRENCY=1`、`BATCH_RECOGNITION_PAGE_CONCURRENCY=1`、`HAS_NER_GLOBAL_MAX_INFLIGHT=1`、
  `VISION_DUAL_PIPELINE_PARALLEL=false`、`SERIALIZE_SHARED_GPU_MODELS=true`（全部是 `backend/app/core/config.py`
  的真实变量名）。

## 一次性准备

```bash
# 0. 系统依赖
sudo apt-get update
sudo apt-get install -y build-essential cmake git curl nodejs npm python3 python3-venv

# 1. uv（只用它管理三个隔离 venv）
curl -LsSf https://astral.sh/uv/install.sh | sh

# 2. 三个 Python 3.11 环境
uv venv --python 3.11 .venv
uv pip install --python .venv/bin/python -r backend/requirements-ci.txt nvidia-ml-py \
  --index-url https://pypi.tuna.tsinghua.edu.cn/simple

# 2a. OCR 环境（PaddleGPU cu126；先装 paddle，再装轻量服务依赖）
uv venv --python 3.11 .venv-ocr
uv pip install --python .venv-ocr/bin/python \
  --extra-index-url https://www.paddlepaddle.org.cn/packages/stable/cu126/ \
  "paddlepaddle-gpu==3.3.0"
uv pip install --python .venv-ocr/bin/python \
  --index-url https://pypi.tuna.tsinghua.edu.cn/simple \
  "paddleocr[doc-parser]==3.7.0" fastapi==0.136.1 uvicorn==0.35.0 httpx==0.28.1 \
  "numpy>=1.24.0" "Pillow>=12.2.0" "pydantic>=2.0.0"
# 校验：应输出 True 1（GPU 可用且能看到 1070 Ti）
.venv-ocr/bin/python -c "import paddle; print(paddle.is_compiled_with_cuda(), paddle.device.cuda.device_count())"

# 2b. 视觉环境（torch/torchvision cu126 + bitsandbytes 4bit）
uv venv --python 3.11 .venv-vision
# 必须用 cu126 wheel：PyTorch 2.8 的 cu128/cu129 起已移除 Pascal(sm_61)；
# 阿里云镜像直链（10MB/s），版本固定 torch 2.7.1 + torchvision 0.22.1（torchvision 必须装，
# 否则加载 LocateAnything processor 时会报 "requires torchvision"）
uv pip install --python .venv-vision/bin/python \
  --index-url https://pypi.tuna.tsinghua.edu.cn/simple \
  "https://mirrors.aliyun.com/pytorch-wheels/cu126/torch-2.7.1%2Bcu126-cp311-cp311-manylinux_2_28_x86_64.whl" \
  "https://mirrors.aliyun.com/pytorch-wheels/cu126/torchvision-0.22.1%2Bcu126-cp311-cp311-manylinux_2_28_x86_64.whl"
# 校验：cuda True 且 compute capability (6, 1)
.venv-vision/bin/python -c "import torch; print(torch.cuda.is_available(), torch.cuda.get_device_capability())"
uv pip install --python .venv-vision/bin/python \
  --index-url https://pypi.tuna.tsinghua.edu.cn/simple \
  -r backend/requirements-locateanything.txt \
  fastapi uvicorn httpx einops accelerate "bitsandbytes==0.51.0"

# 3. 前端依赖
npm --prefix frontend install

# 4. llama.cpp（1080/1070 系列是 sm_61，CUDA 13 已移除 Pascal 支持，请用 CUDA 12.x 工具链编译）
git clone https://github.com/ggml-org/llama.cpp ~/.cache/datainfra-redaction/llama-build/llama-src
cmake -S ~/.cache/datainfra-redaction/llama-build/llama-src \
      -B ~/.cache/datainfra-redaction/llama-build/llama-src/build \
      -DGGML_CUDA=ON -DCMAKE_CUDA_ARCHITECTURES=61 -DLLAMA_CURL=OFF
cmake --build ~/.cache/datainfra-redaction/llama-build/llama-src/build --config Release -j
mkdir -p ~/.cache/datainfra-redaction/llama.cpp/bin ~/.cache/datainfra-redaction/llama.cpp/lib
cp ~/.cache/datainfra-redaction/llama-build/llama-src/build/bin/llama-server \
   ~/.cache/datainfra-redaction/llama.cpp/bin/
cp ~/.cache/datainfra-redaction/llama-build/llama-src/build/bin/lib*.so* \
   ~/.cache/datainfra-redaction/llama.cpp/lib/
# 也可以改用 GitHub release 的 llama-*-bin-ubuntu-x64 压缩包，解压到同一目录；
# 启动器默认查找 ~/.cache/datainfra-redaction/llama.cpp/llama-server 与
# ~/.cache/datainfra-redaction/llama.cpp/bin/llama-server（以及 <repo>/tools/llama.cpp、PATH），
# 并会自动把二进制所在目录及其 lib / ../lib / cudart/lib / build/lib 子目录加进 LD_LIBRARY_PATH。

# 5. 模型
mkdir -p backend/models/has backend/models/locateanything
# HaS 4.0 0.6B GGUF（国内可把 huggingface.co 换成 hf-mirror.com）
# 8GB 全栈（OCR+HaS+4bit 视觉同驻）用 q4（0.4GB，省约 0.8GB 显存）；关视觉时可换 f16
#   ./models/has/has_4.0_0.6B.gguf
curl -fL -o backend/models/has/has_4.0_0.6B_q4.gguf \
  https://huggingface.co/xuanwulab/HaS_4.0_0.6B_GGUF/resolve/main/has_4.0_0.6B_q4.gguf
# LocateAnything-3B-HF（按 .env 的 LOCATE_ANYTHING_MODEL 落盘；国内可加 HF_ENDPOINT=https://hf-mirror.com）
LOCATE_ANYTHING_MODEL=$PWD/backend/models/locateanything/LocateAnything-3B-HF \
  .venv-vision/bin/python backend/scripts/download_locateanything_hf.py

# 6. 配置
cp .env.1070ti.example .env
# 如 llama-server 不在默认位置，在 .env 里取消注释并填写 LLAMA_SERVER_BIN
```

## 启动 / 停止 / 健康检查

```bash
# 一键启动（linux 上 npm run dev 会自动分派到 dev-linux-1070ti.mjs）
npm run dev:1070ti

# 只跑 OCR + HaS（跳过 8090 视觉），或跳过前端
npm run dev:1070ti -- --skip-vision
npm run dev:1070ti -- --no-frontend
node scripts/dev-linux-1070ti.mjs --help

# 停止并释放 8080 / 8082 / 8090 / 8000 / 3000（npm run stop 在 linux 上同样会分派到这里）
npm run stop:1070ti

# 健康检查
curl -s http://127.0.0.1:8080/v1/models            # HaS：data 数组非空
curl -s http://127.0.0.1:8082/health               # OCR：ready === true
curl -s http://127.0.0.1:8090/health               # 视觉：ready === true（--skip-vision 时无需）
curl -s http://127.0.0.1:8000/health/services      # 后端：all_online === true（跳过视觉时看 services.paddle_ocr / has_ner）
```

启动器默认前台阻塞运行，日志同时打到终端和 `logs/<service>.log`（`has-llama-server`、`ocr-server`、
`locateanything`、`backend`、`frontend`、`warmup`）。任一服务超时或提前退出时，会打印对应日志末尾 30 行并以非 0 退出码结束。
`Ctrl+C` 会终止所有子进程。

## 显存预算与调参

| 组件 | 实测显存（nvidia-smi） | 关键开关 | 说明 |
|---|---:|---|---|
| 桌面/其他应用（orca-ide+chrome+gnome 等，非本栈） | ~2.9 GB | 关掉浏览器/大应用可释放 ~0.5–1.5 GB | 这是 8GB 卡上最大的一块“隐性开销” |
| HaS Text（llama-server, q4 GGUF） | **~0.76 GB**（`-c 4096 -np 1`） | `HAS_LLAMA_CTX_SIZE=4096`、`HAS_LLAMA_PARALLEL_SLOTS=1`、`HAS_LLAMA_KV_CACHE_TYPE=q8_0` | 同参数 `-c 8192 -np 2` 是 ~0.98GB；`-c 2048` 是 ~0.64GB；f16 GGUF 再加 ~0.8GB |
| OCR（PP-StructureV3） | **~0.95 GB** | `OCR_MAX_IMAGE_SIDE=2048` | 4 个模型（DocBlockLayout/DocLayout_plus-L/OCRv6_medium_det+rec），固定占用 |
| LocateAnything-3B（bnb nf4, fp16 compute） | **~3.1 GB** 常驻（推理峰值 +0.3~0.5GB @side=640） | `LOCATE_ANYTHING_LOAD_IN_4BIT=1`、`LOCATE_ANYTHING_MAX_IMAGE_SIDE=640`、`LOCATE_ANYTHING_MAX_NEW_TOKENS=1024` | side=1024 单次前向要再 ~1GB → OOM；512 峰值约 +0.3GB 但小目标/签名召回下降 |
| 合计（全栈 5 服务） | **常驻 ~6.6–6.8 GB / 峰值 ~7.7 GB** | `SERIALIZE_SHARED_GPU_MODELS=true` | 8GB 上限内刚好；不要再调高并发或 image side |

实测（本机 GTX 1070 Ti 8GB / Ubuntu 26.04 / 驱动 580 / 2×Xeon E5-2666 v3）：

| 场景 | 耗时 | 备注 |
|---|---:|---|
| 文本合同 `ner/hybrid`（1.2KB，17 个实体） | **1.34 s** | HaS q4 + ctx4096 |
| 1240×900 扫描页 OCR+HaS（无视觉） | **2.4–2.7 s** | OCR 1.5s（PP-StructureV3）+ HaS 1.0s |
| 整页 OCR+HaS+视觉（official_seal+signature，side 640） | **8.2 s** | OCR+HaS 2.3s + 视觉 5.8s（`LOCATE_ANYTHING_FAST_FIRST=0` 直接 hybrid，免掉空结果的二次推理） |
| 视觉单类 `/detect`（side 640，fast） | 2.5–3.7 s | side 768：3.6s/类；side 512：1.7s/类 |
| llama-server 生成（q4, 0.6B） | prompt ~640 tok/s，gen ~157 tok/s | 6.8s 冷启动加载模型 1.3s |
| OCR 侧 `PP-StructureV3` 单页 `/structure` | 0.9–1.5 s | 显存 946 MiB |
| 全栈冷启动（5 服务 online） | ~30–45 s | llama 1.3s + OCR 加载 ~3–5s + 视觉 4bit 加载 ~15–20s + backend/frontend ~3s |

常用调参开关：

| 症状 | 调整 |
|---|---|
| 启动/请求视觉时 CUDA OOM | `--skip-vision`；或 `LOCATE_ANYTHING_MAX_IMAGE_SIDE=640`（≤768）、`LOCATE_ANYTHING_MAX_NEW_TOKENS=1024`；profile 已设 `LOCATE_ANYTHING_MIN_IMAGE_SIDE=384` + `LOCATE_ANYTHING_ADAPTIVE_SIDE_FLOOR=384` + `LOCATE_ANYTHING_ADAPTIVE_EXTRA_SIDES=896,768,576,512,448,384`，640 OOM 时会自动降边（576/512/448/384）重试；关掉浏览器等桌面应用可腾出 ~0.5–1.5GB |
| 视觉阶段耗时 60–70s | `VISUAL_TILE_RETRY=false`、`VISUAL_EDGE_SEAL_REFINE=false`（默认在 8GB profile 已关）；恢复召回时再打开，代价 +60s/页 |
| 视觉未命中类目多花 ~2.6s | `LOCATE_ANYTHING_FAST_FIRST=0`（直接用 hybrid，实测 visual 8.2→5.8s，结果一致） |
| HaS 加载后剩余显存太少 | `HAS_MODEL_PATH=./models/has/has_4.0_0.6B_q4.gguf`、`HAS_LLAMA_CTX_SIZE=4096`、`HAS_LLAMA_PARALLEL_SLOTS=1`（并同步 `HAS_NER_CONTEXT_TOKENS=4096`） |
| OCR 太慢/吞吐低 | 确认 `curl /health` 里 `runtime_mode=gpu`；保持 `OCR_ALLOW_CPU=0` 不要退回 CPU |
| 启动后首次请求极慢 | 首次请求会触发 allocator/cuDNN 预热（数秒）；8GB 下建议保留 `LINUX_SKIP_WARMUP=1`（启动期 warmup 在显存最紧时容易 OOM 重试） |
| 想腾出更多显存 | 关掉 chrome/telegram 等桌面 GPU 进程（每 0.1–0.6GB）、用纯 TTY；或 `sudo systemctl stop gdm` 跑 headless（需 root） |

## Ubuntu 性能调优

**用户级（不需要 root，可直接在启动前执行）：**

```bash
# 锁定性能电源策略（笔记本/工作站有 power-profiles-daemon 时）
powerprofilesctl list
powerprofilesctl set performance

# 把启动器绑到一路 CPU 的物理核上，避免调度器跨核/跨 CCD 迁移带来的 llama-server 抖动
taskset -c 0-5 npm run dev:1070ti
# 或双路/NUMA 机器上：
# numactl --cpunodebind=0 --membind=0 npm run dev:1070ti
```

`HAS_LLAMA_THREADS` 留空时启动器取 `os.cpus().length / 2`；绑核后建议在 `.env` 里显式写成绑定的核数。

**需要 root 的一次性调优清单（脚本不会自动执行，按需手工做，重启后失效）：**

```bash
# CPU governor 固定 performance（避免模型加载期间降频）
sudo apt-get install -y linux-tools-common linux-tools-generic
sudo cpupower frequency-set -g performance

# GPU 持久模式 + 锁定频率（1070 Ti 参考 Boost 区间，按 nvidia-smi -q -d CLOCK 微调）
sudo nvidia-smi -pm 1
sudo nvidia-smi -lgc 1607,1683

# 降低换页倾向，避免加载模型时被换出
sudo sysctl -w vm.swappiness=10

# 透明大页：给 llama.cpp 用 madvise，减少大块显存映射抖动
echo madvise | sudo tee /sys/kernel/mm/transparent_hugepage/enabled
echo defer+madvise | sudo tee /sys/kernel/mm/transparent_hugepage/defrag
```

需要长期生效请写入 `/etc/systemd/system/*.service`、`/etc/sysctl.d/99-1070ti.conf` 或
`/GRUB` 内核参数，不要指望启动器代劳。

## 验证（本机 GTX 1070 Ti）

```bash
# 后端单测（666 passed / 3 skipped）。注意：请先临时移开仓库根 .env —
# profile 的 VISUAL_TILE_RETRY=false 会让 tests/test_detect_scheduling_equivalence.py 的 2 个 tile 单测失败（按默认 True 写的）
mv .env /tmp/env.bak && (cd backend && ../.venv/bin/python -m pytest tests -q -p no:cacheprovider); mv /tmp/env.bak .env

# 前端
cd frontend && npx vitest run && npm run build
```

实测：`all_online=true`；文本合同 `ner/hybrid` 1.3–1.5s（17 实体）；1240×900 扫描页 OCR+HaS+视觉（official_seal+signature）约 8.2s（OCR+HaS 2.3s + 视觉 5.8s）。

## 已知限制

- **Pascal 无 bf16 / 张量核**：`LOCATE_ANYTHING_DTYPE=float16`、`HAS_TEXT_DEVICE=cuda` 是硬性要求；
  换成 `bfloat16` 会退到软件模拟，慢到不可用。
- **bnb 4bit 在 sm_61 上只有 fp16 路径**：`bitsandbytes==0.51.0` 是当前验证过的版本，升级前先验证量化加载。
- **4bit 视觉对显存非常敏感**：`LOCATE_ANYTHING_LOAD_IN_4BIT=1` 必须配合 `LOCATE_ANYTHING_MAX_IMAGE_SIDE=640`、
  自适应降边（`LOCATE_ANYTHING_ADAPTIVE_SIDE_FLOOR=384` + `LOCATE_ANYTHING_ADAPTIVE_EXTRA_SIDES`）
  和关闭 `VISUAL_TILE_RETRY` 才在 8GB 全栈里稳定；如果桌面/浏览器占了很多显存，建议先 `--skip-vision` 跑 OCR+HaS。
- **CUDA 版本窗口窄**：Paddle 侧 cu126 wheel、torch 侧 cu126 wheel、llama.cpp 侧 CUDA 12.x（`CMAKE_CUDA_ARCHITECTURES=61`）
  三者都必须保留 sm_61；CUDA 13 已移除 Pascal 支持。
- **不支持 vLLM**：8GB Pascal 上不部署 `vllm serve`（8080 的 vLLM 与 8091 的 LocateAnything LM 均不启用），
  需要 vLLM 的部署请继续用 Windows/WSL 或 Docker GPU profile。
- **单并发**：`JOB_CONCURRENCY=1` 等并发项是为 8GB 定死的安全值，调高会 OOM 或触发模型互相抢占；
  上面的实测表是本机（1070 Ti 8GB）的单页数据，批量/多用户场景请以实际为准。
- **仅 Linux**：`scripts/dev-linux-1070ti.mjs` 在非 linux 平台会直接报错退出；macOS 走 `scripts/dev-mac.mjs`，
  Windows 走 `scripts/dev.mjs` 的 WSL 路径，两者未做改动。
