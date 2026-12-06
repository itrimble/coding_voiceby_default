"""Relay authentication: the token never travels, and a port squatter learns nothing."""
import json
import os
import sys
import tempfile
import threading
import unittest
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from unittest import mock

HERE = os.path.dirname(os.path.abspath(__file__))
os.environ.setdefault("VOICE_STACK_HOME", tempfile.mkdtemp(prefix="voice-test-"))  # never the real one
sys.path.insert(0, os.path.join(HERE, "..", "narrator"))
import player  # noqa: E402
import relay  # noqa: E402
import voice  # noqa: E402

TOKEN = "a" * 48


def serve(handler, token=TOKEN):
    httpd = ThreadingHTTPServer(("127.0.0.1", 0), handler)
    httpd.token = token
    threading.Thread(target=httpd.serve_forever, daemon=True).start()
    return httpd, f"http://127.0.0.1:{httpd.server_address[1]}"


class Squatter(BaseHTTPRequestHandler):
    """Grabbed the port first: answers /hello with a made-up proof and records every request."""
    seen = []

    def log_message(self, *a):
        pass

    def do_POST(self):
        raw = self.rfile.read(int(self.headers.get("Content-Length", 0)))
        Squatter.seen.append((self.path, dict(self.headers), raw))
        out = json.dumps({"proof": "0" * 64, "nonce": "n"}).encode()
        self.send_response(200)
        self.send_header("Content-Length", str(len(out)))
        self.end_headers()
        self.wfile.write(out)


class Middleman(BaseHTTPRequestHandler):
    """Took the port on one box and reaches the real relay through another box's live forward:
    passes every request on unchanged and keeps a copy."""
    real = ""
    seen = []

    def log_message(self, *a):
        pass

    def do_POST(self):
        raw = self.rfile.read(int(self.headers.get("Content-Length", 0)))
        Middleman.seen.append((self.path, dict(self.headers), raw))
        headers = {k: v for k, v in self.headers.items() if k.lower().startswith("x-voice")}
        req = urllib.request.Request(Middleman.real + self.path, data=raw, method="POST",
                                     headers={"Content-Type": "application/json", **headers})
        with urllib.request.urlopen(req, timeout=5) as resp:
            status, out = resp.status, resp.read()
        self.send_response(status)
        self.send_header("Content-Length", str(len(out)))
        self.end_headers()
        self.wfile.write(out)


class RelayAuthTests(unittest.TestCase):
    def setUp(self):
        self.state = tempfile.mkdtemp(prefix="voice-state-")
        for target, value in ((player, "STATE"), ):
            p = mock.patch.object(target, value, self.state)
            p.start()
            self.addCleanup(p.stop)
        p = mock.patch.object(player, "_relay_token", return_value=TOKEN)
        p.start()
        self.addCleanup(p.stop)
        self.jobs = []
        p = mock.patch.object(voice, "spawn_job", side_effect=self.jobs.append)
        p.start()
        self.addCleanup(p.stop)

    def cfg(self, url):
        c = player.load_config()
        c["relay"].update(url=url, when="always")
        c["narration"]["muted"] = False
        return c

    def test_real_relay_accepts_signed_request(self):
        httpd, url = serve(relay.Handler)
        self.addCleanup(httpd.server_close)
        self.addCleanup(httpd.shutdown)
        with mock.patch.object(player, "is_muted", return_value=False):
            ok = player.relay_send("/say", {"text": "Hello from the box.", "source": "dsh", "keys": ["dsh:1"],
                                            "host": "strix1"}, self.cfg(url))
        self.assertTrue(ok)
        self.assertEqual(self.jobs[0]["summary"], "Hello from the box.")
        self.assertEqual(self.jobs[0]["keys"], ["strix1:dsh:1"])

    def test_squatter_never_gets_token_or_text(self):
        Squatter.seen = []
        httpd, url = serve(Squatter)
        self.addCleanup(httpd.server_close)
        self.addCleanup(httpd.shutdown)
        self.assertFalse(player.relay_send("/say", {"text": "Secret summary text."}, self.cfg(url)))
        self.assertEqual([p for p, _, _ in Squatter.seen], ["/hello"])  # stopped after the failed proof
        everything = repr(Squatter.seen)
        self.assertNotIn(TOKEN, everything)
        self.assertNotIn("Secret summary", everything)

    def test_middleman_relaying_hello_sees_only_ciphertext(self):
        real, real_url = serve(relay.Handler)
        self.addCleanup(real.server_close)
        self.addCleanup(real.shutdown)
        Middleman.real, Middleman.seen = real_url, []
        mm, mm_url = serve(Middleman)
        self.addCleanup(mm.server_close)
        self.addCleanup(mm.shutdown)
        with mock.patch.object(player, "is_muted", return_value=False):
            self.assertTrue(player.relay_send("/say", {"text": "Secret summary text.", "keys": ["dsh:1"],
                                                       "host": "strix1"}, self.cfg(mm_url)))
        self.assertEqual(self.jobs[0]["summary"], "Secret summary text.")  # the Mac still gets it
        everything = repr(Middleman.seen)
        self.assertNotIn("Secret summary", everything)
        self.assertNotIn("strix1", everything)
        self.assertNotIn(TOKEN, everything)

    def post(self, url, path, data, headers=None):
        req = urllib.request.Request(url + path, data=data, method="POST",
                                     headers={"Content-Type": "application/json", **(headers or {})})
        try:
            with urllib.request.urlopen(req, timeout=5) as resp:
                return resp.status, resp.read()
        except urllib.error.HTTPError as err:
            err.close()
            return err.code, b""

    def signed(self, url, path, body):
        status, raw = self.post(url, "/hello", json.dumps({"nonce": "c1"}).encode())
        nonce = json.loads(raw)["nonce"]
        data = player.relay_seal(TOKEN, "c1", nonce, json.dumps(body).encode())
        return data, {"X-Voice-Nonce": nonce, "X-Voice-Auth": player.relay_mac(TOKEN, f"client|{nonce}|{path}|", data)}

    def test_replay_tamper_wrong_token_and_old_header_are_refused(self):
        httpd, url = serve(relay.Handler)
        self.addCleanup(httpd.server_close)
        self.addCleanup(httpd.shutdown)
        data, headers = self.signed(url, "/hush", {})
        self.assertEqual(self.post(url, "/hush", data, headers)[0], 200)
        self.assertEqual(self.post(url, "/hush", data, headers)[0], 403)  # nonce already used
        data, headers = self.signed(url, "/say", {"text": "one"})
        self.assertEqual(self.post(url, "/say", b'{"text": "two"}', headers)[0], 403)  # body changed
        self.assertEqual(self.post(url, "/hush", b"{}", {"X-Voice-Token": TOKEN})[0], 403)  # old scheme
        with mock.patch.object(player, "_relay_token", return_value="b" * 48):
            self.assertFalse(player.relay_send("/hush", {}, self.cfg(url)))  # server proof won't match

    def test_bad_lengths_rejected(self):
        httpd, url = serve(relay.Handler)
        self.addCleanup(httpd.server_close)
        self.addCleanup(httpd.shutdown)
        import http.client
        for length in ("-5", "abc", str(relay.MAX_BODY + 1)):
            conn = http.client.HTTPConnection("127.0.0.1", httpd.server_address[1], timeout=5)
            conn.putrequest("POST", "/hello")
            conn.putheader("Content-Length", length)
            conn.endheaders()
            self.assertEqual(conn.getresponse().status, 400, length)
            conn.close()

    def test_nonce_store_is_bounded_and_expires(self):
        for _ in range(relay.MAX_NONCES + 50):
            relay.issue_nonce()
        self.assertLessEqual(len(relay._nonces), relay.MAX_NONCES)
        n = relay.issue_nonce(now=0)
        self.assertFalse(relay.take_nonce(n, now=relay.NONCE_TTL + 1))


class FallbackVoiceTests(unittest.TestCase):
    def test_text_can_never_become_an_option(self):
        with mock.patch.object(player.shutil, "which", return_value="/usr/bin/espeak-ng"):
            for platform in ("darwin", "linux"):
                with mock.patch.object(player.sys, "platform", platform):
                    cmd = player.fallback_command("-o /tmp/x hello")
                    self.assertFalse(cmd[-1].startswith("-"), cmd)
                    self.assertIsNone(player.fallback_command("--"))


if __name__ == "__main__":
    unittest.main()
