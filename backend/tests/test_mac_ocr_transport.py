"""Mac OCR transport parity, capability negotiation and cancellation."""

from __future__ import annotations

import asyncio
import base64
import json
import threading
from concurrent.futures import ThreadPoolExecutor

import httpx
import pytest
from fastapi.testclient import TestClient

from app.services.ocr_service import OCRService, OCRServiceError
from scripts import mac_ocr_server as server

IMAGE = b"synthetic-encoded-page"
HEADERS = {"Content-Type": "application/octet-stream"}


def test_binary_and_legacy_ocr_share_validation_and_characters(monkeypatch):
    def recognize(data):
        assert data == IMAGE
        return [server.OCRBox(text="甲", x=0, y=0, width=1, height=1, chars=[{"c": "甲", "x": 0}])]

    monkeypatch.setattr(server, "_ready", True)
    monkeypatch.setattr(server, "_extract_vision_boxes", recognize)
    client = TestClient(server.app)
    assert client.get("/health").json()["structure_binary"] is True
    payload = {"image": "data:image/png;base64," + base64.b64encode(IMAGE).decode()}
    binary = client.post("/structure/raw", content=IMAGE, headers=HEADERS)
    legacy = client.post("/structure", json=payload)
    assert binary.status_code == legacy.status_code == 200
    assert legacy.json()["boxes"] == binary.json()["boxes"]
    assert client.post("/char", json=payload).json()["chars"] == legacy.json()["boxes"][0]["chars"]
    assert client.post("/structure/raw", content=b"bad", headers=HEADERS).status_code == 400
    assert client.post("/structure", json={"image": "!"}).status_code == 400
    monkeypatch.setattr(server, "_ready", False)
    assert client.post("/structure/raw", content=IMAGE, headers=HEADERS).status_code == 503


@pytest.mark.parametrize("capability,status", [(False, 200), (True, 200), (True, 404), (True, 503)])
def test_binary_negotiation_and_legacy_fallback(monkeypatch, capability, status):
    requests = []

    def dispatch(request):
        if request.url.path == "/health":
            return httpx.Response(200, json={"ready": True, "structure_binary": capability})
        requests.append(request.url.path)
        if request.url.path == "/structure/raw":
            assert request.content == IMAGE
            assert request.headers["content-type"] == "application/octet-stream"
            return httpx.Response(status, json={"boxes": []})
        assert request.url.path == "/structure"
        assert base64.b64decode(json.loads(request.content)["image"]) == IMAGE
        return httpx.Response(200, json={"boxes": []})

    monkeypatch.setattr(OCRService, "base_url", "http://testserver")
    service = OCRService()
    with httpx.Client(transport=httpx.MockTransport(dispatch)) as client:
        monkeypatch.setattr(service, "_ocr_client", client)
        monkeypatch.setattr(service, "_health_client", client)
        assert service.is_available()
        if status == 503:
            with pytest.raises(OCRServiceError) as exc:
                service.extract_structure_boxes(IMAGE)
            assert exc.value.transient
            assert requests == ["/structure/raw"]
            return
        service.extract_structure_boxes(IMAGE)
        if not capability:
            assert requests == ["/structure"]
        elif status == 404:
            service.extract_structure_boxes(IMAGE)
            assert requests == ["/structure/raw", "/structure", "/structure"]
        else:
            assert requests == ["/structure/raw"]
            monkeypatch.setattr(OCRService, "base_url", "http://new-server")
            service.extract_structure_boxes(IMAGE)
            assert requests[-1] == "/structure"


def test_cancelled_request_does_not_free_a_running_vision_slot(monkeypatch):
    started = threading.Event()
    release = threading.Event()
    second_started = threading.Event()

    def recognize(data):
        if data == IMAGE:
            started.set()
            assert release.wait(5)
        else:
            second_started.set()
        return []

    async def run():
        task = asyncio.create_task(server.structure_raw(IMAGE))
        assert await asyncio.to_thread(started.wait, 2)
        task.cancel()
        with pytest.raises(asyncio.CancelledError):
            await task
        second = asyncio.create_task(server.structure_raw(IMAGE + b"2"))
        try:
            assert not await asyncio.to_thread(second_started.wait, 0.1)
        finally:
            release.set()
        await second
        assert second_started.is_set()

    monkeypatch.setattr(server, "_ready", True)
    monkeypatch.setattr(server, "_extract_vision_boxes", recognize)
    with ThreadPoolExecutor(max_workers=1) as pool:
        monkeypatch.setattr(server, "_inference", pool)
        asyncio.run(run())
