"""提交前的敏感信息闸门：正则层 + 大模型语义层。

两道检查，都只看**本次新增的行**（存量不管，避免历史文件把所有人钉死）：

``--check sensitive``
    证件号 / 手机号 / 座机 / 邮箱 / 统一社会信用代码 / 法院案号 / 内部案号 /
    案名 / 机构名 / 门牌地址 / 凭证字面量 / 本机绝对路径。
    有校验位的（身份证 GB 11643、信用代码 GB 32100）**真号码才会触发**——
    自己编的假号校验位对不上，天然放行。

``--check llm-privacy``
    正则看不见的东西：孤立人名、不带后缀的机构名、只写楼栋的门牌地址。
    把含中文的新增行分片丢给 OpenAI 兼容网关（律所大模型）判定。
    **模型不可达 / 没配置一律放行**并打印提示——隐私闸门不能变成离线时的阻断器，
    所以它的失败方向是「漏报」而不是「提交被卡住」；正则层永远生效。

用法：
    python3 backend/devtools/security_guard.py --check sensitive --mode staged
    python3 backend/devtools/security_guard.py --check sensitive --mode range --base origin/main --head HEAD
    python3 backend/devtools/security_guard.py --check sensitive --mode all      # 全量审计存量
    python3 backend/devtools/security_guard.py --check llm-privacy --mode staged

豁免：行尾写 ``privacy-allow``（或 ``pragma: allowlist secret`` / ``# nosec``）。
用于「确实是假数据，但形状像真的」——例如测试夹具里刻意写成真实格式的样例。

大模型配置（写在仓库根 ``.env`` 或环境变量里，二者都读）：
    PRIVACY_LLM_BASE_URL=http://<gateway>/v1     # OpenAI 兼容 base，含 /v1
    PRIVACY_LLM_MODEL=<model-id>
    PRIVACY_LLM_API_KEY=<key>                    # 可空（内网网关常不校验）
    PRIVACY_LLM=off                              # 临时关闭语义层
"""

from __future__ import annotations

import argparse
import json
import os
import re
import subprocess
import sys
import time
import urllib.error
import urllib.request
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

# ---- 扫描范围 ----

#: 凭证类字面量只在运行时源码里拦；隐私类扫全部入库文件（文档/测试/配置都泄漏过）。
SOURCE_DIR_PREFIXES = ("backend/app/", "backend/scripts/", "scripts/")
#: 自动生成、体量大、内容由代码决定的文件：隐私检查跳过。
PRIVACY_SKIP_BASENAMES = ("openapi.json", "api-schema.d.ts")
#: 只跳过**语义层**：产品预设里的 examples 是天生的「格式示范」（银行账号长什么样、
#: 社保号长什么样），语义模型会把每一个都当成真数据报——它们的正则层照，真号码
#: （校验位合法 / Luhn 合法）照样会被拦下。
LLM_PRIVACY_SKIP_BASENAMES = ("preset_entity_types.json", "preset_pipeline_types.json")
#: 整目录跳过：`e2e/corpus/**` 是脱敏功能的**输入语料**，按设计就包含仿真证件/合同/病历，
#: 扫它等于扫产品自身的测试素材（且它被刻意写成真人真事的形状，用来验召回）。
PRIVACY_SKIP_PREFIXES = ("e2e/corpus/",)
#: 这些系统用户名是容器/镜像里的固定账号，不是开发者身份
GENERIC_SYSTEM_USERS = frozenset(
    {"root", "user", "users", "ubuntu", "tracy", "node", "app", "vscode", "runner", "admin", "public", "shared"}
)
LOCK_SUFFIXES = (".lock", "uv.lock", "poetry.lock", "Pipfile.lock")
BINARY_SUFFIXES = (
    ".png",
    ".jpg",
    ".jpeg",
    ".gif",
    ".webp",
    ".bmp",
    ".ico",
    ".pdf",
    ".zip",
    ".gz",
    ".onnx",
    ".bin",
    ".safetensors",
    ".gguf",
)

ALLOWLIST_MARKERS = ("privacy-allow", "pragma: allowlist secret", "# nosec")

# ---- 隐私正则 ----

PLACEHOLDER_PATTERN = re.compile(
    r"(?i)(example|sample|dummy|placeholder|changeme|redacted|masked|测试|示例|演示|虚构|占位|\*\*\*|xxxx)"
)
#: 未脱敏的当事人名：张某 / 甲方 / 张三 这类放行
ANON_NAME_PATTERN = re.compile(r"某|张三|李四|王五|赵六|[甲乙丙丁]方|[A-Za-z]某")

CN_ID_PATTERN = re.compile(r"\b[1-9]\d{5}(?:18|19|20)\d{2}(?:0[1-9]|1[0-2])(?:0[1-9]|[12]\d|3[01])\d{3}[0-9Xx]\b")
CN_ID_BODY_WEIGHTS = (7, 9, 10, 5, 8, 4, 2, 1, 6, 3, 7, 9, 10, 5, 8, 4, 2)
CN_ID_CHECK_CHARS = "10X98765432"

#: 公认的假号（测试场景里遍地都是），不拦；其余看着像真的手机号照拦
FAKE_PHONE_NUMBERS = frozenset(
    {"13800138000", "13800000000", "13900000001", "18888888888", "16666666666", "12345678901"}
)
CN_MOBILE_PATTERN = re.compile(r"(?<!\d)(?:\+?86[-\s]?)?(1[3-9]\d{9})(?!\d)")
CN_LANDLINE_PATTERN = re.compile(r"(?<!\d)0\d{2,3}-\d{7,8}(?!\d)")
EMAIL_PATTERN = re.compile(r"\b[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}\b")
#: 公开发布的联系邮箱与占位域：LICENSE / README 里的商务邮箱是「愿意被找到」的，不是泄漏
ALLOWED_EMAIL_DOMAINS = ("example.com", "example.org", "alumni.nd.edu", "noreply.github.com")

#: 统一社会信用代码（18 位，GB 32100）
USCC_PATTERN = re.compile(r"(?<![0-9A-Za-z])[159Y][1239][0-9A-HJ-NPQRTUWXY]{16}(?![0-9A-Za-z])")
USCC_CHARSET = "0123456789ABCDEFGHJKLMNPQRTUWXY"
USCC_WEIGHTS = (1, 3, 9, 27, 19, 26, 16, 17, 20, 29, 25, 13, 8, 24, 10, 30, 28)

#: 银行卡号：16-19 位，可带空格/连字符分组；**Luhn 校验通过才算真卡**
BANK_CARD_PATTERN = re.compile(r"(?<!\d)(?:\d[ -]?){15,18}\d(?!\d)")

#: 法院案号：（20XX）粤01民终NNN号
COURT_CASE_NO_PATTERN = re.compile(
    r"[（(]\s*20\d{2}\s*[）)][\u4e00-\u9fa5]{1,4}?\d{0,5}[\u4e00-\u9fa5]{1,8}[\u4e00-\u9fa5\d]{0,6}号"
)
#: 内部案号 / 文书字轨：（金诚同达广诉字（2026）第 12 号）、20XX + 字母 + 数字
DOC_REF_PATTERN = re.compile(r"[\u4e00-\u9fa5]{2,10}(?:诉字|律函字|法函字|字)[（(]20\d{2}[)）]")
INTERNAL_CASE_NO_PATTERN = re.compile(r"(?<![0-9A-Za-z])20\d{2}[A-Z]{2,4}\d{3,5}(?![0-9A-Za-z])")

#: 案名 X诉Y… / X与Y…纠纷：连接词前的「非诉/自诉/公诉/应诉/涉诉」等不是案名
CASE_NAME_VS_PATTERN = re.compile(
    r"([\u4e00-\u9fa5A-Za-z0-9（）()·]{2,24})诉([\u4e00-\u9fa5（）()·、，,]{2,60}?)(?:一案|纠纷|之诉|仲裁|执行)"
)
CASE_NAME_WITH_PATTERN = re.compile(
    r"([\u4e00-\u9fa5A-Za-z0-9（）()·]{2,24})与([\u4e00-\u9fa5（）()·、，,]{2,60}?)(?:纠纷|仲裁|之诉)"
)
CASE_NAME_VS_BLOCK_BEFORE = "非自公应参涉刑民行"
CASE_NAME_VS_BLOCK_AFTER = "前中后源调裁讼外"
CASE_NAME_WITH_BLOCK_BEFORE = "参给赋授赠"

#: 机构名：xx 有限公司 / 律师事务所 / 合伙企业…
COMPANY_PATTERN = re.compile(
    r"([\u4e00-\u9fa5A-Za-z0-9（）()·]{2,24})(?:股份有限公司|有限责任公司|有限公司|集团有限公司|律师事务所|会计师事务所|合伙企业)"
)
COMPANY_SUFFIX_ARTIFACT_TAILS = ("有限", "公司", "股份", "集团", "责任", "（", "(", "、", "/", "：", ":")
#: 公开品牌 / 公开机关，不算隐私
ALLOWED_ENTITY_NAMES = (
    "最高人民法院",
    "人民检察院",
    "仲裁委员会",
    "人民政府",
    "小米",
    "腾讯",
    "阿里巴巴",
    "支付宝",
    "微信",
    "字节跳动",
    "华为",
    "百度",
)

#: 门牌级地址：省…市…区/县/镇/街道 + 路/街 + 号/栋/室
ADDRESS_PATTERN = re.compile(
    r"[\u4e00-\u9fa5]{1,8}(?:省|自治区)[\u4e00-\u9fa5]{1,8}市[\u4e00-\u9fa5]{1,14}(?:区|县|旗|镇|街道)"
    r"[\u4e00-\u9fa5\s]{0,20}?(?:路|街|巷|道|村|里)"
    r"[\u4e00-\u9fa5\d\s]{0,10}?(?:\d+\s*号|\d+\s*栋|\d+\s*楼|\d+\s*室|\d+\s*单元)"
)

# ---- 凭证 / 本机痕迹 ----

PRIVATE_KEY_PATTERN = re.compile(r"-----BEGIN [A-Z ]*PRIVATE KEY-----")
BEARER_PATTERN = re.compile(r"(?i)\bbearer\s+[A-Za-z0-9._-]{12,}\b")
SENSITIVE_LITERAL_ASSIGN_PATTERN = re.compile(
    r"(?i)\b(?:password|passwd|pwd|token|access[_-]?token|refresh[_-]?token|api[_-]?key|secret(?:[_-]?key)?"
    r"|authorization|cookie|sessionid)\b\s*[:=]\s*['\"][^'\"]{4,}['\"]"
)
KNOWN_KEY_PATTERN = re.compile(
    r"(?:sk-[A-Za-z0-9]{20,}|hf_[A-Za-z0-9]{20,}|gh[pousr]_[A-Za-z0-9]{20,}|AKIA[0-9A-Z]{16})"
)
#: 本机绝对路径带出操作系统用户名（等于把账号名提交上去）。
#: 只认 macOS / Windows 的个人目录——`/home/<user>` 在容器镜像里遍地都是，误报太多。
HOME_PATH_PATTERN = re.compile(r"(?:/Users/|[A-Za-z]:\\\\?Users\\\\)([A-Za-z0-9._-]{2,})")

# ---- 大模型语义层 ----


def _env_int(name: str, default: int) -> int:
    """环境变量覆盖上限：审一整条分支时 400 行 / 3 并发都不够用。"""
    try:
        return max(1, int(os.environ.get(name, default)))
    except (TypeError, ValueError):
        return default


CJK_PATTERN = re.compile(r"[\u4e00-\u9fa5]")
LLM_PRIVACY_CHUNK_LINES = 40
LLM_PRIVACY_MAX_CHARS = _env_int("PRIVACY_LLM_MAX_CHARS", 24_000)
LLM_PRIVACY_LINE_CHARS = 300
LLM_PRIVACY_MAX_TOKENS = 3000
LLM_PRIVACY_TIMEOUT_S = 60
LLM_PRIVACY_CONCURRENCY = _env_int("PRIVACY_LLM_CONCURRENCY", 3)
LLM_PRIVACY_RETRY_ATTEMPTS = _env_int("PRIVACY_LLM_RETRY_ATTEMPTS", 4)
LLM_PRIVACY_RETRY_BACKOFF_S = 4
#: 模型自己在理由里说「应放行 / 虚构 / 示例」的条目不算命中
LLM_REASON_PASS_PATTERN = re.compile(r"放行|虚构|示例|非当事人|非隐私|非个人信息|不是隐私|不构成隐私")

LLM_PRIVACY_SYSTEM_PROMPT = """你是代码仓库的隐私合规审查员。仓库会公开（或至少交付给外部），任何真实当事人信息都不得入库。
下面是即将提交的新增文本行，格式「编号|内容」。请找出含有**真实隐私**的行：
A. 自然人姓名：未脱敏的中文全名或外文全名。放行：张某 / 李某某 / 某某式脱敏；张三、李四、王五等通用示例名；
   测试、示例、演示、虚构语境；公众人物与历史人物；代码标识符与拼音变量名。
B. 公司 / 机构名：未脱敏的具体企业、律师事务所、合作单位全称或可识别简称。
   放行：含「某」或甲方/乙方的虚构名；法院、检察院、仲裁委等公共机关；知名公开品牌与开源项目。
C. 地址：精确到街道门牌 / 楼栋楼层的地址。放行：只到省市区一级的地名。
D. 其他可直接识别特定个人或案件的信息：律师执业证号、银行卡号、车牌号、把具体当事人组合在一起的案件描述。
不要报告：电话号码、身份证号、统一社会信用代码、法院案号（另有规则检查）；代码、URL、版本号、日期、日志、UI 文案的功能名词。
只输出一个 JSON 数组，每项为 {"id": 编号整数, "kind": "姓名|机构|地址|其他", "evidence": "原文片段", "reason": "不超过 20 字"}；
没有隐私输出 []。不要输出任何其他文字。"""


# ---- git 读写 ----


def _run_git(args: list[str]) -> str:
    try:
        result = subprocess.run(args, capture_output=True, text=True)  # noqa: S603,S607
    except OSError:
        return ""
    if result.returncode != 0:
        return ""
    return result.stdout


def _parse_added_lines(diff_text: str) -> list[tuple[int, str]]:
    lines: list[tuple[int, str]] = []
    current_line = 0
    for line in diff_text.splitlines():
        if line.startswith("@@"):
            match = re.search(r"\+(\d+)", line)
            if match:
                current_line = int(match.group(1)) - 1
            continue
        if line.startswith("+") and not line.startswith("+++"):
            current_line += 1
            lines.append((current_line, line[1:]))
            continue
        if line.startswith("-"):
            continue
        current_line += 1
    return lines


def _changed_files(mode: str, base: str | None, head: str) -> list[str]:
    if mode == "staged":
        output = _run_git(["git", "diff", "--cached", "--name-only", "--diff-filter=ACMR"])
    elif base:
        output = _run_git(["git", "diff", "--name-only", "--diff-filter=ACMR", f"{base}..{head}"])
    else:
        return []
    return [line.strip() for line in output.splitlines() if line.strip()]


def _added_lines(filepath: str, mode: str, base: str | None, head: str) -> list[tuple[int, str]]:
    if mode == "all":
        try:
            content = Path(filepath).read_text(encoding="utf-8")
        except (OSError, UnicodeDecodeError):
            return []
        return [(i + 1, line) for i, line in enumerate(content.splitlines())]
    if mode == "staged":
        output = _run_git(["git", "diff", "--cached", "-U0", "--", filepath])
    elif base:
        output = _run_git(["git", "diff", f"{base}..{head}", "-U0", "--", filepath])
    else:
        return []
    return _parse_added_lines(output)


def _candidates(files: list[str], mode: str, base: str | None, head: str) -> list[str]:
    if files:
        # 传目录要展开成文件：否则会被当成一个不可读的路径，静默变成「没有新增行」
        expanded: list[str] = []
        for entry in files:
            path = Path(entry)
            if path.is_dir():
                expanded.extend(str(candidate) for candidate in sorted(path.rglob("*")) if candidate.is_file())
            else:
                expanded.append(entry)
        return expanded
    if mode == "all":
        # 审计要看得到「还没 add 的新文件」——那正是泄漏最容易藏的地方
        tracked = _run_git(["git", "ls-files"])
        untracked = _run_git(["git", "ls-files", "--others", "--exclude-standard"])
        return [line.strip() for line in (tracked + untracked).splitlines() if line.strip()]
    return _changed_files(mode, base, head)


def _skippable(path: str) -> bool:
    normalized = path.replace("\\", "/")
    if normalized.startswith("backend/devtools/security_guard.py"):
        return True  # 本文件自己就写着全部模式
    if any(normalized.startswith(prefix) for prefix in PRIVACY_SKIP_PREFIXES):
        return True
    if normalized.endswith(LOCK_SUFFIXES) or normalized.endswith(BINARY_SUFFIXES):
        return True
    return Path(normalized).name in PRIVACY_SKIP_BASENAMES


#: 运行日志一律不许入库：OCR/NER 文本、原文件名、路径都在里面。
#: .gitignore 只是第一道；`git add -f`、改名或轮转副本能绕过去，所以这里再拦一道。
_LOG_SUFFIX_PATTERN = re.compile(
    r"(?i)(?:\.log(?:[.-][^/]+)?|\.jsonl|\.ndjson)$"
)


def _is_log_file(path: str) -> bool:
    normalized = path.replace("\\", "/")
    name = Path(normalized).name.lower()
    if name in {"nohup.out", "console.out"}:
        return True
    if _LOG_SUFFIX_PATTERN.search(name):
        return True
    directory_parts = [part.lower() for part in Path(normalized).parts[:-1]]
    return "logs" in directory_parts or "log" in directory_parts


# ---- 校验位 ----


def _valid_cn_id_checksum(number: str) -> bool:
    """GB 11643 校验位：真证件号必然合法，编的假号基本过不了。"""
    if len(number) != 18 or not number[:17].isdigit():
        return False
    body, check = number[:17], number[17].upper()
    total = sum(int(c) * w for c, w in zip(body, CN_ID_BODY_WEIGHTS, strict=True))
    return CN_ID_CHECK_CHARS[total % 11] == check


def _valid_uscc_checksum(number: str) -> bool:
    """GB 32100 统一社会信用代码校验位（ISO 7064 MOD 31,3）。"""
    if len(number) != 18:
        return False
    upper = number.upper()
    try:
        values = [USCC_CHARSET.index(c) for c in upper[:17]]
    except ValueError:
        return False
    total = sum(v * w for v, w in zip(values, USCC_WEIGHTS, strict=True))
    return USCC_CHARSET[(31 - total % 31) % 31] == upper[17]


def _valid_bank_card_checksum(digits: str) -> bool:
    """Luhn（ISO/IEC 7812）：真卡号必然通过，随手编的基本过不了。"""
    numbers = [int(c) for c in digits if c.isdigit()]
    # 只认真实卡号长度：17/18 位是身份证与信用代码的地盘，混进来会互相误判
    if len(numbers) not in (15, 16, 19):
        return False
    total = 0
    for index, value in enumerate(reversed(numbers)):
        if index % 2 == 1:
            value *= 2
            if value > 9:
                value -= 9
        total += value
    return total % 10 == 0


def _only_public_emails(text: str) -> bool:
    """文本里的邮箱全都是公开发布域（example.*、alumni.nd.edu 等）→ 不算命中。"""
    emails = EMAIL_PATTERN.findall(text)
    if not emails:
        return False
    for email in emails:
        domain = email.rsplit("@", 1)[-1].lower()
        if not any(domain == allowed or domain.endswith("." + allowed) for allowed in ALLOWED_EMAIL_DOMAINS):
            return False
    return True


def _is_anonymized(name: str) -> bool:
    return bool(ANON_NAME_PATTERN.search(name)) or bool(PLACEHOLDER_PATTERN.search(name))


def _core_entity_name(text: str) -> str:
    """切掉粘在机构名前面的案名前缀。

    `张三诉深圳市某某五金制品有限公司借款合同纠纷` 里，贪婪匹配会把「张三诉…」吮进
    机构名主体；只要前缀里有个「张三」（示例名）就会把整条脱敏豁免掉——真机构名就这样溜过去。
    案名连接词之后才是机构名本体。
    """
    cut = max(text.rfind("诉"), text.rfind("与"))
    return text[cut + 1 :] if cut >= 0 else text


def _has_allowlist_marker(content: str) -> bool:
    lowered = content.lower()
    return any(marker in lowered for marker in ALLOWLIST_MARKERS)


# ---- 单行检测 ----


def _case_name_hit(content: str) -> str | None:
    """X诉Y… / X与Y…纠纷，两侧都不像脱敏名 → 疑似真实案名。"""
    for pattern, block_before, block_after in (
        (CASE_NAME_VS_PATTERN, CASE_NAME_VS_BLOCK_BEFORE, CASE_NAME_VS_BLOCK_AFTER),
        (CASE_NAME_WITH_PATTERN, CASE_NAME_WITH_BLOCK_BEFORE, ""),
    ):
        for match in pattern.finditer(content):
            left, right = match.group(1), match.group(2)
            if left and left[-1] in block_before:
                continue
            if block_after and right and right[0] in block_after:
                continue
            if _is_anonymized(left) or _is_anonymized(right):
                continue
            return f"疑似真实案名「{left}{'诉' if pattern is CASE_NAME_VS_PATTERN else '与'}{right}」，请改为「某某诉某某」"
    return None


def _privacy_hit(content: str) -> str | None:
    """单行隐私检测，返回给用户看的拒绝原因；None = 放行。"""
    for match in CN_ID_PATTERN.finditer(content):
        if PLACEHOLDER_PATTERN.search(match.group(0)):
            continue  # 010101XXXXXXXXXXXX 这类形状占位
        if _valid_cn_id_checksum(match.group(0)):
            return "检测到疑似真实身份证号（校验位合法），请脱敏或改成校验位不合法的假号"
    for match in CN_MOBILE_PATTERN.finditer(content):
        if match.group(1) in FAKE_PHONE_NUMBERS or PLACEHOLDER_PATTERN.search(content):
            break
        return "检测到疑似手机号，请脱敏（如 138****1234）；确属假数据在行尾加 privacy-allow"
    if CN_LANDLINE_PATTERN.search(content) and not PLACEHOLDER_PATTERN.search(content):
        return "检测到疑似座机号，请脱敏；确属假数据在行尾加 privacy-allow"
    for match in EMAIL_PATTERN.finditer(content):
        if PLACEHOLDER_PATTERN.search(content):
            break
        domain = match.group(0).rsplit("@", 1)[-1].lower()
        if any(domain == allowed or domain.endswith("." + allowed) for allowed in ALLOWED_EMAIL_DOMAINS):
            continue
        return "检测到疑似邮箱地址，请脱敏或改成 example.com 占位"
    for match in USCC_PATTERN.finditer(content):
        if PLACEHOLDER_PATTERN.search(match.group(0)):
            continue  # 91310000XXXXXXXXXX 这种占位串有 1/31 概率校验位恰好合法
        if _valid_uscc_checksum(match.group(0)):
            return "检测到疑似统一社会信用代码（校验位合法），请脱敏或改成校验位不合法的假号"
    for match in BANK_CARD_PATTERN.finditer(content):
        digits = re.sub(r"\D", "", match.group(0))
        if len(digits) not in (15, 16, 19):
            continue  # 17/18 位归身份证与信用代码规则管，校验口径不同
        if PLACEHOLDER_PATTERN.search(content):
            break
        if _valid_bank_card_checksum(digits):
            return "检测到疑似真实银行卡号（Luhn 校验合法），请脱敏或改成校验位不合法的假号"
    if COURT_CASE_NO_PATTERN.search(content):
        return "检测到疑似法院案号，请脱敏（如（20XX）某01民初某某号）"
    for match in DOC_REF_PATTERN.finditer(content):
        if _is_anonymized(match.group(0)):
            continue  # 某某律所某诉字（20XX）第号 已经是脱敏写法
        return "检测到疑似文书字轨/OA 文号，请脱敏（如某某律所某诉字（20XX）第号）"
    if INTERNAL_CASE_NO_PATTERN.search(content):
        return "检测到疑似内部案号/合同号，请脱敏"
    case_hit = _case_name_hit(content)
    if case_hit:
        return case_hit
    for match in COMPANY_PATTERN.finditer(content):
        body = match.group(1)
        if body.endswith(COMPANY_SUFFIX_ARTIFACT_TAILS):
            continue
        core = _core_entity_name(body)
        name = core + match.group(0)[len(body) :]
        if any(allowed in name for allowed in ALLOWED_ENTITY_NAMES):
            continue
        if not _is_anonymized(core):
            return f"疑似真实机构名「{name}」，请改成「某某科技有限公司」式虚构名"
    if ADDRESS_PATTERN.search(content) and not PLACEHOLDER_PATTERN.search(content):
        return "检测到疑似门牌级地址（省市区+道路+门牌），请脱敏"
    for match in HOME_PATH_PATTERN.finditer(content):
        user = match.group(1)
        if user.lower() in GENERIC_SYSTEM_USERS:
            continue
        return f"检测到本机绝对路径（含系统用户名「{user}」），请改成相对路径"
    return None


def check_sensitive(files: list[str], mode: str, base: str | None, head: str) -> list[str]:
    errors: list[str] = []
    for filepath in _candidates(files, mode, base, head):
        if _is_log_file(filepath):
            errors.append(f"{filepath}: 日志文件不允许入库（运行日志可能含当事人隐私），请删除并加入 .gitignore")
            continue
        if _skippable(filepath):
            continue
        normalized = filepath.replace("\\", "/")
        in_source = any(normalized.startswith(prefix) for prefix in SOURCE_DIR_PREFIXES)
        for lineno, content in _added_lines(filepath, mode, base, head):
            if _has_allowlist_marker(content):
                continue
            if in_source:
                if PRIVATE_KEY_PATTERN.search(content):
                    errors.append(f"{filepath}:{lineno}: 检测到私钥块，请移除")
                    continue
                if BEARER_PATTERN.search(content):
                    errors.append(f"{filepath}:{lineno}: 检测到 Bearer Token 字面量，请移除")
                    continue
                if KNOWN_KEY_PATTERN.search(content):
                    errors.append(f"{filepath}:{lineno}: 检测到疑似 API Key 字面量，请移到 .env / 密钥管理")
                    continue
                if SENSITIVE_LITERAL_ASSIGN_PATTERN.search(content) and not PLACEHOLDER_PATTERN.search(content):
                    errors.append(f"{filepath}:{lineno}: 检测到密码/Token 字面量赋值，请改成读环境变量")
                    continue
            hit = _privacy_hit(content)
            if hit:
                errors.append(f"{filepath}:{lineno}: {hit}")
    return errors


# ---- 大模型语义层 ----


def _load_dotenv() -> None:
    """把仓库根 ``.env`` 里的键塞进环境变量（不覆盖已导出的值）。"""
    env_path = Path(__file__).resolve().parents[2] / ".env"
    try:
        raw = env_path.read_text(encoding="utf-8")
    except OSError:
        return
    for line in raw.splitlines():
        line = line.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        key, value = line.split("=", 1)
        key = key.strip()
        if key and key not in os.environ:
            os.environ[key] = value.strip().strip("'\"")


def _llm_settings() -> dict[str, str] | None:
    """读大模型配置；缺关键项返回 None（=该项检查跳过）。"""
    _load_dotenv()
    if os.environ.get("PRIVACY_LLM", "").strip().lower() in {"off", "0", "false"}:
        return None
    base_url = os.environ.get("PRIVACY_LLM_BASE_URL", "").strip().rstrip("/")
    model = os.environ.get("PRIVACY_LLM_MODEL", "").strip()
    if not base_url or not model:
        return None
    # 多把 key 用逗号 / 空格分隔：网关每把 key 有并发上限，复审大改动用得上
    keys = [key for key in re.split(r"[,\s]+", os.environ.get("PRIVACY_LLM_API_KEY", "")) if key]
    return {"base_url": base_url, "model": model, "keys": keys or [""]}


def _collect_llm_lines(files: list[str], mode: str, base: str | None, head: str) -> list[tuple[str, int, str]]:
    """送审候选：含中文、未豁免的新增行（纯代码/URL/数字行不会有人名机构名，不送省 token）。"""
    out: list[tuple[str, int, str]] = []
    for filepath in _candidates(files, mode, base, head):
        if _is_log_file(filepath) or _skippable(filepath) or Path(filepath).name in LLM_PRIVACY_SKIP_BASENAMES:
            continue
        for lineno, content in _added_lines(filepath, mode, base, head):
            if _has_allowlist_marker(content) or not CJK_PATTERN.search(content):
                continue
            out.append((filepath, lineno, content.strip()[:LLM_PRIVACY_LINE_CHARS]))
    return out


def _parse_json_array(text: str) -> list[dict] | None:
    """宽松取模型输出里的 JSON 数组；被 max_tokens 截断时抢救出完整的对象。"""
    start, end = text.find("["), text.rfind("]")
    if start >= 0 and end > start:
        try:
            data = json.loads(text[start : end + 1])
        except json.JSONDecodeError:
            data = None
        if isinstance(data, list):
            return [item for item in data if isinstance(item, dict)]
    salvaged: list[dict] = []
    for match in re.finditer(r"\{[^{}]*\}", text):
        try:
            item = json.loads(match.group(0))
        except json.JSONDecodeError:
            continue
        if isinstance(item, dict):
            salvaged.append(item)
    return salvaged or None


def _call_llm(settings: dict[str, str], prompt: str) -> str:
    """一次 OpenAI 兼容 chat/completions 调用（stdlib urllib，不引依赖）。"""
    body = json.dumps(
        {
            "model": settings["model"],
            "messages": [
                {"role": "system", "content": LLM_PRIVACY_SYSTEM_PROMPT},
                {"role": "user", "content": prompt},
            ],
            "temperature": 0,
            "max_tokens": LLM_PRIVACY_MAX_TOKENS,
        }
    ).encode("utf-8")
    request = urllib.request.Request(  # noqa: S310
        f"{settings['base_url']}/chat/completions",
        data=body,
        headers={"Content-Type": "application/json"},
        method="POST",
    )
    if settings["keys"][0]:
        request.add_header("Authorization", f"Bearer {settings['keys'][0]}")
    # 429 退避重试：网关给每把 key 定的并发额度很小（kimi 实测 1-3），一次 6 并发
    # 就有近一半分片被限流；重试比降并发快得多，也不会让分片静默变成「未审」。
    for attempt in range(LLM_PRIVACY_RETRY_ATTEMPTS):
        try:
            with urllib.request.urlopen(request, timeout=LLM_PRIVACY_TIMEOUT_S) as response:  # noqa: S310
                payload = json.loads(response.read().decode("utf-8"))
            break
        except urllib.error.HTTPError as exc:
            if exc.code in (401, 403):
                raise RuntimeError(f"网关拒绝鉴权（HTTP {exc.code}）：PRIVACY_LLM_API_KEY 缺失或失效") from exc
            if exc.code == 429 and attempt < LLM_PRIVACY_RETRY_ATTEMPTS - 1:
                time.sleep(LLM_PRIVACY_RETRY_BACKOFF_S * (attempt + 1))
                continue
            if exc.code == 429:
                raise RuntimeError("网关持续限流（HTTP 429）：降 PRIVACY_LLM_CONCURRENCY 后重跑") from exc
            raise RuntimeError(f"网关返回 HTTP {exc.code}") from exc
    choices = payload.get("choices") or []
    if not choices:
        return ""
    return str((choices[0].get("message") or {}).get("content") or "")


def _review_chunk(settings: dict[str, str], chunk: list[tuple[str, int, str]]) -> tuple[list[dict], str | None]:
    prompt = "\n".join(f"{idx}|{content}" for idx, (_, _, content) in enumerate(chunk))
    try:
        text = _call_llm(settings, prompt)
    except (urllib.error.URLError, TimeoutError, OSError, RuntimeError, json.JSONDecodeError) as exc:
        return [], f"{exc.__class__.__name__}: {str(exc)[:160]}"
    findings: list[dict] = []
    for item in _parse_json_array(text) or []:
        idx = item.get("id")
        if not isinstance(idx, int) or not 0 <= idx < len(chunk):
            continue
        evidence = str(item.get("evidence", ""))[:60]
        reason = str(item.get("reason", ""))[:40]
        # 模型偶尔一边说「虚构应放行」一边照样输出条目，这里用确定性规则兜住
        if (evidence and _is_anonymized(evidence)) or LLM_REASON_PASS_PATTERN.search(reason):
            continue
        if evidence and _only_public_emails(evidence):
            continue  # LICENSE / README 里的商务联系邮箱是公开发布的信息，不是泄漏
        filepath, lineno, _ = chunk[idx]
        findings.append(
            {
                "file": filepath,
                "lineno": lineno,
                "kind": str(item.get("kind", "隐私"))[:8],
                "evidence": evidence,
                "reason": reason,
            }
        )
    return findings, None


def check_llm_privacy(files: list[str], mode: str, base: str | None, head: str) -> tuple[list[str], list[str]]:
    """返回 (拦截项, 提示)。模型不可达一律放行并提示——离线不能挡住提交。"""
    settings = _llm_settings()
    if settings is None:
        return [], [
            "llm-privacy: 未配置 PRIVACY_LLM_BASE_URL / PRIVACY_LLM_MODEL（或 PRIVACY_LLM=off），"
            "已跳过语义复审；正则闸门仍然生效。配置方法见 docs/PRIVACY_GUARD.md"
        ]
    candidates = _collect_llm_lines(files, mode, base, head)
    if not candidates:
        return [], ["llm-privacy: 没有需要复审的中文新增行"]

    max_lines = _env_int("PRIVACY_LLM_MAX_LINES", 400)
    truncated = len(candidates) > max_lines
    candidates = candidates[:max_lines]
    total_chars = 0
    for cut, (_, _, content) in enumerate(candidates):
        total_chars += len(content)
        if total_chars > LLM_PRIVACY_MAX_CHARS:
            candidates, truncated = candidates[:cut], True
            break

    chunks = [candidates[i : i + LLM_PRIVACY_CHUNK_LINES] for i in range(0, len(candidates), LLM_PRIVACY_CHUNK_LINES)]
    workers = max(1, min(len(chunks), LLM_PRIVACY_CONCURRENCY))
    notices = [f"llm-privacy: 复审 {len(candidates)} 行，{len(chunks)} 片 × {workers} 并发（模型 {settings['model']}）"]
    if truncated:
        notices.append(f"llm-privacy: ⚠️ 超出单次上限，只审了前 {max_lines} 行 / {LLM_PRIVACY_MAX_CHARS} 字符，其余未审")
    errors: list[str] = []
    with ThreadPoolExecutor(max_workers=workers) as pool:
        results = list(pool.map(lambda chunk: _review_chunk(settings, chunk), chunks))
    for index, (findings, error) in enumerate(results, start=1):
        if error:
            notices.append(
                f"llm-privacy: ⚠️ 第 {index}/{len(chunks)} 片未审（{error}）——这几行没有语义复审覆盖，必要时重跑本钩子"
            )
            continue
        for item in findings:
            errors.append(
                f"{item['file']}:{item['lineno']}: 疑似真实{item['kind']}「{item['evidence']}」"
                f"（{item['reason']}），请脱敏或加 privacy-allow"
            )
    return errors, notices


# ---- CLI ----


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="提交前敏感信息闸门（正则 + 大模型语义）")
    parser.add_argument("--check", choices=("sensitive", "llm-privacy"), default="sensitive")
    parser.add_argument("--mode", choices=("staged", "range", "all"), default="staged")
    parser.add_argument("--base", help="range 模式的基点（如 origin/main）")
    parser.add_argument("--head", default="HEAD", help="range 模式的终点，默认 HEAD")
    parser.add_argument("--strict", action="store_true", help="--mode all 时也把存量命中当失败")
    parser.add_argument("files", nargs="*", help="只检查这些文件（默认按 mode 取候选）")
    args = parser.parse_args(argv)

    if args.mode == "range" and not args.base:
        parser.error("--mode range 需要 --base")

    if args.check == "sensitive":
        errors = check_sensitive(args.files, args.mode, args.base, args.head)
        name = "敏感信息（正则）"
    else:
        errors, notices = check_llm_privacy(args.files, args.mode, args.base, args.head)
        for notice in notices:
            print(notice)
        name = "敏感信息（大模型语义）"

    # 全量审计是「看一眼存量」，存量不该把任何人的提交锁死（棘轮只拦新增行），
    # 所以 --mode all 默认只报警，要真的拿它当门禁就加 --strict
    if args.mode == "all" and not args.strict:
        if errors:
            print(f"⚠️ {name}存量命中 {len(errors)} 处（不阻塞，加 --strict 才失败）：\n")
            for error in errors:
                print(f"  {error}")
            print("\n存量只作审计参考；提交时只检查本次新增的行。")
            return 0
        print(f"✅ {name}全量扫描通过")
        return 0

    if errors:
        print(f"\n❌ {name}检查未通过，共 {len(errors)} 处：\n")
        for error in errors:
            print(f"  {error}")
        print(
            "\n处理方式：脱敏 / 改成明显假数据（校验位不合法的号码、某某公司）；"
            "确属刻意构造的假数据，在行尾加 privacy-allow 注释。\n"
        )
        return 1
    print(f"✅ {name}检查通过")
    return 0


if __name__ == "__main__":
    sys.exit(main())
