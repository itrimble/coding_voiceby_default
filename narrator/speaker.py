"""Detached worker: turn a finished turn into the words to say, then queue them for the speaker.

voice.py's hook decides *whether* to speak and returns at once; this runs afterwards in its own
process: optional local-model rewrite, the spoken label (project, plus topic when two sessions
share a project), the "voice again" history, then player.speak_now, which waits its turn.
"""
import json
import os
import time

import labels
import player

RECENT_MAX = 5


def _recent_path():
    return os.path.join(player.STATE, "recent-spoken.json")


def recent():
    """What was said, newest first (at most RECENT_MAX)."""
    try:
        with open(_recent_path(), encoding="utf-8") as fh:
            said = json.load(fh)
        return [str(x) for x in said][:RECENT_MAX] if isinstance(said, list) else []
    except (OSError, ValueError):
        return []


def remember(text):
    said = [text] + [x for x in recent() if x != text]
    try:
        os.makedirs(player.STATE, exist_ok=True)
        tmp = f"{_recent_path()}.{os.getpid()}"
        with open(tmp, "w", encoding="utf-8") as fh:
            json.dump(said[:RECENT_MAX], fh)
        os.replace(tmp, _recent_path())
    except OSError:
        pass


def words_for(job, cfg, rewrite_fn=None):
    """(text to speak, how) for a job. Pure apart from the label bookkeeping file."""
    text, topic, how = job.get("summary", ""), job.get("topic", ""), "plain"
    if job.get("reply"):
        if rewrite_fn is None:
            import rewrite
            rewrite_fn = rewrite.rewrite
        got = rewrite_fn(job["reply"], cfg)
        if got:
            topic, text, how = topic or got[0], got[1], "rewritten"
    if job.get("final"):
        return text, how
    keys = job.get("keys") or [job.get("source", "?")]
    transcript = job.get("transcript")
    with player.state_lock():
        label = labels.label_for(job.get("cwd"), job.get("source", "?"), cfg, player.STATE,
                                 session=keys[0], topic=topic,
                                 title=(lambda: labels.claude_title(transcript)) if transcript else None)
    return labels.with_label(label, text), how


def run_job(job):
    cfg = player.load_config()
    source = job.get("source", "?")
    t0 = time.time()
    text, how = words_for(job, cfg)
    if how == "rewritten":
        player.log(f"rewrote [{source}] with the local model in {time.time() - t0:.1f}s")
    if not text.strip():
        return "nothing"
    if not player.is_current(job):
        player.log(f"superseded before playback [{source}]")
        return "superseded"
    remember(text)
    return player.speak_now(text, cfg, source=source, job=job)


def run_job_file(path):
    try:
        with open(path, encoding="utf-8") as fh:
            job = json.load(fh)
    except (OSError, ValueError) as exc:
        player.log(f"job unreadable: {exc!r}")
        return "error"
    finally:
        try:
            os.remove(path)
        except OSError:
            pass
    try:
        return run_job(job)
    except Exception as exc:  # a worker must never leave a traceback where nobody reads it
        player.log(f"job [{job.get('source', '?')}] error: {exc!r}")
        return "error"
