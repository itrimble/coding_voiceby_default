"""Tests for narrator/voice.py hook decisions. No audio is played.

Run: python3 -m unittest discover tests
"""
import os
import shutil
import sys
import tempfile
import unittest
from unittest import mock

HERE = os.path.dirname(os.path.abspath(__file__))
_TMP = tempfile.mkdtemp(prefix="voice-test-")
os.environ["VOICE_STACK_HOME"] = _TMP  # must be set before player is imported
sys.path.insert(0, os.path.join(HERE, "..", "narrator"))
import player  # noqa: E402
import voice  # noqa: E402
_TMP = player.ROOT  # another test module may have imported player first

REPLY = "I added a dark mode switch to settings. It remembers your choice between launches."
TTY = {"tty": True, "args": (None, [])}


class HookTests(unittest.TestCase):
    def setUp(self):
        for name in os.listdir(_TMP):
            path = os.path.join(_TMP, name)
            if os.path.isfile(path):
                os.remove(path)
        player.set_muted(False)
        state = os.path.join(_TMP, "state")
        if os.path.isdir(state):
            shutil.rmtree(state)
        self.spoken = []
        p1 = mock.patch.object(voice, "spawn_speaker", side_effect=lambda t, s, *a: self.spoken.append((s, t)))
        p2 = mock.patch.object(player, "relay_send", return_value=False)
        p1.start(); p2.start()
        self.addCleanup(p1.stop); self.addCleanup(p2.stop)

    def run_hook(self, source, payload, env=None, **kw):
        return voice.handle_hook(source, payload, env=env or {}, **{**TTY, **kw})

    # ---- each harness's payload shape ----
    def test_claude_stop(self):
        out = self.run_hook("claude", {"hook_event_name": "Stop", "last_assistant_message": REPLY})
        self.assertTrue(out.startswith("speaking [claude]"), out)
        self.assertEqual(self.spoken[0][0], "claude")

    def test_grok_detected_through_claude_settings_hook(self):
        payload = {"hook_event_name": "Stop", "hookEventName": "stop", "lastAssistantMessage": REPLY,
                   "last_assistant_message": REPLY}
        self.assertIn("speaking [grok]", self.run_hook("claude", payload))

    def test_codex_stop_and_notify(self):
        self.assertIn("speaking", self.run_hook("codex", {"hook_event_name": "Stop", "last_assistant_message": REPLY}))
        player.is_duplicate("reset", 0)  # clear dedupe
        self.assertIn("speaking", self.run_hook(
            "codex", {"type": "agent-turn-complete", "last-assistant-message": REPLY + " Again."}))

    def test_kimi_and_hermes_shapes(self):
        self.assertIn("speaking", self.run_hook("kimi", {"hook_event_name": "Stop", "response_text": REPLY}))
        self.assertIn("speaking", self.run_hook(
            "hermes", {"assistant_response": "The backup script now runs nightly. Check it tomorrow morning."},
            explicit_event="post_llm_call"))

    # ---- hushing ----
    def test_prompt_submit_hushes(self):
        with mock.patch.object(player, "hush") as hush:
            out = self.run_hook("claude", {"hook_event_name": "UserPromptSubmit", "prompt": "hi"})
        hush.assert_called_once()
        self.assertEqual(out, "hushed (prompt)")
        self.assertEqual(self.spoken, [])

    def test_background_prompt_does_not_hush(self):
        with mock.patch.object(player, "hush") as hush:
            out = self.run_hook("claude", {"hook_event_name": "UserPromptSubmit"}, tty=False)
        hush.assert_not_called()
        self.assertIn("not hushing", out)

    def test_codex_interrupt_hushes(self):
        with mock.patch.object(player, "hush") as hush:
            self.run_hook("codex", {"hook_event_name": "Interrupt"})
        hush.assert_called_once()

    # ---- staying quiet ----
    def test_subagent_stop_ignored(self):
        out = self.run_hook("claude", {"hook_event_name": "SubagentStop", "last_assistant_message": REPLY})
        self.assertEqual(self.spoken, [])
        self.assertIn("ignored", out)

    def test_headless_claude_is_quiet(self):
        out = self.run_hook("claude", {"hook_event_name": "Stop", "last_assistant_message": REPLY},
                            env={"CLAUDE_CODE_ENTRYPOINT": "sdk-cli"})
        self.assertIn("headless", out)
        self.assertEqual(self.spoken, [])

    def test_no_terminal_is_quiet(self):
        out = self.run_hook("codex", {"hook_event_name": "Stop", "last_assistant_message": REPLY}, tty=False)
        self.assertIn("no terminal", out)

    def test_force_overrides_headless(self):
        out = self.run_hook("claude", {"hook_event_name": "Stop", "last_assistant_message": REPLY},
                            env={"CLAUDE_CODE_ENTRYPOINT": "sdk-cli", "VOICE_STACK_FORCE": "1"}, tty=False)
        self.assertIn("speaking", out)

    def test_muted_is_quiet_even_when_forced(self):
        player.set_muted(True)
        out = self.run_hook("claude", {"hook_event_name": "Stop", "last_assistant_message": REPLY},
                            env={"VOICE_STACK_FORCE": "1"})
        self.assertEqual(out, "quiet: muted")
        player.set_muted(False)

    def test_duplicate_within_window_spoken_once(self):
        payload = {"hook_event_name": "Stop", "last_assistant_message": REPLY}
        self.run_hook("claude", payload)
        self.assertEqual(self.run_hook("grok", payload), "quiet: duplicate")
        self.assertEqual(len(self.spoken), 1)

    def test_code_only_reply_quiet(self):
        out = self.run_hook("claude", {"hook_event_name": "Stop", "last_assistant_message": "```\nls\n```"})
        self.assertEqual(out, "quiet: nothing worth saying")

    # ---- the CLI contract ----
    def test_hook_cli_prints_nothing_and_survives_bad_json(self):
        import io
        import contextlib
        buf = io.StringIO()
        with contextlib.redirect_stdout(buf), mock.patch.object(sys, "stdin", io.StringIO("{not json")):
            rc = voice.main(["hook", "codex"])
        self.assertEqual(rc, 0)
        self.assertEqual(buf.getvalue(), "")


class HeadlessArgsTests(unittest.TestCase):
    def test_scripted_runs_detected(self):
        cases = [
            ("claude", ["-p", "hi"]), ("claude", ["--print", "hi"]), ("codex", ["exec", "hi"]),
            ("grok", ["-p", "hi"]), ("qwen", ["--prompt=hi"]), ("kimi", ["-p", "hi"]),
            ("opencode", ["run", "hi"]), ("hermes", ["chat", "-q", "hi"]),
        ]
        for name, words in cases:
            self.assertTrue(voice.headless_from_args(name, words), (name, words))

    def test_interactive_runs_not_flagged(self):
        for name, words in [("claude", []), ("claude", ["--resume"]), ("codex", []), ("codex", ["resume"]),
                            ("grok", []), ("opencode", []), ("kimi", ["-c"]), (None, [])]:
            self.assertEqual(voice.headless_from_args(name, words), "", (name, words))

    def test_codex_prompt_text_containing_exec_is_not_headless(self):
        self.assertEqual(voice.headless_from_args("codex", ["fix", "the", "exec", "bug"]), "")

    def test_scripted_parent_keeps_quiet(self):
        with mock.patch.object(voice, "spawn_speaker") as spawn:
            out = voice.handle_hook("grok", {"hook_event_name": "Stop", "last_assistant_message": REPLY},
                                    env={}, tty=True, args=("grok", ["-p", "x"]))
        spawn.assert_not_called()
        self.assertIn("headless (grok -p)", out)

    def test_claude_env_marker_ignored_for_other_harnesses(self):
        cfg = player.load_config()
        self.assertEqual(voice.interactive_reason({}, cfg, {"CLAUDE_CODE_ENTRYPOINT": "sdk-cli"}, True, "grok",
                                                  (None, [])), "")


TUI = (40128, "ttys004", "opencode")
SERVER = (73560, "??", "/Users/ian/.npm-global/lib/node_modules/@opencode/cli/bin/opencode.exe serve --service")
RUN = (51731, "??", "opencode run Reply with exactly: Test only.")
HERMES_Z = (52591, "??", "/Users/ian/.hermes/tools/python3 -I -c import os, re ('-z', '--full-tree') -z Reply now.")
GATEWAY = (40949, "??", "/Users/ian/.hermes/tools/python3 -m hermes_cli.main --profile default gateway run --quiet")
HERMES_TUI = (60001, "ttys002", "/Users/ian/.hermes/tools/python3 -I -c import os, re ('-z', '--full-tree') chat")
CWD = {40128: "/p/secondbrain", 51731: "/p/MasterChief"}.get


class SharedServerTests(unittest.TestCase):
    """OpenCode and Hermes plugins run in one shared server; the client processes decide."""

    def reason(self, source, payload, procs):
        return voice.client_reason(source, payload, procs, cwd_of=lambda pid: CWD(pid, ""))

    def test_opencode_tui_turn_speaks_while_a_script_runs_elsewhere(self):
        self.assertEqual(self.reason("opencode", {"cwd": "/p/secondbrain"}, [TUI, SERVER, RUN]), "")

    def test_opencode_run_is_quiet_even_with_tui_open(self):
        self.assertEqual(self.reason("opencode", {"cwd": "/p/MasterChief"}, [TUI, SERVER, RUN]),
                         "headless (opencode run)")

    def test_opencode_with_no_window_is_quiet(self):
        self.assertIn("no interactive opencode", self.reason("opencode", {}, [SERVER]))

    def test_hermes_oneshot_is_quiet_and_chat_speaks(self):
        self.assertEqual(self.reason("hermes", {"platform": "cli"}, [GATEWAY, HERMES_Z]), "headless (hermes -z)")
        self.assertEqual(self.reason("hermes", {"platform": "cli"}, [GATEWAY, HERMES_TUI]), "")
        self.assertEqual(self.reason("hermes", {"platform": "desktop"}, [GATEWAY]), "")
        self.assertIn("no interactive", self.reason("hermes", {"platform": "cli"}, [GATEWAY]))

    def test_verdict_from_prompt_time_is_reused_at_turn_end(self):
        cfg = player.load_config()
        payload = {"adapter_interactive": True, "session_id": "ses_abc", "cwd": "/p/MasterChief"}
        with mock.patch.object(voice, "proc_cwd", side_effect=lambda pid: CWD(pid, "")):
            first = voice.interactive_reason(payload, cfg, {}, False, "opencode", (None, []), "prompt",
                                             [TUI, SERVER, RUN])
        # the run client has exited by the time the turn ends; the stored verdict still applies
        later = voice.interactive_reason(payload, cfg, {}, False, "opencode", (None, []), "stop", [TUI, SERVER])
        self.assertEqual(first, "headless (opencode run)")
        self.assertEqual(later, first)

    def test_only_shared_server_tools_may_vouch(self):
        cfg = player.load_config()
        self.assertIn("no terminal", voice.interactive_reason({"adapter_interactive": True}, cfg, {}, False,
                                                              "claude", (None, [])))


class ConcurrencyTests(unittest.TestCase):
    def test_parallel_identical_hooks_speak_exactly_once(self):
        import subprocess
        state = os.path.join(_TMP, "state")
        shutil.rmtree(state, ignore_errors=True)
        code = (
            "import os,sys,json; sys.path.insert(0, %r); import voice, player; "
            "voice.spawn_speaker = lambda t, s, *a: print('SPOKE'); "
            "print(voice.handle_hook('claude', {'hook_event_name':'Stop',"
            "'last_assistant_message':'The parallel turn finished cleanly. Nothing else to check.'}, env={}, "
            "tty=True, args=(None, [])))" % os.path.join(HERE, "..", "narrator")
        )
        env = {**os.environ, "VOICE_STACK_HOME": _TMP}
        procs = [subprocess.Popen([sys.executable, "-c", code], stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                                  text=True, env=env) for _ in range(6)]
        outs = [p.communicate(timeout=30) for p in procs]
        spoke = sum(o.count("SPOKE") for o, _ in outs)
        self.assertEqual(spoke, 1, outs)
        self.assertFalse(any("Error" in e for _, e in outs), outs)


class RelayTests(unittest.TestCase):
    def cfg(self, url="http://127.0.0.1:18762", when="always"):
        c = player.load_config()
        c["relay"].update(url=url, when=when)
        return c

    def test_relay_rules(self):
        self.assertFalse(player.relay_wanted(self.cfg(url=""), {"SSH_CONNECTION": "x"}))
        self.assertTrue(player.relay_wanted(self.cfg(), {}))
        self.assertFalse(player.relay_wanted(self.cfg(when="ssh"), {}))
        self.assertTrue(player.relay_wanted(self.cfg(when="ssh"), {"SSH_CONNECTION": "1.2.3.4 5 6.7.8.9 22"}))

    def test_unreachable_relay_never_plays_locally(self):
        with mock.patch.object(player, "relay_send", return_value=False), \
                mock.patch.object(player, "synthesize") as synth, mock.patch.object(player.subprocess, "Popen") as pop:
            out = player.speak_now("Test only.", self.cfg(), gen=player.bump_generation(), source="t")
        self.assertEqual(out, "relay-unreachable")
        synth.assert_not_called()
        pop.assert_not_called()

    def test_relay_accepted(self):
        with mock.patch.object(player, "relay_send", return_value=True), mock.patch.object(player, "synthesize") as s:
            self.assertEqual(player.speak_now("Test only.", self.cfg(), gen=player.bump_generation()), "relayed")
        s.assert_not_called()


class GenerationTests(unittest.TestCase):
    def test_hush_supersedes_pending_speech(self):
        gen = player.bump_generation()
        with mock.patch.object(player, "relay_send", return_value=False):
            player.hush()
        self.assertNotEqual(player.current_generation(), gen)


if __name__ == "__main__":
    unittest.main()
