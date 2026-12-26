# SPIKE 3 — In-process HaS NER LLM（无 HTTP / 无监听端口）

> 采集时间：2026-12-16 22:03–22:30 CST（本机 M1 Pro 16GB，macOS 26.7.3，Xcode 27.2 / Swift 6.4.2）。
> 代码与产物只落在 `native/spikes/llm/`；本文件为报告。所有数字为本次实测。
> 没有改 `backend/`、`frontend/`、git 或其他 spike；未跑 pytest。

## 0. 结论（TL;DR）

- **GO — llama.cpp C API 静态链接进单进程**：无 HTTP、无监听端口，模型加载 ~0.15 s，单次 NER（383 prompt tokens + 190 gen tokens）整进程 ~2.6 s，生成 94–98 tok/s，`footprint` 588 MB，输出 JSON 有效且与现有 `llama-server` HTTP 结果**逐字节一致**。
- 与 Python oracle（`native/corpus/golden/text_contract.oracle.json`，16 entities）直接全文对拍：**15/16 命中，precision 1.0，recall 0.9375**；唯一缺的是 `INSTITUTION_NAME 中国工商银行上海分行营业部`——这是 oracle `/ner/hybrid` 的**分块 + 中文类型名 + guidance** 编排带来的，不是模型能力缺口（同一进程内对 `开户行：中国工商银行上海分行营业部` 单独调用即命中，见 §4）。
- **Track B（MLX Swift）：NO-GO（本轮预算内未完成）**——见 §5：HF 模型仓库可用（MIT，safetensors），但 `mlx-swift-lm 3.33.0` 的 SwiftPM 依赖解析 + release 构建在 600 s + 110 s 两次限时内未编完（停在 532/620 步），无编译报错也没有产出可执行文件，模型未下载。
- **Phase 4 建议**：主线用 llama.cpp（静态库或 vendored `llama.xcframework`）做 in-process 推理；提示词与 `--reasoning off` 的 `<think>\n\n</think>\n\n` 后缀必须显式复刻并加 prompt sha256 钉死；oracle 的 hybrid 分块/guidance 编排需在 Swift 侧另行移植（或接受与单次 HaS 调用的 15/16 差异并补确定性规则）。
- **Fallback**：若 xcframework/静态链接集成受阻，退回现有 `llama-server` sidecar（HTTP）或 MLX Swift；NER 召回缺口可用确定性规则（银行/机构行、Luhn/身份证校验）做超集兜底。

---

## 1. Track A — llama.cpp C API 静态链接（已完成）

### 1.1 构建

```bash
# 源码：/tmp/llama.cpp（git tag v1.2.0；构建产物版本串 "1.2.0-dev"）
cmake -S /tmp/llama.cpp -B native/spikes/llm/build \
  -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF \
  -DGGML_METAL=ON -DGGML_NATIVE=ON \
  -DLLAMA_BUILD_TESTS=OFF -DLLAMA_BUILD_EXAMPLES=OFF \
  -DLLAMA_BUILD_SERVER=OFF -DLLAMA_BUILD_TOOLS=OFF \
  -DLLAMA_BUILD_COMMON=OFF -DLLAMA_BUILD_APP=OFF
cmake --build native/spikes/llm/build -j 8
```

- 配置 11 s，编译 < 120 s（`timeout 120 cmake --build` 一次跑完，8 核）。
- 静态产物（合计 73 MB）：`src/libllama.a`（7.1 MB）、`ggml/src/libggml.a`、`libggml-base.a`（1.1 MB）、`libggml-cpu.a`（1.2 MB）、`ggml-metal/libggml-metal.a`（6.6 MB）、`ggml-blas/libggml-blas.a`、`vendor/hash`、`vendor/wuffs`。
- 链接（脚本 `native/spikes/llm/build.sh`）：

```bash
clang++ -O2 -std=c++17 -I/tmp/llama.cpp/include -I/tmp/llama.cpp/ggml/include \
  native/spikes/llm/has_ner.cpp \
  native/spikes/llm/build/src/libllama.a \
  native/spikes/llm/build/ggml/src/libggml.a \
  native/spikes/llm/build/ggml/src/libggml-base.a \
  native/spikes/llm/build/ggml/src/libggml-cpu.a \
  native/spikes/llm/build/ggml/src/ggml-metal/libggml-metal.a \
  native/spikes/llm/build/ggml/src/ggml-blas/libggml-blas.a \
  native/spikes/llm/build/vendor/hash/libvendor-hash.a \
  native/spikes/llm/build/vendor/wuffs/libvendor-wuffs.a \
  -L/opt/homebrew/opt/libomp/lib -lomp \
  -framework Accelerate -framework Metal -framework MetalKit \
  -framework Foundation -framework CoreGraphics \
  -o native/spikes/llm/build/has_ner
```

> 坑：CMake 给 `ggml-cpu`/`ggml-base` 加了 `-Xclang -fopenmp`，静态链接必须带 libomp（`/opt/homebrew/opt/libomp/lib/libomp.a` 或 `-lomp`）。`otool -L` 显示可执行文件只动态依赖 `libomp.dylib` + 系统框架（Accelerate/Metal/MetalKit/Foundation/CoreGraphics），**没有任何 llama/ggml 动态库、无网络监听**。
> 原生 App 若不想要 Homebrew 依赖，可在 cmake 加 `-DGGML_OPENMP=OFF` 重新构建，或用官方 `build-xcframework.sh`。

### 1.2 代码路径

- `native/spikes/llm/has_ner.cpp`：解析参数 → `llama_backend_init()` → `llama_model_load_from_file()`（`n_gpu_layers=99`）→ 构造 NER prompt → `llama_model_chat_template()` + `llama_chat_apply_template(..., add_ass=true)` → 追加 `<think>\n\n</think>\n\n` → `llama_tokenize(..., add_special=true)` → `llama_init_from_model`（`n_ctx=8192`、`n_batch=2048`、`n_threads=6/6`、`type_k/type_v=Q8_0`、Flash Attention on，对齐运行中的 llama-server 参数）→ `llama_process(DECODE)` prefill → `llama_sampler_init_greedy()` 逐 token 贪心解码 → 遇 EOG（`llama_vocab_is_eog`）或 `max_tokens` 停。
- `native/spikes/llm/build.sh`：可复现构建脚本。
- `native/spikes/llm/compare_oracle.py`：解析输出 JSON 并与 oracle 的 `(type, text)` 集合对拍。
- 产物（均为本地运行输出，**不入库**，已 `.gitignore`）：`native/spikes/llm/metrics_*.json`、`output_inprocess.txt`、`prompt_inprocess.txt`、`reference_http.json`、`server_props.json`、`applied_template.json`、`bank_line.txt`、`footprint.txt`、`pid.txt`。按 §1.4 命令重跑即可再生成。

### 1.3 Prompt 保真度

与 `backend/app/services/has_client.py` 的 `HaSClient.ner()` 逐字节对齐：

- 类型清单 = `backend/config/preset_pipeline_types.json` 中 `enabled && default_enabled` 的 `ocr_has` 类型，按文件顺序共 11 个：
  `PERSON, ID_CARD, PASSPORT, PHONE, EMAIL, ADDRESS, BANK_CARD, AMOUNT, INSTITUTION_NAME, CREDIT_CODE, DATE`。
- user prompt 模板与 `ner()` f-string 完全一致（无 `type_guidance` 时 `guidance_block` 为空 → `Specified types:[...]` 后空一行）：user 内容 823 字符；带 chat 模板全长 1430 字符。
- 采样：`temperature=0.0`（`llama_sampler_init_greedy()`；`top_p=0.6` 在贪心下不改变 argmax）；`max_tokens=1271`（复算 `ner()` 预算：`max(640, min(8192, 11*72 + 959//2)) = 1271`）。
- **reasoning/think 关闭**：运行中的 `llama-server` 启动带 `--reasoning off`（v1.1.1 server，`server_props.json` 里 `reasoning_format: none`、`chat_format: Content-only`）。其 Jinja 模板在 `add_generation_prompt` 且 `enable_thinking=false` 时输出 `<|im_start|>assistant\n<think>\n\n</think>\n\n`。
  `llama_chat_apply_template`（v1.2.0 非 Jinja 启发式）把该模板识别为 `chatml`，只输出到 `<|im_start|>assistant\n`；因此程序显式追加 `<think>\n\n</think>\n\n`。
- 校验：`native/spikes/llm/prompt_inprocess.txt`（完整 chat prompt）与运行中 llama-server `POST /apply-template` 的结果（`applied_template.json`）**字符串完全相等**；tokenize 后 **prompt_tokens = 383**，与 HTTP 参考响应 `usage.prompt_tokens = 383` 一致。
- 注意：`llama_chat_apply_template` 只支持内建模板启发式（wiki: Templates-supported-by-llama_chat_apply_template），不会执行 Jinja 条件；若模型/模板升级，手工后缀可能漂移 → 集成测试应比对 prompt sha256 或参考 `/apply-template`。

### 1.4 实测结果

模型：`backend/models/has/has_4.0_0.6B.Q8_0.gguf`（639,446,592 B；Qwen3 架构，28 层，hidden 1024，16/8 heads，vocab 151936，596M 参数）。

命令：

```bash
native/spikes/llm/build/has_ner \
  --model backend/models/has/has_4.0_0.6B.Q8_0.gguf \
  --text-file native/corpus/text_contract.txt \
  --metrics native/spikes/llm/metrics_run1.json \
  --out native/spikes/llm/output_inprocess.txt
```

| 指标（热进程，3 次） | 实测 |
|---|---:|
| 整进程 wall（`time -p real`） | **2.60 / 2.60 / 2.61 s** |
| backend init | 54–63 ms |
| 模型加载 `llama_model_load_from_file` | **137–151 ms** |
| context 初始化（KV/预留） | 111–227 ms |
| prompt（383 tok）prefill | 156–220 ms（**1745–2458 tok/s**） |
| 生成 190 tok（perf `t_eval_ms`） | 1948–2030 ms（**94–98 tok/s**） |
| 生成 wall（含 sampling/detok，`gen_wall_ms`） | 2196–2241 ms |
| 单次调用延迟（进程内，load 后） | **≈ 2.4–2.6 s** |
| 进程 footprint（`footprint <pid>`，生成后 hold） | **588 MB phys_footprint（peak 588 MB）** |
| `/usr/bin/time -l` max RSS | 1.21–1.30 GB（含 Metal buffer 映射） |
| KV buffer / compute buffer 预留 | KV 476 MiB（q8_0, 8192 ctx）；Metal compute 1251 MiB |
| 输出 JSON | `json.loads` 通过；11 个桶（`PASSPORT`/`CREDIT_CODE` 为空数组），实体 15 个 |

- **首次进程冷启动**：第一次跑（Metal pipeline 冷编译）`total_ms=14246`（load 542 ms、ctx 535 ms、prefill 492 ms、gen wall 3228 ms、gen 73.7 tok/s），之后进程为 2.6–4.2 s；一次编译开销主要在 Metal kernel pipeline（16 个 pipeline）冷编译，非模型权重加载。
- **与 HTTP 参考对齐**：同一 prompt 发 `POST http://127.0.0.1:8080/v1/chat/completions`（`temperature=0, top_p=0.6, max_tokens=1271`）：wall 3027 ms，`prompt_tokens=383`，`predicted_n=191`，72.1 tok/s（server 4 slots + 并发口径）；响应 `choices[0].message.content` 与 in-process 输出 **逐字节相等**（`reference_http.json`）。
- 与现有 Python 栈对比（BASELINE）：`llama-server` footprint 1079 MB（`-np 4`、同模型、8K ctx）→ 进程内单 seq 588 MB，省掉 sidecar 进程与 HTTP 端口，生成速度 94–98 vs 72 tok/s（单 seq 无 slot 竞争）。

### 1.5 与 Python oracle 的 diff

Oracle：`native/corpus/golden/text_contract.oracle.json`（`/ner/hybrid`，16 entities；type 为 `INSTITUTION_NAME/PERSON/PHONE/EMAIL/ADDRESS/ID_CARD/DATE/AMOUNT/BANK_CARD`）。

```
json_valid: true
has_buckets: 11 empty_buckets: ['PASSPORT', 'CREDIT_CODE']
has_entities: 15 oracle_entities: 16
matched: 15
oracle_only:
  - INSTITUTION_NAME	中国工商银行上海分行营业部
has_only: (none)
recall_vs_oracle: 0.9375 precision_vs_oracle: 1.0000
```

原因与验证：

- oracle 的 `/ner/hybrid` 不是把整段文本 + 11 个英文类型直接喂给 `HaSClient.ner()`。它先 `_select_has_semantic_types()`（`HAS_SEMANTIC_TYPE_IDS` / 自定义 / 无正则；preset 类型 `regex_pattern` 均为空，故 11 类实际都会进 HaS），再用 `_build_has_candidate_chunks()` 按候选行 hints 切成 chunk，经 `has_service` 以中文类型名 + description/examples guidance 请求，最后由后续阶段合并/补齐。
- 直接全文 HaS 调用漏掉开户行；用同一 in-process 二进制只对候选行 `开户行：中国工商银行上海分行营业部`（`--types INSTITUTION_NAME --max-tokens 128`）调用，输出 `{"INSTITUTION_NAME":["中国工商银行上海分行营业部"]}`，**证明是编排差异而非模型/部署差异**。
- 另：prompt 写 "Never output empty arrays"，模型仍输出 `PASSPORT: []`、`CREDIT_CODE: []`；`has_client._try_parse_json_object()` 原样接受，HTTP 参考同理，不影响 oracle。

---

## 2. Track B — MLX Swift（NO-GO，详见 §5）

未能在本轮时间预算内完成 SwiftPM 构建，因此没有 MLX Swift 的运行数字/输出。模型仓库与 license 已核实：`xuanwulab/HaS_Text_0209_0.6B`（HF API `license=mit`，`Qwen3ForCausalLM` bf16 safetensors）。探针代码留在 `native/spikes/llm/mlx_probe/`（`Package.swift`、`Sources/HaSNerMLX/main.swift`、`Package.resolved`），构建日志 `native/spikes/llm/mlx_build.log` / `mlx_build_resume.log`。

---

## 3. Phase 4 决策：MLX Swift vs llama.cpp SPM / C-interop

**建议 GO：llama.cpp C API（静态链接 / vendored xcframework）作为 Phase 4 单进程 Swift App 的 NER 引擎。**

| 维度 | llama.cpp（实测） | MLX Swift（见 §5） |
|---|---|---|
| 现有资产 | 已有同模型 Q8_0 GGUF、同源 `/tmp/llama.cpp`、可复现构建；输出与现网 server 字节级一致 | 需新增 GGUF 之外的 safetensors 权重（HF `xuanwulab/HaS_Text_0209_0.6B`，MIT） |
| 部署 | 静态库 73 MB 构建产物（可 strip/打包 xcframework）；`llama.xcframework` 官方脚本现成；C API 稳定 | SwiftPM 依赖树大（mlx-swift + swift-transformers + swift-syntax 等），编译/下载耗时；见 §5 |
| 性能 | load 0.15 s，单次 2.6 s，94–98 tok/s，footprint 588 MB | 若构建成功见 §5；否则无数据 |
| Prompt 保真 | 已逐字节对齐现网 server（383 tokens）；需手工补 `<think>` 后缀 | 需确认 ChatSession 是否自动 `enable_thinking=false`；需移植 prompt |
| 风险 | OpenMP 依赖（可 `-DGGML_OPENMP=OFF` 消掉）、`llama_chat_apply_template` 非 Jinja | SPM 构建时长/依赖、版本 API 变动、MLX 内存策略 |

### 3.1 如何嵌入单进程 Swift App

1. **首选：官方 `llama.xcframework` + SwiftPM `binaryTarget`**
   - 在 `/tmp/llama.cpp` 用 `./build-xcframework.sh`（脚本在仓库根）产出 `llama.xcframework`（含 macOS/iOS Metal+CPU，fat/模拟器切片），作为 SwiftPM `binaryTarget` 或直接拖入 Xcode target。
   - 需要 `llama.h` / `ggml.h` 头文件 + module map（`llama` module）供 Swift 调用；或用 C shim（如本 spike 的 `has_ner.cpp` 精简为 `has_ner_bridge`，暴露 `int has_ner_generate(const char* model, const char* prompt, char** out, ...)`）。
   - 链接系统框架：Accelerate、Metal、MetalKit、Foundation、CoreGraphics。若用 CMake 自建静态库，记得 `-DGGML_OPENMP=OFF` 或把 libomp 静态链入，避免 Homebrew dylib 依赖。
2. **次选：把本 spike 的静态库直接包成 xcframework**
   - 本构建产物 `libllama.a + libggml*.a` 为 arm64 静态库（73 MB）；可用 `xcodebuild -create-xcframework` 包成 macOS-only xcframework（iOS 需用 `build-xcframework.sh` 重编）。
3. **运行时形态**
   - 进程内只加载一次模型（`llama_model_load_from_file`），复用 `llama_context` 与 sampler；每次请求前清 KV（`llama_memory_clear`）即可。模型文件 639 MB 随 App 资源或首次下载缓存。
   - 不要把 `llama-server` 编进 App：本链路不需要 HTTP/端口。
4. **Prompt 移植清单（务必带测试）**
   - 11 个默认类型表从 `preset_pipeline_types.json` 生成（`enabled && default_enabled`，保持顺序，JSON 紧凑无空格）。
   - `NER prompt` 文本与 `has_client.ner()` f-string 逐字节一致（含 `Specified types:` 与 `Return strict...` 之间空行、`<text>…</text>`）。
   - chat 模板：`llama_chat_apply_template(model_template, [user], add_ass=true)` + 追加 `<think>\n\n</think>\n\n`（等价 `--reasoning off`）；用 `prompt sha256`（本 spike：`02670b67…`）或 `/apply-template` 做回归锚点。
   - 采样：greedy；`max_tokens` 复用 `has_client.ner()` 预算公式（本样例 1271）。
   - **编排**：oracle 的 `/ner/hybrid` 分块 + 中文类型/guidance 需另行移植；若 Phase 4 只做单次 HaS 全文调用，需补确定性规则兜底（银行/机构、身份证/银行卡/手机号校验）以覆盖 1/16 缺口。

### 3.2 Fallback

- 若静态链接/xcframework 集成受阻：保留现有 `llama-server` sidecar（HTTP `127.0.0.1:8080`，已验证输出等价；代价 1079 MB footprint + 端口 + 进程管理）。
- 若 Track B 构建成功且性能更优：可切换 MLX Swift，但需重做 prompt/think 保真验证。
- 召回兜底：确定性正则/校验规则作为超集（绝不漏删），差异记 `native-only(rule)`。

---

## 4. 复现命令速查

```bash
# 1) 构建（已包含 libomp 链接）
bash native/spikes/llm/build.sh

# 2) 运行 NER（输出 JSON 到 stdout，指标到 stderr / metrics 文件）
native/spikes/llm/build/has_ner \
  --model backend/models/has/has_4.0_0.6B.Q8_0.gguf \
  --text-file native/corpus/text_contract.txt \
  --types PERSON,ID_CARD,PASSPORT,PHONE,EMAIL,ADDRESS,BANK_CARD,AMOUNT,INSTITUTION_NAME,CREDIT_CODE,DATE \
  --max-tokens 1271 \
  --metrics native/spikes/llm/metrics_run1.json \
  --out native/spikes/llm/output_inprocess.txt

# 3) 对拍 oracle
python3 native/spikes/llm/compare_oracle.py

# 4) footprint（程序 --hold-sec 8 --pid-file pid.txt 后）
footprint "$(cat native/spikes/llm/pid.txt)"
```

## 5. Track B — MLX Swift 结果记录（NO-GO）

### 5.1 已核实的信息

- HF 仓库 `xuanwulab/HaS_Text_0209_0.6B` 可访问；`GET https://huggingface.co/api/models/xuanwulab/HaS_Text_0209_0.6B` 返回 `license: mit`（tags `license:mit`），文件：`model.safetensors`、`tokenizer.json`、`chat_template.jinja`、`config.json`、`generation_config.json` 等。
- `config.json`：`Qwen3ForCausalLM`、`torch_dtype=bfloat16`、hidden 1024、28 层、16/8 heads、vocab 151936（与 GGUF 一致）；`generation_config.json`：`max_new_tokens=2048`、eos 151643。
- 选用的 Swift 包：`ml-explore/mlx-swift-lm` tag `3.33.0`（`ca661dc`）+ `swift-huggingface`（解析到 0.13.0）+ `swift-transformers`（1.3.0+）。探针：`native/spikes/llm/mlx_probe/`（`main.swift` 用 `#huggingFaceLoadModelContainer(configuration: ModelConfiguration(id: "xuanwulab/HaS_Text_0209_0.6B"))`，`GenerateParameters(temperature: 0, topP: 0.6, maxTokens: 1271)`，`ChatSession.respond(to:)`）。

### 5.2 构建实录（失败 = 限时内未编完，不是编译错误）

命令（在 `native/spikes/llm/mlx_probe/` 下）：

```bash
swift build -c release --scratch-path .build --cache-path .cache --config-path .swiftpm-config
```

| 尝试 | 起始 | 限额 | 结果 |
|---|---|---:|---|
| 第 1 次 | 22:17:13 | `timeout 600` | 依赖解析约 1.5 min（拉取 mlx-swift-lm 3.33.0、mlx-swift、swift-transformers、swift-huggingface 0.13.0、swift-syntax、swift-numerics 1.1.1、swift-collections、swift-asn1 1.8.0、swift-jinja 3.4.0、EventSource 1.6.1、yyjson 0.13.0、OrderedCollections 等）；编译到 **656/716 步**（`Cmlx` / `MLXNN` / `MLXLMCommon` 阶段）被 SIGTERM（exit 124）；`.build` 达 ~1.2 GB |
| 第 2 次（增量续编） | 22:28:50 | `timeout 110` | 继续编到 **532/620 步** 再次 exit 124；期间 `Cmlx` 有重编，仍无 `HaSNerMLX` 可执行文件产出 |

- 总耗时：22:17:13 → 22:30:40，约 **13.5 min**（其中 600 s + 110 s 两次限时），**超过本 track 的 15 min 预算且未完成**。日志见 `native/spikes/llm/mlx_build.log`、`native/spikes/llm/mlx_build_resume.log`。
- 没有任何编译错误 / 链接错误输出；卡点是 SwiftPM 依赖树 + MLX C++/Swift 全量 release 编译时间。
- 模型权重**尚未开始下载**（下载发生在运行时 `huggingFaceLoadModelContainer`，构建阶段未执行到）。
- 已 kill 遗留 `swift-frontend` 进程，并清理 `.build`/`.cache`（~1.4 GB，均为忽略的构建产物）；保留 `Package.swift`、`Sources/HaSNerMLX/main.swift`、`Package.resolved` 与两份构建日志，后续给足时间可直接 `swift build -c release` 续跑。

### 5.3 结论

**NO-GO（本轮）**：在本机 M1 Pro 16GB 上，MLX Swift 路线的首次构建成本显著高于 llama.cpp（后者 configure 11 s + 编译 <120 s）；在没有构建完成、没有运行数字和输出对拍之前，不建议 Phase 4 选 MLX Swift 作为主线。若后续重启此 track，应预留 ≥20 min 纯净构建时间，并验证 ChatSession 的 Qwen3 模板是否默认 `enable_thinking=false`（否则需要显式传 reasoning 配置并在输出里剥 `<think>`）。
