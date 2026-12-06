"""Mac side of "speak on my Mac": accept summaries from boxes you SSH into.

Listens on 127.0.0.1 only. A Linux box reaches it through the SSH session you
opened from this Mac (RemoteForward 127.0.0.1:18762 -> 127.0.0.1:18762), so no
port is opened on any network. Both ends hold the shared token in
~/.voice-stack/relay.token (copied to the box at install); it is never sent:

  POST /hello {"nonce": c}    -> {"proof": HMAC(token, "server|"+c), "nonce": s}
  then the request body, encrypted with a key from HMAC(token, c and s) (player.relay_seal),
  with X-Voice-Nonce: s and X-Voice-Auth: HMAC(token, "client|"+s+"|"+route+"|"+ciphertext).
  Each s works once, for 60 s.

So a process that takes the port on a box while no voice login is open can't prove
itself and never receives the token or any summary; one that passes /hello on to the real
relay through another box gets a proof but still only sees ciphertext.

  POST /say   {"text": "...", "source": "codex", "keys": [...], "host": "strix1"}   queue it here
  POST /hush  {}                                     stop everything
  POST /hush  {"keys": [...], "host": "strix1"}      stop only that session's speech
"""
import hmac
import threading
import time
import json
import os
import sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import player  # noqa: E402

MAX_TEXT = 600
MAX_BODY = 8192
NONCE_TTL = 60
MAX_NONCES = 256
_nonces = {}  # server nonce -> expiry; single use
_lock = threading.Lock()


def issue_nonce(client="", now=None):
    """A single-use server nonce, remembered with the client's nonce (needed to decrypt)."""
    now = time.time() if now is None else now
    nonce = os.urandom(16).hex()
    with _lock:
        for k in [k for k, (exp, _) in _nonces.items() if exp < now]:
            del _nonces[k]
        while len(_nonces) >= MAX_NONCES:  # unauthenticated /hello spam can't grow memory
            del _nonces[next(iter(_nonces))]
        _nonces[nonce] = (now + NONCE_TTL, client)
    return nonce


def take_nonce(nonce, now=None):
    """The client nonce paired with this server nonce, or None if unknown, used or expired."""
    now = time.time() if now is None else now
    with _lock:
        exp, client = _nonces.pop(nonce, (None, None))
    return client if exp is not None and exp >= now else None


def _clean(value, limit=200):
    return "".join(c for c in str(value) if c.isalnum() or c in ":-_.@/ ")[:limit]


def remote_keys(body):
    """Session keys from another machine, namespaced by its host so they never match ours."""
    host = _clean(body.get("host", "remote"), 60)
    keys = body.get("keys") if isinstance(body.get("keys"), list) else []
    return [f"{host}:{_clean(k)}" for k in keys[:4] if k]


def token():
    path = os.path.join(player.ROOT, "relay.token")
    if not os.path.exists(path):
        os.makedirs(player.ROOT, exist_ok=True)
        with open(os.open(path, os.O_WRONLY | os.O_CREAT, 0o600), "w") as fh:
            fh.write(os.urandom(24).hex())
    with open(path) as fh:
        return fh.read().strip()


class Handler(BaseHTTPRequestHandler):
    server_version = "voice-relay"

    def _reply(self, code, body=b""):
        self.send_response(code)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, fmt, *args):  # keep request text out of stderr logs
        pass

    def _read_body(self):
        """The raw body, or None when Content-Length is missing, negative or too big."""
        try:
            length = int(self.headers.get("Content-Length", ""))
        except ValueError:
            return None
        if length < 0 or length > MAX_BODY:
            return None
        return self.rfile.read(length)

    @staticmethod
    def _json(raw):
        try:
            body = json.loads(raw or b"{}")
        except (ValueError, UnicodeDecodeError):
            return None
        return body if isinstance(body, dict) else None

    def do_POST(self):
        raw = self._read_body()
        if raw is None:
            return self._reply(400)
        if self.path == "/hello":
            hello = self._json(raw)
            theirs = "".join(c for c in str((hello or {}).get("nonce", "")) if c in "0123456789abcdef")[:64]
            if not theirs:
                return self._reply(400)
            reply = {"proof": player.relay_mac(self.server.token, f"server|{theirs}"),
                     "nonce": issue_nonce(theirs)}
            return self._reply(200, json.dumps(reply).encode())
        nonce = self.headers.get("X-Voice-Nonce", "")
        want = player.relay_mac(self.server.token, f"client|{nonce}|{self.path}|", raw)
        if not hmac.compare_digest(self.headers.get("X-Voice-Auth", ""), want):
            return self._reply(403)
        client = take_nonce(nonce)
        if client is None:
            return self._reply(403)
        body = self._json(player.relay_seal(self.server.token, client, nonce, raw))
        if body is None:
            return self._reply(400)
        keys = remote_keys(body)
        if self.path == "/hush":
            if keys:
                for key in keys:
                    player.bump_session(key)
                if player.playing_keys() & set(keys):
                    player.stop_player()
            else:
                player.bump_generation()
                player.stop_player()
            return self._reply(200)
        if self.path == "/say":
            text = str(body.get("text", ""))[:MAX_TEXT].strip().lstrip("-\u2013\u2014 ")
            source = "".join(c for c in str(body.get("source", "remote")) if c.isalnum() or c in ":-_.")[:40]
            cfg = player.load_config()
            if text and not player.is_muted(cfg):
                import voice
                for key in keys[:1]:  # a newer summary from that session replaces its older queued one
                    player.bump_session(key)
                job = {"final": True, "summary": text, "source": f"remote:{source}", "keys": keys,
                       **player.snapshot(keys)}
                voice.spawn_job(job)
            return self._reply(200)
        return self._reply(404)


def serve():
    cfg = player.load_config()
    port = int(cfg["relay"].get("listen_port", 18762))
    httpd = ThreadingHTTPServer(("127.0.0.1", port), Handler)
    httpd.token = token()
    player.log(f"relay listening on 127.0.0.1:{port}")
    httpd.serve_forever()
    return 0
