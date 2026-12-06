#!/usr/bin/env python3
"""voice: spoken plain-English summaries for coding agents.

  voice hook SOURCE [--event stop|prompt|interrupt]   read a hook payload on stdin
  voice say "text"        speak text now (detached)
  voice stop              stop speaking now
  voice off | on          mute / unmute narration
  voice status            show mute state, server health, last lines spoken
  voice test              speak a clearly-labelled test sentence
  voice voices            list the voices the local model has
  voice try NAME          hear a voice without changing your setting
  voice relay             (Mac) accept text from remote boxes on 127.0.0.1

A hook never prints to stdout (Codex treats prompt-hook stdout as model
context, and plain text from a Stop hook as an error) and always exits 0, so a
voice problem can never break or steer the agent.
"""
import json
import os
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import player  # noqa: E402
from summarize import spoken_summary  # noqa: E402

STOP_EVENTS = {"stop", "agent-turn-complete", "post_llm_call", "session.idle", "agent_settled"}
PROMPT_EVENTS = {"userpromptsubmit", "user_prompt_submit", "prompt", "userpromptqueued", "input"}
CANCEL_EVENTS = {"interrupt", "stopcancelled", "stop_cancelled", "cancel"}
TEXT_KEYS = ("last_assistant_message", "lastAssistantMessage", "last-assistant-message",
             "response_text", "assistant_response", "text")
# Harness env markers that mean "nobody is at the keyboard for this turn".
HEADLESS_ENV = {
    "CLAUDE_CODE_ENTRYPOINT": {"sdk-cli", "sdk-ts", "sdk-py", "sdk"},
}


def normalise_event(raw):
    return (raw or "").replace("-", "_").replace(" ", "").lower().replace("_", "") if raw else ""


def classify(payload, source, explicit_event=None):
    """Return (event, actual_source, text) from any harness's hook payload."""
    actual = source
    if source == "claude" and "hookEventName" in payload:
        actual = "grok"  # Grok runs ~/.claude/settings.json hooks and adds camelCase keys
    raw = explicit_event or payload.get("hook_event_name") or payload.get("hookEventName") \
        or payload.get("event") or payload.get("type") or ""
    ev = normalise_event(raw)
    if ev in {normalise_event(e) for e in STOP_EVENTS}:
        event = "stop"
    elif ev in {normalise_event(e) for e in PROMPT_EVENTS}:
        event = "prompt"
    elif ev in {normalise_event(e) for e in CANCEL_EVENTS}:
        event = "cancel"
    else:
        event = "other"  # SubagentStop, Notification, ...: never spoken
    text = ""
    for key in TEXT_KEYS:
        if isinstance(payload.get(key), str) and payload[key].strip():
            text = payload[key]
            break
    return event, actual, text


# A scripted (headless) run of each harness, recognised from its own command line.
HEADLESS_ARGS = {
    "claude": {"-p", "--print"},
    "codex": {"exec", "e"},
    "grok": {"-p", "--print", "--prompt"},
    "qwen": {"-p", "--prompt"},
    "kimi": {"-p", "--prompt"},
    "opencode": {"run"},
    "hermes": {"-q", "--query", "-z", "--oneshot", "--query-file"},
    "pi": {"-p", "--print"},
}


def harness_args(max_depth=6):
    """Walk up from this hook to the first ancestor that is a known harness; return its argv words."""
    pid = os.getppid()
    for _ in range(max_depth):
        try:
            out = subprocess.run(["ps", "-o", "ppid=,args=", "-p", str(pid)],
                                 capture_output=True, text=True, timeout=2).stdout.strip()
        except (OSError, subprocess.SubprocessError):
            return None, []
        if not out:
            return None, []
        ppid, _, args = out.partition(" ")
        words = args.split()
        for i, word in enumerate(words[:3]):  # node/bun/python wrappers put the script second
            name = os.path.basename(word)
            if name in HEADLESS_ARGS:
                return name, words[i + 1:]
        try:
            pid = int(ppid)
        except ValueError:
            return None, []
        if pid <= 1:
            return None, []
    return None, []


def headless_from_args(name, words):
    if not name:
        return ""
    flags = HEADLESS_ARGS[name]
    if name in ("codex", "opencode"):  # subcommand: must be the first word
        return f"headless ({name} {words[0]})" if words and words[0] in flags else ""
    hit = next((w for w in words if w in flags or w.split("=")[0] in flags), "")
    return f"headless ({name} {hit})" if hit else ""


def has_terminal():
    try:
        fd = os.open("/dev/tty", os.O_RDONLY | os.O_NOCTTY)
        os.close(fd)
        return True
    except OSError:
        return False


def interactive_reason(payload, cfg, env=os.environ, tty=None, source="", args=None):
    """Return "" if this turn should speak, else a short reason to stay quiet."""
    if env.get("VOICE_STACK_FORCE") == "1":
        return ""
    if env.get("VOICE_STACK_SILENT") == "1":
        return "VOICE_STACK_SILENT"
    if payload.get("adapter_interactive") is True and source in ("opencode", "hermes"):
        # These plugins run in a shared server/gateway with no terminal; they vouch for the turn.
        return ""
    if cfg["narration"].get("speak_headless"):
        return ""
    if source == "claude":  # other harnesses can inherit this from a parent Claude session
        for var, bad in HEADLESS_ENV.items():
            if env.get(var) in bad:
                return f"headless ({var}={env.get(var)})"
    if payload.get("subagentType") or payload.get("agent_id") or payload.get("is_subagent"):
        return "subagent"
    if args is None:
        args = harness_args()
    reason = headless_from_args(*args)
    if reason:
        return reason
    if tty is None:
        tty = has_terminal()
    if not tty:
        return "no terminal (background job)"
    return ""


def debug_snapshot(source, payload):
    if os.environ.get("VOICE_STACK_DEBUG") != "1":
        return
    keys = sorted(payload.keys())
    env = {k: v for k, v in os.environ.items()
           if k.startswith(("CLAUDE", "CODEX", "GROK", "QWEN", "KIMI", "OPENCODE", "HERMES", "PI_", "TERM", "SSH_"))
           and "TOKEN" not in k and "KEY" not in k and "SECRET" not in k}
    player.log(f"debug [{source}] keys={keys} env={json.dumps(env)} tty={has_terminal()} ppid={os.getppid()}")


def spawn_speaker(text, source):
    """Speak in a detached process so the agent never waits for audio."""
    gen = player.bump_generation()
    subprocess.Popen(
        [sys.executable, os.path.abspath(__file__), "_speak", gen, source, text],
        stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
        start_new_session=True, close_fds=True,
    )


def handle_hook(source, payload, explicit_event=None, env=os.environ, tty=None, args=None):
    """Core decision. Returns a short status string (for tests and the log)."""
    cfg = player.load_config()
    event, actual, text = classify(payload, source, explicit_event)
    if event not in ("prompt", "cancel", "stop"):
        return f"ignored event {event}"
    reason = interactive_reason(payload, cfg, env, tty, actual, args)
    if event in ("prompt", "cancel"):
        # Background agents submit prompts too; only a person at a keyboard may cut speech off.
        if reason:
            return f"not hushing: {reason}"
        player.hush()
        return f"hushed ({event})"
    if reason:
        return f"quiet: {reason}"
    if player.is_muted(cfg):
        return "quiet: muted"
    summary = spoken_summary(text)
    if not summary:
        return "quiet: nothing worth saying"
    with player.state_lock():  # parallel hooks (Grok + Claude, OpenCode instances) must not both claim it
        if player.is_duplicate(summary, float(cfg["narration"].get("dedupe_seconds", 10))):
            return "quiet: duplicate"
        spawn_speaker(summary, actual)
    return f"speaking [{actual}]: {summary}"


def read_payload(argv_rest):
    """Hooks send JSON on stdin; Codex `notify` sends it as the last argument."""
    if argv_rest and argv_rest[-1].lstrip().startswith("{"):
        return json.loads(argv_rest[-1])
    data = sys.stdin.read() if not sys.stdin.isatty() else ""
    return json.loads(data) if data.strip() else {}


def cmd_hook(args):
    source = args[0] if args else "unknown"
    event = None
    if "--event" in args:
        event = args[args.index("--event") + 1]
    try:
        payload = read_payload([a for a in args[1:] if a not in ("--event", event)])
        debug_snapshot(source, payload)
        where = os.path.basename(str(payload.get("cwd") or os.getcwd()))
        player.log(f"hook [{source}] ({where}) {handle_hook(source, payload, event)}")
    except Exception as exc:  # never break the agent
        player.log(f"hook [{source}] error: {exc!r}")
    return 0


def cmd_status():
    cfg = player.load_config()
    print("narration:", "MUTED" if player.is_muted(cfg) else "on")
    print("voice:", cfg["voice"]["voice"], "speed", cfg["voice"]["speed"], "volume", cfg["voice"]["volume"])
    try:
        import urllib.request
        with urllib.request.urlopen(cfg["voice"]["server"] + "/v1/models", timeout=2) as r:
            print("kokoro server:", "up" if r.status == 200 else r.status, cfg["voice"]["server"])
    except OSError as exc:
        print("kokoro server: DOWN", cfg["voice"]["server"], f"({exc})")
    if cfg["relay"].get("url"):
        print("relay:", cfg["relay"]["url"])
    try:
        with open(player.LOG, encoding="utf-8") as fh:
            lines = fh.readlines()[-5:]
        print("recent:")
        for line in lines:
            print("  " + line.rstrip()[:200])
    except FileNotFoundError:
        print("recent: (nothing spoken yet)")
    return 0


ACCENTS = {"a": "American English", "b": "British English", "e": "Spanish", "f": "French", "h": "Hindi",
           "i": "Italian", "j": "Japanese", "p": "Brazilian Portuguese", "z": "Mandarin Chinese"}


def cmd_voices():
    import urllib.parse
    import urllib.request
    cfg = player.load_config()
    url = f"{cfg['voice']['server']}/v1/audio/voices?model={urllib.parse.quote(cfg['voice']['model'])}"
    try:
        with urllib.request.urlopen(url, timeout=10) as r:
            names = [v["id"] for v in json.load(r).get("data", [])]
    except (OSError, ValueError) as exc:
        print(f"Could not reach the voice server ({exc}). Is it running? Try: voice status")
        return 1
    groups = {}
    for name in names:
        groups.setdefault(name[:1], []).append(name)
    for key, members in groups.items():
        print(f"{ACCENTS.get(key, key)}:")
        print("  " + "  ".join(members))
    print(f"\nNow using: {cfg['voice']['voice']}. Second letter: f = female, m = male.")
    print("Hear one: voice try bf_emma    Keep one: set voice = \"...\" in ~/.voice-stack/config.toml")
    print("Voices outside American English also need lang_code set to their first letter.")
    return 0


def cmd_try(name):
    cfg = player.load_config()
    cfg["voice"]["voice"] = name
    if name[:1] in ACCENTS:
        cfg["voice"]["lang_code"] = name[:1]
    player.speak_now(f"Test only. This is the voice called {name.replace('_', ' ')}.", cfg, source="try")
    return 0


def main(argv=None):
    argv = list(sys.argv[1:] if argv is None else argv)
    cmd = argv[0] if argv else "status"
    rest = argv[1:]
    if cmd == "hook":
        return cmd_hook(rest)
    if cmd == "_speak":  # internal: detached worker
        gen, source, text = rest[0], rest[1], " ".join(rest[2:])
        player.speak_now(text, gen=gen, source=source)
        return 0
    if cmd == "say":
        text = " ".join(rest).strip() or sys.stdin.read().strip()
        if text:
            spawn_speaker(text, "manual")
        return 0
    if cmd in ("stop", "hush"):
        player.hush()
        return 0
    if cmd == "off":
        player.set_muted(True)
        player.hush()
        print("Voice narration is off. Turn it back on with: voice on")
        return 0
    if cmd == "on":
        player.set_muted(False)
        print("Voice narration is on.")
        return 0
    if cmd == "test":
        spawn_speaker("Test only. This is your coding voice. Nothing needs doing.", "test")
        return 0
    if cmd == "voices":
        return cmd_voices()
    if cmd == "try" and rest:
        return cmd_try(rest[0])
    if cmd == "relay":
        import relay
        return relay.serve()
    if cmd in ("status", "-h", "--help", "help"):
        if cmd != "status":
            print(__doc__)
            return 0
        return cmd_status()
    print(__doc__)
    return 2


if __name__ == "__main__":
    sys.exit(main())
