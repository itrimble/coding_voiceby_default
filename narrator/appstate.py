"""`voice state` and `voice set`: what the menu bar app reads and writes.

  voice state [--json]      one line of JSON: muted, voice, speed, volume, label, speak_headless
  voice set KEY VALUE       change one setting in ~/.voice-stack/config.toml
                            keys: voice, speed (0.5-2.0), volume (0-1), label (project|project+agent|off),
                            speak_headless (true|false), muted (true|false: the config setting only)

`state` reads files only (no network), so the app can call it every time its menu opens.
`set` edits one line and leaves the rest of the file, comments included, exactly as it was.
Muting day to day stays in `voice on` / `voice off` (the flag file); `set muted false` clears the config setting.
"""
import json
import os
import re
import sys
import tempfile

import player

ACCENT_KEYS = "abefhijpz"  # first letters of Kokoro voice names whose lang_code we know
VOICE_NAME = re.compile(r"^[a-z]{2}_[a-z0-9_]+$")
LABELS = ("project", "project+agent", "off")
SPEED_RANGE = (0.5, 2.0)
VOLUME_RANGE = (0.0, 1.0)


class BadValue(ValueError):
    pass


def _number(raw, lo, hi, what):
    try:
        value = float(raw)
    except ValueError:
        raise BadValue(f"{what} must be a number between {lo:g} and {hi:g}, not {raw!r}") from None
    if not lo <= value <= hi:
        raise BadValue(f"{what} must be between {lo:g} and {hi:g}, not {raw}")
    return value


def _literal_number(value):
    return repr(round(value, 2))


def plan(key, raw):
    """Return [(section, key, toml_literal)] for a setting, or raise BadValue."""
    if key == "speed":
        return [("voice", "speed", _literal_number(_number(raw, *SPEED_RANGE, "speed")))]
    if key == "volume":
        return [("voice", "volume", _literal_number(_number(raw, *VOLUME_RANGE, "volume")))]
    if key == "voice":
        if not VOICE_NAME.match(raw):
            raise BadValue(f"voice must look like af_heart or bf_emma, not {raw!r}")
        edits = [("voice", "voice", f'"{raw}"')]
        if raw[0] in ACCENT_KEYS:
            edits.append(("voice", "lang_code", f'"{raw[0]}"'))
        return edits
    if key == "label":
        if raw not in LABELS:
            raise BadValue(f"label must be one of {', '.join(LABELS)}, not {raw!r}")
        return [("narration", "label", f'"{raw}"')]
    if key in ("speak_headless", "muted"):
        if raw not in ("true", "false"):
            raise BadValue(f"{key} must be true or false, not {raw!r}")
        return [("narration", key, raw)]
    raise BadValue(f"unknown setting {key!r}; use voice, speed, volume, label, speak_headless or muted")


_ANY_HEADER = re.compile(r"^\s*\[[^\]]+\]\s*(#.*)?$")


def set_in_section(text, section, key, literal):
    """Return text with `key = literal` set inside [section]. Only that line changes."""
    lines = text.splitlines(keepends=True)
    header = re.compile(r"^\s*\[" + re.escape(section) + r"\]\s*(#.*)?$")
    start = next((i for i, ln in enumerate(lines) if header.match(ln)), None)
    if start is None:
        sep = "" if not text or text.endswith("\n\n") else "\n" if text.endswith("\n") else "\n\n"
        return f"{text}{sep}[{section}]\n{key} = {literal}\n"
    end = len(lines)
    for i in range(start + 1, len(lines)):
        if _ANY_HEADER.match(lines[i]):
            end = i
            break
    line_re = re.compile(r"^(?P<pre>\s*" + re.escape(key) + r"\s*=\s*)(?P<val>\"[^\"]*\"|[^#\s]+)(?P<post>.*)$",
                         re.DOTALL)
    for i in range(start + 1, end):
        m = line_re.match(lines[i])
        if not m:
            continue
        post = m.group("post")
        spaces = len(post) - len(post.lstrip(" "))
        if post.lstrip(" ").startswith("#"):  # keep the trailing comment in its column
            post = " " * max(1, len(m.group("val")) + spaces - len(literal)) + post.lstrip(" ")
        lines[i] = m.group("pre") + literal + post
        return "".join(lines)
    lines.insert(start + 1, f"{key} = {literal}\n")
    return "".join(lines)


def _write_atomic(path, text):
    directory = os.path.dirname(path) or "."
    os.makedirs(directory, exist_ok=True)
    fd, tmp = tempfile.mkstemp(dir=directory, prefix=".config.", suffix=".tmp")
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as fh:
            fh.write(text)
        os.replace(tmp, path)
    except BaseException:
        if os.path.exists(tmp):
            os.remove(tmp)
        raise


def cmd_set(args):
    if len(args) != 2:
        print("usage: voice set KEY VALUE   (voice, speed, volume, label, speak_headless)", file=sys.stderr)
        return 2
    try:
        edits = plan(args[0], args[1])
    except BadValue as exc:
        print(f"voice set: {exc}", file=sys.stderr)
        return 2
    path = player.CONFIG
    try:
        with open(path, encoding="utf-8") as fh:
            before = fh.read()
    except FileNotFoundError:
        before = ""
    after = before
    for section, key, literal in edits:
        after = set_in_section(after, section, key, literal)
    if before:  # one rolling backup, so a slider drag does not fill the folder
        backups = os.path.join(player.ROOT, "backups")
        os.makedirs(backups, exist_ok=True)
        _write_atomic(os.path.join(backups, "config.toml.last-set"), before)
    _write_atomic(path, after)
    print(f"{args[0]} = {args[1]}")
    return 0


def cmd_state(args):
    cfg = player.load_config(player.CONFIG)  # explicit: load_config's own default is bound at import time
    flag = os.path.exists(player.MUTE_FLAG)
    config_muted = bool(cfg["narration"].get("muted"))
    state = {
        "muted": flag or config_muted,
        "muted_by": "flag" if flag else "config" if config_muted else None,
        "config_muted": config_muted,
        "voice": cfg["voice"]["voice"],
        "speed": cfg["voice"]["speed"],
        "volume": cfg["voice"]["volume"],
        "lang_code": cfg["voice"]["lang_code"],
        "label": cfg["narration"]["label"],
        "speak_headless": bool(cfg["narration"]["speak_headless"]),
        "config_path": player.CONFIG,
    }
    print(json.dumps(state, separators=(",", ":")))
    return 0


def voices_json(names, current):
    return json.dumps({"voices": list(names), "current": current}, separators=(",", ":"))
