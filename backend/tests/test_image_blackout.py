"""Blackout (涂黑) image redaction method."""
from PIL import Image

from app.models.entity_schemas import BoundingBox
from app.models.redaction_schemas import RedactionConfig
from app.services.redaction.image_redactor import (
    prepare_image_redaction,
    resolve_image_redaction_options,
)
from app.services.vision_service import VisionService


def _box(x=0.1, y=0.1, width=0.2, height=0.1):
    return BoundingBox(id="b1", x=x, y=y, width=width, height=height, type="text", selected=True)


def test_blackout_option_is_valid_and_fills_pure_black():
    config = RedactionConfig(image_redaction_method="blackout", image_fill_color="#ffffff")
    method, _, _ = resolve_image_redaction_options(config)
    assert method == "blackout"

    img = Image.new("RGB", (6, 6), "white")
    VisionService.__new__(VisionService)._apply_region_effect(
        img, 0, 0, 6, 6, "blackout", 75, "#ffffff"
    )
    assert img.getpixel((0, 0)) == (0, 0, 0)
    assert img.getpixel((5, 5)) == (0, 0, 0)


def test_blackout_survives_normal_and_oversized_boxes():
    _, method, _, _ = prepare_image_redaction(
        [_box()], {"image_redaction_method": "blackout"}
    )
    assert method == "blackout"

    # 投标模式会生成整页级黑块，超大面积也不降级为马赛克
    oversized = _box(x=0.0, y=0.0, width=1.0, height=0.6)
    _, method, _, _ = prepare_image_redaction(
        [oversized], {"image_redaction_method": "blackout"}
    )
    assert method == "blackout"
