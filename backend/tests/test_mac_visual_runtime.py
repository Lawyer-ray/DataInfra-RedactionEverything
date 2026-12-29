"""Mac visual sidecar regression tests without network or trained weights."""

from __future__ import annotations

import asyncio
import threading
from collections import Counter
from contextlib import nullcontext
from types import SimpleNamespace

import pytest
from PIL import Image

from scripts import mac_visual_server as mv


@pytest.fixture
def visual(monkeypatch: pytest.MonkeyPatch) -> mv.MacVisualService:
    service = mv.MacVisualService()
    service.model = SimpleNamespace(predict=lambda **kwargs: [])
    service.ready = True
    monkeypatch.setattr(service, "_set_classes_cached", lambda prompts: None)
    return service


@pytest.mark.parametrize(
    ("angle", "expected"),
    [(0, (0.1, 0.2, 0.3, 0.4)), (90, (0.4, 0.1, 0.4, 0.3)),
     (180, (0.6, 0.4, 0.3, 0.4)), (270, (0.2, 0.6, 0.4, 0.3))],
)
def test_detect_maps_boxes_back_to_original_page(visual, monkeypatch, angle, expected):
    visual.orientation_classifier = SimpleNamespace(ready=True, predict_rotation=lambda image: (angle, 0.93))
    raw = {"x": 0.1, "y": 0.2, "width": 0.3, "height": 0.4, "confidence": 0.91}
    monkeypatch.setattr(mv, "_detect_faces_vision", lambda frame: [raw])
    image = Image.new("RGB", (850, 600), "white")
    (box,) = visual._detect_sync(image, [("face", "人脸")], 0.25, 512)
    assert tuple(box[key] for key in ("x", "y", "width", "height")) == pytest.approx(expected)
    assert box["category"] == "face" and box["confidence"] == 0.91
    assert "category" not in raw


def test_shared_bridge_is_lazy_local_and_keeps_requests_independent(visual, monkeypatch):
    calls = Counter()

    def bridge(image, quartz):
        calls["bridge"] += 1
        return object()

    def perform(requests, error):
        calls["detector"] += 1
        return calls["detector"] != 1, None

    handler = SimpleNamespace(performRequests_error_=perform)
    vision = SimpleNamespace(
        VNImageRequestHandler=SimpleNamespace(
            alloc=lambda: SimpleNamespace(initWithCGImage_options_=lambda cg, options: handler)
        ),
        VNDetectFaceRectanglesRequest=SimpleNamespace(alloc=lambda: SimpleNamespace(init=lambda: None)),
        VNDetectBarcodesRequest=SimpleNamespace(
            alloc=lambda: SimpleNamespace(init=lambda: SimpleNamespace(results=lambda: []))
        ),
    )
    monkeypatch.setattr(mv, "_get_vision_frameworks", lambda: (SimpleNamespace(autorelease_pool=nullcontext), None, vision))
    monkeypatch.setattr(mv, "_pil_to_cgimage", bridge)
    monkeypatch.setattr(mv, "MAC_VISION_FACE_ENABLED", True)
    monkeypatch.setattr(mv, "MAC_VISION_BARCODE_ENABLED", True)
    image = Image.new("RGB", (70, 120), "white")
    visual._detect_sync(image, [("signature", "签字")], 0.25, 1280)
    assert not calls
    for _ in range(2):
        visual._detect_sync(image, [("face", "人脸"), ("barcode", "条形码")], 0.25, 1280)
    assert calls == {"bridge": 2, "detector": 4}


def test_opencv_aliases_run_once_and_layout_failure_retains_interior_seal(visual, monkeypatch):
    calls = Counter()

    def fail_layout(image):
        raise RuntimeError("layout inference failed")

    def detect(name):
        calls[name] += 1
        return [{"x": 0.35, "y": 0.25, "width": 0.15, "height": 0.15, "confidence": 0.85}]

    visual.layout_detector = SimpleNamespace(ready=True, detect_seals=fail_layout)
    monkeypatch.setattr(mv, "_detect_red_seals", lambda bgr: detect("seal"))
    monkeypatch.setattr(mv, "_detect_qr_codes", lambda bgr: detect("qr"))
    targets = [("seal_a", "公章"), ("seal_b", "印章"), ("code_a", "qr code"), ("code_b", "二维码")]
    boxes = visual._detect_sync(Image.new("RGB", (250, 250)), targets, 0.25, 1280, {"barcode_vision": False})
    assert calls == {"seal": 1, "qr": 1}
    assert {b["category"] for b in boxes} == {label for label, _ in targets}


def test_prompt_cache_evicts_least_recently_used_without_duplicate_uploads(monkeypatch):
    monkeypatch.setattr(mv, "MAX_PROMPT_SETS", 2)
    calls = Counter()

    class Features:
        def detach(self):
            return self

        def cpu(self):
            return self

        def to(self, **kwargs):
            calls["upload"] += 1
            return self

    def encode(prompts, **kwargs):
        calls[prompts[0]] += 1
        return Features()

    model = SimpleNamespace(
        model=[SimpleNamespace(nc=0)],
        parameters=lambda: iter([SimpleNamespace(device="mps", dtype="float16")]),
        get_text_pe=encode,
    )
    service = mv.MacVisualService()
    service.model = SimpleNamespace(model=model, predictor=SimpleNamespace(model=SimpleNamespace(model=model)))
    for name in ["a", "b", "a", "c", "c"]:
        service._set_classes_cached([name])
    assert list(service._txt_feats_cache) == [("a",), ("c",)]
    assert calls == {"a": 1, "b": 1, "c": 1, "upload": 4}
    assert model.names == {0: "c"}


def test_cancelled_request_cannot_overlap_next_model_prediction(visual, monkeypatch):
    started = threading.Event()
    released = threading.Event()
    second = threading.Event()
    decoded = threading.Event()

    def decode(value):
        if value == "second":
            decoded.set()
        return value

    def predict(value, *args):
        if value == "first":
            started.set()
            assert released.wait(5)
        else:
            second.set()
        return []

    monkeypatch.setattr(mv, "_decode_b64_image", decode)
    monkeypatch.setattr(visual, "_detect_sync", predict)

    async def run():
        args = ([("face", "人脸")], 0.25, 1280, None)
        first = asyncio.create_task(visual.detect_page("first", *args))
        assert await asyncio.to_thread(started.wait, 5)
        try:
            first.cancel()
            with pytest.raises(asyncio.CancelledError):
                await first
            following = asyncio.create_task(visual.detect_page("second", *args))
            assert await asyncio.to_thread(decoded.wait, 5)
            assert not await asyncio.to_thread(second.wait, 0.1)
        finally:
            released.set()
        await asyncio.wait_for(following, timeout=5)
        assert second.is_set()

    asyncio.run(run())


def test_startup_reports_failed_vision_and_unintended_cpu_fallback(visual, monkeypatch):
    visual.ready = False
    monkeypatch.setattr(mv, "service", visual)
    monkeypatch.setattr(mv, "_get_vision_frameworks", lambda: (None, None, object()))
    monkeypatch.setattr(mv, "MAC_VISION_FACE_ENABLED", True)

    def load():
        visual._warmup_apple_vision()
        visual.ready = True
        visual.device = "cpu"
        visual.requested_device = "mps"

    monkeypatch.setattr(visual, "load", load)

    async def check():
        async with mv.app.router.lifespan_context(mv.app):
            health = await mv.health()
            assert health["ready"] is True
            assert health["apple_vision_ready"] is False
            assert health["cpu_fallback_risk"] is True
            visual.requested_device = "cpu"
            assert (await mv.health())["cpu_fallback_risk"] is False

    asyncio.run(check())
