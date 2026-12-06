"""Mac side of "speak on my Mac": accept summaries from boxes you SSH into.

Listens on 127.0.0.1 only. A Linux box reaches it through the SSH session you
opened from this Mac (RemoteForward 127.0.0.1:18762 -> 127.0.0.1:18762), so no
port is opened on any network. Requests must carry the shared token from
~/.voice-stack/relay.token (copied to the box at install).

  POST /say   {"text": "...", "source": "codex", "keys": [...], "host": "strix1"}   queue it here
  POST /hush  {}                                     stop everything
  POST /hush  {"keys": [...], "host": "strix1"}      stop only that session's speech
"""
import hmac
import json
import os
import sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import player  # noqa: E402

MAX_TEXT = 600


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

    def do_POST(self):
        if not hmac.compare_digest(self.headers.get("X-Voice-Token", ""), self.server.token):
            return self._reply(403)
        try:
            length = min(int(self.headers.get("Content-Length", 0)), 8192)
            body = json.loads(self.rfile.read(length) or b"{}")
        except (ValueError, json.JSONDecodeError):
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
            text = str(body.get("text", ""))[:MAX_TEXT].strip()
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
