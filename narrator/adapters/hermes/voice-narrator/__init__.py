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


def _debug(**info):
    if os.path.exists(os.path.expanduser("~/.voice-stack/debug-hermes")):
        try:
            with open(os.path.expanduser("~/.voice-stack/logs/hermes-debug.log"), "a") as fh:
                fh.write(json.dumps({"pid": os.getpid(), "ppid": os.getppid(), "argv": __import__("sys").argv[:4],
                                     "has_force": "VOICE_STACK_FORCE" in os.environ, **info}) + "\n")
        except Exception:
            pass


def register(ctx):
    def on_post_llm_call(assistant_response=None, platform=None, **kwargs):
        _debug(event="post_llm_call", platform=platform, keys=sorted(kwargs))
        if str(platform or "").lower() not in LOCAL_PLATFORMS:
            return None
        if kwargs.get("parent_session_id"):
            return None  # a subagent's turn, if Hermes names a parent
        # CLI turns run inside the long-lived Hermes gateway (no terminal), so the
        # plugin vouches for local-platform turns itself (checked 5 Dec 2026, v0.23.6).
        _call("post_llm_call", {"assistant_response": assistant_response or "", "platform": platform,
                                "adapter_interactive": True})
        return None

    def on_pre_llm_call(platform=None, **kwargs):
        if str(platform or "").lower() in LOCAL_PLATFORMS:
            _call("prompt", {"adapter_interactive": True})
        return None  # never inject context

    ctx.register_hook("post_llm_call", on_post_llm_call)
    ctx.register_hook("pre_llm_call", on_pre_llm_call)
