"""Who is talking: a short spoken label said before each summary.

With several agents in several projects, a summary is useless if you cannot tell where it came
from. Radio practice (FAA AIM 4-2-3: name who is calling before the message) and voice-UI
guidance (speech is linear and cannot be skimmed, so be brief) point the same way: a short
spoken name first, then the update. A spoken name is understood on first hearing, where an
abstract tone per project has to be learned (Dingler, Lindsay and Walker, ICAD 2008).

Label = the project's display name (config [labels] nickname, else ~/projects/PROJECTS.md, else
the folder name in words). When another session spoke for the same project recently, a second
part tells them apart: the agent's [topic] from its summary line, else the session's own title
(Claude), else the agent's name. Outside a project folder the label is the topic or agent name.
"""
import json
import os
import re
import time

PROJECTS_MD = os.path.join(os.path.expanduser("~"), "projects", "PROJECTS.md")
AGENT_NAMES = {"claude": "Claude", "codex": "Codex", "grok": "Grok", "qwen": "Qwen", "kimi": "Kimi",
               "opencode": "OpenCode", "hermes": "Hermes", "pi": "Pi", "dsh": "DeepSeek"}


def agent_name(source):
    return AGENT_NAMES.get(source, source.capitalize() if source and source != "?" else "")


def project_names(path=PROJECTS_MD):
    """folder -> display name from the PROJECTS.md tables (| root | folder | name | note |)."""
    names = {}
    try:
        with open(path, encoding="utf-8") as fh:
            lines = fh.read().splitlines()
    except OSError:
        return names
    for line in lines:
        if not line.lstrip().startswith("|"):
            continue
        cells = [c.strip() for c in line.strip().strip("|").split("|")]
        if len(cells) >= 3 and cells[1] and cells[1] != "folder" and not set(cells[1]) <= set("-: "):
            names.setdefault(cells[1], cells[2])
    return names


def humanize(folder):
    words = re.sub(r"([a-z0-9])([A-Z])", r"\1 \2", folder)
    return " ".join(w for w in re.split(r"[-_.\s]+", words) if w)


def project_label(cwd, cfg, names=None):
    """Display name for a working directory, or "" when it is not a project folder."""
    if not cwd:
        return ""
    path = os.path.normpath(str(cwd))
    if path in (os.path.expanduser("~"), "/", os.path.normpath("/tmp")):
        return ""
    folder = os.path.basename(path)
    aliases = cfg.get("labels") or {}
    if folder in aliases:
        return str(aliases[folder])
    names = project_names() if names is None else names
    return names.get(folder) or humanize(folder)


def _recent_path(state_dir):
    return os.path.join(state_dir, "recent-speakers.json")


STOP_WORDS = {"a", "an", "and", "the", "to", "for", "of", "in", "on", "with", "from", "into", "via", "at", "by"}


def short_topic(title, words=4):
    """A session title cut to a few words, without a dangling "to" or "and"."""
    kept = str(title or "").replace("_", " ").split()[:words]
    while kept and kept[-1].lower() in STOP_WORDS:
        kept.pop()
    return " ".join(kept)


def claude_title(transcript_path):
    """The title Claude Code gave the session (custom title wins over the AI one), or ""."""
    best = {}
    try:
        with open(transcript_path, encoding="utf-8", errors="ignore") as fh:
            for line in fh:
                if '"ai-title"' in line or '"custom-title"' in line:
                    try:
                        d = json.loads(line)
                    except ValueError:
                        continue
                    best[d.get("type")] = d.get("customTitle") or d.get("aiTitle") or d.get("title") or ""
    except (OSError, TypeError):
        return ""
    return best.get("custom-title") or best.get("ai-title") or ""


def _entry(session, value):
    """recent-speakers rows: {"t": time, "agent": source}; older files stored a bare time per agent."""
    if isinstance(value, dict):
        return float(value.get("t", 0)), value.get("agent", session)
    return float(value), session


def label_for(cwd, source, cfg, state_dir, now=None, names=None, session=None, topic="", title=None):
    """The words to say before a summary ("" when labels are off). Records who spoke.

    session: this conversation's key (defaults to the agent, the old behaviour).
    topic: the agent's own [topic]; title: callable returning the session title, used lazily."""
    mode = str(cfg.get("narration", {}).get("label", "project"))
    if mode == "off":
        return ""
    now = time.time() if now is None else now
    session = session or source
    agent = agent_name(source)
    project = project_label(cwd, cfg, names)
    if not project:
        return topic or agent
    key = os.path.basename(os.path.normpath(str(cwd)))
    window = float(cfg.get("narration", {}).get("agent_window_minutes", 30)) * 60
    path = _recent_path(state_dir)
    try:
        with open(path, encoding="utf-8") as fh:
            recent = json.load(fh)
    except (OSError, ValueError):
        recent = {}
    rows = {s: _entry(s, v) for s, v in (recent.get(key) or {}).items()}
    others = [s for s, (t, _) in rows.items() if s != session and now - t < window]
    recent.setdefault(key, {})[session] = {"t": now, "agent": source}
    recent = {k: {s: v for s, v in rows_.items() if now - _entry(s, v)[0] < window}
              for k, rows_ in recent.items()}
    try:
        os.makedirs(state_dir, exist_ok=True)
        tmp = f"{path}.{os.getpid()}"
        with open(tmp, "w", encoding="utf-8") as fh:
            json.dump({k: v for k, v in recent.items() if v}, fh)
        os.replace(tmp, path)
    except OSError:
        pass
    if mode == "project+agent":
        return f"{project}, {topic or agent}"
    if others:
        second = topic or (short_topic(title()) if title else "") or agent
        return f"{project}, {second}" if second else project
    return project


def with_label(label, summary):
    if not label or summary.lower().startswith(label.lower()):
        return summary
    return f"{label}. {summary}"
