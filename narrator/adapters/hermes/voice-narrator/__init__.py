"""Hermes plugin: speak a short plain-English summary after each turn.

All decisions (mute, summary, dedupe, terminal check) live in
~/.voice-stack/bin/voice; this only forwards the turn's final text.
Gateway platforms (Telegram, Slack, ...) are never spoken: only the
local CLI/TUI sessions you are sitting at.
"""
import json
import os
import subprocess

VOICE = os.path.expanduser("~/.voice-stack/bin/voice")
LOCAL_PLATFORMS = {"", "cli", "tui", "local", "terminal", "desktop"}


def _call(event, payload):
    if not os.path.exists(VOICE):
        return
    try:
        proc = subprocess.Popen(
            [VOICE, "hook", "hermes", "--event", event],
            stdin=subprocess.PIPE, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
        )
        proc.stdin.write(json.dumps(payload).encode())
        proc.stdin.close()
    except Exception:
        pass


def register(ctx):
    def on_post_llm_call(assistant_response=None, platform=None, session_id=None, **kwargs):
        if str(platform or "").lower() not in LOCAL_PLATFORMS:
            return None
        if kwargs.get("parent_session_id"):
            return None  # a subagent's turn, if Hermes names a parent
        # Turns run inside the long-lived Hermes gateway (no terminal), so the
        # narrator checks the Hermes client processes instead (`hermes -z` stays quiet).
        _call("post_llm_call", {"assistant_response": assistant_response or "", "platform": platform,
                                "session_id": session_id, "adapter_interactive": True})
        return None

    def on_pre_llm_call(platform=None, session_id=None, **kwargs):
        if str(platform or "").lower() in LOCAL_PLATFORMS:
            _call("prompt", {"platform": platform, "session_id": session_id, "adapter_interactive": True})
        return None  # never inject context

    ctx.register_hook("post_llm_call", on_post_llm_call)
    ctx.register_hook("pre_llm_call", on_pre_llm_call)
