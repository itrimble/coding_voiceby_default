"""Turn an agent's final reply into one or two short sentences worth saying aloud.

Rules (from the voice-stack spec):
- Prefer the line the agent wrote for this: "Spoken summary: ...".
- Otherwise take the first two plain-prose sentences.
- Never speak code, file paths, URLs or markdown symbols.
- Say nothing when the reply is only code, or too short to be worth it.

Pure functions, standard library only, so every harness adapter can share it.
"""
import re

MAX_SENTENCES = 2
MAX_CHARS = 320
MIN_CHARS = 25  # shorter than this ("Done.", "OK") is not worth interrupting for

_SPOKEN = re.compile(
    r"^[\s>*_#-]*(?:\*\*|__)?spoken[ _-]?summary(?:\*\*|__)?\s*:\s*(?:\*\*|__)?\s*(?P<text>.+)$",
    re.IGNORECASE | re.MULTILINE,
)
_FENCE = re.compile(r"```.*?(```|\Z)|~~~.*?(~~~|\Z)", re.DOTALL)
_INLINE_CODE = re.compile(r"`[^`\n]*`")
_URL = re.compile(r"\b(?:https?|file|ssh)://\S+|\bwww\.\S+", re.IGNORECASE)
_MD_LINK = re.compile(r"\[([^\]]+)\]\([^)]*\)")
# Absolute, home and relative paths, and bare file names with an extension.
_PATH = re.compile(
    r"(?<![\w])(?:~|\.{1,2})?/(?:[\w.@+-]+/?)+"          # /a/b, ~/a, ./a, ../a
    r"|(?<![\w/])(?:[\w.-]+/)+[\w.-]+"                    # a/b/c.py
    r"|(?<![\w/])[\w-]+\.(?:py|js|ts|tsx|jsx|json|toml|ya?ml|md|sh|swift|rs|go|c|h|cpp|txt|plist|lock|html|css|wav|mp3|png|jpg)\b(?::\d+)?",
    re.IGNORECASE,
)
_TABLE_ROW = re.compile(r"^\s*\|.*\|\s*$", re.MULTILINE)
_HEADING = re.compile(r"^\s{0,3}#{1,6}\s.*$", re.MULTILINE)  # drop heading lines
_BULLET = re.compile(r"^\s*(?:[-*+]|\d+[.)])\s+", re.MULTILINE)
_EMPH = re.compile(r"(\*\*|__|\*|_|~~)(?=\S)(.+?)(?<=\S)\1")
_SENTENCE_END = re.compile(r"(?<=[.!?])\s+(?=[A-Z0-9\"'(])")
_SPACES = re.compile(r"[ \t]+")


def clean_for_speech(text):
    """Strip things that sound bad when read aloud. Keeps ordinary words."""
    text = _MD_LINK.sub(r"\1", text)
    text = _URL.sub("", text)
    text = _INLINE_CODE.sub("", text)
    text = _PATH.sub("", text)
    text = _EMPH.sub(r"\2", text)
    text = re.sub(r"[*_#`>|\[\]{}<>]", "", text)
    text = re.sub(r"\s+([,.;:!?])", r"\1", text)      # "the  ." -> "the."
    text = re.sub(r"([,;:])\s*(?=[,.;:!?])", "", text)  # dangling commas
    text = re.sub(r"\(\s*\)", "", text)
    text = _SPACES.sub(" ", text)
    return text.strip(" ,;:-\n")


def _first_sentences(prose, limit=MAX_SENTENCES):
    parts = [p.strip() for p in _SENTENCE_END.split(prose) if p.strip()]
    return " ".join(parts[:limit])


def _cap(text, max_chars=MAX_CHARS):
    if len(text) <= max_chars:
        return text
    cut = text[:max_chars]
    stop = max(cut.rfind(". "), cut.rfind("! "), cut.rfind("? "))
    if stop > max_chars // 3:
        return cut[: stop + 1]
    return cut.rsplit(" ", 1)[0].rstrip(",;:") + "."


def spoken_summary(reply):
    """Return the text to speak for this reply, or "" to stay quiet."""
    if not reply or not reply.strip():
        return ""
    found = _SPOKEN.findall(reply)
    if found:
        # The agent's own summary line wins; use the last one if it wrote several.
        text = clean_for_speech(found[-1])
        return _cap(_first_sentences(text)) if text else ""

    prose = _FENCE.sub("\n", reply)
    prose = _TABLE_ROW.sub("", prose)
    prose = _HEADING.sub("", prose)
    prose = _BULLET.sub("", prose)
    # Join wrapped lines, keep paragraph breaks as sentence breaks.
    paragraphs = [" ".join(p.split()) for p in re.split(r"\n\s*\n", prose)]
    paragraphs = [p for p in paragraphs if p]
    if not paragraphs:
        return ""
    text = clean_for_speech(" ".join(p if p[-1] in ".!?" else p + "." for p in paragraphs))
    text = _first_sentences(text)
    if len(text) < MIN_CHARS or not re.search(r"[A-Za-z]{3}", text):
        return ""
    return _cap(text)
