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
