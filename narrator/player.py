"""Speak text with the local voice, and stop it again.

Standard library only. Shared by every harness adapter on macOS and Linux.

- Synthesis: POST to the warm MLX-Audio server (OpenAI-style /v1/audio/speech).
- Playback: afplay (macOS) or pw-play / paplay / aplay (Linux).
- Queueing: summaries from different sessions wait their turn (one at a time, through
  a play lock) instead of cutting each other off; a summary that waited more than
  [narration] max_wait_seconds is dropped as stale.
- Cancelling: each session has its own "generation" number. A newer summary from the
  same session, or a prompt typed in that session, supersedes its queued or playing
  speech. `voice stop` bumps the global generation and silences everything.
- Remote: on a box with [relay] url set and reachable (the Strix boxes, through
  an SSH reverse forward), text is sent to the Mac you are sitting at instead.
"""
import hashlib
import hmac
import socket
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
    "narration": {"muted": False, "speak_headless": False, "dedupe_seconds": 10,
                  "label": "project", "agent_window_minutes": 30, "max_wait_seconds": 120},
    "rewrite": {"enabled": False, "url": "http://127.0.0.1:18150/v1", "model": "qwen4-35b-a3b", "timeout_seconds": 20},
    "relay": {"url": "", "when": "always", "listen_port": 18762},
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


def _session_file(key):
    digest = hashlib.sha256(str(key).encode()).hexdigest()[:16]
    os.makedirs(_path("sessions"), exist_ok=True)
    return os.path.join(STATE, "sessions", digest)


def bump_session(key):
    gen = f"{time.time_ns()}-{os.getpid()}"
    path = _session_file(key)
    with open(f"{path}.{os.getpid()}.tmp", "w") as fh:
        fh.write(gen)
    os.replace(f"{path}.{os.getpid()}.tmp", path)
    return gen


def session_generation(key):
    try:
        with open(_session_file(key)) as fh:
            return fh.read().strip()
    except FileNotFoundError:
        return ""


def snapshot(keys):
    """The generations a new job must still match when its turn comes: global plus per key."""
    return {"gen": current_generation(), "sgens": {k: session_generation(k) for k in keys if k}}


def is_current(job):
    if job.get("gen") is not None and current_generation() != job["gen"]:
        return False
    return all(session_generation(k) == g for k, g in (job.get("sgens") or {}).items())


def playing_keys():
    try:
        with open(_path("player.session")) as fh:
            return set(json.load(fh))
    except (FileNotFoundError, ValueError):
        return set()


def hush(keys=None):
    """Stop speech. No keys: everything (global). With keys: only speech from those sessions."""
    if not keys:
        bump_generation()
        stopped = stop_player()
        relay_send("/hush", {})
        return stopped
    keys = [k for k in keys if k]
    for key in keys:
        bump_session(key)
    stopped = bool(playing_keys() & set(keys)) and stop_player()
    relay_send("/hush", {"keys": keys, "host": socket.gethostname()})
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


def relay_wanted(cfg, env=None):
    """True when speech should go to the Mac you're sitting at instead of playing here.

    [relay] when = "always" (Strix boxes: nobody listens to the box itself) or
    "ssh" (the Mac mini: relay only sessions that came in over SSH; at the mini's
    own keyboard it speaks locally)."""
    env = os.environ if env is None else env
    relay = cfg.get("relay") or {}
    if not relay.get("url"):
        return False
    return relay.get("when", "always") == "always" or bool(env.get("SSH_CONNECTION"))


def relay_mac(token, label, data=b""):
    """HMAC-SHA256 that proves knowledge of the shared token without sending it."""
    return hmac.new(token.encode(), label.encode() + data, hashlib.sha256).hexdigest()


def relay_seal(token, ours, theirs, data):
    """Encrypt (or decrypt: the same XOR) a relay body for one request.

    Key: HMAC(token, "key|" + our nonce + "|" + their nonce), fresh for every request because
    their nonce is single use. Keystream: HMAC-SHA256(key, block counter), a PRF in counter
    mode. The request HMAC is computed over the ciphertext (encrypt-then-MAC), so a middleman
    that relays /hello to the real relay and gets a valid proof still sees only ciphertext."""
    key = hmac.new(token.encode(), f"key|{ours}|{theirs}".encode(), hashlib.sha256).digest()
    stream = b"".join(hmac.new(key, i.to_bytes(8, "big"), hashlib.sha256).digest()
                      for i in range((len(data) + 31) // 32))
    return bytes(a ^ b for a, b in zip(data, stream))


def _post(url, data, headers, timeout=2):
    req = urllib.request.Request(url, data=data, headers={"Content-Type": "application/json", **headers},
                                 method="POST")
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        return resp.status, resp.read(4096)


def relay_send(route, body, cfg=None):
    """POST to the relay if one is configured. Returns True when the relay accepted it.

    The token never goes over the wire. Whatever listens on the forwarded port must first
    prove it knows the token (HMAC of our nonce); only then is the request sent, signed
    with an HMAC over the relay's one-time nonce, the route and the body. A process that
    grabbed the port on the box while no voice login was open learns nothing: no token,
    no summary text. The body is encrypted with a one-time key (relay_seal), so even a middleman
    that passes our /hello on to the real relay and gets a genuine proof learns nothing."""
    cfg = cfg or load_config()
    if not relay_wanted(cfg):
        return False
    token = _relay_token()
    if not token:
        return False
    base = cfg["relay"]["url"].rstrip("/")
    ours = os.urandom(16).hex()
    try:
        status, raw = _post(base + "/hello", json.dumps({"nonce": ours}).encode(), {})
        hello = json.loads(raw or b"{}")
        theirs = str(hello.get("nonce", ""))
        if status != 200 or not theirs or not hmac.compare_digest(
                str(hello.get("proof", "")), relay_mac(token, f"server|{ours}")):
            log(f"relay on {base} could not prove it holds the token; nothing sent")
            return False
        data = relay_seal(token, ours, theirs, json.dumps(body).encode())
        status, _ = _post(base + route, data, {
            "X-Voice-Nonce": theirs, "X-Voice-Auth": relay_mac(token, f"client|{theirs}|{route}|", data)})
        return status == 200
    except (urllib.error.URLError, OSError, ValueError, AttributeError):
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
    """Used only when the Kokoro server is not reachable, so you still hear something.

    Leading dashes are removed so text can never be read as an option ("-o file")."""
    text = text.lstrip("-\u2013\u2014 \t\n")
    if not text:
        return None
    if sys.platform == "darwin":
        return ["say", text]
    if shutil.which("espeak-ng"):
        return ["espeak-ng", "--", text]
    return None


class _PlayTurn:
    """Wait for the speaker: one clip at a time across every narrator process on this Mac."""

    def __init__(self, job, max_wait):
        self.job, self.deadline, self.fh = job, float(job.get("created") or time.time()) + max_wait, None

    def wait(self):
        import fcntl
        self.fh = open(_path("play.lock"), "w")
        while True:
            if not is_current(self.job):
                return "superseded"
            try:
                fcntl.flock(self.fh, fcntl.LOCK_EX | fcntl.LOCK_NB)
                return "" if is_current(self.job) else "superseded"
            except BlockingIOError:
                if time.time() > self.deadline:
                    return "stale"
                time.sleep(0.2)

    def release(self):
        if self.fh:
            self.fh.close()  # closing drops the lock


def speak_now(text, cfg=None, gen=None, source="?", job=None):
    """Blocking: synthesize, wait for our turn, play. Run it detached (see voice.py)."""
    cfg = cfg or load_config()
    job = dict(job or {})
    job.setdefault("gen", gen if gen is not None else current_generation())
    job.setdefault("created", time.time())
    keys = job.get("keys") or []
    if relay_wanted(cfg):
        # Never fall back to this machine's speaker: the person is at another Mac.
        body = {"text": text, "source": source, "keys": keys, "host": socket.gethostname()}
        if relay_send("/say", body, cfg):
            log(f"relayed [{source}] {text}")
            return "relayed"
        log(f"relay unreachable, not speaking here (connect with the -voice ssh alias) [{source}]")
        return "relay-unreachable"
    if not is_current(job):
        log(f"superseded before playback [{source}]")
        return "superseded"
    t0 = time.time()
    fd, wav = tempfile.mkstemp(prefix="voice-", suffix=".wav", dir=_path(""))
    os.close(fd)
    turn = _PlayTurn(job, float(cfg["narration"].get("max_wait_seconds", 120)))
    try:
        try:
            synthesize(text, cfg, wav)
            cmd = player_command(wav, cfg["voice"].get("volume", 0.8))
            how = "kokoro"
        except (urllib.error.URLError, OSError, ValueError) as exc:
            log(f"kokoro server unreachable ({exc}); using fallback voice")
            cmd, how = fallback_command(text), "fallback"
        if not cmd:
            log("no audio player found")
            return "no-player"
        waited = time.time()
        why = turn.wait()
        if why:
            log(f"{'superseded before playback' if why == 'superseded' else 'dropped, waited too long'} [{source}]")
            return why
        proc = subprocess.Popen(cmd, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        with open(_path("player.pid"), "w") as fh:
            fh.write(str(proc.pid))
        with open(_path("player.session"), "w") as fh:
            json.dump(keys, fh)
        queued = f", queued {time.time() - waited:.1f}s" if time.time() - waited > 0.5 else ""
        log(f"spoke [{source}] via {how} in {time.time() - t0:.2f}s{queued}: {text}")
        proc.wait()
        return how
    finally:
        turn.release()
        try:
            os.remove(wav)
        except OSError:
            pass
