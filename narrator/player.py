"""Speak text with the local voice, and stop it again.

Standard library only. Shared by every harness adapter on macOS and Linux.

- Synthesis: POST to the warm MLX-Audio server (OpenAI-style /v1/audio/speech).
- Playback: afplay (macOS) or pw-play / paplay / aplay (Linux).
- Cancelling: every new summary or hush bumps a "generation" number and stops
  the current player, so an older clip never talks over a newer one.
- Remote: on a box with [relay] url set and reachable (the Strix boxes, through
  an SSH reverse forward), text is sent to the Mac you are sitting at instead.
"""
import hashlib
import json
import os
import shutil
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.request

HOME = os.path.expanduser("~")
ROOT = os.environ.get("VOICE_STACK_HOME", os.path.join(HOME, ".voice-stack"))
STATE = os.path.join(ROOT, "state")
LOG = os.path.join(ROOT, "logs", "narrator.log")
MUTE_FLAG = os.path.join(ROOT, "muted")
CONFIG = os.path.join(ROOT, "config.toml")

DEFAULTS = {
    "voice": {
        "model": "mlx-community/Kokoro-82M-bf16",
        "voice": "af_heart",
        "speed": 1.0,
        "volume": 0.8,
        "lang_code": "a",
        "server": "http://127.0.0.1:18761",
    },
    "narration": {"muted": False, "speak_headless": False, "dedupe_seconds": 10},
    "relay": {"url": "", "listen_port": 18762},
}


def load_config(path=CONFIG):
    cfg = {k: dict(v) for k, v in DEFAULTS.items()}
    try:
        import tomllib  # Python 3.11+

        with open(path, "rb") as fh:
            user = tomllib.load(fh)
    except (FileNotFoundError, ImportError):
        return cfg
    except Exception as exc:  # a broken config must never break the agent
        log(f"config error, using defaults: {exc}")
        return cfg
    for section, values in user.items():
        if isinstance(values, dict) and section in cfg:
            cfg[section].update(values)
        elif isinstance(values, dict):
            cfg[section] = dict(values)
    return cfg


def log(msg):
    try:
        os.makedirs(os.path.dirname(LOG), exist_ok=True)
        if os.path.exists(LOG) and os.path.getsize(LOG) > 1_000_000:
            os.replace(LOG, LOG + ".1")
        with open(LOG, "a", encoding="utf-8") as fh:
            fh.write(time.strftime("%Y-%m-%d %H:%M:%S ") + msg.replace("\n", " ") + "\n")
    except OSError:
        pass


def is_muted(cfg):
    return os.path.exists(MUTE_FLAG) or bool(cfg["narration"].get("muted"))


def set_muted(muted):
    os.makedirs(ROOT, exist_ok=True)
    if muted:
        open(MUTE_FLAG, "w").close()
    elif os.path.exists(MUTE_FLAG):
        os.remove(MUTE_FLAG)


# ---------- generation counter and player pid (cancel-old-speech) ----------

def _path(name):
    os.makedirs(STATE, exist_ok=True)
    return os.path.join(STATE, name)


class state_lock:
    """Serialise check-and-claim steps across concurrent hook processes."""

    def __enter__(self):
        import fcntl
        self.fh = open(_path(".lock"), "w")
        fcntl.flock(self.fh, fcntl.LOCK_EX)
        return self

    def __exit__(self, *exc):
        import fcntl
        fcntl.flock(self.fh, fcntl.LOCK_UN)
        self.fh.close()


def bump_generation():
    gen = f"{time.time_ns()}-{os.getpid()}"
    tmp = _path(f".generation.{os.getpid()}.tmp")
    with open(tmp, "w") as fh:
        fh.write(gen)
    os.replace(tmp, _path("generation"))
    return gen


def current_generation():
    try:
        with open(_path("generation")) as fh:
            return fh.read().strip()
    except FileNotFoundError:
        return ""


def _pid_is_player(pid):
    try:
        out = subprocess.run(["ps", "-p", str(pid), "-o", "comm="], capture_output=True, text=True, timeout=2)
    except (OSError, subprocess.SubprocessError):
        return False
    name = os.path.basename(out.stdout.strip())
    return name in {"afplay", "pw-play", "paplay", "aplay", "pw-cat", "say"}


def stop_player():
    """Stop whatever this narrator is playing right now. Returns True if it stopped something."""
    try:
        with open(_path("player.pid")) as fh:
            pid = int(fh.read().strip() or 0)
    except (FileNotFoundError, ValueError):
        return False
    if pid and _pid_is_player(pid):
        try:
            os.kill(pid, 15)
            return True
        except ProcessLookupError:
            pass
    return False


def hush():
    """Cancel pending speech and stop current playback."""
    bump_generation()
    stopped = stop_player()
    relay_send("/hush", {})
    return stopped


# ---------- dedupe (Grok also runs Claude's hooks) ----------

def is_duplicate(text, window):
    digest = hashlib.sha256(text.encode()).hexdigest()[:16]
    path = _path("last-spoken")
    now = time.time()
    try:
        with open(path) as fh:
            last_digest, last_time = fh.read().split()
        if last_digest == digest and now - float(last_time) < window:
            return True
    except (FileNotFoundError, ValueError):
        pass
    with open(path, "w") as fh:
        fh.write(f"{digest} {now}")
    return False


# ---------- relay (speak on the Mac you are sitting at) ----------

def _relay_token():
    try:
        with open(os.path.join(ROOT, "relay.token")) as fh:
            return fh.read().strip()
    except FileNotFoundError:
        return ""


def relay_send(route, body, cfg=None):
    """POST to the relay if one is configured. Returns True when the relay accepted it."""
    cfg = cfg or load_config()
    url = (cfg.get("relay") or {}).get("url") or ""
    if not url:
        return False
    req = urllib.request.Request(
        url.rstrip("/") + route,
        data=json.dumps(body).encode(),
        headers={"Content-Type": "application/json", "X-Voice-Token": _relay_token()},
        method="POST",
    )
    try:
        with urllib.request.urlopen(req, timeout=2) as resp:
            return resp.status == 200
    except (urllib.error.URLError, OSError):
        return False


# ---------- synthesis and playback ----------

def synthesize(text, cfg, out_path):
    v = cfg["voice"]
    body = {
        "model": v["model"], "input": text, "voice": v["voice"], "speed": float(v["speed"]),
        "response_format": "wav", "lang_code": v.get("lang_code", "a"),
    }
    req = urllib.request.Request(
        v["server"].rstrip("/") + "/v1/audio/speech",
        data=json.dumps(body).encode(), headers={"Content-Type": "application/json"}, method="POST",
    )
    with urllib.request.urlopen(req, timeout=30) as resp, open(out_path, "wb") as fh:
        shutil.copyfileobj(resp, fh)
    return out_path


def player_command(path, volume):
    if sys.platform == "darwin":
        return ["afplay", "-v", str(volume), path]
    for exe, args in (("pw-play", ["--volume", str(volume)]), ("paplay", []), ("aplay", ["-q"])):
        if shutil.which(exe):
            return [exe, *args, path]
    return None


def fallback_command(text):
    """Used only when the Kokoro server is not reachable, so you still hear something."""
    if sys.platform == "darwin":
        return ["say", text]
    if shutil.which("espeak-ng"):
        return ["espeak-ng", text]
    return None


def speak_now(text, cfg=None, gen=None, source="?"):
    """Blocking: synthesize and play. Run it detached (see voice.py)."""
    cfg = cfg or load_config()
    gen = gen or bump_generation()
    stop_player()
    if relay_send("/say", {"text": text, "source": source}, cfg):
        log(f"relayed [{source}] {text}")
        return "relayed"
    t0 = time.time()
    fd, wav = tempfile.mkstemp(prefix="voice-", suffix=".wav", dir=_path(""))
    os.close(fd)
    try:
        try:
            synthesize(text, cfg, wav)
            cmd = player_command(wav, cfg["voice"].get("volume", 0.8))
            how = "kokoro"
        except (urllib.error.URLError, OSError, ValueError) as exc:
            log(f"kokoro server unreachable ({exc}); using fallback voice")
            cmd, how = fallback_command(text), "fallback"
        if current_generation() != gen:
            log(f"superseded before playback [{source}]")
            return "superseded"
        if not cmd:
            log("no audio player found")
            return "no-player"
        proc = subprocess.Popen(cmd, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        with open(_path("player.pid"), "w") as fh:
            fh.write(str(proc.pid))
        log(f"spoke [{source}] via {how} in {time.time() - t0:.2f}s: {text}")
        proc.wait()
        return how
    finally:
        try:
            os.remove(wav)
        except OSError:
            pass
