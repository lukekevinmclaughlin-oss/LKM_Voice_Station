"""Universal media, video, image, speech (TTS), embedding, and rerank execution.

Zero static single-model whitelists: any dynamically discovered model with the
matching workflow executes cleanly while enforcing strict security invariants
(SSRF checks, storage-origin allowlists, binary magic-header validation for
PNG/JPEG/WebP, byte limits, and secret redaction).
"""

from __future__ import annotations

import base64
import ipaddress
import re
from dataclasses import dataclass
from typing import Any, Sequence
from urllib.parse import quote, urlsplit

import httpx

from ..config import _is_loopback, check_base_url
from ..redact import redact_provider_text
from .base import ProviderError
from .discovery import (
    BLOCKED_HEADER_NAMES,
    DiscoveredModel,
    is_siliconflow,
    resolve_model_capabilities,
    supports_speech_execution,
)

MAX_IMAGE_BYTES = 25 * 1024 * 1024
MAX_AUDIO_BYTES = 25 * 1024 * 1024
DEFAULT_MEDIA_TIMEOUT_S = 90.0

_RE_MINIMAX_H = re.compile(r"minimax[-_]?h\d+", re.I)
_RE_KONTEXT_PRO_MAX = re.compile(r"flux\.1[-_]kontext[-_](?:pro|max)(?:$|[/:_-])", re.I)
_RE_FLUX2 = re.compile(r"flux\.2(?:[-_.]|$)", re.I)
_RE_SILICONFLOW_OSS = re.compile(
    r"^(?:sc-maas|sf-maas|siliconflow)[a-z0-9.-]*\.oss-[a-z0-9-]+\.aliyuncs\.com$",
    re.I,
)
_RE_SIZE = re.compile(r"^\s*(\d+)\s*[xX×]\s*(\d+)\s*$")

_PNG_MAGIC = b"\x89PNG\r\n\x1a\n"
_JPEG_MAGIC = b"\xff\xd8\xff"

_TRUSTED_PROVIDER_MEDIA_HOSTS = frozenset(
    {
        "oaidalleapiprodscus.blob.core.windows.net",
        "imgen.x.ai",
        "vidgen.x.ai",
        "generativelanguage.googleapis.com",
        "storage.googleapis.com",
    }
)


@dataclass(frozen=True)
class ValidatedImage:
    data: bytes
    mime_type: str
    extension: str


@dataclass(frozen=True)
class ImageGenerationResult:
    model: str
    display_model: str
    images: tuple[ValidatedImage, ...]
    urls: tuple[str, ...] = ()


@dataclass(frozen=True)
class VideoGenerationResult:
    model: str
    display_model: str
    preview_label: str
    request_id: str | None
    status: str
    video_urls: tuple[str, ...] = ()
    raw: dict[str, Any] | None = None


@dataclass(frozen=True)
class SpeechSynthesisResult:
    model: str
    audio: bytes
    content_type: str


@dataclass(frozen=True)
class EmbeddingResult:
    model: str
    embeddings: tuple[tuple[float, ...], ...]


@dataclass(frozen=True)
class RerankItem:
    index: int
    relevance_score: float
    document: str | None = None


@dataclass(frozen=True)
class RerankResult:
    model: str
    results: tuple[RerankItem, ...]


# ------------------------------------------------------------------ binary & origin security
def detect_image_format(data: bytes) -> tuple[str, str] | None:
    """Validate binary magic headers for PNG, JPEG, and WebP."""
    if len(data) >= 8 and data[:8] == _PNG_MAGIC:
        return ("image/png", "png")
    if len(data) >= 4 and data[:3] == _JPEG_MAGIC:
        return ("image/jpeg", "jpg")
    if len(data) >= 12 and data[:4] == b"RIFF" and data[8:12] == b"WEBP":
        return ("image/webp", "webp")
    return None


def validate_image_bytes(data: bytes, *, max_bytes: int = MAX_IMAGE_BYTES) -> ValidatedImage:
    """Enforce non-empty PNG/JPEG/WebP magic headers and strict byte limits."""
    if not isinstance(data, (bytes, bytearray)) or len(data) == 0:
        raise ValueError("Image payload is empty.")
    if len(data) > max_bytes:
        raise ValueError(f"Image payload exceeds limit ({len(data)} > {max_bytes} bytes).")
    raw = bytes(data)
    detected = detect_image_format(raw)
    if detected is None:
        raise ValueError("Unsupported or corrupt image payload (expected PNG, JPEG, or WebP magic header).")
    mime_type, ext = detected
    return ValidatedImage(data=raw, mime_type=mime_type, extension=ext)


def _is_forbidden_ip_literal(host: str) -> bool:
    clean = host.strip("[]").lower().rstrip(".")
    try:
        ip = ipaddress.ip_address(clean)
    except ValueError:
        return False
    if isinstance(ip, ipaddress.IPv6Address) and ip.ipv4_mapped is not None:
        ip = ip.ipv4_mapped
    return ip.is_private or ip.is_link_local or ip.is_multicast or ip.is_reserved or ip.is_unspecified or ip.is_loopback


def is_allowed_storage_url(url: str, *, provider_base_url: str) -> bool:
    """Strict storage-origin allowlist + SSRF check before fetching generated media."""
    try:
        parts = urlsplit(url)
        host = (parts.hostname or "").lower().rstrip(".")
        _ = parts.port
    except ValueError:
        return False

    if not host or parts.username is not None or parts.password is not None or "@" in parts.netloc:
        return False
    if parts.scheme not in ("http", "https"):
        return False

    try:
        provider_parts = urlsplit(provider_base_url)
        provider_host = (provider_parts.hostname or "").lower().rstrip(".")
    except ValueError:
        provider_host = ""

    # Allow loopback media downloads ONLY when the provider itself is loopback (local gateways/tests).
    if _is_loopback(host):
        return _is_loopback(provider_host) and host == provider_host

    # Remote storage fetches MUST use HTTPS and MUST never target private/link-local/metadata IPs.
    if parts.scheme != "https":
        return False
    if _is_forbidden_ip_literal(host):
        return False

    # Same host as provider base URL
    if provider_host and host == provider_host:
        return True

    def _matches_domain(candidate: str, domain: str) -> bool:
        return candidate == domain or candidate.endswith(f".{domain}")

    # SiliconFlow official domains and OSS buckets
    if is_siliconflow("", provider_base_url):
        if (
            _matches_domain(host, "siliconflow.com")
            or _matches_domain(host, "siliconflow.cn")
            or bool(_RE_SILICONFLOW_OSS.match(host))
        ):
            return True

    # Other trusted provider media storage origins (matched strictly by provider host family)
    if host in _TRUSTED_PROVIDER_MEDIA_HOSTS or _matches_domain(host, "oaiusercontent.com"):
        if _matches_domain(provider_host, "openai.com") and (
            host == "oaidalleapiprodscus.blob.core.windows.net" or _matches_domain(host, "oaiusercontent.com")
        ):
            return True
        if _matches_domain(provider_host, "x.ai") and host in ("imgen.x.ai", "vidgen.x.ai"):
            return True
        if _matches_domain(provider_host, "googleapis.com") and host in (
            "generativelanguage.googleapis.com",
            "storage.googleapis.com",
        ):
            return True

    return False


# ------------------------------------------------------------------ video helpers & execution
def is_minimax_h_series(model_id: str) -> bool:
    return bool(_RE_MINIMAX_H.search(model_id))


def map_video_size_to_ratio(size: str) -> str:
    """Map dimensions like 1280x720->16:9, 720x1280->9:16, square->1:1."""
    clean = (size or "").strip()
    if clean in ("16:9", "9:16", "1:1", "4:3", "3:4"):
        return clean
    m = _RE_SIZE.match(clean)
    if not m:
        return "16:9"
    w, h = int(m.group(1)), int(m.group(2))
    if w <= 0 or h <= 0:
        return "16:9"
    if w == h:
        return "1:1"
    return "16:9" if w > h else "9:16"


def _resolution_from_size(size: str, explicit: str | None = None) -> str:
    if explicit and explicit.strip():
        return explicit.strip()
    m = _RE_SIZE.match(size or "")
    if m:
        short_edge = min(int(m.group(1)), int(m.group(2)))
        if short_edge >= 1080:
            return "1080P"
    return "720P"


def _model_id_and_display(model: str | DiscoveredModel) -> tuple[str, str]:
    if isinstance(model, DiscoveredModel):
        return model.id, model.display_name
    clean = model.strip()
    return clean, clean


def build_siliconflow_video_payload(
    model: str | DiscoveredModel,
    prompt: str,
    *,
    size: str = "1280x720",
    duration: int = 6,
    resolution: str | None = None,
    reference_image: str | None = None,
    negative_prompt: str | None = None,
    seed: int | None = None,
) -> dict[str, Any]:
    """Build SiliconFlow /video/submit payload for ANY video-generation model.

    Supports MiniMax H-series ({ model, prompt, duration, resolution, ratio })
    AND Wan 2.2 / Wan 2.1 / general models ({ model, prompt, image_size } +
    optional image data URL for I2V), with zero MiniMax-H3-only locks.
    """
    model_id, _ = _model_id_and_display(model)
    if not model_id:
        raise ValueError("Video model ID is required.")
    caps = resolve_model_capabilities(model)
    if "video-generation" not in caps.workflows:
        raise ValueError(f"Model {model_id!r} does not advertise the 'video-generation' workflow.")

    clean_ref = (reference_image or "").strip() or None
    if caps.video_inputs == ("image",) and not clean_ref:
        raise ValueError(f"Model {model_id!r} is image-to-video (I2V) and requires a reference image.")

    effective_size = (size or "").strip() or "1280x720"
    if is_minimax_h_series(model_id):
        payload: dict[str, Any] = {
            "model": model_id,
            "prompt": prompt,
            "duration": int(duration),
            "resolution": _resolution_from_size(effective_size, resolution),
            "ratio": map_video_size_to_ratio(effective_size),
        }
        if clean_ref:
            payload["image"] = clean_ref
    else:
        payload = {
            "model": model_id,
            "prompt": prompt,
            "image_size": effective_size,
        }
        if clean_ref:
            payload["image"] = clean_ref

    if negative_prompt and negative_prompt.strip():
        payload["negative_prompt"] = negative_prompt.strip()
    if seed is not None:
        payload["seed"] = int(seed)
    return payload


# ------------------------------------------------------------------ image helpers & execution
def uses_input_image_field(model_id: str) -> bool:
    """SiliconFlow FLUX.1-Kontext-pro/max expects `input_image`; other edit models use `image`."""
    return bool(_RE_KONTEXT_PRO_MAX.search(model_id))


def is_flux2_model(model_id: str) -> bool:
    """Keep `output_format: 'png'` for FLUX.2-* models."""
    return bool(_RE_FLUX2.search(model_id))


def build_siliconflow_image_payload(
    model: str | DiscoveredModel,
    prompt: str,
    *,
    image: str | None = None,
    image_size: str = "1024x1024",
    num_inference_steps: int | None = None,
    guidance_scale: float | None = None,
    seed: int | None = None,
) -> dict[str, Any]:
    """Build SiliconFlow /images/generations payload for ANY dynamically discovered
    image-generation or image-editing model without static model whitelists."""
    model_id, _ = _model_id_and_display(model)
    if not model_id:
        raise ValueError("Image model ID is required.")
    caps = resolve_model_capabilities(model)
    clean_image = (image or "").strip() or None
    if clean_image is not None:
        if "image-editing" not in caps.workflows and "image-generation" not in caps.workflows:
            raise ValueError(f"Model {model_id!r} does not advertise image-editing or image-generation capability.")
    else:
        if "image-generation" not in caps.workflows and "image-editing" not in caps.workflows:
            raise ValueError(f"Model {model_id!r} does not advertise image-generation capability.")

    payload: dict[str, Any] = {
        "model": model_id,
        "prompt": prompt,
        "image_size": (image_size or "").strip() or "1024x1024",
    }
    if clean_image is not None:
        if uses_input_image_field(model_id):
            payload["input_image"] = clean_image
        else:
            payload["image"] = clean_image
    if is_flux2_model(model_id):
        payload["output_format"] = "png"
    if num_inference_steps is not None:
        payload["num_inference_steps"] = int(num_inference_steps)
    if guidance_scale is not None:
        payload["guidance_scale"] = float(guidance_scale)
    if seed is not None:
        payload["seed"] = int(seed)
    return payload


def _auth_headers(
    *,
    api_key: str | None,
    kind: str = "openai-compat",
    extra_headers: dict[str, str] | None = None,
) -> dict[str, str]:
    headers: dict[str, str] = {"content-type": "application/json", "accept": "application/json"}
    if extra_headers:
        for k, v in extra_headers.items():
            clean = k.strip()
            if clean and clean.lower() not in BLOCKED_HEADER_NAMES:
                headers[clean] = v
    secret = (api_key or "").strip()
    if secret:
        if kind == "gemini":
            headers["x-goog-api-key"] = secret
        else:
            headers["authorization"] = f"Bearer {secret}"
    return headers


async def _download_bounded_bytes(
    client: httpx.AsyncClient,
    url: str,
    *,
    provider_base_url: str,
    max_bytes: int,
    secret: str,
) -> bytes:
    if not is_allowed_storage_url(url, provider_base_url=provider_base_url):
        raise ValueError("Refused to fetch generated media from a non-allowlisted storage origin.")
    chunks: list[bytes] = []
    total = 0
    try:
        async with client.stream("GET", url) as resp:
            if 300 <= resp.status_code < 400:
                raise ProviderError("Refused redirect while downloading generated media.", status=resp.status_code)
            if resp.status_code >= 400:
                body = await resp.aread()
                detail = redact_provider_text(body.decode("utf-8", "replace")[:200], extra=[secret] if secret else ())
                raise ProviderError(f"Media download HTTP {resp.status_code}: {detail}", status=resp.status_code)
            async for chunk in resp.aiter_bytes():
                total += len(chunk)
                if total > max_bytes:
                    raise ValueError(f"Downloaded media exceeds byte limit ({max_bytes} bytes).")
                chunks.append(chunk)
    except httpx.HTTPError as exc:
        detail = redact_provider_text(str(exc), extra=[secret] if secret else ())
        raise ProviderError(f"Media download failed: {detail}") from exc
    return b"".join(chunks)


async def _post_json(
    client: httpx.AsyncClient,
    url: str,
    *,
    headers: dict[str, str],
    payload: dict[str, Any],
    secret: str,
) -> Any:
    try:
        resp = await client.post(url, headers=headers, json=payload)
    except httpx.HTTPError as exc:
        detail = redact_provider_text(str(exc), extra=[secret] if secret else ())
        raise ProviderError(f"Request failed: {detail}") from exc
    if 300 <= resp.status_code < 400:
        raise ProviderError(
            "Use the final API base URL. Media requests cannot follow redirects.",
            status=resp.status_code,
        )
    if resp.status_code >= 400:
        detail = redact_provider_text(resp.text[:300], extra=[secret] if secret else ())
        raise ProviderError(f"HTTP {resp.status_code}: {detail}", status=resp.status_code)
    try:
        return resp.json()
    except ValueError as exc:
        raise ProviderError("Provider returned non-JSON response.") from exc


def _validated_gemini_model_segment(model_id: str) -> tuple[str, str]:
    bare_id = model_id.strip().removeprefix("models/")
    if (
        not bare_id
        or "/" in bare_id
        or "?" in bare_id
        or "#" in bare_id
        or ".." in bare_id
        or any(ch.isspace() or ord(ch) < 32 for ch in bare_id)
    ):
        raise ValueError(f"Invalid Gemini model ID {model_id!r}.")
    return bare_id, quote(bare_id, safe="")


async def submit_siliconflow_video(
    *,
    base_url: str,
    api_key: str | None,
    model: str | DiscoveredModel,
    prompt: str,
    size: str = "1280x720",
    duration: int = 6,
    resolution: str | None = None,
    reference_image: str | None = None,
    negative_prompt: str | None = None,
    seed: int | None = None,
    extra_headers: dict[str, str] | None = None,
    timeout_s: float = DEFAULT_MEDIA_TIMEOUT_S,
    transport: httpx.AsyncBaseTransport | None = None,
) -> VideoGenerationResult:
    """Submit a video generation request to SiliconFlow /video/submit."""
    clean_base = base_url.strip().rstrip("/")
    check_base_url("siliconflow", clean_base)
    model_id, display_model = _model_id_and_display(model)
    effective_size = (size or "").strip() or "1280x720"
    payload = build_siliconflow_video_payload(
        model,
        prompt,
        size=effective_size,
        duration=duration,
        resolution=resolution,
        reference_image=reference_image,
        negative_prompt=negative_prompt,
        seed=seed,
    )
    secret = (api_key or "").strip()
    headers = _auth_headers(api_key=secret, extra_headers=extra_headers)
    host = urlsplit(clean_base).hostname

    async with httpx.AsyncClient(
        timeout=httpx.Timeout(max(1.0, float(timeout_s))),
        follow_redirects=False,
        trust_env=not _is_loopback(host),
        transport=transport,
    ) as client:
        data = await _post_json(client, f"{clean_base}/video/submit", headers=headers, payload=payload, secret=secret)
        if not isinstance(data, dict):
            raise ProviderError("Invalid video submission response.")
        request_id = data.get("requestId") or data.get("request_id") or data.get("id")
        raw_urls: list[str] = []
        results = data.get("results")
        if isinstance(results, dict) and isinstance(results.get("videos"), list):
            for v in results["videos"]:
                if isinstance(v, dict) and isinstance(v.get("url"), str):
                    if not is_allowed_storage_url(v["url"], provider_base_url=clean_base):
                        raise ValueError("Refused non-allowlisted video storage URL.")
                    raw_urls.append(v["url"])
        status = str(data.get("status") or ("Succeed" if raw_urls else "Submitted"))
        return VideoGenerationResult(
            model=model_id,
            display_model=display_model,
            preview_label=f"{display_model} · {effective_size}",
            request_id=str(request_id) if request_id is not None else None,
            status=status,
            video_urls=tuple(raw_urls),
            raw=data,
        )


async def poll_siliconflow_video(
    *,
    base_url: str,
    api_key: str | None,
    request_id: str,
    model: str | DiscoveredModel,
    size: str = "1280x720",
    extra_headers: dict[str, str] | None = None,
    timeout_s: float = DEFAULT_MEDIA_TIMEOUT_S,
    transport: httpx.AsyncBaseTransport | None = None,
) -> VideoGenerationResult:
    """Poll SiliconFlow /video/status and validate any returned storage URLs."""
    clean_base = base_url.strip().rstrip("/")
    check_base_url("siliconflow", clean_base)
    model_id, display_model = _model_id_and_display(model)
    effective_size = (size or "").strip() or "1280x720"
    secret = (api_key or "").strip()
    headers = _auth_headers(api_key=secret, extra_headers=extra_headers)
    host = urlsplit(clean_base).hostname

    async with httpx.AsyncClient(
        timeout=httpx.Timeout(max(1.0, float(timeout_s))),
        follow_redirects=False,
        trust_env=not _is_loopback(host),
        transport=transport,
    ) as client:
        data = await _post_json(
            client,
            f"{clean_base}/video/status",
            headers=headers,
            payload={"requestId": request_id},
            secret=secret,
        )
        if not isinstance(data, dict):
            raise ProviderError("Invalid video status response.")
        urls: list[str] = []
        results = data.get("results")
        if isinstance(results, dict) and isinstance(results.get("videos"), list):
            for v in results["videos"]:
                if isinstance(v, dict) and isinstance(v.get("url"), str):
                    if not is_allowed_storage_url(v["url"], provider_base_url=clean_base):
                        raise ValueError("Refused non-allowlisted video storage URL.")
                    urls.append(v["url"])
        status = str(data.get("status") or "Unknown")
        return VideoGenerationResult(
            model=model_id,
            display_model=display_model,
            preview_label=f"{display_model} · {effective_size}",
            request_id=request_id,
            status=status,
            video_urls=tuple(urls),
            raw=data,
        )


async def generate_siliconflow_image(
    *,
    base_url: str,
    api_key: str | None,
    model: str | DiscoveredModel,
    prompt: str,
    image: str | None = None,
    image_size: str = "1024x1024",
    max_bytes: int = MAX_IMAGE_BYTES,
    extra_headers: dict[str, str] | None = None,
    timeout_s: float = DEFAULT_MEDIA_TIMEOUT_S,
    transport: httpx.AsyncBaseTransport | None = None,
) -> ImageGenerationResult:
    """Execute SiliconFlow image generation / editing and validate returned PNG/JPEG/WebP bytes."""
    clean_base = base_url.strip().rstrip("/")
    check_base_url("siliconflow", clean_base)
    model_id, display_model = _model_id_and_display(model)
    payload = build_siliconflow_image_payload(model, prompt, image=image, image_size=image_size)
    secret = (api_key or "").strip()
    headers = _auth_headers(api_key=secret, extra_headers=extra_headers)
    host = urlsplit(clean_base).hostname

    async with httpx.AsyncClient(
        timeout=httpx.Timeout(max(1.0, float(timeout_s))),
        follow_redirects=False,
        trust_env=not _is_loopback(host),
        transport=transport,
    ) as client:
        body = await _post_json(
            client,
            f"{clean_base}/images/generations",
            headers=headers,
            payload=payload,
            secret=secret,
        )
        if not isinstance(body, dict):
            raise ProviderError("Invalid image generation response.")
        items = body.get("images") or body.get("data") or []
        if not isinstance(items, list) or not items:
            raise ProviderError("Provider returned no generated images.")

        validated: list[ValidatedImage] = []
        urls: list[str] = []
        for item in items:
            if not isinstance(item, dict):
                continue
            if isinstance(item.get("b64_json"), str) and item["b64_json"].strip():
                try:
                    raw = base64.b64decode(item["b64_json"], validate=True)
                except ValueError as exc:
                    raise ValueError("Corrupt base64 image payload.") from exc
                validated.append(validate_image_bytes(raw, max_bytes=max_bytes))
            elif isinstance(item.get("url"), str) and item["url"].strip():
                img_url = item["url"].strip()
                raw = await _download_bounded_bytes(
                    client,
                    img_url,
                    provider_base_url=clean_base,
                    max_bytes=max_bytes,
                    secret=secret,
                )
                validated.append(validate_image_bytes(raw, max_bytes=max_bytes))
                urls.append(img_url)
        if not validated:
            raise ProviderError("Provider returned no usable image payloads.")
        return ImageGenerationResult(
            model=model_id,
            display_model=display_model,
            images=tuple(validated),
            urls=tuple(urls),
        )


# ------------------------------------------------------------------ universal speech, embedding, rerank
def format_speech_voice(model_id: str, voice: str, *, siliconflow: bool) -> str:
    clean_voice = (voice or "").strip()
    if siliconflow:
        if not clean_voice:
            return f"{model_id}:alex"
        if ":" in clean_voice or clean_voice.startswith("speech:"):
            return clean_voice
        return f"{model_id}:{clean_voice}"
    return clean_voice or "alloy"


async def synthesize_speech(
    *,
    base_url: str,
    api_key: str | None,
    model: str | DiscoveredModel,
    text: str,
    voice: str = "",
    response_format: str = "mp3",
    speed: float = 1.0,
    preset: str = "",
    kind: str = "openai-compat",
    extra_headers: dict[str, str] | None = None,
    max_bytes: int = MAX_AUDIO_BYTES,
    timeout_s: float = DEFAULT_MEDIA_TIMEOUT_S,
    transport: httpx.AsyncBaseTransport | None = None,
) -> SpeechSynthesisResult:
    """Execute ANY dynamically discovered TTS/speech model without static ID whitelists."""
    clean_base = base_url.strip().rstrip("/")
    check_base_url(preset or kind, clean_base)
    if not supports_speech_execution(preset, clean_base, kind):
        raise ValueError(f"Speech synthesis is not supported on provider route {preset or kind!r}.")
    model_id, _ = _model_id_and_display(model)
    if not model_id:
        raise ValueError("Speech model ID is required.")
    if isinstance(model, DiscoveredModel):
        caps = resolve_model_capabilities(model)
        if "speech" not in caps.workflows:
            raise ValueError(f"Model {model_id!r} does not advertise the 'speech' workflow.")

    sf = is_siliconflow(preset, clean_base)
    payload: dict[str, Any] = {
        "model": model_id,
        "input": text,
        "voice": format_speech_voice(model_id, voice, siliconflow=sf),
        "response_format": response_format,
        "speed": round(max(0.25, min(4.0, float(speed))), 2),
    }
    secret = (api_key or "").strip()
    headers = _auth_headers(api_key=secret, kind=kind, extra_headers=extra_headers)
    headers["accept"] = "*/*"
    host = urlsplit(clean_base).hostname

    async with httpx.AsyncClient(
        timeout=httpx.Timeout(max(1.0, float(timeout_s))),
        follow_redirects=False,
        trust_env=not _is_loopback(host),
        transport=transport,
    ) as client:
        chunks: list[bytes] = []
        total = 0
        try:
            async with client.stream("POST", f"{clean_base}/audio/speech", headers=headers, json=payload) as resp:
                if 300 <= resp.status_code < 400:
                    raise ProviderError(
                        "Use the final API base URL. Speech synthesis cannot follow redirects.",
                        status=resp.status_code,
                    )
                if resp.status_code >= 400:
                    body = await resp.aread()
                    detail = redact_provider_text(
                        body.decode("utf-8", "replace")[:300], extra=[secret] if secret else ()
                    )
                    raise ProviderError(f"HTTP {resp.status_code}: {detail}", status=resp.status_code)
                ctype = resp.headers.get("content-type", f"audio/{response_format}")
                async for chunk in resp.aiter_bytes():
                    total += len(chunk)
                    if total > max_bytes:
                        raise ValueError(f"Audio payload exceeds limit ({max_bytes} bytes).")
                    chunks.append(chunk)
        except httpx.HTTPError as exc:
            detail = redact_provider_text(str(exc), extra=[secret] if secret else ())
            raise ProviderError(f"Speech synthesis failed: {detail}") from exc
        audio = b"".join(chunks)
        if not audio:
            raise ProviderError("Provider returned empty audio payload.")
        return SpeechSynthesisResult(model=model_id, audio=audio, content_type=ctype)


async def create_embeddings(
    *,
    base_url: str,
    api_key: str | None,
    model: str | DiscoveredModel,
    inputs: str | Sequence[str],
    kind: str = "openai-compat",
    preset: str = "",
    extra_headers: dict[str, str] | None = None,
    timeout_s: float = DEFAULT_MEDIA_TIMEOUT_S,
    transport: httpx.AsyncBaseTransport | None = None,
) -> EmbeddingResult:
    """Execute ANY dynamically discovered embedding model without static ID whitelists."""
    clean_base = base_url.strip().rstrip("/")
    check_base_url(preset or kind, clean_base)
    model_id, _ = _model_id_and_display(model)
    if not model_id:
        raise ValueError("Embedding model ID is required.")
    if isinstance(model, DiscoveredModel):
        caps = resolve_model_capabilities(model)
        if "embedding" not in caps.workflows:
            raise ValueError(f"Model {model_id!r} does not advertise the 'embedding' workflow.")

    texts = [inputs] if isinstance(inputs, str) else list(inputs)
    if not texts:
        raise ValueError("At least one input text is required for embeddings.")

    secret = (api_key or "").strip()
    headers = _auth_headers(api_key=secret, kind=kind, extra_headers=extra_headers)
    host = urlsplit(clean_base).hostname

    async with httpx.AsyncClient(
        timeout=httpx.Timeout(max(1.0, float(timeout_s))),
        follow_redirects=False,
        trust_env=not _is_loopback(host),
        transport=transport,
    ) as client:
        if kind == "gemini":
            bare_id, encoded_id = _validated_gemini_model_segment(model_id)
            if len(texts) == 1:
                url = f"{clean_base}/models/{encoded_id}:embedContent"
                payload: dict[str, Any] = {
                    "model": f"models/{bare_id}",
                    "content": {"parts": [{"text": texts[0]}]},
                }
            else:
                url = f"{clean_base}/models/{encoded_id}:batchEmbedContents"
                payload = {
                    "requests": [{"model": f"models/{bare_id}", "content": {"parts": [{"text": t}]}} for t in texts]
                }
            body = await _post_json(client, url, headers=headers, payload=payload, secret=secret)
            vectors: list[tuple[float, ...]] = []
            if isinstance(body, dict) and isinstance(body.get("embedding"), dict):
                vals = body["embedding"].get("values") or []
                vectors.append(tuple(float(x) for x in vals))
            elif isinstance(body, dict) and isinstance(body.get("embeddings"), list):
                for row in body["embeddings"]:
                    if isinstance(row, dict) and isinstance(row.get("values"), list):
                        vectors.append(tuple(float(x) for x in row["values"]))
            return EmbeddingResult(model=bare_id, embeddings=tuple(vectors))

        payload = {"model": model_id, "input": texts if len(texts) > 1 else texts[0]}
        body = await _post_json(client, f"{clean_base}/embeddings", headers=headers, payload=payload, secret=secret)
        rows = body.get("data") if isinstance(body, dict) else None
        if not isinstance(rows, list):
            raise ProviderError("Invalid embeddings response.")
        rows_sorted = sorted(rows, key=lambda r: int(r.get("index", 0)) if isinstance(r, dict) else 0)
        vectors = []
        for row in rows_sorted:
            if isinstance(row, dict) and isinstance(row.get("embedding"), list):
                vectors.append(tuple(float(x) for x in row["embedding"]))
        return EmbeddingResult(model=model_id, embeddings=tuple(vectors))


async def rerank_documents(
    *,
    base_url: str,
    api_key: str | None,
    model: str | DiscoveredModel,
    query: str,
    documents: Sequence[str],
    top_n: int | None = None,
    preset: str = "",
    extra_headers: dict[str, str] | None = None,
    timeout_s: float = DEFAULT_MEDIA_TIMEOUT_S,
    transport: httpx.AsyncBaseTransport | None = None,
) -> RerankResult:
    """Execute ANY dynamically discovered rerank model without static ID whitelists."""
    clean_base = base_url.strip().rstrip("/")
    check_base_url(preset or "openai-compat", clean_base)
    model_id, _ = _model_id_and_display(model)
    if not model_id:
        raise ValueError("Rerank model ID is required.")
    if isinstance(model, DiscoveredModel):
        caps = resolve_model_capabilities(model)
        if "rerank" not in caps.workflows:
            raise ValueError(f"Model {model_id!r} does not advertise the 'rerank' workflow.")
    docs = list(documents)
    if not docs:
        raise ValueError("At least one document is required for rerank.")

    payload: dict[str, Any] = {
        "model": model_id,
        "query": query,
        "documents": docs,
    }
    if top_n is not None and top_n > 0:
        payload["top_n"] = int(top_n)

    secret = (api_key or "").strip()
    headers = _auth_headers(api_key=secret, extra_headers=extra_headers)
    host = urlsplit(clean_base).hostname

    async with httpx.AsyncClient(
        timeout=httpx.Timeout(max(1.0, float(timeout_s))),
        follow_redirects=False,
        trust_env=not _is_loopback(host),
        transport=transport,
    ) as client:
        body = await _post_json(client, f"{clean_base}/rerank", headers=headers, payload=payload, secret=secret)
        raw_results = body.get("results") if isinstance(body, dict) else None
        if not isinstance(raw_results, list):
            raise ProviderError("Invalid rerank response.")
        items: list[RerankItem] = []
        for row in raw_results:
            if not isinstance(row, dict):
                continue
            idx = int(row.get("index", 0) or 0)
            raw_score = row.get("relevance_score")
            if raw_score is None:
                raw_score = row.get("score")
            score = float(raw_score) if raw_score is not None else 0.0
            doc_obj = row.get("document")
            if isinstance(doc_obj, dict):
                doc_text = str(doc_obj.get("text")) if doc_obj.get("text") is not None else None
            elif isinstance(doc_obj, str):
                doc_text = doc_obj
            elif 0 <= idx < len(docs):
                doc_text = docs[idx]
            else:
                doc_text = None
            items.append(RerankItem(index=idx, relevance_score=score, document=doc_text))
        items.sort(key=lambda item: item.relevance_score, reverse=True)
        return RerankResult(model=model_id, results=tuple(items))
