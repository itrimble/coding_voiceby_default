"""Tests for narrator/appstate.py, the `voice state` and `voice set` commands the menu bar app calls.
Run: python3 -m unittest discover tests"""
import contextlib
import io
import json
import os
import sys
import tempfile
import unittest
from unittest import mock

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "narrator"))
import appstate  # noqa: E402
import player  # noqa: E402

TEMPLATE = os.path.join(HERE, "..", "config", "voice-stack.toml")


class AppStateCase(unittest.TestCase):
    """Every test gets its own fake ~/.voice-stack; nothing touches the real one."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = self.tmp.name
        self.config = os.path.join(self.root, "config.toml")
        self.flag = os.path.join(self.root, "muted")
        for name, value in (("ROOT", self.root), ("CONFIG", self.config), ("MUTE_FLAG", self.flag)):
            patcher = mock.patch.object(player, name, value)
            patcher.start()
            self.addCleanup(patcher.stop)

    def write_config(self, text=None):
        if text is None:
            with open(TEMPLATE, encoding="utf-8") as fh:
                text = fh.read()
        with open(self.config, "w", encoding="utf-8") as fh:
            fh.write(text)
        return text

    def read_config(self):
        with open(self.config, encoding="utf-8") as fh:
            return fh.read()

    def run_cmd(self, fn, *args):
        out, err = io.StringIO(), io.StringIO()
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            code = fn(*args)
        return code, out.getvalue(), err.getvalue()


class StateTests(AppStateCase):
    def test_defaults_when_there_is_no_config_file(self):
        code, out, _ = self.run_cmd(appstate.cmd_state, [])
        state = json.loads(out)
        self.assertEqual(code, 0)
        self.assertFalse(state["muted"])
        self.assertIsNone(state["muted_by"])
        self.assertEqual((state["voice"], state["speed"], state["volume"]), ("af_heart", 1.0, 0.8))
        self.assertEqual(state["label"], "project")
        self.assertFalse(state["speak_headless"])

    def test_flag_file_means_muted(self):
        open(self.flag, "w").close()
        state = json.loads(self.run_cmd(appstate.cmd_state, [])[1])
        self.assertTrue(state["muted"])
        self.assertEqual(state["muted_by"], "flag")
        self.assertFalse(state["config_muted"])

    def test_flag_and_config_both_set_reports_both(self):
        """`voice on` clears only the flag, so the app must be able to see the config setting separately."""
        open(self.flag, "w").close()
        self.write_config("[narration]\nmuted = true\n")
        state = json.loads(self.run_cmd(appstate.cmd_state, [])[1])
        self.assertEqual((state["muted_by"], state["config_muted"]), ("flag", True))

    def test_config_muted_means_muted(self):
        self.write_config("[narration]\nmuted = true\n")
        state = json.loads(self.run_cmd(appstate.cmd_state, [])[1])
        self.assertTrue(state["muted"])
        self.assertEqual(state["muted_by"], "config")
        self.assertTrue(state["config_muted"])

    def test_reads_values_from_the_live_config(self):
        self.write_config('[voice]\nvoice = "bf_emma"\nspeed = 1.2\nvolume = 0.5\n')
        state = json.loads(self.run_cmd(appstate.cmd_state, [])[1])
        self.assertEqual((state["voice"], state["speed"], state["volume"]), ("bf_emma", 1.2, 0.5))

    def test_output_is_one_json_line(self):
        out = self.run_cmd(appstate.cmd_state, [])[1]
        self.assertEqual(len(out.strip().splitlines()), 1)


class SetTests(AppStateCase):
    def changed_lines(self, before, after):
        old, new = before.splitlines(), after.splitlines()
        self.assertEqual(len(old), len(new), "no line may be added or removed")
        return [(a, b) for a, b in zip(old, new) if a != b]

    def test_speed_changes_one_line_and_keeps_its_comment(self):
        before = self.write_config()
        code, _, _ = self.run_cmd(appstate.cmd_set, ["speed", "1.2"])
        self.assertEqual(code, 0)
        diff = self.changed_lines(before, self.read_config())
        self.assertEqual(len(diff), 1)
        self.assertIn("speed = 1.2", diff[0][1])
        self.assertIn("# 0.8 slower ... 1.3 faster", diff[0][1])

    def test_voice_also_sets_the_matching_language_code(self):
        before = self.write_config()
        self.assertEqual(self.run_cmd(appstate.cmd_set, ["voice", "bf_emma"])[0], 0)
        after = self.read_config()
        self.assertEqual(len(self.changed_lines(before, after)), 2)
        cfg = player.load_config(self.config)
        self.assertEqual((cfg["voice"]["voice"], cfg["voice"]["lang_code"]), ("bf_emma", "b"))

    def test_voice_change_keeps_comment_column(self):
        self.write_config('[voice]\nvoice = "af_heart"        # kokoro name\nlang_code = "a"\n')
        self.run_cmd(appstate.cmd_set, ["voice", "bm_george"])
        line = [ln for ln in self.read_config().splitlines() if ln.startswith("voice =")][0]
        self.assertEqual(line.index("#"), len('voice = "af_heart"        '))

    def test_round_trip_through_the_real_config_loader(self):
        self.write_config()
        for key, value in (("speed", "0.9"), ("volume", "0.35"), ("label", "project+agent"),
                           ("speak_headless", "true")):
            self.assertEqual(self.run_cmd(appstate.cmd_set, [key, value])[0], 0, key)
        cfg = player.load_config(self.config)
        self.assertEqual(cfg["voice"]["speed"], 0.9)
        self.assertEqual(cfg["voice"]["volume"], 0.35)
        self.assertEqual(cfg["narration"]["label"], "project+agent")
        self.assertIs(cfg["narration"]["speak_headless"], True)

    def test_muted_in_config_can_be_cleared(self):
        """`voice on` only removes the flag file, so the app needs this to unmute a config-muted setup."""
        self.write_config("[narration]\nmuted = true  # set by hand\n")
        self.assertEqual(self.run_cmd(appstate.cmd_set, ["muted", "false"])[0], 0)
        line = [ln for ln in self.read_config().splitlines() if ln.startswith("muted")][0]
        self.assertTrue(line.startswith("muted = false"))
        self.assertEqual(line.index("#"), len("muted = true  "))  # "false" is a letter longer; comment stays put
        self.assertTrue(line.endswith("# set by hand"))
        self.assertFalse(json.loads(self.run_cmd(appstate.cmd_state, [])[1])["muted"])

    def test_other_sections_are_untouched(self):
        before = self.write_config()
        self.run_cmd(appstate.cmd_set, ["volume", "0.6"])
        self.assertEqual(len(self.changed_lines(before, self.read_config())), 1)

    def test_missing_key_is_inserted_in_its_section(self):
        self.write_config("[voice]\nspeed = 1.0\n\n[narration]\nmuted = false\n")
        self.run_cmd(appstate.cmd_set, ["label", "off"])
        cfg = player.load_config(self.config)
        self.assertEqual(cfg["narration"]["label"], "off")
        self.assertFalse(cfg["narration"]["muted"])

    def test_missing_section_and_missing_file_are_created(self):
        self.assertFalse(os.path.exists(self.config))
        self.assertEqual(self.run_cmd(appstate.cmd_set, ["speed", "1.1"])[0], 0)
        self.assertEqual(player.load_config(self.config)["voice"]["speed"], 1.1)

    def test_bad_values_are_refused_and_change_nothing(self):
        before = self.write_config()
        bad = [("speed", "5"), ("speed", "0.1"), ("speed", "fast"), ("volume", "-0.1"), ("volume", "1.5"),
               ("voice", "x y"), ("voice", 'af_"heart'), ("voice", ""), ("label", "loud"),
               ("speak_headless", "maybe"), ("muted", "yes"), ("nonsense", "1")]
        for key, value in bad:
            code, _, err = self.run_cmd(appstate.cmd_set, [key, value])
            self.assertEqual(code, 2, f"{key}={value!r} should be refused")
            self.assertTrue(err.strip())
        self.assertEqual(self.read_config(), before)

    def test_missing_arguments_are_refused(self):
        self.assertEqual(self.run_cmd(appstate.cmd_set, [])[0], 2)
        self.assertEqual(self.run_cmd(appstate.cmd_set, ["speed"])[0], 2)

    def test_previous_file_is_kept_as_a_single_rolling_backup(self):
        before = self.write_config()
        self.run_cmd(appstate.cmd_set, ["speed", "1.1"])
        self.run_cmd(appstate.cmd_set, ["speed", "1.2"])
        backups = os.listdir(os.path.join(self.root, "backups"))
        self.assertEqual(backups, ["config.toml.last-set"])
        with open(os.path.join(self.root, "backups", backups[0]), encoding="utf-8") as fh:
            kept = fh.read()
        self.assertIn("speed = 1.1", kept)
        self.assertNotEqual(kept, before)

    def test_no_temp_files_left_behind(self):
        self.write_config()
        self.run_cmd(appstate.cmd_set, ["speed", "1.1"])
        self.assertEqual(sorted(os.listdir(self.root)), ["backups", "config.toml"])


class VoicesCommandTests(AppStateCase):
    """`voice voices --json` against a tiny fake of the Kokoro server, because the menu bar app parses this output."""

    def serve(self, body):
        import http.server
        import threading

        class Handler(http.server.BaseHTTPRequestHandler):
            def do_GET(self):  # noqa: N802
                self.send_response(200)
                self.send_header("Content-Type", "application/json")
                self.end_headers()
                self.wfile.write(json.dumps(body).encode())

            def log_message(self, *args):
                pass

        server = http.server.HTTPServer(("127.0.0.1", 0), Handler)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        self.addCleanup(server.server_close)
        self.addCleanup(server.shutdown)
        return f"http://127.0.0.1:{server.server_address[1]}"

    def run_voices(self, server, *args):
        import commands
        cfg = player.load_config(self.config)
        cfg["voice"]["server"] = server
        with mock.patch.object(player, "load_config", lambda *a, **k: cfg):
            return self.run_cmd(lambda: commands.cmd_voices(*args))

    def test_json_output_lists_voices_and_the_current_one(self):
        server = self.serve({"data": [{"id": "af_heart"}, {"id": "bf_emma"}]})
        code, out, _ = self.run_voices(server, True)
        self.assertEqual(code, 0)
        self.assertEqual(json.loads(out), {"voices": ["af_heart", "bf_emma"], "current": "af_heart"})

    def test_plain_output_is_unchanged_for_people(self):
        server = self.serve({"data": [{"id": "af_heart"}, {"id": "bf_emma"}]})
        code, out, _ = self.run_voices(server)
        self.assertEqual(code, 0)
        self.assertIn("American English:", out)
        self.assertNotIn("{", out)

    def test_a_dead_server_is_a_failure_not_empty_json(self):
        code, out, _ = self.run_voices("http://127.0.0.1:1", True)
        self.assertEqual(code, 1)
        self.assertNotIn('"voices"', out)


class VoicesJsonTests(unittest.TestCase):
    def test_format(self):
        out = json.loads(appstate.voices_json(["af_heart", "bf_emma"], "bf_emma"))
        self.assertEqual(out, {"voices": ["af_heart", "bf_emma"], "current": "bf_emma"})


if __name__ == "__main__":
    unittest.main()
