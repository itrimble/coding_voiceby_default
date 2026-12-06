"""Ask the local lab model to write the spoken summary when an agent didn't write one.

Only used for replies with no "Spoken summary:" line (sessions started before the instruction
existed, or agents that forget). Runs in the detached worker, never in the agent's hook, so a
slow or busy lab costs a few seconds of silence, not the agent's time. Any failure (lab down,
benchmarks running, odd output) returns None and the plain summary is spoken instead.

The reply goes only to the lab router on 127.0.0.1 ([rewrite] url), which serves the Strix
boxes over the tailnet. Nothing leaves Ian's machines.
"""
import json
import re
import urllib.error
import urllib.request

from summarize import MAX_CHARS, _cap, clean_for_speech

SYSTEM = (
    "You write the line a voice reads aloud after a coding agent finishes a turn. The listener is a "
    "smart person who does not program and cannot see the screen.\n"
    "Output exactly one line: a two- to four-word topic in square brackets, then one or two short "
    "sentences, 45 words at most, in the agent's own first-person voice.\n"
    "Lead with the outcome: done, partly done, or blocked. If the reply asks the person to do, run, "
    "check or decide anything, the first sentence starts with \"I need you to\". If something failed "
    "or is unfinished, say so; never call it done.\n"
    "No code, file paths, commands, version numbers, URLs or markdown. Do not name the project or the agent.\n"
    "Example: [NAS backup] I need you to run the check script in Terminal. The copy itself finished "
    "and the sizes match."
)
_LINE = re.compile(r"^\s*\[([^\]\n]{1,40})\]\s*(.+)$", re.DOTALL)
_THINK = re.compile(r"<think>.*?(</think>|\Z)", re.DOTALL | re.IGNORECASE)


def excerpt(reply, head=2000, tail=4000):
    """The start says what was done; the end holds the asks. Keep both."""
    reply = reply.strip()
    if len(reply) <= head + tail:
        return reply
    return reply[:head] + "\n\n[...]\n\n" + reply[-tail:]


def parse(output):
    text = _THINK.sub("", output or "").strip().splitlines()
    line = next((x for x in text if x.strip()), "")
    line = re.sub(r"^\s*spoken summary\s*:\s*", "", line, flags=re.IGNORECASE)
    m = _LINE.match(line)
    topic, body = (m.group(1), m.group(2)) if m else ("", line)
    body = clean_for_speech(body)
    if len(body) < 20 or not re.search(r"[A-Za-z]{3}", body):
        return None
    return clean_for_speech(topic), _cap(body, MAX_CHARS)


def rewrite(reply, cfg, opener=urllib.request.urlopen):
    """(topic, sentences) from the lab model, or None to fall back to the plain summary."""
    rc = cfg.get("rewrite") or {}
    if not rc.get("enabled") or not (reply or "").strip():
        return None
    body = {
        "model": rc.get("model", "qwen4-35b-a3b"),
        "messages": [{"role": "system", "content": SYSTEM},
                     {"role": "user", "content": "The agent's reply:\n\n" + excerpt(reply)}],
        "max_tokens": 160, "temperature": 0.2, "stream": False,
        "chat_template_kwargs": {"enable_thinking": False},
    }
    req = urllib.request.Request(
        str(rc.get("url", "http://127.0.0.1:18150/v1")).rstrip("/") + "/chat/completions",
        data=json.dumps(body).encode(), headers={"Content-Type": "application/json",
                                                 "Authorization": "Bearer local"}, method="POST")
    try:
        with opener(req, timeout=float(rc.get("timeout_seconds", 20))) as resp:
            data = json.load(resp)
        return parse(data["choices"][0]["message"]["content"])
    except (urllib.error.URLError, OSError, ValueError, KeyError, IndexError, TypeError):
        return None
