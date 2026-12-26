# 敏感信息防线（提交前闸门）

> 一句话：**真号码会被拦，形状像真号码的假数据能过。**
> 目标不是让提交变慢，而是让「真实当事人信息 / 真实卷宗要素」进不了 git。

## 1. 两层检查

| 层 | 命令 | 拦什么 | 跑在哪 |
|---|---|---|---|
| 正则层 | `--check sensitive` | 身份证（GB 11643 校验位）、银行卡（Luhn 校验）、手机号、座机、邮箱、统一社会信用代码（GB 32100 校验位）、法院案号、文书字轨/OA 文号、案名（X诉Y…）、机构全称、门牌级地址、Bearer/私钥/API Key、本机绝对路径 | pre-commit 钩子 + CI（`privacy` job） |
| 语义层 | `--check llm-privacy` | 正则看不见的：孤立人名、去掉后缀的机构简称、只写到楼栋的门牌 | 只在本机 pre-commit（CI 没有内网网关） |

**关键判据是校验位。** 身份证（GB 11643）、统一社会信用代码（GB 32100）、银行卡（Luhn）都带校验位，
编出来的假号基本过不了；所以这道闸门拦下的基本就是真号。测试里想用「像真的」数据时，
改最后一位让它校验位不合法即可。假号白名单：`13800138000 / 13800000000 / 13900000001` 等公认假号不拦。

## 2. 只看新增行（棘轮式）

`--mode staged` / `--mode range` 只检查**本次新增**的行。存量文件里的历史数据不阻塞任何人——
否则一次全量上线就得先清完几十处历史假数据，闸门第当天就会被 `--no-verify` 绕过。

要审计存量（发现历史泄漏点）：

```bash
# 看现有存量（只报警，不失败）
python3 backend/devtools/security_guard.py --check sensitive --mode all

# 把存量也当失败（真正做一次全量清理时用）
python3 backend/devtools/security_guard.py --check sensitive --mode all --strict
```

`--mode all` 会连**还没 add 的新文件**一起扫（`git ls-files --others`）——泄漏最容易藏在那里。

## 3. 豁免：`privacy-allow`

确实是刻意构造的假数据、又要保留「像真的」形状时，在那一行加标记：

```python
PHONE = "13800138000"  # privacy-allow：10086 客服号段，非真实用户
```

认的标记：`privacy-allow`、`pragma: allowlist secret`、`# nosec`。

## 4. 大模型语义层配置

写在仓库根 `.env`（已被 gitignore）或直接导出环境变量：

```bash
PRIVACY_LLM_BASE_URL=http://<律所网关>/v1     # OpenAI 兼容 base，含 /v1
PRIVACY_LLM_MODEL=<model-id>
PRIVACY_LLM_API_KEY=<key>                    # 多把用逗号分隔，401/429 会轮换
PRIVACY_LLM_CONCURRENCY=3                    # 并发分片数，默认 3（每把 key 额度很小，别开大）
PRIVACY_LLM=off                              # 临时关闭语义层
# 全量复审一整条分支时可放大上限（默认 400 行 / 24000 字符）
PRIVACY_LLM_MAX_LINES=9000
PRIVACY_LLM_MAX_CHARS=600000
PRIVACY_LLM_RETRY_ATTEMPTS=4                 # 429 退避重试次数
```

本机已把 `base_url` / `model`（`kimi-2.6`）写进 `.env`，**只差 `PRIVACY_LLM_API_KEY`**
（律所网关是 25 位 `sk-` 开头的 key，找 KeyPool 里任意一把）。没填时的典型输出：

```
llm-privacy: ⚠️ 第 1/1 片未审（RuntimeError: 网关拒绝鉴权（HTTP 401）：PRIVACY_LLM_API_KEY 缺失或失效）
```

行为约定（重要）：

- **没配置 / 连不上 → 打印提示并放行。** 正则层永远生效，语义层是加成；闸门不能变成「离线就提交不了」。
- 只送含中文的新增行，40 行一片；默认上限 400 行 / 24000 字符（可用上面的环境变量放大），超出会明确提示「其余未审」。
- 429 限流按 4s / 8s / 12s 退避重试；仍失败才把该片标记为「未审」而不是让整次检查崩掉。
- **产品预设 `backend/config/preset_*.json` 跳过语义层**：那里是「格式示范」（银行账号长什么样），
  语义模型会把每个都当真数据报；它们的正则层照跑，真号码照样拦。
- 模型自己在理由里写「虚构 / 示例 / 放行」的条目不计数（确定性兜底，防止它一边说放行一边照报）。

## 5. 开关与旁路

```bash
pre-commit install                 # 装上钩子（一次）
pre-commit run --all-files         # 手动全量跑
SKIP=llm-privacy-guard git commit  # 只跳过语义层，正则层仍然跑
git commit --no-verify             # 两层都跳过（不推荐；CI 仍会跑正则层）
```

## 6. 扫描范围

- 隐私类（证件号 / 案号 / 机构 / 地址 / 案名）：全部入库文件，文档和测试都扫——泄漏大多不是发生在代码里。
- 凭证类（Bearer / 私钥 / API Key / 密码字面量）：只扫运行时源码（`backend/app/`、`backend/scripts/`、`scripts/`）。
- 跳过：锁文件、二进制、`openapi.json`、`api-schema.d.ts`、`e2e/corpus/**`
  （语料是脱敏功能的**输入样例**，按设计就长得像真卷宗）。
- 图片里的文字**不在**检查范围（没做 OCR 扫描），截图入库前自己看一眼。

### 6.1 日志文件一律不入库

运行日志（`logs/**`、`*.log`、`*.log.*`、`*.jsonl`、`*.ndjson`、`nohup.out`）**含 OCR/NER
识别出的当事人原文、原文件名与内部路径**，不允许进入版本库：

- `.gitignore` 拦截常规路径；`backend/devtools/security_guard.py` 的 `_is_log_file()`
  在 pre-commit 与 CI 上再兜底一次（`git add -f`、改名、轮转副本都绕不过去）。
- 本机 `logs/`、`backend/data/audit/audit.log` 是运行时生成物，只留在本机；不要打包进
  release 或附在 Issue/PR 里。目录权限 700 / 文件 600（启动脚本与 `app/core/audit.py`
  会主动收紧）。
- 审计日志只记 `ext` + `name_chars`，不落原始文件名（原文件名常带当事人/案号/公司名）；
  文件本身用 `resource_id`（file_id）定位。`DOCX_FONT_TRACE=1` 的调试 trace 会把
  待脱敏段落原文写到 `data/docx_font_trace.jsonl`，只允许本机临时开，用完即删。
- 后端日志在输出前还会经过 `app/core/log_sanitize.py` 的兜底脱敏（身份证 / 手机 /
  银行卡 / 邮箱 / Bearer / JWT / API Key / macOS 用户目录），业务代码自身也不得把
  NER 结果、OCR 全文或原始文件名写进日志（`HaS NER result` 只记类型名和桶计数）。

## 7. 新增一类检查

模式都在 `backend/devtools/security_guard.py` 顶部常量区。加一条就写一个 `re.compile` +
在 `_privacy_hit()` 里加一个分支；有条件放行（比如「校验位不合法就放过」）也写在那里。
