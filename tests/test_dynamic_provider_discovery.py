"""Tests for dynamic multi-provider model discovery, auto-avail refresh, and universal media/speech/search execution."""

from __future__ import annotations

import asyncio
import base64
import json
from urllib.parse import parse_qs, urlsplit

import httpx
import pytest

from voice_station.cli import main
from voice_station.config import Config
from voice_station.providers import get_provider
from voice_station.providers.base import ProviderError
from voice_station.providers.discovery import (
    DiscoveredModel,
    capability_badges,
    capability_summary,
    chat_picker_specialist_hints,
    discover_models,
    format_capability_summary,
    matches_category,
    merge_refreshed_models,
    resolve_model_capabilities,
    supports_speech_execution,
)
from voice_station.providers.media import (
    build_siliconflow_image_payload,
    build_siliconflow_video_payload,
    create_embeddings,
    generate_siliconflow_image,
    is_allowed_storage_url,
    map_video_size_to_ratio,
    poll_siliconflow_video,
    rerank_documents,
    submit_siliconflow_video,
    synthesize_speech,
    validate_image_bytes,
)

PNG_BYTES = b"\x89PNG\r\n\x1a\n" + b"\x00" * 24
JPEG_BYTES = b"\xff\xd8\xff\xe0" + b"\x00" * 24
WEBP_BYTES = b"RIFF\x18\x00\x00\x00WEBP" + b"\x00" * 16


# ------------------------------------------------------------------ 1. SiliconFlow multi-subtype discovery
def test_siliconflow_parallel_multi_subtype_discovery_beyond_static_lists():
    seen_queries: list[tuple[str, str]] = []

    def handler(request: httpx.Request) -> httpx.Response:
        qs = parse_qs(urlsplit(str(request.url)).query)
        sub = qs.get("sub_type", [""])[0]
        typ = qs.get("type", [""])[0]
        seen_queries.append((sub, typ))

        if not sub and not typ:
            return httpx.Response(
                200,
                json={
                    "data": [
                        {"id": "NewLab/Unlisted-Chat-32B"},
                        {"id": "NewLab/Mystery-T2V-9B"},
                        {"id": "NewLab/Mystery-I2V-9B"},
                        {"id": "NewLab/Mystery-DualVideo-14B"},
                        {"id": "NewLab/Mystery-Paint-v3"},
                        {"id": "NewLab/Mystery-Edit-v2"},
                        {"id": "NewLab/Mystery-Voice-v1"},
                        {"id": "NewLab/Mystery-Vec-v4"},
                        {"id": "NewLab/Mystery-Rank-v2"},
                    ]
                },
            )
        routes = {
            ("chat", ""): [{"id": "NewLab/Unlisted-Chat-32B"}],
            ("text-to-image", ""): [{"id": "NewLab/Mystery-Paint-v3"}, {"id": "NewLab/Mystery-Edit-v2"}],
            ("image-to-image", ""): [{"id": "NewLab/Mystery-Edit-v2"}],
            ("text-to-video", ""): [{"id": "NewLab/Mystery-T2V-9B"}, {"id": "NewLab/Mystery-DualVideo-14B"}],
            ("image-to-video", ""): [{"id": "NewLab/Mystery-I2V-9B"}, {"id": "NewLab/Mystery-DualVideo-14B"}],
            ("text-to-speech", ""): [{"id": "NewLab/Mystery-Voice-v1"}],
            ("embedding", ""): [{"id": "NewLab/Mystery-Vec-v4"}],
            ("reranker", ""): [{"id": "NewLab/Mystery-Rank-v2"}],
            ("", "image"): [{"id": "NewLab/Mystery-Paint-v3"}, {"id": "NewLab/Extra-TypeImage-v1"}],
            ("", "video"): [{"id": "NewLab/Mystery-I2V-9B"}, {"id": "NewLab/Mystery-T2V-9B"}],
            ("", "audio"): [{"id": "NewLab/Mystery-Voice-v1"}, {"id": "FunAudioLLM/SenseVoiceSmall"}],
        }
        return httpx.Response(200, json={"data": routes.get((sub, typ), [])})

    models = asyncio.run(
        discover_models(
            base_url="https://api.siliconflow.com/v1",
            kind="openai-compat",
            preset="siliconflow",
            api_key="sk-sf-secret-1234567890",
            transport=httpx.MockTransport(handler),
        )
    )
    by_id = {m.id: m for m in models}
    assert len(seen_queries) == 12
    assert set(by_id) >= {
        "NewLab/Unlisted-Chat-32B",
        "NewLab/Mystery-T2V-9B",
        "NewLab/Mystery-I2V-9B",
        "NewLab/Mystery-DualVideo-14B",
        "NewLab/Mystery-Paint-v3",
        "NewLab/Mystery-Edit-v2",
        "NewLab/Mystery-Voice-v1",
        "NewLab/Mystery-Vec-v4",
        "NewLab/Mystery-Rank-v2",
        "NewLab/Extra-TypeImage-v1",
    }

    # Verify specialist-only unknown models are classified purely by live discovery (not chat!)
    assert by_id["NewLab/Unlisted-Chat-32B"].chat is True
    assert by_id["NewLab/Unlisted-Chat-32B"].workflows == []

    assert by_id["NewLab/Mystery-T2V-9B"].workflows == ["video-generation"]
    assert by_id["NewLab/Mystery-T2V-9B"].video_inputs == ["text"]
    assert by_id["NewLab/Mystery-T2V-9B"].chat is False

    # Authoritative ?sub_type=image-to-video must NOT be overwritten by ?type=video!
    assert by_id["NewLab/Mystery-I2V-9B"].workflows == ["video-generation"]
    assert by_id["NewLab/Mystery-I2V-9B"].video_inputs == ["image"]
    assert by_id["NewLab/Mystery-I2V-9B"].chat is False

    assert by_id["NewLab/Mystery-DualVideo-14B"].workflows == ["video-generation"]
    assert by_id["NewLab/Mystery-DualVideo-14B"].video_inputs == ["text", "image"]
    assert by_id["NewLab/Mystery-DualVideo-14B"].chat is False

    assert by_id["NewLab/Mystery-Paint-v3"].workflows == ["image-generation"]
    assert by_id["NewLab/Mystery-Paint-v3"].chat is False

    assert by_id["NewLab/Mystery-Edit-v2"].workflows == ["image-generation", "image-editing"]
    assert by_id["NewLab/Mystery-Edit-v2"].chat is False

    assert by_id["NewLab/Mystery-Voice-v1"].workflows == ["speech"]
    assert by_id["NewLab/Mystery-Voice-v1"].chat is False
    # ASR model returned under ?type=audio is not mistagged as TTS or Chat
    assert by_id["FunAudioLLM/SenseVoiceSmall"].workflows == []
    assert by_id["FunAudioLLM/SenseVoiceSmall"].chat is False

    assert by_id["NewLab/Mystery-Vec-v4"].workflows == ["embedding"]
    assert by_id["NewLab/Mystery-Rank-v2"].workflows == ["rerank"]


def test_siliconflow_cn_tolerates_subtype_failures_and_uses_id_fallbacks():
    def handler(request: httpx.Request) -> httpx.Response:
        qs = parse_qs(urlsplit(str(request.url)).query)
        if not qs:
            return httpx.Response(
                200,
                json={
                    "data": [
                        {"id": "Wan-AI/Wan2.2-T2V-A14B"},
                        {"id": "Wan-AI/Wan2.2-I2V-A14B"},
                        {"id": "MiniMax/MiniMax-H3"},
                        {"id": "black-forest-labs/FLUX.1-Kontext-pro"},
                        {"id": "Qwen/Qwen-Image"},
                        {"id": "BAAI/bge-m3"},
                        {"id": "BAAI/bge-reranker-v2-m3"},
                        {"id": "FunAudioLLM/CosyVoice2-0.5B"},
                        {"id": "Qwen/Qwen3-32B"},
                    ]
                },
            )
        sub = qs.get("sub_type", [""])[0]
        if sub == "text-to-video":
            return httpx.Response(400, json={"error": "unsupported sub_type"})
        if sub == "image-to-video":
            raise httpx.ReadTimeout("timed out")
        return httpx.Response(404, json={"error": "not found"})

    models = asyncio.run(
        discover_models(
            base_url="https://api.siliconflow.cn/v1",
            kind="openai-compat",
            api_key="sk-sf-cn-key-12345678",
            transport=httpx.MockTransport(handler),
        )
    )
    by_id = {m.id: m for m in models}
    assert by_id["Wan-AI/Wan2.2-T2V-A14B"].workflows == ["video-generation"]
    assert by_id["Wan-AI/Wan2.2-T2V-A14B"].video_inputs == ["text"]
    assert by_id["Wan-AI/Wan2.2-I2V-A14B"].video_inputs == ["image"]
    assert by_id["MiniMax/MiniMax-H3"].workflows == ["video-generation"]
    assert by_id["MiniMax/MiniMax-H3"].video_inputs == ["text", "image"]
    assert by_id["black-forest-labs/FLUX.1-Kontext-pro"].workflows == ["image-generation", "image-editing"]
    assert by_id["Qwen/Qwen-Image"].workflows == ["image-generation"]
    assert by_id["BAAI/bge-m3"].workflows == ["embedding"]
    assert by_id["BAAI/bge-reranker-v2-m3"].workflows == ["rerank"]
    assert by_id["FunAudioLLM/CosyVoice2-0.5B"].workflows == ["speech"]
    assert by_id["Qwen/Qwen3-32B"].chat is True


def test_workflow_resolution_precedence_and_legacy_config_compatibility():
    # (a) Live discovered metadata overrides static ID heuristics
    live_override = DiscoveredModel(id="Kev-4B", workflows=["image-generation"], chat=True)
    caps = resolve_model_capabilities(live_override)
    assert caps.workflows == ("image-generation",)
    assert caps.chat is True

    # (b) Absent dynamic metadata falls back to static compatibility override (Kev-4B)
    legacy_kev = DiscoveredModel.from_dict({"id": "Kev-4B"})
    assert legacy_kev.workflows is None
    kev_caps = resolve_model_capabilities(legacy_kev)
    assert kev_caps.workflows == ("typed-decision",)
    assert kev_caps.chat is False

    # (c) Safe ID fallback heuristics when dynamic metadata absent
    for model_id, expected_wf in [
        ("tencent/HunyuanVideo", ("video-generation",)),
        ("THUDM/CogVideoX-5B", ("video-generation",)),
        ("Lightricks/LTX-Video", ("video-generation",)),
        ("Tongyi-MAI/Z-Image-Turbo", ("image-generation",)),
        ("OpenMOSS-Team/MOSS-Image-v1", ("image-generation",)),
        ("Kwai-Kolors/Kolors", ("image-generation",)),
        ("stabilityai/SDXL-Turbo", ("image-generation",)),
        ("fishaudio/fish-speech-1.5", ("speech",)),
        ("IndexTeam/IndexTTS-2", ("speech",)),
        ("Qwen/Qwen3-Embedding-8B", ("embedding",)),
    ]:
        assert resolve_model_capabilities(model_id).workflows == expected_wf, model_id


# ------------------------------------------------------------------ 2. Gemini & Anthropic pagination + other providers
def test_gemini_multi_page_pagination_and_specialist_classification():
    seen_urls: list[str] = []

    def handler(request: httpx.Request) -> httpx.Response:
        seen_urls.append(str(request.url))
        qs = parse_qs(urlsplit(str(request.url)).query)
        assert qs.get("pageSize") == ["1000"]
        assert request.headers.get("x-goog-api-key") == "AIzaTestKey1234567890123456789012345"
        tok = qs.get("pageToken", [""])[0]
        if not tok:
            return httpx.Response(
                200,
                json={
                    "models": [
                        {
                            "name": "models/gemini-2.5-flash",
                            "displayName": "Gemini 2.5 Flash",
                            "inputTokenLimit": 1048576,
                            "supportedGenerationMethods": ["generateContent"],
                        },
                        {
                            "name": "models/imagen-3.0-generate-002",
                            "displayName": "Imagen 3",
                            "supportedGenerationMethods": ["predict"],
                        },
                    ],
                    "nextPageToken": "page-2-tok",
                },
            )
        if tok == "page-2-tok":
            return httpx.Response(
                200,
                json={
                    "models": [
                        {
                            "name": "models/veo-2.0-generate-001",
                            "displayName": "Veo 2",
                            "supportedGenerationMethods": ["predictLongRunning"],
                        },
                        {
                            "name": "models/text-embedding-004",
                            "supportedGenerationMethods": ["embedContent"],
                        },
                    ],
                    "nextPageToken": "page-3-tok",
                },
            )
        return httpx.Response(
            200,
            json={
                "models": [
                    {
                        "name": "models/gemini-2.5-flash-preview-tts",
                        "supportedGenerationMethods": ["generateContent"],
                    },
                    {
                        "name": "models/gemini-decision-2",
                        "supportedGenerationMethods": ["decide"],
                    },
                ]
            },
        )

    models = asyncio.run(
        discover_models(
            base_url="https://generativelanguage.googleapis.com/v1beta",
            kind="gemini",
            preset="gemini-native",
            api_key="AIzaTestKey1234567890123456789012345",
            transport=httpx.MockTransport(handler),
        )
    )
    assert len(seen_urls) == 3
    by_id = {m.id: m for m in models}
    assert len(by_id) == 6
    assert by_id["gemini-2.5-flash"].chat is True
    assert by_id["imagen-3.0-generate-002"].workflows == ["image-generation"]
    assert by_id["imagen-3.0-generate-002"].chat is False
    assert by_id["veo-2.0-generate-001"].workflows == ["video-generation"]
    assert by_id["veo-2.0-generate-001"].video_inputs == ["text", "image"]
    assert by_id["text-embedding-004"].workflows == ["embedding"]
    assert by_id["gemini-2.5-flash-preview-tts"].workflows == ["speech"]
    assert by_id["gemini-decision-2"].workflows == ["typed-decision"]


def test_anthropic_multi_page_pagination_and_page_cap():
    calls: list[str] = []

    def handler(request: httpx.Request) -> httpx.Response:
        calls.append(str(request.url))
        qs = parse_qs(urlsplit(str(request.url)).query)
        assert qs.get("limit") == ["1000"]
        assert request.headers.get("x-api-key") == "sk-ant-test-key-123456"
        assert request.headers.get("anthropic-version") == "2023-06-01"
        after = qs.get("after_id", [""])[0]
        if not after:
            return httpx.Response(
                200,
                json={
                    "data": [{"id": "claude-sonnet-4-5", "display_name": "Claude Sonnet 4.5"}],
                    "has_more": True,
                    "last_id": "claude-sonnet-4-5",
                },
            )
        if after == "claude-sonnet-4-5":
            return httpx.Response(
                200,
                json={
                    "data": [{"id": "claude-haiku-4-5", "display_name": "Claude Haiku 4.5"}],
                    "has_more": True,
                    "last_id": "claude-haiku-4-5",
                },
            )
        return httpx.Response(
            200,
            json={
                "data": [{"id": "claude-opus-4-5", "display_name": "Claude Opus 4.5"}],
                "has_more": False,
                "last_id": "claude-opus-4-5",
            },
        )

    models = asyncio.run(
        discover_models(
            base_url="https://api.anthropic.com/v1",
            kind="anthropic",
            preset="anthropic",
            api_key="sk-ant-test-key-123456",
            transport=httpx.MockTransport(handler),
        )
    )
    assert len(calls) == 3
    assert [m.id for m in models] == ["claude-haiku-4-5", "claude-opus-4-5", "claude-sonnet-4-5"]
    assert all(m.chat is True and m.vision is True for m in models)

    # Verify page cap stops runaway pagination safely
    page_counter = {"n": 0}

    def endless(request: httpx.Request) -> httpx.Response:
        page_counter["n"] += 1
        mid = f"claude-page-{page_counter['n']}"
        return httpx.Response(200, json={"data": [{"id": mid}], "has_more": True, "last_id": mid})

    capped = asyncio.run(
        discover_models(
            base_url="https://api.anthropic.com/v1",
            kind="anthropic",
            preset="anthropic",
            api_key="sk-ant-test-key-123456",
            max_pages=3,
            transport=httpx.MockTransport(endless),
        )
    )
    assert page_counter["n"] == 3
    assert len(capped) == 3


def test_openai_xai_openrouter_and_kie_media_capabilities_classified_without_drops():
    payload = {
        "data": [
            {"id": "gpt-image-1"},
            {"id": "dall-e-3"},
            {"id": "sora-2"},
            {"id": "gpt-4o-mini-tts"},
            {"id": "text-embedding-3-large"},
            {"id": "grok-2-image-1212"},
            {"id": "grok-imagine-video"},
            {
                "id": "openrouter/multimodal-image",
                "architecture": {"input_modalities": ["text", "image"], "output_modalities": ["image"]},
            },
            {"id": "kie/kling-2.1-pro"},
            {"id": "gpt-5"},
        ]
    }
    models = asyncio.run(
        discover_models(
            base_url="https://api.openai.com/v1",
            kind="openai-compat",
            preset="openai",
            api_key="sk-test-12345678",
            transport=httpx.MockTransport(lambda _: httpx.Response(200, json=payload)),
        )
    )
    by_id = {m.id: m for m in models}
    assert len(by_id) == len(payload["data"])
    assert by_id["gpt-image-1"].workflows == ["image-generation", "image-editing"]
    assert by_id["dall-e-3"].workflows == ["image-generation"]
    assert by_id["sora-2"].workflows == ["video-generation"]
    assert by_id["gpt-4o-mini-tts"].workflows == ["speech"]
    assert by_id["text-embedding-3-large"].workflows == ["embedding"]
    assert by_id["grok-2-image-1212"].workflows == ["image-generation"]
    assert by_id["grok-imagine-video"].workflows == ["video-generation"]
    assert by_id["openrouter/multimodal-image"].workflows == ["image-generation", "image-editing"]
    assert by_id["openrouter/multimodal-image"].chat is False
    assert by_id["kie/kling-2.1-pro"].workflows == ["video-generation"]
    assert by_id["gpt-5"].chat is True


# ------------------------------------------------------------------ 3. Auto-avail newly discovered models on refresh
def test_refresh_auto_enables_new_models_and_preserves_explicit_deselections():
    prev_models = [
        DiscoveredModel(id="model-a", chat=True, workflows=[]),
        DiscoveredModel(id="model-b", chat=True, workflows=[]),
    ]
    # User explicitly unchecked model-b
    prev_selected = ["model-a"]
    refreshed = [
        DiscoveredModel(id="model-a", chat=True, workflows=[]),
        DiscoveredModel(id="model-b", chat=True, workflows=[]),
        DiscoveredModel(id="model-c-new", workflows=["video-generation"], video_inputs=["text"], chat=False),
        DiscoveredModel(id="model-d-new", workflows=["image-generation"], chat=False),
    ]
    res = merge_refreshed_models(prev_models, prev_selected, refreshed)
    assert res.selected_model_ids == ["model-a", "model-c-new", "model-d-new"]
    assert res.newly_enabled_ids == ["model-c-new", "model-d-new"]
    assert res.preserved_unchecked_ids == ["model-b"]


def test_refresh_auto_selects_all_when_active_selection_is_empty():
    prev_models = [DiscoveredModel(id="old-only")]
    refreshed = [
        DiscoveredModel(id="old-only"),
        DiscoveredModel(id="another-old"),
    ]
    # Active selected list is empty -> all discovered models auto-selected
    res = merge_refreshed_models(prev_models, [], [DiscoveredModel(id="old-only")])
    assert res.selected_model_ids == ["old-only"]

    # Legacy saved config with None selection -> all previous + newly discovered enabled
    legacy = merge_refreshed_models(prev_models, None, refreshed)
    assert legacy.selected_model_ids == ["old-only", "another-old"]


# ------------------------------------------------------------------ 4. SiliconFlow Video execution
def test_siliconflow_video_minimax_h3_and_wan22_t2v_and_i2v_and_dynamic_models():
    # Ratio mappings
    assert map_video_size_to_ratio("1280x720") == "16:9"
    assert map_video_size_to_ratio("720x1280") == "9:16"
    assert map_video_size_to_ratio("960x960") == "1:1"
    assert map_video_size_to_ratio("1024x1024") == "1:1"

    # MiniMax-H3
    mm_payload = build_siliconflow_video_payload(
        "MiniMax/MiniMax-H3",
        "A serene lake at sunrise",
        size="720x1280",
        duration=6,
    )
    assert mm_payload == {
        "model": "MiniMax/MiniMax-H3",
        "prompt": "A serene lake at sunrise",
        "duration": 6,
        "resolution": "720P",
        "ratio": "9:16",
    }

    # Wan 2.2 T2V
    wan_t2v = build_siliconflow_video_payload(
        "Wan-AI/Wan2.2-T2V-A14B",
        "A train crossing a snowy bridge",
        size="1280x720",
    )
    assert wan_t2v == {
        "model": "Wan-AI/Wan2.2-T2V-A14B",
        "prompt": "A train crossing a snowy bridge",
        "image_size": "1280x720",
    }

    # Wan 2.2 I2V requires reference image and forwards image data URL
    with pytest.raises(ValueError, match="requires a reference image"):
        build_siliconflow_video_payload("Wan-AI/Wan2.2-I2V-A14B", "Animate this")

    ref_data_url = "data:image/png;base64," + base64.b64encode(PNG_BYTES).decode()
    wan_i2v = build_siliconflow_video_payload(
        "Wan-AI/Wan2.2-I2V-A14B",
        "Camera pans right",
        size="1280x720",
        reference_image=ref_data_url,
    )
    assert wan_i2v == {
        "model": "Wan-AI/Wan2.2-I2V-A14B",
        "prompt": "Camera pans right",
        "image_size": "1280x720",
        "image": ref_data_url,
    }

    # Brand-new unknown dynamically discovered model with 'video-generation' executes with NO static whitelist!
    dynamic_video = DiscoveredModel(
        id="NewLab/HyperVideo-Next",
        name="HyperVideo Next",
        workflows=["video-generation"],
        video_inputs=["text", "image"],
        chat=False,
    )
    captured: list[dict] = []

    def handler(request: httpx.Request) -> httpx.Response:
        body = json.loads(request.content.decode())
        captured.append({"path": request.url.path, "body": body})
        if request.url.path.endswith("/video/submit"):
            return httpx.Response(200, json={"requestId": "req-video-42", "status": "InQueue"})
        return httpx.Response(
            200,
            json={
                "status": "Succeed",
                "results": {"videos": [{"url": "https://sc-maas.oss-cn-shanghai.aliyuncs.com/outputs/clip.mp4"}]},
            },
        )

    transport = httpx.MockTransport(handler)
    submitted = asyncio.run(
        submit_siliconflow_video(
            base_url="https://api.siliconflow.com/v1",
            api_key="sk-sf-video-key-1234",
            model=dynamic_video,
            prompt="Ocean waves crashing",
            size="1280x720",
            transport=transport,
        )
    )
    assert submitted.request_id == "req-video-42"
    assert submitted.model == "NewLab/HyperVideo-Next"
    assert "HyperVideo Next" in submitted.preview_label
    assert "MiniMax" not in submitted.preview_label

    polled = asyncio.run(
        poll_siliconflow_video(
            base_url="https://api.siliconflow.com/v1",
            api_key="sk-sf-video-key-1234",
            request_id="req-video-42",
            model=dynamic_video,
            transport=transport,
        )
    )
    assert polled.status == "Succeed"
    assert polled.video_urls == ("https://sc-maas.oss-cn-shanghai.aliyuncs.com/outputs/clip.mp4",)
    assert "HyperVideo Next" in polled.preview_label


# ------------------------------------------------------------------ 5. SiliconFlow multi-format image validation & edits
@pytest.mark.parametrize(
    ("raw", "mime", "ext"),
    [
        (PNG_BYTES, "image/png", "png"),
        (JPEG_BYTES, "image/jpeg", "jpg"),
        (WEBP_BYTES, "image/webp", "webp"),
    ],
)
def test_siliconflow_image_validation_accepts_png_jpeg_webp(raw, mime, ext):
    validated = validate_image_bytes(raw)
    assert validated.mime_type == mime
    assert validated.extension == ext
    assert validated.data == raw


@pytest.mark.parametrize(
    "bad_payload",
    [
        b"",
        b"<!DOCTYPE html><html>error</html>",
        b'{"error": "forbidden"}',
        b"<svg xmlns='http://www.w3.org/2000/svg'></svg>",
        b"RIFF\x10\x00\x00\x00WAVEfmt ",
        b"\x89PNG\r\n",  # truncated
    ],
)
def test_siliconflow_image_validation_rejects_corrupt_payloads_and_oversized(bad_payload):
    with pytest.raises(ValueError):
        validate_image_bytes(bad_payload)
    with pytest.raises(ValueError, match="exceeds limit"):
        validate_image_bytes(PNG_BYTES, max_bytes=10)


def test_siliconflow_image_edit_field_rules_and_storage_origin_allowlist():
    src_img = "data:image/png;base64," + base64.b64encode(PNG_BYTES).decode()

    # FLUX.1-Kontext-pro & max use `input_image`
    kontext_pro = build_siliconflow_image_payload(
        "Pro/black-forest-labs/FLUX.1-Kontext-pro", "Make it sunset", image=src_img
    )
    assert kontext_pro["input_image"] == src_img
    assert "image" not in kontext_pro

    kontext_max = build_siliconflow_image_payload("black-forest-labs/FLUX.1-Kontext-max", "Add snow", image=src_img)
    assert kontext_max["input_image"] == src_img

    # Other SiliconFlow edit models use `image`
    qwen_edit = build_siliconflow_image_payload("Qwen/Qwen-Image-Edit", "Replace background", image=src_img)
    assert qwen_edit["image"] == src_img
    assert "input_image" not in qwen_edit

    # FLUX.2-* keeps output_format: 'png'
    flux2 = build_siliconflow_image_payload("black-forest-labs/FLUX.2-pro", "Neon skyline", image=src_img)
    assert flux2["output_format"] == "png"
    assert flux2["image"] == src_img

    # Storage origin allowlist & SSRF checks
    sf_base = "https://api.siliconflow.com/v1"
    assert is_allowed_storage_url("https://sc-maas.oss-cn-shanghai.aliyuncs.com/a/b.webp", provider_base_url=sf_base)
    assert is_allowed_storage_url("https://cdn.siliconflow.cn/img.jpg", provider_base_url=sf_base)
    assert not is_allowed_storage_url("https://evil.example.com/img.png", provider_base_url=sf_base)
    assert not is_allowed_storage_url("http://sc-maas.oss-cn-shanghai.aliyuncs.com/img.png", provider_base_url=sf_base)
    assert not is_allowed_storage_url("http://169.254.169.254/latest/meta-data", provider_base_url=sf_base)
    assert not is_allowed_storage_url("https://127.0.0.1/img.png", provider_base_url=sf_base)
    cred_url = f"https://user:pass{'@'}cdn.siliconflow.com/img.png"
    assert not is_allowed_storage_url(cred_url, provider_base_url=sf_base)

    # End-to-end SiliconFlow WebP download from allowlisted OSS origin + rejection of untrusted origin
    dynamic_img_model = DiscoveredModel(id="NewLab/DynamicPaint-v9", workflows=["image-generation"], chat=False)

    def ok_handler(request: httpx.Request) -> httpx.Response:
        if request.method == "POST":
            return httpx.Response(
                200,
                json={"images": [{"url": "https://sc-maas.oss-cn-shanghai.aliyuncs.com/out/pic.webp"}]},
            )
        return httpx.Response(200, content=WEBP_BYTES, headers={"content-type": "image/webp"})

    res = asyncio.run(
        generate_siliconflow_image(
            base_url=sf_base,
            api_key="sk-sf-img-secret-999",
            model=dynamic_img_model,
            prompt="A mountain",
            transport=httpx.MockTransport(ok_handler),
        )
    )
    assert res.model == "NewLab/DynamicPaint-v9"
    assert len(res.images) == 1
    assert res.images[0].mime_type == "image/webp"

    def evil_origin_handler(request: httpx.Request) -> httpx.Response:
        return httpx.Response(200, json={"images": [{"url": "https://attacker.example/steal.png"}]})

    with pytest.raises(ValueError, match="non-allowlisted storage origin"):
        asyncio.run(
            generate_siliconflow_image(
                base_url=sf_base,
                api_key="sk-sf-img-secret-999",
                model=dynamic_img_model,
                prompt="A mountain",
                transport=httpx.MockTransport(evil_origin_handler),
            )
        )


# ------------------------------------------------------------------ Universal Speech, Embedding, Rerank & UI helpers
def test_universal_speech_embedding_rerank_without_static_whitelists():
    sf_tts = DiscoveredModel(id="NewLab/DynamicVoice-2", workflows=["speech"], chat=False)
    sf_embed = DiscoveredModel(id="NewLab/DynamicEmbed-v3", workflows=["embedding"], chat=False)
    sf_rerank = DiscoveredModel(id="NewLab/DynamicRerank-v2", workflows=["rerank"], chat=False)

    captured: list[tuple[str, dict]] = []

    def handler(request: httpx.Request) -> httpx.Response:
        body = json.loads(request.content.decode())
        captured.append((request.url.path, body))
        if request.url.path.endswith("/audio/speech"):
            return httpx.Response(200, content=b"ID3fake-mp3-audio", headers={"content-type": "audio/mpeg"})
        if request.url.path.endswith("/embeddings"):
            return httpx.Response(200, json={"data": [{"index": 0, "embedding": [0.1, 0.2, 0.3]}]})
        if request.url.path.endswith("/rerank"):
            return httpx.Response(
                200,
                json={"results": [{"index": 1, "relevance_score": 0.92}, {"index": 0, "relevance_score": 0.15}]},
            )
        return httpx.Response(404)

    transport = httpx.MockTransport(handler)
    speech_res = asyncio.run(
        synthesize_speech(
            base_url="https://api.siliconflow.com/v1",
            api_key="sk-sf-12345678",
            model=sf_tts,
            text="Hello world",
            voice="bella",
            preset="siliconflow",
            transport=transport,
        )
    )
    assert speech_res.model == "NewLab/DynamicVoice-2"
    assert speech_res.audio == b"ID3fake-mp3-audio"
    assert captured[0][1]["voice"] == "NewLab/DynamicVoice-2:bella"

    # Speech route guard blocks Anthropic
    assert not supports_speech_execution(preset="anthropic", base_url="https://api.anthropic.com/v1", kind="anthropic")
    with pytest.raises(ValueError, match="not supported"):
        asyncio.run(
            synthesize_speech(
                base_url="https://api.anthropic.com/v1",
                api_key="sk-ant-12345678",
                model=sf_tts,
                text="Hello",
                preset="anthropic",
                kind="anthropic",
                transport=transport,
            )
        )

    embed_res = asyncio.run(
        create_embeddings(
            base_url="https://api.siliconflow.com/v1",
            api_key="sk-sf-12345678",
            model=sf_embed,
            inputs="hello world",
            transport=transport,
        )
    )
    assert embed_res.embeddings == ((0.1, 0.2, 0.3),)

    rerank_res = asyncio.run(
        rerank_documents(
            base_url="https://api.siliconflow.com/v1",
            api_key="sk-sf-12345678",
            model=sf_rerank,
            query="best fruit",
            documents=["car", "apple"],
            top_n=2,
            transport=transport,
        )
    )
    assert rerank_res.results[0].index == 1
    assert rerank_res.results[0].document == "apple"


def test_capability_badges_categories_summary_and_chat_picker_specialist_hints():
    catalog = [
        DiscoveredModel(id="Qwen/Qwen3-32B", chat=True, workflows=[], vision=False),
        DiscoveredModel(
            id="black-forest-labs/FLUX.1-Kontext-pro", workflows=["image-generation", "image-editing"], chat=False
        ),
        DiscoveredModel(
            id="Wan-AI/Wan2.2-I2V-A14B", workflows=["video-generation"], video_inputs=["image"], chat=False
        ),
        DiscoveredModel(
            id="MiniMax/MiniMax-H3", workflows=["video-generation"], video_inputs=["text", "image"], chat=False
        ),
        DiscoveredModel(id="FunAudioLLM/CosyVoice2-0.5B", workflows=["speech"], chat=False),
        DiscoveredModel(id="BAAI/bge-m3", workflows=["embedding"], chat=False),
        DiscoveredModel(id="BAAI/bge-reranker-v2-m3", workflows=["rerank"], chat=False),
    ]
    assert capability_badges(catalog[0]) == ["Chat"]
    assert capability_badges(catalog[1]) == ["Image", "Image edit"]
    assert capability_badges(catalog[2]) == ["Video I2V"]
    assert capability_badges(catalog[3]) == ["Video", "Video I2V"]
    assert capability_badges(catalog[4]) == ["Voice"]
    assert capability_badges(catalog[5]) == ["Embed"]
    assert capability_badges(catalog[6]) == ["Rerank"]

    assert [m.id for m in catalog if matches_category(m, "video")] == [
        "Wan-AI/Wan2.2-I2V-A14B",
        "MiniMax/MiniMax-H3",
    ]
    assert [m.id for m in catalog if matches_category(m, "search")] == [
        "BAAI/bge-m3",
        "BAAI/bge-reranker-v2-m3",
    ]

    summary = capability_summary(catalog, selected_ids={m.id for m in catalog[:-1]})
    text = format_capability_summary(summary)
    assert "7 models (6 enabled)" in text
    assert "1 Chat" in text and "1 Image" in text and "2 Video" in text and "1 Voice" in text

    hints = chat_picker_specialist_hints("Wan2.2", [("SiliconFlow", catalog)])
    assert len(hints) == 1
    assert "Video specialist slot" in hints[0].message

    # SiliconFlow and KIE instantiate cleanly as chat providers via get_provider
    cfg = Config()
    assert get_provider("siliconflow:Qwen/Qwen3-VL-32B", cfg).base_url == "https://api.siliconflow.com/v1"
    assert get_provider("kie:gpt-4o-mini", cfg).base_url == "https://api.kie.ai/api/v1"


def test_cli_models_dynamic_discovery_with_specialist_hints(monkeypatch, capsys, tmp_path):
    from voice_station.providers import discovery

    async def fake_discover(**kwargs):
        return [
            DiscoveredModel(id="Qwen/Qwen3-VL-32B", chat=True, workflows=[], vision=True),
            DiscoveredModel(
                id="Wan-AI/Wan2.2-I2V-A14B", workflows=["video-generation"], video_inputs=["image"], chat=False
            ),
        ]

    monkeypatch.setattr(discovery, "discover_models", fake_discover)
    conf = tmp_path / "config.toml"
    conf.write_text("", encoding="utf-8")
    code = main(
        [
            "models",
            "--config",
            str(conf),
            "--provider",
            "siliconflow",
            "--category",
            "chat",
            "--search",
            "Wan2.2",
            "--json",
        ]
    )
    assert code == 0
    data = json.loads(capsys.readouterr().out)
    assert data["models"] == []
    assert len(data["specialist_hints"]) == 1
    assert data["specialist_hints"][0]["slot"] == "Video"


def test_discovery_redacts_api_keys_from_errors():
    secret = "sk-super-secret-token-987654321"

    def err_handler(request: httpx.Request) -> httpx.Response:
        return httpx.Response(401, text=f"Invalid key Authorization: Bearer {secret}")

    with pytest.raises(ProviderError) as exc_info:
        asyncio.run(
            discover_models(
                base_url="https://api.openai.com/v1",
                kind="openai-compat",
                api_key=secret,
                transport=httpx.MockTransport(err_handler),
            )
        )
    assert secret not in str(exc_info.value)


def test_strict_domain_matching_blocks_ssrf_lookalike_provider_hosts():
    # Lookalike domains must NOT satisfy openai.com / x.ai / googleapis.com allowlists
    assert not is_allowed_storage_url("https://imgen.x.ai/out.png", provider_base_url="https://matrix.ai/v1")
    assert not is_allowed_storage_url(
        "https://oaidalleapiprodscus.blob.core.windows.net/out.png",
        provider_base_url="https://evil-openai.com/v1",
    )
    assert not is_allowed_storage_url(
        "https://storage.googleapis.com/bucket/out.png",
        provider_base_url="https://evil-googleapis.com/v1beta",
    )
    # Real exact/subdomain provider hosts still succeed
    assert is_allowed_storage_url("https://imgen.x.ai/out.png", provider_base_url="https://api.x.ai/v1")
    assert is_allowed_storage_url(
        "https://oaidalleapiprodscus.blob.core.windows.net/out.png",
        provider_base_url="https://api.openai.com/v1",
    )
    assert is_allowed_storage_url(
        "https://storage.googleapis.com/bucket/out.png",
        provider_base_url="https://generativelanguage.googleapis.com/v1beta",
    )


def test_wan_ti2v_classifies_as_dual_text_and_image_and_runs_both_t2v_and_i2v():
    caps = resolve_model_capabilities("Wan-AI/Wan2.2-TI2V-5B")
    assert caps.workflows == ("video-generation",)
    assert caps.video_inputs == ("text", "image")
    assert caps.chat is False
    assert capability_badges("Wan-AI/Wan2.2-TI2V-5B") == ["Video", "Video I2V"]

    # T2V call (no reference image) succeeds for Wan2.2-TI2V-5B
    t2v_payload = build_siliconflow_video_payload("Wan-AI/Wan2.2-TI2V-5B", "A kite flying", size="1280x720")
    assert t2v_payload == {"model": "Wan-AI/Wan2.2-TI2V-5B", "prompt": "A kite flying", "image_size": "1280x720"}

    # I2V call (with reference image) also succeeds
    ref = "data:image/png;base64," + base64.b64encode(PNG_BYTES).decode()
    i2v_payload = build_siliconflow_video_payload("Wan-AI/Wan2.2-TI2V-5B", "Zoom in", reference_image=ref)
    assert i2v_payload["image"] == ref


def test_speech_route_guard_blocks_non_speech_openai_compat_providers_and_hosts():
    assert supports_speech_execution(preset="siliconflow", base_url="https://api.siliconflow.com/v1")
    assert supports_speech_execution(preset="openai", base_url="https://api.openai.com/v1")
    assert not supports_speech_execution(
        preset="google", base_url="https://generativelanguage.googleapis.com/v1beta/openai", kind="openai-compat"
    )
    assert not supports_speech_execution(
        preset="openrouter", base_url="https://openrouter.ai/api/v1", kind="openai-compat"
    )
    assert not supports_speech_execution(preset="mistral", base_url="https://api.mistral.ai/v1", kind="openai-compat")
    assert not supports_speech_execution(preset="xai", base_url="https://api.x.ai/v1", kind="openai-compat")
    # Even with custom preset, known non-speech hosts are blocked
    assert not supports_speech_execution(preset="custom", base_url="https://openrouter.ai/api/v1", kind="openai-compat")
    assert not supports_speech_execution(
        preset="custom",
        base_url="https://generativelanguage.googleapis.com/v1beta/openai",
        kind="openai-compat",
    )


def test_refresh_honors_unchecked_custom_models_and_empty_selection_auto_selects_all():
    prev_models = [DiscoveredModel(id="discovered-a")]
    # User explicitly unchecked custom model "custom-x"
    res = merge_refreshed_models(
        prev_models,
        previous_selected_ids=["discovered-a"],
        discovered_models=[DiscoveredModel(id="discovered-a"), DiscoveredModel(id="discovered-new")],
        custom_model_ids=["custom-x"],
    )
    assert res.selected_model_ids == ["discovered-a", "discovered-new"]
    assert "custom-x" not in res.selected_model_ids
    assert "custom-x" in res.preserved_unchecked_ids

    # When previous_selected_ids is explicitly empty, unchecked custom_model_ids must NOT block auto-select-all
    empty_res = merge_refreshed_models(
        prev_models,
        previous_selected_ids=[],
        discovered_models=[DiscoveredModel(id="discovered-a")],
        custom_model_ids=["custom-x"],
    )
    assert empty_res.selected_model_ids == ["discovered-a"]


def test_media_endpoints_reject_redirects_bad_json_transport_errors_and_bad_gemini_model_ids():
    sf_base = "https://api.siliconflow.com/v1"
    secret = "sk-sf-media-secret-xyz98765"

    # 3xx redirect rejected across speech, video, image, embeddings, rerank
    redirect = httpx.MockTransport(lambda _: httpx.Response(302, headers={"location": "https://evil.example"}))
    with pytest.raises(ProviderError, match="redirects"):
        asyncio.run(
            synthesize_speech(
                base_url=sf_base, api_key=secret, model="FunAudioLLM/CosyVoice2-0.5B", text="hi", transport=redirect
            )
        )
    with pytest.raises(ProviderError, match="redirects"):
        asyncio.run(
            submit_siliconflow_video(
                base_url=sf_base, api_key=secret, model="Wan-AI/Wan2.2-T2V-A14B", prompt="hi", transport=redirect
            )
        )
    with pytest.raises(ProviderError, match="redirects"):
        asyncio.run(
            generate_siliconflow_image(
                base_url=sf_base, api_key=secret, model="Qwen/Qwen-Image", prompt="hi", transport=redirect
            )
        )
    with pytest.raises(ProviderError, match="redirects"):
        asyncio.run(
            create_embeddings(base_url=sf_base, api_key=secret, model="BAAI/bge-m3", inputs="hi", transport=redirect)
        )
    with pytest.raises(ProviderError, match="redirects"):
        asyncio.run(
            rerank_documents(
                base_url=sf_base,
                api_key=secret,
                model="BAAI/bge-reranker-v2-m3",
                query="q",
                documents=["d"],
                transport=redirect,
            )
        )

    # Non-JSON 200 wrapped in ProviderError; httpx.HTTPError scrubs secrets
    non_json = httpx.MockTransport(lambda _: httpx.Response(200, text="<html>oops</html>"))
    with pytest.raises(ProviderError, match="non-JSON"):
        asyncio.run(
            rerank_documents(
                base_url=sf_base,
                api_key=secret,
                model="BAAI/bge-reranker-v2-m3",
                query="q",
                documents=["d"],
                transport=non_json,
            )
        )

    def boom(request: httpx.Request) -> httpx.Response:
        raise httpx.ConnectError(f"boom with {secret}")

    with pytest.raises(ProviderError) as exc_info:
        asyncio.run(
            create_embeddings(
                base_url=sf_base, api_key=secret, model="BAAI/bge-m3", inputs="hi", transport=httpx.MockTransport(boom)
            )
        )
    assert secret not in str(exc_info.value)

    # Gemini embedding rejects path traversal / query injection in model ID
    with pytest.raises(ValueError, match="Invalid Gemini model ID"):
        asyncio.run(
            create_embeddings(
                base_url="https://generativelanguage.googleapis.com/v1beta",
                api_key=secret,
                model="../evil?key=1",
                inputs="hi",
                kind="gemini",
                transport=non_json,
            )
        )

    # Video preview_label normalizes blank size to 1280x720
    ok_submit = httpx.MockTransport(lambda _: httpx.Response(200, json={"requestId": "r1", "status": "InQueue"}))
    submitted = asyncio.run(
        submit_siliconflow_video(
            base_url=sf_base,
            api_key=secret,
            model="Wan-AI/Wan2.2-T2V-A14B",
            prompt="waves",
            size="   ",
            transport=ok_submit,
        )
    )
    assert submitted.preview_label.endswith("1280x720")

    # `modalities.output: ["embedding"]` parses cleanly in discovery
    mod_payload = {"data": [{"id": "custom/embed-mod", "modalities": {"input": ["text"], "output": ["embedding"]}}]}
    mod_models = asyncio.run(
        discover_models(
            base_url="https://api.openai.com/v1",
            api_key="sk-test-12345678",
            transport=httpx.MockTransport(lambda _: httpx.Response(200, json=mod_payload)),
        )
    )
    assert mod_models[0].workflows == ["embedding"]
    assert mod_models[0].chat is False
