"""低显存加载: LocateAnything-3B 在 GTX 1070 Ti 8GB (Pascal sm_61) 上放不下 fp16 权重.

纯函数测试 env 开关 / Pascal bf16 回退 / 4bit 设备校验, 不需要 torch 或 transformers.
"""
from scripts.locate_anything_eval import (
    build_quantization_kwargs,
    resolve_effective_dtype_name,
    validate_4bit_device,
)


def test_quantization_off_by_default():
    assert build_quantization_kwargs({}) is None


def test_quantization_off_when_flag_falsey():
    for value in ("0", "false", "no", "off", ""):
        assert build_quantization_kwargs({"LOCATE_ANYTHING_LOAD_IN_4BIT": value}) is None


def test_quantization_on_for_truthy_flags():
    for value in ("1", "true", "yes", "TRUE", " 1 "):
        kwargs = build_quantization_kwargs({"LOCATE_ANYTHING_LOAD_IN_4BIT": value})
        assert kwargs == {"quant_type": "nf4", "double_quant": True}


def test_quantization_quant_type_override():
    kwargs = build_quantization_kwargs(
        {
            "LOCATE_ANYTHING_LOAD_IN_4BIT": "1",
            "LOCATE_ANYTHING_4BIT_QUANT_TYPE": "FP4",
        }
    )
    assert kwargs == {"quant_type": "fp4", "double_quant": True}


def test_quantization_double_quant_override():
    kwargs = build_quantization_kwargs(
        {
            "LOCATE_ANYTHING_LOAD_IN_4BIT": "true",
            "LOCATE_ANYTHING_4BIT_DOUBLE_QUANT": "0",
        }
    )
    assert kwargs == {"quant_type": "nf4", "double_quant": False}


def test_pascal_bf16_falls_back_to_float16_with_warning():
    dtype, warning = resolve_effective_dtype_name("cuda", "bfloat16", 6, False)
    assert dtype == "float16"
    assert warning is not None
    assert "bfloat16" in warning and "float16" in warning


def test_ampere_keeps_bfloat16():
    dtype, warning = resolve_effective_dtype_name("cuda", "bfloat16", 8, False)
    assert dtype == "bfloat16"
    assert warning is None


def test_allow_bf16_override_keeps_bfloat16_on_pascal():
    dtype, warning = resolve_effective_dtype_name("cuda", "bfloat16", 6, True)
    assert dtype == "bfloat16"
    assert warning is None


def test_non_bfloat16_dtype_untouched_on_pascal():
    dtype, warning = resolve_effective_dtype_name("cuda", "float16", 6, False)
    assert dtype == "float16"
    assert warning is None


def test_unknown_capability_keeps_requested_dtype():
    dtype, warning = resolve_effective_dtype_name("cuda", "bfloat16", None, False)
    assert dtype == "bfloat16"
    assert warning is None


def test_cpu_device_never_falls_back():
    dtype, warning = resolve_effective_dtype_name("cpu", "bfloat16", 6, False)
    assert dtype == "bfloat16"
    assert warning is None


def test_validate_4bit_device_accepts_cuda():
    assert validate_4bit_device("cuda", True) is None


def test_validate_4bit_device_rejects_non_cuda():
    error = validate_4bit_device("cpu", True)
    assert error is not None
    assert "cuda" in error.lower()


def test_validate_4bit_device_rejects_missing_cuda():
    error = validate_4bit_device("cuda", False)
    assert error is not None
    assert "cuda" in error.lower()


def test_adaptive_image_sides_default_behavior(monkeypatch):
    from scripts import locate_anything_server as server

    monkeypatch.setattr(server, "ADAPTIVE_SIDE_FLOOR", 640)
    monkeypatch.setattr(server, "DEFAULT_MIN_SIDE", 1280)
    monkeypatch.setattr(server, "ADAPTIVE_SIDE_LADDER", [2048, 1920, 1792, 1600, 1536, 1280, 1024])
    assert server._adaptive_image_sides(1408) == [1408, 1280]


def test_adaptive_image_sides_pascal_profile_downscales_below_640(monkeypatch):
    from scripts import locate_anything_server as server

    monkeypatch.setattr(server, "ADAPTIVE_SIDE_FLOOR", 384)
    monkeypatch.setattr(server, "DEFAULT_MIN_SIDE", 384)
    monkeypatch.setattr(
        server,
        "ADAPTIVE_SIDE_LADDER",
        [2048, 1920, 1792, 1600, 1536, 1280, 1024, 896, 768, 576, 512, 448, 384],
    )
    assert server._adaptive_image_sides(640) == [640, 576, 512, 448, 384]
