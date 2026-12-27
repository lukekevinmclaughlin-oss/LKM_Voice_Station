"""Dynamic multi-provider model discovery, capability classification, and refresh selection.

Discovers 100% of models unlocked by an API key across SiliconFlow (parallel
multi-subtype + type queries), Google Gemini (paginated pageSize=1000 without
dropping Imagen/Veo/embedding/TTS models), Anthropic (paginated limit=1000),
OpenAI / OpenAI Responses, OpenRouter, xAI, DeepSeek, KIE, and any
OpenAI-compatible gateway.
"""

from __future__ import annotations

import asyncio
import re
from dataclasses import dataclass
from typing import Any, Literal, Sequence
from urllib.parse import quote, urlsplit

import httpx

from ..config import _is_loopback, check_base_url
from ..redact import redact_provider_text
from .base import ProviderError

Workflow = Literal[
    "video-generation",
    "image-generation",
    "image-editing",
    "speech",
    "embedding",
    "rerank",
    "typed-decision",
]
VideoInput = Literal["text", "image"]
CategoryFilter = Literal["all", "chat", "image", "video", "voice", "search"]

WORKFLOW_ORDER: tuple[Workflow, ...] = (
    "image-generation",
    "image-editing",
    "video-generation",
    "speech",
    "embedding",
    "rerank",
    "typed-decision",
)
VIDEO_INPUT_ORDER: tuple[VideoInput, ...] = ("text", "image")
CATEGORY_FILTERS: tuple[CategoryFilter, ...] = ("all", "chat", "image", "video", "voice", "search")

DEFAULT_MAX_PAGES = 10
DISCOVERY_TIMEOUT_S = 20.0
ANTHROPIC_VERSION = "2023-06-01"

BLOCKED_HEADER_NAMES = frozenset(
    {"authorization", "x-api-key", "api-key", "x-goog-api-key", "proxy-authorization", "content-type", "host"}
)

# SiliconFlow parallel discovery queries (bare /models + subtype & type queries).
SILICONFLOW_SUBTYPE_QUERIES: tuple[tuple[str | None, str | None], ...] = (
    (None, None),
    ("sub_type", "chat"),
    ("sub_type", "text-to-image"),
    ("sub_type", "image-to-image"),
    ("sub_type", "text-to-video"),
    ("sub_type", "image-to-video"),
    ("sub_type", "text-to-speech"),
    ("sub_type", "embedding"),
    ("sub_type", "reranker"),
    ("type", "image"),
    ("type", "video"),
    ("type", "audio"),
)

# ------------------------------------------------------------------ regex heuristics
_RE_TYPED_DECISION = re.compile(
    r"(?:^|[/:_-])(?:kev-4b|gemini-decision(?:-[0-9a-z.-]+)?|jev(?:-[0-9a-z.-]+)?|nemotron[^/]*decision)",
    re.I,
)
_RE_WAN_TI2V = re.compile(r"wan[^/]*(?:^|[-_./])(?:ti2v|v2v)(?:$|[-_./])", re.I)
_RE_WAN_T2V = re.compile(r"wan[^/]*(?:^|[-_./])t2v(?:$|[-_./])", re.I)
_RE_WAN_I2V = re.compile(r"wan[^/]*(?:^|[-_./])i2v(?:$|[-_./])", re.I)
_RE_WAN_DUAL = re.compile(r"wan[^/]*2\.[12]", re.I)
_RE_TOKEN_TI2V = re.compile(r"(?:^|[^a-z0-9])ti2v(?:$|[^a-z0-9])", re.I)
_RE_TOKEN_I2V = re.compile(r"(?:^|[^a-z0-9])i2v(?:$|[^a-z0-9])", re.I)
_RE_TOKEN_T2V = re.compile(r"(?:^|[^a-z0-9])t2v(?:$|[^a-z0-9])", re.I)
_RE_VIDEO_GENERAL = re.compile(
    r"(?:minimax[-_]?h\d+|minimax[-_]?video|hailuo|hunyuanvideo|cogvideo|ltx[-_]?video|"
    r"(?:^|[/:_-])sora(?:[-_.]|$|\d)|(?:^|[/:_-])veo(?:[-_.]|\d|$)|grok-imagine-video|"
    r"(?:^|[/:_-])kling(?:[-_.]|\d)|seedance|runway[-_]?gen|luma[-_]?ray|pika[-_]?video)",
    re.I,
)
_RE_IMAGE_EDIT = re.compile(
    r"(?:kontext|image[-_]?edit|qwen-image-edit|flux\.2(?:[-_.]|$)|gpt-image|inpaint|img2img|i2i)",
    re.I,
)
_RE_IMAGE_GEN = re.compile(
    r"(?:(?:^|[/:_-])flux(?:[-_.]|\d|$)|kontext|qwen-image|z-image|moss-image|kolors|"
    r"(?:^|[/:_-])sdxl|stable-diffusion|dall-e|gpt-image|(?:^|[/:_-])imagen(?:[-_.]|\d|$)|"
    r"grok-2-image|grok-imagine(?:-image)?(?:$|-|\d)|seedream|recraft|ideogram|midjourney|"
    r"4o-image|nano-banana)",
    re.I,
)
_RE_GEMINI_MULTIMODAL_IMAGE = re.compile(r"gemini-[^/]*image", re.I)
_RE_RERANK = re.compile(r"(?:reranker|rerank)", re.I)
_RE_EMBEDDING = re.compile(
    r"(?:embedding|bge-|text-embedding|bce-embedding|jina-embed|mistral-embed|voyage-|embed-)",
    re.I,
)
_RE_ASR_ONLY = re.compile(
    r"(?:sensevoice|whisper|transcribe|telespeech|paraformer|(?:^|[/:_-])asr(?:[-_.]|$)|(?:^|[/:_-])stt(?:[-_.]|$))",
    re.I,
)
_RE_SPEECH_TTS = re.compile(
    r"(?:cosyvoice|fish-speech|indextts|(?:^|[/:_-])tts(?:[-_.]|\d|$)|-tts(?:[-_.]|$)|_tts(?:[-_.]|$)|"
    r"moss-tts|gpt-4o-mini-tts|kokoro|orpheus-tts|playai-tts|f5-tts|elevenlabs|suno)",
    re.I,
)
_RE_VISION_HINT = re.compile(
    r"(?:vision|-vl(?:[-_.]|$)|_vl|vl-|llava|pixtral|minicpm-v|internvl|claude-3|claude-4|claude-5|"
    r"claude-haiku|claude-sonnet|claude-opus|gpt-4o|gpt-4\.1|gpt-5|gpt-6|o3|o4|gemini-|gemma-3|gemma-4|"
    r"grok-2-vision|grok-3|grok-4|deepseek-flash|deepseek-vl|qwen2\.5-vl|qwen3-vl|qwen3\.5)",
    re.I,
)

_NON_SPEECH_PRESETS = frozenset({"anthropic", "deepseek", "google", "gemini-native", "openrouter", "mistral", "xai"})
_NON_SPEECH_DOMAINS = (
    "generativelanguage.googleapis.com",
    "openrouter.ai",
    "api.anthropic.com",
    "api.deepseek.com",
    "api.mistral.ai",
    "api.x.ai",
)


def _host_matches_domain(host: str, domain: str) -> bool:
    return host == domain or host.endswith(f".{domain}")


def is_siliconflow(preset: str = "", base_url: str = "") -> bool:
    """True when the connection targets SiliconFlow international or CN APIs."""
    p = (preset or "").strip().lower()
    if p in ("siliconflow", "siliconflow-cn"):
        return True
    try:
        host = (urlsplit(base_url).hostname or "").lower().rstrip(".")
    except ValueError:
        host = ""
    return _host_matches_domain(host, "siliconflow.com") or _host_matches_domain(host, "siliconflow.cn")


def supports_speech_execution(preset: str = "", base_url: str = "", kind: str = "openai-compat") -> bool:
    """Guard speech/TTS execution routes to endpoints that implement /audio/speech."""
    if is_siliconflow(preset, base_url):
        return True
    p = (preset or "").strip().lower()
    if p in _NON_SPEECH_PRESETS:
        return False
    try:
        host = (urlsplit(base_url).hostname or "").lower().rstrip(".")
    except ValueError:
        host = ""
    if host and any(_host_matches_domain(host, d) for d in _NON_SPEECH_DOMAINS):
        return False
    if kind in ("anthropic", "gemini"):
        return False
    return kind in ("openai-compat", "openai-responses")


def _ordered_workflows(items: Sequence[str]) -> list[Workflow]:
    valid = {w for w in items if w in WORKFLOW_ORDER}
    return [w for w in WORKFLOW_ORDER if w in valid]


def _ordered_video_inputs(items: Sequence[str]) -> list[VideoInput]:
    valid = {v for v in items if v in VIDEO_INPUT_ORDER}
    return [v for v in VIDEO_INPUT_ORDER if v in valid]


@dataclass
class DiscoveredModel:
    """A discovered provider model with optional dynamic capability metadata."""

    id: str
    name: str | None = None
    context_length: int | None = None
    vision: bool | None = None
    workflows: list[Workflow] | None = None
    video_inputs: list[VideoInput] | None = None
    chat: bool | None = None

    @property
    def display_name(self) -> str:
        if self.name and self.name != self.id:
            return self.name
        return self.id

    def to_dict(self) -> dict[str, Any]:
        out: dict[str, Any] = {"id": self.id}
        if self.name is not None:
            out["name"] = self.name
        if self.context_length is not None:
            out["contextLength"] = self.context_length
        if self.vision is not None:
            out["vision"] = self.vision
        if self.workflows is not None:
            out["workflows"] = list(self.workflows)
        if self.video_inputs is not None:
            out["videoInputs"] = list(self.video_inputs)
        if self.chat is not None:
            out["chat"] = self.chat
        return out

    @classmethod
    def from_dict(cls, data: dict[str, Any]) -> DiscoveredModel:
        ctx = data.get("contextLength")
        if ctx is None:
            ctx = data.get("context_length")
        raw_workflows = data.get("workflows")
        workflows = _ordered_workflows(raw_workflows) if isinstance(raw_workflows, list) else None
        raw_vinputs = data.get("videoInputs")
        if raw_vinputs is None:
            raw_vinputs = data.get("video_inputs")
        video_inputs = _ordered_video_inputs(raw_vinputs) if isinstance(raw_vinputs, list) else None
        chat_val = data.get("chat") if isinstance(data.get("chat"), bool) else None
        vision_val = data.get("vision") if isinstance(data.get("vision"), bool) else None
        return cls(
            id=str(data["id"]),
            name=str(data["name"]) if isinstance(data.get("name"), str) else None,
            context_length=int(ctx) if isinstance(ctx, int) and not isinstance(ctx, bool) else None,
            vision=vision_val,
            workflows=workflows,
            video_inputs=video_inputs,
            chat=chat_val,
        )


@dataclass(frozen=True)
class ResolvedCapabilities:
    workflows: tuple[Workflow, ...]
    video_inputs: tuple[VideoInput, ...]
    chat: bool


@dataclass(frozen=True)
class SpecialistHint:
    provider_name: str
    model_id: str
    display_name: str
    badges: tuple[str, ...]
    slot_label: str
    message: str


def _static_compatibility_override(model_id: str) -> ResolvedCapabilities | None:
    """Static compatibility overrides used ONLY when dynamic metadata is absent."""
    if _RE_TYPED_DECISION.search(model_id):
        return ResolvedCapabilities(workflows=("typed-decision",), video_inputs=(), chat=False)
    return None


def infer_capabilities_from_id(model_id: str) -> ResolvedCapabilities:
    """Safe ID fallback heuristics when provider endpoints omit structured capabilities."""
    workflows: list[Workflow] = []
    video_inputs: list[VideoInput] = []
    chat = True

    if _RE_TYPED_DECISION.search(model_id):
        return ResolvedCapabilities(workflows=("typed-decision",), video_inputs=(), chat=False)

    if _RE_RERANK.search(model_id):
        return ResolvedCapabilities(workflows=("rerank",), video_inputs=(), chat=False)

    if _RE_EMBEDDING.search(model_id):
        return ResolvedCapabilities(workflows=("embedding",), video_inputs=(), chat=False)

    if _RE_WAN_TI2V.search(model_id):
        workflows.append("video-generation")
        video_inputs.extend(["text", "image"])
        chat = False
    elif _RE_WAN_I2V.search(model_id):
        workflows.append("video-generation")
        video_inputs.append("image")
        chat = False
    elif _RE_WAN_T2V.search(model_id):
        workflows.append("video-generation")
        video_inputs.append("text")
        chat = False
    elif _RE_WAN_DUAL.search(model_id) or _RE_VIDEO_GENERAL.search(model_id):
        workflows.append("video-generation")
        if _RE_TOKEN_TI2V.search(model_id):
            video_inputs.extend(["text", "image"])
        elif _RE_TOKEN_I2V.search(model_id) and not _RE_TOKEN_T2V.search(model_id):
            video_inputs.append("image")
        elif _RE_TOKEN_T2V.search(model_id) and not _RE_TOKEN_I2V.search(model_id):
            video_inputs.append("text")
        else:
            video_inputs.extend(["text", "image"])
        chat = False
    elif _RE_GEMINI_MULTIMODAL_IMAGE.search(model_id):
        workflows.extend(["image-generation", "image-editing"])
        chat = True
    elif _RE_IMAGE_EDIT.search(model_id):
        workflows.extend(["image-generation", "image-editing"])
        chat = False
    elif _RE_IMAGE_GEN.search(model_id):
        workflows.append("image-generation")
        chat = False
    elif _RE_SPEECH_TTS.search(model_id):
        workflows.append("speech")
        chat = False
    elif _RE_ASR_ONLY.search(model_id):
        chat = False

    return ResolvedCapabilities(
        workflows=tuple(_ordered_workflows(workflows)),
        video_inputs=tuple(_ordered_video_inputs(video_inputs)),
        chat=chat,
    )


def resolve_model_capabilities(model: DiscoveredModel | str) -> ResolvedCapabilities:
    """Resolve effective workflows/video_inputs/chat using the 3-tier precedence:
    (a) live discovered metadata first,
    (b) static compatibility overrides only when dynamic metadata is absent,
    (c) safe ID fallback heuristics.
    """
    if isinstance(model, str):
        model = DiscoveredModel(id=model)

    if model.workflows is not None or model.video_inputs is not None or model.chat is not None:
        fallback = infer_capabilities_from_id(model.id)
        workflows = tuple(_ordered_workflows(model.workflows)) if model.workflows is not None else fallback.workflows
        if model.video_inputs is not None:
            video_inputs = tuple(_ordered_video_inputs(model.video_inputs))
        elif "video-generation" in workflows:
            video_inputs = fallback.video_inputs or ("text",)
        else:
            video_inputs = ()
        if model.chat is not None:
            chat = model.chat
        else:
            chat = len(workflows) == 0 and fallback.chat
        return ResolvedCapabilities(workflows=workflows, video_inputs=video_inputs, chat=chat)

    override = _static_compatibility_override(model.id)
    if override is not None:
        return override

    return infer_capabilities_from_id(model.id)


def capability_badges(model: DiscoveredModel | str) -> list[str]:
    """Derive human-readable UI badges dynamically from resolved workflows."""
    caps = resolve_model_capabilities(model)
    badges: list[str] = []
    if caps.chat:
        badges.append("Chat")
    if "image-generation" in caps.workflows:
        badges.append("Image")
    if "image-editing" in caps.workflows:
        badges.append("Image edit")
    if "video-generation" in caps.workflows:
        if not caps.video_inputs or "text" in caps.video_inputs:
            badges.append("Video")
        if "image" in caps.video_inputs:
            badges.append("Video I2V")
    if "speech" in caps.workflows:
        badges.append("Voice")
    if "embedding" in caps.workflows:
        badges.append("Embed")
    if "rerank" in caps.workflows:
        badges.append("Rerank")
    if "typed-decision" in caps.workflows:
        badges.append("Decision")
    return badges


def matches_category(model: DiscoveredModel | str, category: CategoryFilter) -> bool:
    if category == "all":
        return True
    caps = resolve_model_capabilities(model)
    if category == "chat":
        return caps.chat
    if category == "image":
        return "image-generation" in caps.workflows or "image-editing" in caps.workflows
    if category == "video":
        return "video-generation" in caps.workflows
    if category == "voice":
        return "speech" in caps.workflows
    if category == "search":
        return "embedding" in caps.workflows or "rerank" in caps.workflows
    return False


def capability_summary(models: Sequence[DiscoveredModel], selected_ids: set[str] | None = None) -> dict[str, int]:
    """Compute capability counts across a catalog."""
    counts = {
        "total": len(models),
        "enabled": len(models) if selected_ids is None else sum(1 for m in models if m.id in selected_ids),
        "chat": 0,
        "image": 0,
        "video": 0,
        "voice": 0,
        "embed": 0,
        "rerank": 0,
        "decision": 0,
    }
    for m in models:
        caps = resolve_model_capabilities(m)
        if caps.chat:
            counts["chat"] += 1
        if "image-generation" in caps.workflows or "image-editing" in caps.workflows:
            counts["image"] += 1
        if "video-generation" in caps.workflows:
            counts["video"] += 1
        if "speech" in caps.workflows:
            counts["voice"] += 1
        if "embedding" in caps.workflows:
            counts["embed"] += 1
        if "rerank" in caps.workflows:
            counts["rerank"] += 1
        if "typed-decision" in caps.workflows:
            counts["decision"] += 1
    return counts


def format_capability_summary(summary: dict[str, int]) -> str:
    total = summary.get("total", 0)
    enabled = summary.get("enabled", total)
    noun = "model" if total == 1 else "models"
    head = f"{total} {noun}" if enabled == total else f"{total} {noun} ({enabled} enabled)"
    parts = [head]
    for key, label in (
        ("chat", "Chat"),
        ("image", "Image"),
        ("video", "Video"),
        ("voice", "Voice"),
        ("embed", "Embed"),
        ("rerank", "Rerank"),
        ("decision", "Decision"),
    ):
        val = summary.get(key, 0)
        if val > 0:
            parts.append(f"{val} {label}")
    return " · ".join(parts)


def specialist_slot_label(caps: ResolvedCapabilities) -> str | None:
    if "video-generation" in caps.workflows:
        return "Video"
    if "image-editing" in caps.workflows and "image-generation" not in caps.workflows:
        return "Image edit"
    if "image-generation" in caps.workflows:
        return "Image"
    if "speech" in caps.workflows:
        return "Voice / TTS"
    if "rerank" in caps.workflows:
        return "Search / Rerank"
    if "embedding" in caps.workflows:
        return "Search / Embedding"
    if "typed-decision" in caps.workflows:
        return "Typed Decision"
    return None


def chat_picker_specialist_hints(
    query: str,
    providers: Sequence[tuple[str, Sequence[DiscoveredModel]]],
) -> list[SpecialistHint]:
    """Return clear hints when searching in the Chat Model Picker matches connected specialist models."""
    needle = query.strip().lower()
    if not needle:
        return []
    hints: list[SpecialistHint] = []
    for provider_name, models in providers:
        for m in models:
            caps = resolve_model_capabilities(m)
            if caps.chat:
                continue
            slot = specialist_slot_label(caps)
            if not slot:
                continue
            haystack = f"{m.id} {m.display_name} {provider_name} {' '.join(capability_badges(m))}".lower()
            if needle in haystack:
                badges = tuple(capability_badges(m))
                badge_desc = " / ".join(badges) if badges else slot
                hints.append(
                    SpecialistHint(
                        provider_name=provider_name,
                        model_id=m.id,
                        display_name=m.display_name,
                        badges=badges,
                        slot_label=slot,
                        message=(
                            f"{m.display_name} ({provider_name}) is a {badge_desc} model — "
                            f"select it in the {slot} specialist slot."
                        ),
                    )
                )
    return hints


# ------------------------------------------------------------------ Step 2: refresh auto-avail
@dataclass(frozen=True)
class RefreshSelectionResult:
    models: list[DiscoveredModel]
    selected_model_ids: list[str]
    newly_enabled_ids: list[str]
    preserved_unchecked_ids: list[str]


def merge_refreshed_models(
    previous_models: Sequence[DiscoveredModel],
    previous_selected_ids: Sequence[str] | None,
    discovered_models: Sequence[DiscoveredModel],
    custom_model_ids: Sequence[str] = (),
) -> RefreshSelectionResult:
    """Apply refreshed discovered models while auto-enabling newly discovered IDs
    and honoring explicit user deselections of previously known models.

    - Any ID NOT in previous_available_ids is auto-enabled.
    - Any ID in previous_available_ids that was explicitly unchecked stays unchecked.
    - If the resulting active selected list is empty, all discovered models are selected.
    """
    previous_available = {m.id for m in previous_models if m.id}
    if previous_selected_ids is None:
        previous_selected = set(previous_available) | {c.strip() for c in custom_model_ids if c.strip()}
    else:
        previous_selected = {s.strip() for s in previous_selected_ids if s.strip()}

    deduped: list[DiscoveredModel] = []
    seen: set[str] = set()
    for m in discovered_models:
        if m.id and m.id not in seen:
            seen.add(m.id)
            deduped.append(m)

    next_selected: list[str] = []
    newly_enabled: list[str] = []
    preserved_unchecked: list[str] = []

    for m in deduped:
        if m.id not in previous_available:
            next_selected.append(m.id)
            newly_enabled.append(m.id)
        elif m.id in previous_selected:
            next_selected.append(m.id)
        else:
            preserved_unchecked.append(m.id)

    for raw_custom in custom_model_ids:
        cid = raw_custom.strip()
        if not cid or cid in seen:
            continue
        if cid in previous_selected:
            next_selected.append(cid)
        else:
            preserved_unchecked.append(cid)

    if not next_selected and deduped:
        next_selected = [m.id for m in deduped]
        newly_enabled = list(next_selected)
        preserved_unchecked = []

    return RefreshSelectionResult(
        models=deduped,
        selected_model_ids=next_selected,
        newly_enabled_ids=newly_enabled,
        preserved_unchecked_ids=preserved_unchecked,
    )


# ------------------------------------------------------------------ response parsing & merging
def _merge_model_entry(existing: DiscoveredModel | None, incoming: DiscoveredModel) -> DiscoveredModel:
    if existing is None:
        return incoming

    name = existing.name if (existing.name and existing.name != existing.id) else incoming.name
    ctx = max(
        (c for c in (existing.context_length, incoming.context_length) if c is not None),
        default=None,
    )
    if existing.vision is True or incoming.vision is True:
        vision: bool | None = True
    elif existing.vision is not None:
        vision = existing.vision
    else:
        vision = incoming.vision

    wf_list: list[str] = []
    if existing.workflows:
        wf_list.extend(existing.workflows)
    if incoming.workflows:
        wf_list.extend(incoming.workflows)
    workflows = (
        _ordered_workflows(wf_list) if (existing.workflows is not None or incoming.workflows is not None) else None
    )

    vi_list: list[str] = []
    if existing.video_inputs:
        vi_list.extend(existing.video_inputs)
    if incoming.video_inputs:
        vi_list.extend(incoming.video_inputs)
    video_inputs = (
        _ordered_video_inputs(vi_list)
        if (existing.video_inputs is not None or incoming.video_inputs is not None)
        else None
    )

    # Chat stays true if any source explicitly confirmed chat=True; false if specialist-only.
    if existing.chat is True or incoming.chat is True:
        chat: bool | None = True
    elif existing.chat is False or incoming.chat is False:
        chat = False
    else:
        chat = None

    return DiscoveredModel(
        id=existing.id,
        name=name,
        context_length=ctx,
        vision=vision,
        workflows=workflows,
        video_inputs=video_inputs,
        chat=chat,
    )


def _classify_openai_row(
    row: dict[str, Any],
    *,
    subtype_hint: tuple[str | None, str | None] = (None, None),
    preset: str = "",
    defer_fallback: bool = False,
) -> DiscoveredModel | None:
    raw_id = row.get("id") or row.get("name")
    if not isinstance(raw_id, str) or not raw_id.strip():
        return None
    model_id = raw_id.strip()

    display = row.get("display_name") or row.get("name")
    name = display.strip() if isinstance(display, str) and display.strip() else None

    ctx_raw = (
        row.get("context_length")
        or row.get("max_context_length")
        or row.get("context_window")
        or row.get("inputTokenLimit")
    )
    ctx = int(ctx_raw) if isinstance(ctx_raw, int) and not isinstance(ctx_raw, bool) and ctx_raw > 0 else None

    vision: bool | None = None
    workflows: list[str] = []
    video_inputs: list[str] = []
    explicit_chat: bool | None = None
    has_explicit_signal = False

    arch = row.get("architecture")
    if isinstance(arch, dict):
        in_mods = [str(m).lower() for m in (arch.get("input_modalities") or [])]
        out_mods = [str(m).lower() for m in (arch.get("output_modalities") or [])]
        if in_mods:
            vision = "image" in in_mods
        if out_mods:
            has_explicit_signal = True
            if "image" in out_mods:
                workflows.append("image-generation")
                if "image" in in_mods:
                    workflows.append("image-editing")
            if "video" in out_mods:
                workflows.append("video-generation")
                if "image" in in_mods:
                    video_inputs.append("image")
                if "text" in in_mods or not in_mods:
                    video_inputs.append("text")
            if "audio" in out_mods and "text" not in out_mods:
                workflows.append("speech")
            if "embeddings" in out_mods or "embedding" in out_mods:
                workflows.append("embedding")
            explicit_chat = "text" in out_mods

    modalities = row.get("modalities")
    if isinstance(modalities, dict):
        in_mods = [str(m).lower() for m in (modalities.get("input") or [])]
        out_mods = [str(m).lower() for m in (modalities.get("output") or [])]
        if in_mods and vision is None:
            vision = "image" in in_mods
        if out_mods:
            has_explicit_signal = True
            if "image" in out_mods:
                workflows.append("image-generation")
                if "image" in in_mods:
                    workflows.append("image-editing")
            if "video" in out_mods:
                workflows.append("video-generation")
                if "image" in in_mods:
                    video_inputs.append("image")
                if "text" in in_mods or not in_mods:
                    video_inputs.append("text")
            if "audio" in out_mods and "text" not in out_mods:
                workflows.append("speech")
            if "embeddings" in out_mods or "embedding" in out_mods:
                workflows.append("embedding")
            if explicit_chat is None:
                explicit_chat = "text" in out_mods

    # Inspect explicit SiliconFlow / gateway sub_type or type fields on the row itself.
    row_sub = str(row.get("sub_type") or row.get("subtype") or "").strip().lower()
    row_type = str(row.get("type") or "").strip().lower()
    param_key, param_val = subtype_hint
    sub_hint = param_val.lower() if param_key == "sub_type" and param_val else row_sub
    type_hint = param_val.lower() if param_key == "type" and param_val else row_type

    if sub_hint == "chat":
        has_explicit_signal = True
        explicit_chat = True
    elif sub_hint == "text-to-image":
        has_explicit_signal = True
        workflows.append("image-generation")
        explicit_chat = False
    elif sub_hint == "image-to-image":
        has_explicit_signal = True
        workflows.append("image-editing")
        explicit_chat = False
    elif sub_hint == "text-to-video":
        has_explicit_signal = True
        workflows.append("video-generation")
        video_inputs.append("text")
        explicit_chat = False
    elif sub_hint == "image-to-video":
        has_explicit_signal = True
        workflows.append("video-generation")
        video_inputs.append("image")
        explicit_chat = False
    elif sub_hint == "text-to-speech":
        has_explicit_signal = True
        workflows.append("speech")
        explicit_chat = False
    elif sub_hint == "embedding":
        has_explicit_signal = True
        workflows.append("embedding")
        explicit_chat = False
    elif sub_hint in ("reranker", "rerank"):
        has_explicit_signal = True
        workflows.append("rerank")
        explicit_chat = False
    elif type_hint == "image":
        has_explicit_signal = True
        workflows.append("image-generation")
        if _RE_IMAGE_EDIT.search(model_id):
            workflows.append("image-editing")
        explicit_chat = False
    elif type_hint == "video":
        has_explicit_signal = True
        workflows.append("video-generation")
        # Leave video_inputs unset here so authoritative ?sub_type=text-to-video / image-to-video
        # wins during merge; finalize will fall back to ID heuristics or ["text", "image"] if empty.
        explicit_chat = False
    elif type_hint == "audio":
        has_explicit_signal = True
        if not _RE_ASR_ONLY.search(model_id):
            workflows.append("speech")
        explicit_chat = False

    if defer_fallback and not has_explicit_signal:
        # Bare SiliconFlow /models row without explicit metadata: defer heuristics until after merging
        # all parallel subtype queries so authoritative subtype signals take precedence.
        return DiscoveredModel(
            id=model_id,
            name=name,
            context_length=ctx,
            vision=vision,
            workflows=None,
            video_inputs=None,
            chat=None,
        )

    if not has_explicit_signal:
        inferred = infer_capabilities_from_id(model_id)
        workflows.extend(inferred.workflows)
        video_inputs.extend(inferred.video_inputs)
        explicit_chat = inferred.chat

    # Enrich image-editing capability for Kontext/FLUX.2/Edit models when listed via image endpoint.
    if "image-generation" in workflows and _RE_IMAGE_EDIT.search(model_id):
        workflows.append("image-editing")

    if vision is None and explicit_chat is True and _RE_VISION_HINT.search(model_id):
        vision = True

    ordered_wf = _ordered_workflows(workflows)
    if "video-generation" in ordered_wf:
        if video_inputs:
            ordered_vi: list[VideoInput] | None = _ordered_video_inputs(video_inputs)
        elif defer_fallback:
            ordered_vi = None
        else:
            inferred_vi = infer_capabilities_from_id(model_id).video_inputs
            ordered_vi = list(inferred_vi) if inferred_vi else ["text", "image"]
    else:
        ordered_vi = None

    chat_final = explicit_chat if explicit_chat is not None else (len(ordered_wf) == 0)
    if preset == "anthropic" and not ordered_wf:
        chat_final = True
        if vision is None and _RE_VISION_HINT.search(model_id):
            vision = True

    return DiscoveredModel(
        id=model_id,
        name=name,
        context_length=ctx,
        vision=vision,
        workflows=ordered_wf,
        video_inputs=ordered_vi,
        chat=chat_final,
    )


def _finalize_merged_model(model: DiscoveredModel) -> DiscoveredModel:
    """Finalize a merged model after combining all pages/subtypes."""
    inferred = infer_capabilities_from_id(model.id)
    if model.workflows is None and model.chat is None:
        workflows: list[Workflow] = list(inferred.workflows)
        video_inputs: list[VideoInput] | None = list(inferred.video_inputs) if inferred.video_inputs else None
        chat = inferred.chat
    else:
        workflows = _ordered_workflows(model.workflows or [])
        if "image-generation" in workflows and _RE_IMAGE_EDIT.search(model.id) and "image-editing" not in workflows:
            workflows = _ordered_workflows([*workflows, "image-editing"])
        if "video-generation" in workflows:
            if model.video_inputs:
                video_inputs = _ordered_video_inputs(model.video_inputs)
            else:
                video_inputs = list(inferred.video_inputs) if inferred.video_inputs else ["text", "image"]
        else:
            video_inputs = None
        if model.chat is not None:
            chat = model.chat
        else:
            chat = len(workflows) == 0 and inferred.chat

    vision = model.vision
    if vision is None and chat and _RE_VISION_HINT.search(model.id):
        vision = True

    return DiscoveredModel(
        id=model.id,
        name=model.name,
        context_length=model.context_length,
        vision=vision,
        workflows=workflows,
        video_inputs=video_inputs,
        chat=chat,
    )


def _classify_gemini_row(row: dict[str, Any]) -> DiscoveredModel | None:
    raw_name = row.get("name")
    if not isinstance(raw_name, str) or not raw_name.strip():
        return None
    model_id = raw_name.strip().removeprefix("models/")
    display = row.get("displayName")
    name = display.strip() if isinstance(display, str) and display.strip() else None
    ctx_raw = row.get("inputTokenLimit")
    ctx = int(ctx_raw) if isinstance(ctx_raw, int) and not isinstance(ctx_raw, bool) and ctx_raw > 0 else None

    methods = {str(m) for m in (row.get("supportedGenerationMethods") or []) if isinstance(m, str)}
    lower = model_id.lower()

    workflows: list[str] = []
    video_inputs: list[str] = []
    chat = False
    vision: bool | None = None

    supports_generate = "generateContent" in methods
    supports_embed = bool(methods & {"embedContent", "batchEmbedContents", "embedText"})
    supports_predict = bool(methods & {"predict", "predictLongRunning", "generateImages"})

    if _RE_TYPED_DECISION.search(model_id):
        workflows.append("typed-decision")
        chat = False
        vision = False
    elif supports_embed or _RE_EMBEDDING.search(model_id):
        workflows.append("embedding")
        chat = False
        vision = False
    elif "veo" in lower or (supports_predict and "video" in lower):
        workflows.append("video-generation")
        video_inputs.extend(["text", "image"])
        chat = False
        vision = False
    elif "imagen" in lower or ("generateImages" in methods):
        workflows.append("image-generation")
        chat = False
        vision = False
    elif _RE_SPEECH_TTS.search(model_id):
        workflows.append("speech")
        chat = False
        vision = False
    elif _RE_GEMINI_MULTIMODAL_IMAGE.search(model_id):
        workflows.extend(["image-generation", "image-editing"])
        chat = supports_generate
        vision = True
    elif supports_generate or not methods:
        inferred = infer_capabilities_from_id(model_id)
        workflows.extend(inferred.workflows)
        video_inputs.extend(inferred.video_inputs)
        chat = inferred.chat
        vision = True if chat and not lower.startswith("gemma-2") else False
    else:
        # Specialist Gemini method (e.g. aqa / semantic retriever / predict): classify safely instead of dropping.
        inferred = infer_capabilities_from_id(model_id)
        workflows.extend(inferred.workflows)
        video_inputs.extend(inferred.video_inputs)
        chat = False
        vision = False

    ordered_wf = _ordered_workflows(workflows)
    ordered_vi = _ordered_video_inputs(video_inputs) if "video-generation" in ordered_wf else []
    return DiscoveredModel(
        id=model_id,
        name=name,
        context_length=ctx,
        vision=vision,
        workflows=ordered_wf,
        video_inputs=ordered_vi or None,
        chat=chat,
    )


def parse_models_page(
    payload: Any,
    *,
    kind: str = "openai-compat",
    subtype_hint: tuple[str | None, str | None] = (None, None),
    preset: str = "",
    defer_fallback: bool = False,
) -> tuple[list[DiscoveredModel], str | None]:
    """Parse one page of models and return `(models, next_cursor_or_token)`."""
    if not isinstance(payload, dict):
        return [], None

    out: list[DiscoveredModel] = []
    if kind == "gemini":
        rows = payload.get("models")
        if isinstance(rows, list):
            for row in rows:
                if isinstance(row, dict):
                    m = _classify_gemini_row(row)
                    if m is not None:
                        out.append(m)
        next_token = payload.get("nextPageToken")
        token = next_token.strip() if isinstance(next_token, str) and next_token.strip() else None
        return out, token

    rows = payload.get("data")
    if not isinstance(rows, list):
        rows = payload.get("models")
    if isinstance(rows, list):
        for row in rows:
            if isinstance(row, dict):
                m = _classify_openai_row(row, subtype_hint=subtype_hint, preset=preset, defer_fallback=defer_fallback)
                if m is not None:
                    out.append(m)

    next_cursor: str | None = None
    if payload.get("has_more") is True:
        last_id = payload.get("last_id")
        if isinstance(last_id, str) and last_id.strip():
            next_cursor = f"after_id:{last_id.strip()}"
    if next_cursor is None:
        raw_tok = payload.get("nextPageToken")
        if isinstance(raw_tok, str) and raw_tok.strip():
            next_cursor = f"pageToken:{raw_tok.strip()}"
    if next_cursor is None:
        raw_tok = payload.get("next_page_token")
        if isinstance(raw_tok, str) and raw_tok.strip():
            next_cursor = f"page_token:{raw_tok.strip()}"
    return out, next_cursor


def merge_discovered_models(batches: Sequence[Sequence[DiscoveredModel]]) -> list[DiscoveredModel]:
    """Merge models across multiple pages or subtype queries, deduplicating by ID."""
    merged: dict[str, DiscoveredModel] = {}
    for batch in batches:
        for m in batch:
            merged[m.id] = _merge_model_entry(merged.get(m.id), m)
    return sorted((_finalize_merged_model(m) for m in merged.values()), key=lambda m: m.id.lower())


def _safe_headers(
    *,
    kind: str,
    api_key: str | None,
    extra_headers: dict[str, str] | None = None,
) -> dict[str, str]:
    headers: dict[str, str] = {"accept": "application/json"}
    if extra_headers:
        for k, v in extra_headers.items():
            clean_k = k.strip()
            if clean_k and clean_k.lower() not in BLOCKED_HEADER_NAMES:
                headers[clean_k] = v
    clean_key = (api_key or "").strip()
    if kind == "anthropic":
        headers["anthropic-version"] = ANTHROPIC_VERSION
        if clean_key:
            headers["x-api-key"] = clean_key
    elif kind == "gemini":
        if clean_key:
            headers["x-goog-api-key"] = clean_key
    else:
        if clean_key:
            headers["authorization"] = f"Bearer {clean_key}"
    return headers


async def _get_json(
    client: httpx.AsyncClient,
    url: str,
    headers: dict[str, str],
    secret: str,
) -> tuple[int, Any, str]:
    try:
        resp = await client.get(url, headers=headers)
    except httpx.HTTPError as exc:
        detail = redact_provider_text(str(exc), extra=[secret] if secret else ())
        raise ProviderError(f"model discovery request failed: {detail}") from exc
    if 300 <= resp.status_code < 400:
        raise ProviderError(
            "Use the final API base URL. Model listing cannot follow redirects.",
            status=resp.status_code,
        )
    if resp.status_code >= 400:
        detail = redact_provider_text(resp.text[:300].strip(), extra=[secret] if secret else ())
        raise ProviderError(
            f"HTTP {resp.status_code}: {detail}" if detail else f"HTTP {resp.status_code}",
            status=resp.status_code,
        )
    try:
        return resp.status_code, resp.json(), ""
    except ValueError as exc:
        raise ProviderError("Provider returned non-JSON model list.") from exc


def _split_cursor(raw_cursor: str) -> tuple[str, str]:
    param, sep, val = raw_cursor.partition(":")
    if sep and param in ("after_id", "pageToken", "page_token"):
        return param, val
    return "after_id", raw_cursor


async def discover_models(
    *,
    base_url: str,
    kind: str = "openai-compat",
    preset: str = "",
    api_key: str | None = None,
    extra_headers: dict[str, str] | None = None,
    timeout_s: float = DISCOVERY_TIMEOUT_S,
    max_pages: int = DEFAULT_MAX_PAGES,
    transport: httpx.AsyncBaseTransport | None = None,
) -> list[DiscoveredModel]:
    """Dynamically discover 100% of models exposed by an API provider."""
    clean_base = base_url.strip().rstrip("/")
    check_base_url(preset or kind, clean_base)
    models_base = clean_base if clean_base.endswith("/models") else f"{clean_base}/models"
    secret = (api_key or "").strip()
    headers = _safe_headers(kind=kind, api_key=secret, extra_headers=extra_headers)
    host = urlsplit(clean_base).hostname
    page_cap = max(1, min(50, int(max_pages)))

    async with httpx.AsyncClient(
        timeout=httpx.Timeout(max(1.0, float(timeout_s))),
        follow_redirects=False,
        trust_env=not _is_loopback(host),
        transport=transport,
    ) as client:
        # 1. SiliconFlow: parallel bare /models + all subtype/type queries
        if kind in ("openai-compat", "openai-responses") and is_siliconflow(preset, clean_base):

            async def _fetch_sf(param_key: str | None, param_val: str | None) -> list[DiscoveredModel]:
                url = (
                    models_base if param_key is None else f"{models_base}?{param_key}={quote(param_val or '', safe='')}"
                )
                _, body, _ = await _get_json(client, url, headers, secret)
                parsed, _ = parse_models_page(
                    body,
                    kind=kind,
                    subtype_hint=(param_key, param_val),
                    preset="siliconflow",
                    defer_fallback=True,
                )
                return parsed

            tasks = [_fetch_sf(k, v) for k, v in SILICONFLOW_SUBTYPE_QUERIES]
            results = await asyncio.gather(*tasks, return_exceptions=True)

            bare_result = results[0]
            batches: list[list[DiscoveredModel]] = []
            for res in results:
                if isinstance(res, list):
                    batches.append(res)

            if not batches:
                if isinstance(bare_result, BaseException):
                    if isinstance(bare_result, ProviderError):
                        raise bare_result
                    raise ProviderError(str(bare_result))
                return []

            if isinstance(bare_result, ProviderError) and bare_result.status in (401, 403):
                if not any(batches):
                    raise bare_result

            return merge_discovered_models(batches)

        # 2. Google Gemini Native: pageSize=1000 + nextPageToken pagination
        if kind == "gemini":
            batches = []
            seen_tokens: set[str] = set()
            next_token: str | None = None
            for _ in range(page_cap):
                url = f"{models_base}?pageSize=1000"
                if next_token:
                    url += f"&pageToken={quote(next_token, safe='')}"
                _, body, _ = await _get_json(client, url, headers, secret)
                page_models, next_token = parse_models_page(body, kind="gemini", preset=preset)
                batches.append(page_models)
                if not next_token or next_token in seen_tokens:
                    break
                seen_tokens.add(next_token)
            return merge_discovered_models(batches)

        # 3. Anthropic: limit=1000 + has_more/after_id pagination
        if kind == "anthropic":
            batches = []
            seen_cursors: set[str] = set()
            after_id: str | None = None
            for _ in range(page_cap):
                url = f"{models_base}?limit=1000"
                if after_id:
                    _, cursor_val = _split_cursor(after_id)
                    url += f"&after_id={quote(cursor_val, safe='')}"
                _, body, _ = await _get_json(client, url, headers, secret)
                page_models, after_id = parse_models_page(body, kind="anthropic", preset="anthropic")
                batches.append(page_models)
                if not after_id or after_id in seen_cursors:
                    break
                seen_cursors.add(after_id)
            return merge_discovered_models(batches)

        # 4. OpenAI / OpenAI Responses / OpenRouter / xAI / DeepSeek / KIE / Custom compat
        batches = []
        seen_cursors = set()
        cursor: str | None = None
        for page_idx in range(page_cap):
            if page_idx == 0 or not cursor:
                url = models_base
            else:
                param_name, cursor_val = _split_cursor(cursor)
                sep = "&" if "?" in models_base else "?"
                url = f"{models_base}{sep}{param_name}={quote(cursor_val, safe='')}"
            _, body, _ = await _get_json(client, url, headers, secret)
            page_models, next_cursor = parse_models_page(body, kind=kind, preset=preset)
            batches.append(page_models)
            if not next_cursor or next_cursor in seen_cursors:
                break
            seen_cursors.add(next_cursor)
            cursor = next_cursor
        return merge_discovered_models(batches)
