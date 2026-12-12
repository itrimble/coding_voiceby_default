#!/usr/bin/env python3
"""voice: spoken plain-English summaries for coding agents.

  voice hook SOURCE [--event stop|prompt|interrupt]   read a hook payload on stdin
  voice say "text"        speak text now (detached)
  voice again [n]         repeat the last summary (n=2: the one before), with its label
  voice recent            list the last five summaries
  voice stop              stop speaking now
  voice off | on          mute / unmute narration
  voice status            show mute state, server health, last lines spoken
  voice test              speak a clearly-labelled test sentence
  voice voices [--json]   list the voices the local model has
  voice state             settings and mute state as one line of JSON (the menu bar app reads this)
  voice set KEY VALUE     change voice, speed, volume, label or speak_headless in the config
  voice try NAME          hear a voice without changing your setting
  voice relay             (Mac) accept text from remote boxes on 127.0.0.1

A hook never prints to stdout (Codex treats prompt-hook stdout as model
context, and plain text from a Stop hook as an error) and always exits 0, so a
voice problem can never break or steer the agent.
"""
import json
import os
import re
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import player  # noqa: E402
from summarize import has_spoken_line, spoken_summary, spoken_topic  # noqa: E402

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
    "dsh": {"headless"},  # `dsh headless "task"` or `--profile headless`; `dsh web` has no terminal
}


_HARNESS = []  # cached walk: [(name, words, tty)]
# Claude Code's own background processes keep a terminal open but nobody types into them.
BACKGROUND_WORDS = {"bg-spare", "--bg-spare", "bg-pty-host", "--bg-pty-host", "daemon"}


def harness_process(max_depth=8):
    """Walk up from this hook to the first ancestor that is a known harness.

    Returns (name, argv words after the harness name, its terminal) or (None, [], "")."""
    if _HARNESS:
        return _HARNESS[0]
    found = (None, [], "")
    pid = os.getppid()
    for _ in range(max_depth):
        try:
            out = subprocess.run(["ps", "-o", "ppid=,tty=,args=", "-p", str(pid)],
                                 capture_output=True, text=True, timeout=2).stdout.strip()
        except (OSError, subprocess.SubprocessError):
            break
        parts = out.split(None, 2)
        if len(parts) < 3:
            break
        ppid, tty, args = parts
        words = args.split()
        hit = next((i for i, w in enumerate(words[:3]) if os.path.basename(w) in HEADLESS_ARGS), None)
        if hit is not None:  # node/bun/python wrappers put the script second
            found = (os.path.basename(words[hit]), words[hit + 1:], tty)
            break
        try:
            pid = int(ppid)
        except ValueError:
            break
        if pid <= 1:
            break
    _HARNESS.append(found)
    return found


def harness_args():
    name, words, _ = harness_process()
    return name, words


def harness_on_terminal():
    """True when the harness that ran this hook sits on a terminal you type into.

    Claude Code runs hooks without a controlling terminal (remote-control sessions in
    particular), so /dev/tty fails even in a live window; its own process still has one."""
    name, words, tty = harness_process()
    return bool(name) and tty not in NO_TTY and not (set(words[:2]) & BACKGROUND_WORDS)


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


def interactive_reason(payload, cfg, env=os.environ, tty=None, source="", args=None, event=None, procs=None):
    """Return "" if this turn should speak, else a short reason to stay quiet."""
    if env.get("VOICE_STACK_FORCE") == "1":
        return ""
    if env.get("VOICE_STACK_SILENT") == "1":
        return "VOICE_STACK_SILENT"
    if cfg["narration"].get("speak_headless"):
        return ""
    if payload.get("adapter_interactive") is True and source in SHARED_SERVER:
        # These plugins run inside one shared server, with no terminal of their own,
        # so look at the tool's client processes instead.
        return client_verdict(source, payload, event, procs)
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
        tty = has_terminal() or harness_on_terminal()
    if not tty:
        return "no terminal (background job)"
    return ""


# ---------- OpenCode and Hermes: one shared server for every client ----------

SHARED_SERVER = {"opencode", "hermes"}
HERMES_SCRIPTED = re.compile(r"(?:^|\s)(-z|--oneshot|--query-file|-q|--query)(?=\s|=|$)")
NO_TTY = {"", "?", "??"}


def list_procs():
    try:
        out = subprocess.run(["ps", "-axo", "pid=,tty=,args="], capture_output=True, text=True, timeout=3).stdout
    except (OSError, subprocess.SubprocessError):
        return []
    procs = []
    for line in out.splitlines():
        parts = line.strip().split(None, 2)
        if len(parts) == 3 and parts[0].isdigit():
            procs.append((int(parts[0]), parts[1], parts[2]))
    return procs


def proc_cwd(pid):
    try:
        if sys.platform.startswith("linux"):
            return os.readlink(f"/proc/{pid}/cwd")
        out = subprocess.run(["lsof", "-a", "-p", str(pid), "-d", "cwd", "-Fn"],
                             capture_output=True, text=True, timeout=3).stdout
        return next((line[1:] for line in out.splitlines() if line.startswith("n")), "")
    except (OSError, subprocess.SubprocessError):
        return ""


def tool_clients(source, procs):
    """The tool's client processes as (pid, tty, scripted-reason or "")."""
    found = []
    for pid, tty, args in procs:
        words = args.split()
        if not words:
            continue
        exe = os.path.basename(words[0])
        if source == "opencode":
            if exe != "opencode" or (len(words) > 1 and words[1] in ("serve", "web", "acp")):
                continue
            scripted = "opencode run" if len(words) > 1 and words[1] == "run" else ""
        elif source == "hermes":
            is_cli = exe == "hermes" or ("/.hermes/" in args and re.search(r"python\S*\s+(-I\s+)?-c\s", args))
            if not is_cli or any(k in args for k in (" gateway", "process_supervisor", "Hermes.app", " mcp")):
                continue
            m = HERMES_SCRIPTED.search(args)
            # `hermes chat -q` on a real terminal only seeds an interactive chat.
            scripted = f"hermes {m.group(1)}" if m and (m.group(1) not in ("-q", "--query") or tty in NO_TTY) else ""
        else:
            continue
        found.append((pid, tty, scripted))
    return found


def client_reason(source, payload, procs=None, cwd_of=proc_cwd):
    procs = list_procs() if procs is None else procs
    clients = tool_clients(source, procs)
    where = payload.get("cwd")
    scoped = [c for c in clients if where and cwd_of(c[0]) == where] or clients
    scripted = [c[2] for c in scoped if c[2]]
    if scripted:
        return f"headless ({scripted[0]})"
    if any(tty not in NO_TTY for _, tty, _ in clients):
        return ""
    if source == "hermes" and str(payload.get("platform") or "").lower() not in ("", "cli"):
        return ""  # the Hermes desktop app or another local window
    return f"no interactive {source} window"


def _verdict_file(source, session):
    safe = "".join(c for c in str(session) if c.isalnum() or c in "-_")[:80]
    return player._path(f"session-{source}-{safe}")


def client_verdict(source, payload, event, procs=None):
    """Decide at prompt time, while a scripted client is certainly still running,
    and reuse that answer when the turn ends (the client may have exited by then)."""
    session = payload.get("session_id")
    if event == "stop" and session:
        try:
            path = _verdict_file(source, session)
            if time.time() - os.path.getmtime(path) < 6 * 3600:
                with open(path) as fh:
                    return fh.read()
        except OSError:
            pass
    reason = client_reason(source, payload, procs)
    if event == "prompt" and session:
        try:
            with open(_verdict_file(source, session), "w") as fh:
                fh.write(reason)
            cutoff = time.time() - 86400
            for name in os.listdir(player.STATE):
                full = os.path.join(player.STATE, name)
                if name.startswith("session-") and os.path.getmtime(full) < cutoff:
                    os.remove(full)
        except OSError:
            pass
    return reason


def debug_snapshot(source, payload):
    if os.environ.get("VOICE_STACK_DEBUG") != "1":
        return
    keys = sorted(payload.keys())
    env = {k: v for k, v in os.environ.items()
           if k.startswith(("CLAUDE", "CODEX", "GROK", "QWEN", "KIMI", "OPENCODE", "HERMES", "PI_", "TERM", "SSH_"))
           and "TOKEN" not in k and "KEY" not in k and "SECRET" not in k}
    player.log(f"debug [{source}] keys={keys} env={json.dumps(env)} tty={has_terminal()} ppid={os.getppid()}")


def spawn_job(job):
    """Hand a job to a detached worker (speaker.run_job) so the agent never waits for audio."""
    job.setdefault("created", time.time())
    jobs = os.path.join(player.STATE, "jobs")
    os.makedirs(jobs, exist_ok=True)
    path = os.path.join(jobs, f"{time.time_ns()}-{os.getpid()}.json")
    with open(path, "w", encoding="utf-8") as fh:
        json.dump(job, fh)
    subprocess.Popen(
        [sys.executable, os.path.abspath(__file__), "_job", path],
        stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
        start_new_session=True, close_fds=True,
    )


def spawn_speaker(text, source, job=None):
    """Speak text as is (manual `voice say`, `voice again`), or run a hook job."""
    if job is None:
        job = {"final": True, "summary": text, "source": source, "keys": [f"manual:{source}"]}
        player.bump_session(job["keys"][0])
        job.update(player.snapshot(job["keys"]))
    spawn_job(job)


SESSION_KEYS = ("session_id", "sessionId", "sessionID", "thread_id", "conversation_id", "transcript_path")


def session_keys(payload, source, cwd):
    """[primary, alias]: the harness's own session id when it sends one, and source@folder.

    A new summary only supersedes its own session's older speech (primary). A prompt that
    carries no session id hushes everything from that harness in that folder (alias)."""
    alias = f"{source}@{cwd}"
    sid = next((str(payload[k]) for k in SESSION_KEYS if payload.get(k)), "")
    return [f"{source}:{sid}" if sid else alias, alias]


def handle_hook(source, payload, explicit_event=None, env=os.environ, tty=None, args=None, procs=None):
    """Core decision. Returns a short status string (for tests and the log)."""
    cfg = player.load_config()
    event, actual, text = classify(payload, source, explicit_event)
    if event not in ("prompt", "cancel", "stop"):
        return f"ignored event {event}"
    reason = interactive_reason(payload, cfg, env, tty, actual, args, event, procs)
    if event in ("prompt", "cancel"):
        # Background agents submit prompts too; only a person at a keyboard may cut speech off.
        if reason:
            return f"not hushing: {reason}"
        keys = session_keys(payload, actual, payload.get("cwd") or os.getcwd())
        player.hush(keys[:1] if keys[0] != keys[1] else keys[1:])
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
        cwd = payload.get("cwd") or os.getcwd()
        keys = session_keys(payload, actual, cwd)
        player.bump_session(keys[0])  # this summary replaces the session's older queued one
        rewrite = bool(cfg.get("rewrite", {}).get("enabled")) and not has_spoken_line(text)
        job = {"summary": summary, "topic": spoken_topic(text), "source": actual, "cwd": cwd, "keys": keys,
               "transcript": payload.get("transcript_path") or "", "reply": text if rewrite else "",
               **player.snapshot(keys)}
        spawn_speaker(summary, actual, job)
    return f"speaking [{actual}]: {summary}" + (" (rewriting with the local model)" if rewrite else "")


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


def main(argv=None):
    argv = list(sys.argv[1:] if argv is None else argv)
    cmd = argv[0] if argv else "status"
    rest = argv[1:]
    if cmd == "hook":
        return cmd_hook(rest)
    if cmd == "_job":  # internal: detached worker
        import speaker
        speaker.run_job_file(rest[0])
        return 0
    if cmd == "say":
        text = " ".join(rest).strip() or sys.stdin.read().strip()
        if text:
            spawn_speaker(text, "manual")
        return 0
    if cmd in ("again", "repeat"):
        import speaker
        n = int(rest[0]) if rest and rest[0].isdigit() else 1
        said = speaker.recent()
        if len(said) >= n:
            spawn_speaker(said[n - 1], "again")
        else:
            print("Nothing that far back." if said else "Nothing has been spoken yet.")
        return 0
    if cmd == "recent":
        import speaker
        for i, line in enumerate(speaker.recent(), 1):
            print(f"{i}. {line}")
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
        import commands
        return commands.cmd_voices(json_out="--json" in rest)
    if cmd in ("state", "set"):
        import appstate
        return appstate.cmd_state(rest) if cmd == "state" else appstate.cmd_set(rest)
    if cmd == "try" and rest:
        import commands
        return commands.cmd_try(rest[0])
    if cmd == "relay":
        import relay
        return relay.serve()
    if cmd in ("status", "-h", "--help", "help"):
        if cmd != "status":
            print(__doc__)
            return 0
        import commands
        return commands.cmd_status()
    print(__doc__)
    return 2


if __name__ == "__main__":
    sys.exit(main())
