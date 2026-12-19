"""What a push-to-talk recording asks for, before anything is planned.

  heard_speech(pcm, rate)   False for silence: nothing is transcribed (or sent
                            to a cloud speech service) for a recording without
                            a single loud enough moment
  clean_transcript(text)    drops the non-speech tags speech-to-text writes for
                            noise ("[BLANK_AUDIO]", "(coughing)", "[gunshot]", "♪")
  is_stop(text)             True when the whole utterance is a stop word
                            ("stop", "arrête", "توقف" ...): the session stops
                            the running task instead of starting a new one

Stop words are whole utterances only, so "stop the timer" stays a task.
"""

from __future__ import annotations

import re
import unicodedata

from .vad import rms_dbfs

# Quieter than this in every 30 ms window: digital or near silence. Far below
# speech from any microphone (about -40 to -15 dBFS), so a quiet speaker
# still gets through; a noisy room does too and is left to the transcript check.
SILENCE_DBFS = -55.0
_WINDOW_S = 0.03


def heard_speech(pcm: bytes, rate: int) -> bool:
    step = max(2, int(rate * _WINDOW_S) * 2)
    return any(rms_dbfs(pcm[i : i + step]) > SILENCE_DBFS for i in range(0, len(pcm), step))


# [BLANK_AUDIO], [ Silence ], (coughs), (music), *laughs*, ♪ ... ♪
_TAGS = re.compile(r"\[[^\]]*\]|\([^)]*\)|\*[^*]*\*|[♪♫]+")


def clean_transcript(text: str) -> str:
    """The spoken words only; "" when the transcript holds nothing but noise tags."""
    words = _TAGS.sub(" ", text or "")
    if not any(unicodedata.category(ch)[0] in "LN" for ch in words):
        return ""
    return " ".join(words.split())


def _norm(text: str) -> str:
    """Lower case, no punctuation except ' and -, no combining marks (Arabic
    short vowels, decomposed accents), single spaces."""
    s = unicodedata.normalize("NFD", text.replace("’", "'").lower())
    s = "".join(
        " " if unicodedata.category(ch)[0] == "P" and ch not in "'-" else ch
        for ch in s
        if unicodedata.category(ch) != "Mn"
    )
    return " ".join(s.split()).strip(" '-")


_STOP_WORDS = {
    # English
    "stop",
    "stop it",
    "stop now",
    "stop that",
    "stop stop",
    "cancel",
    "cancel that",
    "cancel it",
    "abort",
    "halt",
    "never mind",
    "nevermind",
    "freeze",
    # French
    "arrête",
    "arrete",
    "arrêtez",
    "arretez",
    "arrête-toi",
    "arrête toi",
    "arrête ça",
    "stoppe",
    "annule",
    "annuler",
    # Spanish, Portuguese
    "para",
    "pare",
    "detente",
    "alto",
    "cancela",
    "basta",
    "parar",
    # German
    "stopp",
    "abbrechen",
    "aufhören",
    "hör auf",
    # Arabic (with and without the article and hamza forms)
    "توقف",
    "وقف",
    "قف",
    "أوقف",
    "اوقف",
    "كفى",
    "إلغاء",
    "الغاء",
    "ألغ",
    "الغ",
    # Hindi, Chinese, Japanese, Korean, Russian
    "रुको",
    "बंद करो",
    "रुक जाओ",
    "停",
    "停止",
    "停下",
    "别动",
    "取消",
    "止めて",
    "やめて",
    "ストップ",
    "止まれ",
    "멈춰",
    "그만",
    "정지",
    "стоп",
    "остановись",
    "хватит",
    "отмена",
}
_STOP_WORDS = {_norm(w) for w in _STOP_WORDS}
_POLITE = r"hey|ok|okay|please|voice[- ]station|s'il te plait|por favor|bitte|من فضلك"
_LEAD = re.compile(rf"^(?:(?:{_POLITE})\s+)+")
_TRAIL = re.compile(rf"(?:\s+(?:{_POLITE}))+$")


def is_stop(text: str) -> bool:
    s = _norm(clean_transcript(text))
    s = _TRAIL.sub("", _LEAD.sub("", s)).strip()
    if s in _STOP_WORDS:
        return True
    # "stop, stop" / "arrête arrête"
    parts = s.split()
    return len(parts) in (2, 3) and len(set(parts)) == 1 and parts[0] in _STOP_WORDS


def _word_spans(text: str) -> list[tuple[str, int, int]]:
    """Word tokens as (normalized_alnum_lowercase, start_idx, end_idx) in `text`."""
    out: list[tuple[str, int, int]] = []
    n = len(text)
    i = 0
    while i < n:
        cat = unicodedata.category(text[i])
        if cat[0] in ("L", "N"):
            start = i
            i += 1
            while i < n:
                c = unicodedata.category(text[i])
                if c[0] in ("L", "N") or c == "Mn":
                    i += 1
                else:
                    break
            raw = unicodedata.normalize("NFD", text[start:i].lower())
            word = "".join(ch for ch in raw if unicodedata.category(ch)[0] in ("L", "N"))
            if word:
                out.append((word, start, i))
        else:
            i += 1
    return out


DEFAULT_WAKE_PHRASE = "Station"
_WAKE_SEP_CHARS = " \t\r\n,:;!?.-—–"


def match_wake_phrase(text: str, wake_phrase: str) -> tuple[bool, str]:
    """Match `wake_phrase` case-insensitively and ignoring punctuation, either
    as a prefix or anywhere inside `text`. Returns (matched, remainder_after)."""
    cleaned = clean_transcript(text)
    if not cleaned:
        return False, ""
    phrase_words = [w for w, _, _ in _word_spans(wake_phrase or "")]
    if not phrase_words:
        return False, ""
    target = "".join(phrase_words)
    spans = _word_spans(cleaned)
    for i in range(len(spans)):
        acc = ""
        for j in range(i, len(spans)):
            acc += spans[j][0]
            if acc == target:
                rem = cleaned[spans[j][2] :].lstrip(_WAKE_SEP_CHARS).strip()
                if not any(unicodedata.category(ch)[0] in ("L", "N") for ch in rem):
                    rem = ""
                return True, rem
            if len(acc) >= len(target) or not target.startswith(acc):
                break
    return False, ""


_CONFIRM_APPROVE = frozenset(
    {"confirm", "confirmed", "yes", "yeah", "yep", "approve", "approved", "allow", "proceed", "go ahead"}
)
_CONFIRM_DENY = frozenset(
    {"cancel", "no", "nope", "stop", "deny", "denied", "reject", "abort", "dont", "don't", "do not", "never mind", "nevermind"}
)


def spoken_confirmation(text: str, wake_phrase: str = "") -> bool | None:
    """When a confirmation is pending and auto_allow is off: True for spoken
    approval ('confirm', 'yes', ...), False for denial ('cancel', 'no',
    'stop', ...), None for unrelated speech."""
    cleaned = clean_transcript(text)
    if not cleaned:
        return None
    candidates = [cleaned]
    if wake_phrase:
        matched, rem = match_wake_phrase(cleaned, wake_phrase)
        if matched and rem:
            candidates.append(rem)
    for cand in candidates:
        n = _norm(cand)
        stripped = _TRAIL.sub("", _LEAD.sub("", n)).strip()
        for form in (n, stripped):
            if form in _CONFIRM_APPROVE:
                return True
            if form in _CONFIRM_DENY:
                return False
        if is_stop(cand):
            return False
    return None
