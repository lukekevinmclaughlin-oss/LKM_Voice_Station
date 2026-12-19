"""Tests for multi-provider API connections, local-engine routing, and safe custom request policies."""

from __future__ import annotations

import json
import pytest

from voice_station.config import Config
from voice_station.providers import get_provider
from voice_station.providers.openai_compatible import OpenAICompatibleProvider
from voice_station.safety.egress import is_local


def test_new_openai_compatible_vendors_build_with_env_keys(monkeypatch: pytest.MonkeyPatch) -> None:
    cases = [
        ("groq:llama-3.2-11b-vision-preview", "GROQ_API_KEY", "gsk_test_key"),
        ("mistral:pixtral-12b-2409", "MISTRAL_API_KEY", "mistral_test_key"),
        ("xai:grok-2-vision-1212", "XAI_API_KEY", "xai_test_key"),
        ("together:Qwen/Qwen2.5-VL-72B-Instruct", "TOGETHER_API_KEY", "tog_test_key"),
        ("openai-chat:gpt-4o-mini", "OPENAI_API_KEY", "sk_test_key"),
        ("local-engine:Qwen2.5-VL-7B", "LOCAL_ENGINE_API_KEY", "ephemeral_local_token"),
    ]
    cfg = Config()
    for spec, env_var, val in cases:
        monkeypatch.setenv(env_var, val)
        if spec.startswith("local-engine:"):
            monkeypatch.setenv("VOICE_STATION_LOCAL_ENGINE_BASE_URL", "http://127.0.0.1:54321/v1")
        p = get_provider(spec, cfg)
        assert isinstance(p, OpenAICompatibleProvider)
        if spec.startswith("local-engine:"):
            assert p.base_url == "http://127.0.0.1:54321/v1"


def test_safe_extra_headers_blocks_secret_and_routing_headers(monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setenv(
        "VOICE_STATION_EXTRA_HEADERS",
        json.dumps(
            {
                "X-Custom-Tag": "voice-station",
                "Authorization": "Bearer hijacked",
                "x-api-key": "sk-hijacked",
                "API-Key": "hijacked",
                "Content-Type": "text/plain",
                "Host": "evil.example",
            }
        ),
    )
    headers = Config().safe_extra_headers()
    assert headers == {"X-Custom-Tag": "voice-station"}


def test_safe_extra_body_protects_core_request_fields(monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setenv(
        "VOICE_STATION_EXTRA_BODY",
        json.dumps(
            {
                "temperature": 0.2,
                "seed": 42,
                "model": "hijacked-model",
                "messages": [],
                "input": [],
                "tools": [],
                "stream": True,
                "contents": [],
            }
        ),
    )
    extra = Config().safe_extra_body()
    assert extra == {"temperature": 0.2, "seed": 42}


def test_local_engine_egress_is_local_only_on_loopback(monkeypatch: pytest.MonkeyPatch) -> None:
    cfg = Config()
    monkeypatch.setenv("VOICE_STATION_LOCAL_ENGINE_BASE_URL", "http://127.0.0.1:51234/v1")
    assert is_local("provider", "local-engine:qwen2.5-vl", cfg) is True

    monkeypatch.setenv("VOICE_STATION_LOCAL_ENGINE_BASE_URL", "https://remote.example.com/v1")
    assert is_local("provider", "local-engine:qwen2.5-vl", cfg) is False


def test_local_engine_does_not_require_a_hosted_key(monkeypatch: pytest.MonkeyPatch) -> None:
    from voice_station.cli import serve_notes

    monkeypatch.delenv("LOCAL_ENGINE_API_KEY", raising=False)
    monkeypatch.delenv("OPENAI_COMPATIBLE_API_KEY", raising=False)
    cfg = Config(provider="local-engine:my-mlx-model", decider="local", stt="off")
    assert not any("needs" in note for note in serve_notes(cfg))


@pytest.mark.parametrize(
    ("vendor", "key", "header", "endpoint", "event"),
    [
        (
            "openai-compatible",
            "OPENAI_COMPATIBLE_API_KEY",
            "authorization",
            "chat/completions",
            {"choices": [{"delta": {"content": "ok"}}]},
        ),
        (
            "openai",
            "OPENAI_API_KEY",
            "authorization",
            "responses",
            {"type": "response.output_text.delta", "delta": "ok"},
        ),
        (
            "anthropic",
            "ANTHROPIC_API_KEY",
            "x-api-key",
            "messages",
            {"type": "content_block_delta", "delta": {"type": "text_delta", "text": "ok"}},
        ),
        (
            "gemini",
            "GEMINI_API_KEY",
            "x-goog-api-key",
            "models/unlisted-vision:streamGenerateContent?alt=sse",
            {"candidates": [{"content": {"parts": [{"text": "ok"}]}}]},
        ),
    ],
)
def test_custom_api_streams_to_user_base_url_without_model_discovery(
    monkeypatch: pytest.MonkeyPatch, vendor, key, header, endpoint, event
) -> None:
    """The app supplies a base URL, key, and exact model. No real API call or model list."""
    import asyncio

    from voice_station.types import Frame, Message

    received = []

    async def serve(reader, writer):
        request = await reader.readline()
        headers = {}
        while line := (await reader.readline()).strip():
            name, value = line.decode().split(":", 1)
            headers[name.lower()] = value.strip()
        body = await reader.readexactly(int(headers["content-length"]))
        received.append((request, headers, body))
        end = json.dumps({"type": "message_stop"}) if vendor == "anthropic" else "[DONE]"
        payload = f"data: {json.dumps(event)}\n\ndata: {end}\n\n".encode()
        writer.write(
            b"HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nConnection: close\r\n"
            + f"Content-Length: {len(payload)}\r\n\r\n".encode()
            + payload
        )
        await writer.drain()
        writer.close()
        await writer.wait_closed()

    async def exercise():
        async with await asyncio.start_server(serve, "127.0.0.1", 0) as listener:
            port = listener.sockets[0].getsockname()[1]
            url = f"http://127.0.0.1:{port}/custom/v1"
            monkeypatch.setenv(f"VOICE_STATION_{vendor.upper().replace('-', '_')}_BASE_URL", url)
            monkeypatch.setenv(key, "test-connection-key")
            client = get_provider(f"{vendor}:unlisted-vision", Config())
            assert client.base_url == url
            sample = Frame(b"fixture", 1, 1, 0)
            pieces = [s async for s in client.stream([Message("user", "read")], images=[sample])]
            assert "".join(pieces) == "ok"

    asyncio.run(exercise())
    (request, headers, body), = received
    assert request.startswith(f"POST /custom/v1/{endpoint} ".encode())
    assert headers[header] == ("Bearer " if header == "authorization" else "") + "test-connection-key"
    assert b"unlisted-vision" in body or b"unlisted-vision" in request
    assert b"Zml4dHVyZQ==" in body
