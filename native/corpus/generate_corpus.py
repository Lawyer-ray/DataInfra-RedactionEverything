#!/usr/bin/env python3
# Copyright 2026 DataInfra-RedactionEverything Contributors
"""Generate deterministic synthetic corpus for native-vs-oracle parity & benchmarks.

Dev-only helper (not part of the native runtime). Uses the Python oracle venv
because PyMuPDF/Pillow are already installed there.

Outputs (all inside native/corpus/):
  scanned_10p.pdf       10-page 1240x1753 scanned PDF (JPEG pages, no text layer)
  scanned_10p_pages/pXX.png  rendered pages for OCR spikes
  text_contract.txt     text contract from e2e/corpus/legal/contract_01.txt
  text_contract.docx    DOCX conversion of the same contract
  image_contract.png    single-page image with PII + red seal + signature
  image_contract.jpg    JPEG variant
  corpus_manifest.json  expected sensitive strings per artifact (identity list)
"""
from __future__ import annotations

import io
import json
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont
import fitz  # PyMuPDF (oracle venv only)

HERE = Path(__file__).resolve().parent
W, H = 1240, 1753

CJK_FONT_CANDIDATES = [
    "/System/Library/Fonts/Hiragino Sans GB.ttc",
    "/System/Library/Fonts/STHeiti Medium.ttc",
    "/System/Library/Fonts/Supplemental/Songti.ttc",
    "/Library/Fonts/Arial Unicode.ttf",
]


def _font(size: int) -> ImageFont.FreeTypeFont:
    for path in CJK_FONT_CANDIDATES:
        if Path(path).exists():
            try:
                return ImageFont.truetype(path, size=size)
            except Exception:
                continue
    return ImageFont.load_default()


def _id_checksum(first17: str) -> str:
    weights = [7, 9, 10, 5, 8, 4, 2, 1, 6, 3, 7, 9, 10, 5, 8, 4, 2]
    check = "10X98765432"
    return check[sum(int(a) * int(b) for a, b in zip(first17, weights)) % 11]


def _make_id(first17: str) -> str:
    return first17 + _id_checksum(first17)


def _make_luhn(prefix15: str) -> str:
    """Return prefix + 1 check digit that passes Luhn (19-digit UnionPay style)."""
    for d in "0123456789":
        candidate = prefix15 + d
        total = 0
        for i, ch in enumerate(reversed(candidate)):
            v = int(ch)
            if i % 2 == 1:
                v *= 2
                if v > 9:
                    v -= 9
            total += v
        if total % 10 == 0:
            return candidate
    raise AssertionError("unreachable")


# Deterministic PII per page: (person, phone, id_card, bank_card, email, address, company)
# ID cards and bank cards are checksum/Luhn-valid so the native rule engine hits them.
PAGES = [
    ("张建国", "13811112222", _make_id("31010119880312456"), _make_luhn("622202100111222333"),
     "wanglina@shulian.com", "北京市海淀区中关村大街27号3层301室", "北京数联智能科技有限公司"),
    ("王丽娜", "13922223333", _make_id("11010519651208789"), _make_luhn("621700001001234333"),
     "lina.wang@example.com", "上海市浦东新区世纪大道100号5层", "上海云图信息技术有限公司"),
    ("李文博", "13733334444", _make_id("44010619921008345"), _make_luhn("622848040256489333"),
     "liwenbo@example.org", "广东省广州市天河区体育西路50号", "广州启明数据服务有限公司"),
    ("陈晓东", "13644445555", _make_id("32010219850715432"), _make_luhn("622208120200012333"),
     "chen.xd@example.net", "江苏省南京市鼓楼区中山北路12号", "南京星河软件有限公司"),
    ("赵德柱", "13555556666", _make_id("33010619770820987"), _make_luhn("621483015711223333"),
     "zhao.dz@example.com", "浙江省杭州市西湖区文三路88号", "杭州远航网络科技有限公司"),
    ("孙美玲", "13466667777", _make_id("51010719950311234"), _make_luhn("622202440201234333"),
     "sunml@example.com", "四川省成都市武侯区人民南路四段20号", "成都锦程咨询有限公司"),
    ("周海燕", "13377778888", _make_id("42010619881125678"), _make_luhn("622588012345678333"),
     "zhouhy@example.org", "湖北省武汉市武昌区中南路9号", "武汉长江信息技术有限公司"),
    ("吴志强", "13288889999", _make_id("37010219820314765"), _make_luhn("621226161100234333"),
     "wuzq@example.net", "山东省济南市历下区经十路150号", "济南泉城数据有限公司"),
    ("郑小芳", "13199990000", _make_id("61010419911006234"), _make_luhn("622700293004123333"),
     "zhengxf@example.com", "陕西省西安市碑林区南大街30号", "西安古都智能有限公司"),
    ("冯国华", "13000001111", _make_id("43010419790718123"), _make_luhn("621799551001234333"),
     "fengh@example.org", "湖南省长沙市岳麓区麓山南路66号", "长沙湘江科技有限公司"),
]

BODY = [
    ("技术服务合同", 70, 100),
    ("甲方：{company}", 40, 210),
    ("法定代表人：{person}", 40, 270),
    ("联系电话：{phone}", 40, 330),
    ("电子邮箱：{email}", 40, 390),
    ("身份证号：{id_card}", 40, 450),
    ("通讯地址：{address}", 40, 510),
    ("银行账号：{bank_card}", 40, 570),
    ("统一社会信用代码：91310115MA1H7X8K2P", 40, 630),
    ("合同编号：HT-2026-{code}", 40, 690),
    ("一、服务内容", 44, 800),
    ("乙方为甲方提供数据平台运维服务，", 36, 870),
    ("服务期自2026年1月15日起至2026年12月31日止。", 36, 930),
    ("合同总价人民币叁拾万元整。", 36, 990),
    ("二、费用与支付", 44, 1090),
    ("甲方应付款至乙方指定账户，", 36, 1160),
    ("开户行：中国工商银行上海分行营业部。", 36, 1220),
    ("三、争议解决", 44, 1320),
    ("因本合同引起的争议，由双方协商解决；", 36, 1390),
    ("协商不成的，提交合同签订地人民法院诉讼解决。", 36, 1450),
    ("甲方（盖章）：                乙方（盖章）：", 36, 1550),
    ("签订日期：2026年1月10日", 36, 1620),
]


def _draw_seal(draw: ImageDraw.ImageDraw, cx: int, cy: int, radius: int, text: str) -> None:
    red = (200, 30, 30)
    draw.ellipse([cx - radius, cy - radius, cx + radius, cy + radius], outline=red, width=7)
    f = _font(34)
    # inner text lines
    lines = [text[:7], text[7:]]
    y = cy - 42
    for line in lines:
        bbox = draw.textbbox((0, 0), line, font=f)
        w = bbox[2] - bbox[0]
        draw.text((cx - w / 2, y), line, font=f, fill=red)
        y += 46


def _draw_signature(draw: ImageDraw.ImageDraw, x: int, y: int) -> None:
    # Simple squiggly "handwritten" stroke
    pts = [(x, y), (x + 40, y - 26), (x + 70, y + 6), (x + 120, y - 18),
           (x + 150, y + 10), (x + 200, y - 8), (x + 230, y + 14)]
    draw.line(pts, fill=(20, 20, 60), width=6, joint="curve")


def _page_image(idx: int) -> Image.Image:
    person, phone, id_card, bank_card, email, address, company = PAGES[idx]
    img = Image.new("RGB", (W, H), color=(252, 250, 246))
    draw = ImageDraw.Draw(img)
    code = f"{idx + 1:03d}"
    for line, size, y in BODY:
        text = line.format(person=person, phone=phone, id_card=id_card,
                           bank_card=bank_card, email=email, address=address,
                           company=company, code=code)
        draw.text((90, y), text, font=_font(size), fill=(18, 18, 18))
    # seal bottom-right + signature bottom-left
    _draw_seal(draw, 900, 1500, 105, company)
    _draw_signature(draw, 120, 1590)
    # page footer
    draw.text((90, 1700), f"第 {idx + 1} 页 / 共 10 页", font=_font(28), fill=(90, 90, 90))
    return img


def build_scanned_pdf() -> None:
    pages_dir = HERE / "scanned_10p_pages"
    pages_dir.mkdir(exist_ok=True)
    pdf = fitz.open()
    for idx in range(10):
        img = _page_image(idx)
        img.save(pages_dir / f"p{idx + 1:02d}.png")
        buf = io.BytesIO()
        img.save(buf, format="JPEG", quality=92)
        page = pdf.new_page(width=595, height=842)
        page.insert_image(fitz.Rect(0, 0, 595, 842), stream=buf.getvalue())
    pdf.save(str(HERE / "scanned_10p.pdf"), deflate=True)
    pdf.close()


def build_image() -> None:
    img = _page_image(0)
    img.save(HERE / "image_contract.png")
    img.save(HERE / "image_contract.jpg", quality=92)


def build_text_files() -> None:
    src = HERE.parent.parent / "e2e" / "corpus" / "legal" / "contract_01.txt"
    text = src.read_text(encoding="utf-8")
    (HERE / "text_contract.txt").write_text(text, encoding="utf-8")
    try:
        from docx import Document

        doc = Document()
        for line in text.splitlines():
            doc.add_paragraph(line)
        doc.save(str(HERE / "text_contract.docx"))
    except Exception as exc:  # pragma: no cover - dev helper
        print("docx generation skipped:", exc)


def build_manifest() -> None:
    identity = []
    for idx, (person, phone, id_card, bank_card, email, address, company) in enumerate(PAGES):
        identity.append({
            "page": idx + 1,
            "PERSON": [person],
            "PHONE": [phone],
            "ID_CARD": [id_card],
            "BANK_CARD": [bank_card],
            "EMAIL": [email],
            "ADDRESS": [address],
            "INSTITUTION_NAME": [company],
        })
    text_src = HERE.parent.parent / "e2e" / "corpus" / "legal" / "expected.json"
    legal_expected = json.loads(text_src.read_text(encoding="utf-8")) if text_src.exists() else {}
    legal_01 = legal_expected.get("contract_01.txt", {})
    manifest = {
        "scanned_10p.pdf": {"page_size": [W, H], "pages": 10, "identity": identity},
        "image_contract.png": {"page_size": [W, H], "pages": 1, "identity": identity[:1]},
        "text_contract.txt": {
            "identity": [{
                "PERSON": ["张建国", "王丽娜", "李文博", "陈晓东"],
                "PHONE": ["13811112222", "13922223333"],
                "ID_CARD": ["310101198803124567"],
                "BANK_CARD": ["6222021001112223334"],
                "EMAIL": ["wanglina@shulian.com"],
                "ADDRESS": ["北京市海淀区中关村大街27号3层301室"],
                "INSTITUTION_NAME": ["北京数联智能科技有限公司", "上海云图信息技术有限公司"],
            }]
        },
        "note": "scanned_10p ID cards and bank cards are checksum/Luhn valid; text_contract.txt is copied verbatim from e2e/corpus/legal/contract_01.txt",
    }
    (HERE / "corpus_manifest.json").write_text(
        json.dumps(manifest, ensure_ascii=False, indent=2), encoding="utf-8"
    )


def main() -> None:
    build_scanned_pdf()
    build_image()
    build_text_files()
    build_manifest()
    print("corpus written to", HERE)


if __name__ == "__main__":
    main()
