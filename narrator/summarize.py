"""Turn an agent's final reply into one or two short sentences worth saying aloud.

Rules (from the voice-stack spec):
- Prefer the line the agent wrote for this: "Spoken summary: ...".
- The line may open with a short topic in square brackets ("[NAS backup] ..."): it becomes
  part of the spoken label, not the sentence.
- Otherwise: the first plain-prose sentence (the outcome), plus the last sentence that asks
  the person for something ("tell me...", "run this...", "Next: ...", a question), because
  agents usually put the ask at the end. Sentences with code are skipped, never cut up.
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
_TOPIC = re.compile(r"^\s*\[([^\]\n]{1,40})\]\s*[-:\u2013\u2014]?\s*")
_ASK = re.compile(
    r"\b(?:please|I need you|need(?:s)? you|tell me|let me know|say (?:so|the word|which|whether|yes)|run this|"
    r"your (?:ok|okay|go-ahead|call|approval|answer)|want me to|should I|shall I|do you want|"
    r"waiting (?:on|for) you|approve|decide|pick|choose|confirm)\b|^next\b",
    re.IGNORECASE,
)
_SENTENCE_END = re.compile(r"(?<=[.!?])\s+(?=[A-Z0-9\"'(`*])")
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


def _spoken_lines(reply):
    return _SPOKEN.findall(reply or "")


def has_spoken_line(reply):
    return bool(_spoken_lines(reply))


def spoken_topic(reply):
    """The [topic] the agent put at the start of its spoken summary line, or ""."""
    found = _spoken_lines(reply)
    m = _TOPIC.match(found[-1]) if found else None
    return clean_for_speech(m.group(1)) if m else ""


def _sentences(prose):
    prose = _MD_LINK.sub(r"\1", prose)
    prose = _EMPH.sub(r"\2", prose)
    return [p.strip() for p in _SENTENCE_END.split(prose) if p.strip()]


def _fallback(prose):
    """Outcome sentence first, then the ask if there is one; skip sentences that hold code."""
    raw = _sentences(prose)
    plain = [x for x in raw if "`" not in x]
    pool = plain or raw
    spoken = [x for x in (clean_for_speech(x) for x in pool) if re.search(r"[A-Za-z]{3}", x)]
    # The opening is the first real sentence, not a "Done." or a "Here is what I found:".
    while len(spoken) > 1 and (len(spoken[0].split()) < 4 or spoken[0].endswith(":")):
        spoken.pop(0)
    if not spoken:
        return ""
    first = spoken[0]
    ask = next((clean_for_speech(x) for x in reversed(raw) if _ASK.search(clean_for_speech(x))), "")
    if ask and ask != first and len(ask.split()) >= 3:
        if ask[-1] not in ".!?":
            ask += "."
        return f"{_cap(first, 170)} {_cap(ask, 150)}"
    return _cap(_first_sentences(" ".join(spoken)))


def spoken_summary(reply):
    """Return the text to speak for this reply, or "" to stay quiet."""
    if not reply or not reply.strip():
        return ""
    found = _spoken_lines(reply)
    if found:
        # The agent's own summary line wins; use the last one if it wrote several.
        text = clean_for_speech(_TOPIC.sub("", found[-1], count=1))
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
    text = _fallback(" ".join(p if p[-1] in ".!?:" else p + "." for p in paragraphs))
    if len(text) < MIN_CHARS or not re.search(r"[A-Za-z]{3}", text):
        return ""
    return text
