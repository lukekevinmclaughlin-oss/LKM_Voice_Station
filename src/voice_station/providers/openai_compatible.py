"""OpenAI-compatible Chat Completions streaming: Ollama, LM Studio, vLLM, any
server that speaks /v1/chat/completions. OpenRouter subclasses this."""

from __future__ import annotations

from typing import AsyncIterator, Sequence
from urllib.parse import urlsplit

from ..commands import model_space
from ..config import _is_loopback
from ..redact import redact_provider_text
from ._http import sse_json
from .base import Frame, Message, ProviderError, StreamTiming, ToolSpec

OLLAMA_PORT = 11434
# Thinking off on Ollama. /v1/chat/completions reads `reasoning_effort`
# ("none" turns thinking off; GPT-OSS maps it to "low"); the native /api/chat
# reads `think`. Ollama ignores fields it does not know, so both are sent and
# whichever this Ollama version reads takes effect.
OLLAMA_THINK_OFF = {"reasoning_effort": "none", "think": False}


def build_payload(model: str, messages: list[Message], images: Sequence[Frame], max_tokens: int) -> dict:
    out: list[dict] = [{"role": m.role, "content": m.content} for m in messages]
    if images:
        if not out or out[-1]["role"] != "user":
            out.append({"role": "user", "content": ""})
        text = out[-1]["content"]
        parts: list[dict] = [{"type": "image_url", "image_url": {"url": f.data_url()}} for f in images]
        if text:
            parts.append({"type": "text", "text": text})
        out[-1]["content"] = parts
    return {
        "model": model,
        "messages": out,
        "stream": True,
        "max_tokens": max_tokens,
        "temperature": 0.2,
        "stream_options": {"include_usage": True},
    }


def is_compact_vision(vendor: str, model: str) -> bool:
    return vendor == "local-engine" and model.casefold().startswith("lfm2-vl-450m")


class OpenAICompatibleProvider:
    supports_images = True
    supports_audio_in = False
    vendor = "openai-compatible"

    def __init__(
        self,
        model: str,
        api_key: str | None,
        base_url: str,
        vendor: str | None = None,
        think_off: bool = False,
        reasoning_effort: str = "",
        extra_headers: dict[str, str] | None = None,
        extra_body: dict | None = None,
        timeout_s: float = 0.0,
        retries: int = 0,
    ):
        if vendor:
            self.vendor = vendor
        # Ollama thinking models spend seconds thinking before the first
        # command line; off unless config keeps it on (is_ollama, create).
        self.think_off = think_off
        # Config reasoning_effort, only from create() below: the OpenRouter,
        # DeepSeek and Vercel subclasses build their own and never send it.
        self.reasoning_effort = reasoning_effort.strip()
        self.model = model
        self.name = f"{self.vendor}:{model}"
        self._key = api_key
        self.base_url = base_url
        self._extra_headers = dict(extra_headers or {})
        self._extra_body = dict(extra_body or {})
        self._timeout_s = float(timeout_s or 0.0)
        self._retries = int(retries or 0)
        self.timing = StreamTiming()
        self.coordinate_space = model_space(model)

    @property
    def compact_vision(self) -> bool:
        return is_compact_vision(self.vendor, self.model)

    def for_spoken_guide(self):
        """Keep an interactive read separate from planning and explicit reasoning settings."""
        from copy import copy

        if self.compact_vision:
            spoken = copy(self)
            spoken.timing = StreamTiming()
            spoken._extra_body = {"temperature": 0.0, **self._extra_body}
            return spoken
        if (self.vendor != "local-engine" or not self.model.casefold().startswith("inkling-2-")
                or self.reasoning_effort or self.think_off
                or {"reasoning_effort", "chat_template_kwargs", "reasoning_budget"} & self._extra_body.keys()):
            return self
        # The Inkling 2 template otherwise defaults to high effort (0.9),
        # even for single-label reads. Supply the template setting just
        # for this request, without modifying a shared planner instance.
        spoken = copy(self)
        spoken._extra_body = {**self._extra_body, "chat_template_kwargs": {"reasoning_effort": "none"}}
        return spoken

    def headers(self) -> dict[str, str]:
        h = dict(self._extra_headers)
        h["content-type"] = "application/json"
        if self._key:
            h["authorization"] = f"Bearer {self._key}"
        return h

    def payload(self, messages: list[Message], images: Sequence[Frame], max_tokens: int) -> dict:
        p = build_payload(self.model, messages, images, max_tokens)
        if self._extra_body:
            for k, v in self._extra_body.items():
                if k not in ("model", "messages", "tools", "stream"):
                    p[k] = v
        if self.think_off:
            p.update(OLLAMA_THINK_OFF)
        elif self.reasoning_effort:
            p["reasoning_effort"] = self.reasoning_effort
        return p

    async def stream(
        self,
        messages: list[Message],
        *,
        images: Sequence[Frame] = (),
        tools: Sequence[ToolSpec] = (),
        max_tokens: int = 800,
    ) -> AsyncIterator[str]:
        if not self.base_url:
            raise ProviderError(f"no base URL for {self.vendor}")
        self.timing = StreamTiming()
        async for ev in sse_json(
            f"{self.base_url}/chat/completions",
            headers=self.headers(),
            payload=self.payload(messages, images, max_tokens),
            timing=self.timing,
            base_url=self.base_url,
            model_spec=self.name,
            timeout_s=self._timeout_s,
            retries=self._retries,
        ):
            if "error" in ev:
                err = ev["error"]
                msg = err.get("message", "") if isinstance(err, dict) else str(err)
                raise ProviderError(f"{self.vendor} error: {redact_provider_text(msg)[:200]}")
            for choice in ev.get("choices") or []:
                text = (choice.get("delta") or {}).get("content")
                if text:
                    self.timing.mark_token()
                    yield text
                if choice.get("finish_reason") == "length":
                    self.timing.truncated = True
            usage = ev.get("usage")
            if usage:
                self.timing.input_tokens = usage.get("prompt_tokens")
                self.timing.output_tokens = usage.get("completion_tokens")
        self.timing.mark_done()


def is_ollama(vendor: str, base_url: str) -> bool:
    """The `ollama:` spec, or any compatible spec at Ollama's port on this Mac."""
    if vendor == "ollama":
        return True
    try:
        parts = urlsplit(base_url)
        return parts.port == OLLAMA_PORT and _is_loopback(parts.hostname)
    except ValueError:
        return False


def create(model: str, config, vendor: str = "openai-compatible") -> OpenAICompatibleProvider:
    key_vendor = vendor if vendor in config.key_envs else "openai-compatible"
    base_url = config.base_url(vendor)
    think_off = is_ollama(vendor, base_url) and not config.ollama_think(model)
    return OpenAICompatibleProvider(
        model,
        config.api_key(key_vendor),
        base_url,
        vendor=vendor,
        think_off=think_off,
        reasoning_effort=config.reasoning_effort,
        extra_headers=config.safe_extra_headers() if hasattr(config, "safe_extra_headers") else None,
        extra_body=config.safe_extra_body() if hasattr(config, "safe_extra_body") else None,
        timeout_s=getattr(config, "request_timeout_s", 0.0),
        retries=getattr(config, "request_retries", 0),
    )
