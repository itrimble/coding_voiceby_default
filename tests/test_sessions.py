"""Sessions, queueing and labels: who spoke, who waits, who gets hushed. No audio is played."""
import os
import sys
import tempfile
import threading
import time
import unittest
from unittest import mock

HERE = os.path.dirname(os.path.abspath(__file__))
os.environ.setdefault("VOICE_STACK_HOME", tempfile.mkdtemp(prefix="voice-test-"))  # never the real one
sys.path.insert(0, os.path.join(HERE, "..", "narrator"))
import player  # noqa: E402
import relay  # noqa: E402
import rewrite  # noqa: E402
import speaker  # noqa: E402
import summarize  # noqa: E402
import voice  # noqa: E402

CFG = {"narration": {"label": "project", "agent_window_minutes": 30, "max_wait_seconds": 120},
       "labels": {"MacbookPro": "MacBook"}, "relay": {"url": ""}, "voice": {"volume": 0.8}}


class StateDir(unittest.TestCase):
    def setUp(self):
        self.state = tempfile.mkdtemp(prefix="voice-state-")
        p = mock.patch.object(player, "STATE", self.state)
        p.start()
        self.addCleanup(p.stop)
        r = mock.patch.object(player, "relay_send", return_value=False)
        r.start()
        self.addCleanup(r.stop)


class ClaudeTerminalTests(unittest.TestCase):
    def check(self, proc):
        with mock.patch.object(voice, "harness_process", return_value=proc):
            return voice.harness_on_terminal()

    def test_remote_control_window_counts_as_live(self):
        self.assertTrue(self.check(("claude", ["--remote-control"], "ttys005")))

    def test_background_agent_counts_as_live_with_or_without_a_terminal(self):
        for tty in ("ttys016", "??"):
            self.assertTrue(self.check(("claude", ["bg-spare", "--bg-spare", "x.sock"], tty)), tty)

    def test_scripted_claude_inside_a_background_agent_stays_quiet(self):
        with mock.patch.object(voice, "has_terminal", return_value=False), \
                mock.patch.object(voice, "harness_process", return_value=("claude", ["bg-spare"], "ttys016")):
            why = voice.interactive_reason({}, player.load_config(), {"CLAUDE_CODE_ENTRYPOINT": "sdk-cli"}, None,
                                           "claude", ("claude", ["bg-spare"]))
        self.assertIn("headless", why)

    def test_helper_processes_do_not(self):
        self.assertFalse(self.check(("claude", ["bg-pty-host", "--bg-pty-host", "x.sock"], "ttys016")))
        self.assertFalse(self.check(("claude", ["daemon", "run"], "??")))
        self.assertFalse(self.check(("claude", [], "??")))
        self.assertFalse(self.check((None, [], "")))

    def test_interactive_reason_uses_it_when_dev_tty_fails(self):
        cfg = player.load_config()
        with mock.patch.object(voice, "has_terminal", return_value=False), \
                mock.patch.object(voice, "harness_process", return_value=("claude", ["--remote-control"], "ttys012")):
            self.assertEqual(voice.interactive_reason({}, cfg, {}, None, "claude", ("claude", [])), "")
        with mock.patch.object(voice, "has_terminal", return_value=False), \
                mock.patch.object(voice, "harness_process", return_value=("claude", ["bg-pty-host"], "ttys016")):
            self.assertIn("no terminal", voice.interactive_reason({}, cfg, {}, None, "claude", ("claude", [])))


class SessionKeyTests(StateDir):
    def test_keys(self):
        self.assertEqual(voice.session_keys({"session_id": "abc"}, "claude", "/p"), ["claude:abc", "claude@/p"])
        self.assertEqual(voice.session_keys({}, "pi", "/p"), ["pi@/p", "pi@/p"])

    def test_prompt_hushes_only_its_own_session(self):
        with mock.patch.object(player, "hush") as hush:
            voice.handle_hook("claude", {"hook_event_name": "UserPromptSubmit", "session_id": "abc", "cwd": "/p"},
                              env={}, tty=True, args=(None, []))
            voice.handle_hook("pi", {"cwd": "/p"}, explicit_event="prompt", env={}, tty=True, args=(None, []))
        self.assertEqual(hush.call_args_list[0].args[0], ["claude:abc"])
        self.assertEqual(hush.call_args_list[1].args[0], ["pi@/p"])

    def test_hush_by_session_leaves_other_sessions_queued(self):
        a, b = {**player.snapshot(["claude:a"])}, {**player.snapshot(["dsh:b"])}
        player.hush(["claude:a"])
        self.assertFalse(player.is_current(a))
        self.assertTrue(player.is_current(b))
        player.hush()  # voice stop: everything
        self.assertFalse(player.is_current(b))

    def test_newer_summary_supersedes_same_session_only(self):
        first = player.snapshot(["dsh:b", "dsh@/p"])
        other = player.snapshot(["dsh:c", "dsh@/p"])
        player.bump_session("dsh:b")
        self.assertFalse(player.is_current(first))
        self.assertTrue(player.is_current(other))

    def test_stop_job_carries_keys_and_rewrite_flag(self):
        jobs = []
        cfg = player.load_config()
        cfg["rewrite"] = {"enabled": True}
        with mock.patch.object(voice, "spawn_speaker", side_effect=lambda t, s, j=None: jobs.append(j)), \
                mock.patch.object(player, "load_config", return_value=cfg):
            voice.handle_hook("claude", {"hook_event_name": "Stop", "session_id": "s1", "cwd": "/p",
                                         "last_assistant_message": "The backup finished and every file matched. "
                                                                   "Tell me whether to delete the old copy."},
                              env={}, tty=True, args=(None, []))
        self.assertEqual(jobs[0]["keys"], ["claude:s1", "claude@/p"])
        self.assertTrue(jobs[0]["reply"])  # no Spoken summary line, so the local model gets a go


class QueueTests(StateDir):
    def play(self, results, name, job, cfg):
        results[name] = (player.speak_now(f"{name} speaking.", cfg, source=name, job=job), time.time())

    def run_two(self, max_wait):
        cfg = {**CFG, "narration": {**CFG["narration"], "max_wait_seconds": max_wait}}
        started = {}

        def fake_popen(cmd, **kw):
            started[cmd[-1]] = time.time()
            return mock.Mock(pid=0, wait=lambda: time.sleep(0.4))
        with mock.patch.object(player, "synthesize"), \
                mock.patch.object(player, "player_command", side_effect=lambda path, v: ["play", path.split("/")[-1]]), \
                mock.patch.object(player.subprocess, "Popen", side_effect=fake_popen), \
                mock.patch.object(player, "relay_wanted", return_value=False):
            results = {}
            a = threading.Thread(target=self.play, args=(results, "A", player.snapshot(["a"]), cfg))
            a.start()
            deadline = time.time() + 5
            while not started and time.time() < deadline:  # B must arrive while A is playing
                time.sleep(0.01)
            b = threading.Thread(target=self.play, args=(results, "B", {**player.snapshot(["b"]),
                                                                        "created": time.time()}, cfg))
            b.start()
            a.join(5)
            b.join(5)
        return results, sorted(started.values())

    def test_second_summary_waits_for_the_first(self):
        results, starts = self.run_two(max_wait=10)
        self.assertEqual(results["A"][0], "kokoro")
        self.assertEqual(results["B"][0], "kokoro")
        self.assertGreaterEqual(starts[1] - starts[0], 0.35)

    def test_waited_too_long_is_dropped(self):
        results, starts = self.run_two(max_wait=0.1)
        self.assertEqual(results["B"][0], "stale")
        self.assertEqual(len(starts), 1)


class SpeakerTests(StateDir):
    def job(self, **kw):
        return {"summary": "The copy finished.", "source": "claude", "cwd": "/u/projects/MacbookPro",
                "keys": ["claude:s1", "claude@/u/projects/MacbookPro"], **kw}

    def test_two_sessions_in_one_project_get_topics(self):
        first, how = speaker.words_for(self.job(topic="NAS backup"), CFG)
        second, _ = speaker.words_for(self.job(topic="KVM switch", keys=["claude:s2", "x"]), CFG)
        self.assertEqual(first, "MacBook. The copy finished.")
        self.assertEqual(second, "MacBook, KVM switch. The copy finished.")
        self.assertEqual(how, "plain")

    def test_rewrite_supplies_text_and_topic(self):
        fake = lambda reply, cfg: ("Auth fixes", "I need you to pick one option.")  # noqa: E731
        text, how = speaker.words_for(self.job(reply="long reply"), CFG, rewrite_fn=fake)
        self.assertEqual((text, how), ("MacBook. I need you to pick one option.", "rewritten"))

    def test_rewrite_failure_keeps_plain_summary(self):
        text, how = speaker.words_for(self.job(reply="long reply"), CFG, rewrite_fn=lambda r, c: None)
        self.assertEqual((text, how), ("MacBook. The copy finished.", "plain"))

    def test_final_text_is_not_relabelled_and_recent_keeps_five(self):
        self.assertEqual(speaker.words_for({"final": True, "summary": "Hello there."}, CFG)[0], "Hello there.")
        for i in range(7):
            speaker.remember(f"line {i}")
        self.assertEqual(speaker.recent(), ["line 6", "line 5", "line 4", "line 3", "line 2"])


class SummaryTests(unittest.TestCase):
    def test_topic_comes_off_the_spoken_line(self):
        reply = "Done.\nSpoken summary: [NAS backup] Every folder copied. Nothing needs doing."
        self.assertEqual(summarize.spoken_topic(reply), "NAS backup")
        self.assertEqual(summarize.spoken_summary(reply), "Every folder copied. Nothing needs doing.")

    def test_fallback_keeps_the_ask_and_skips_code_sentences(self):
        reply = ("Codex is signed in on the mini. `codex login status` says it is logged in.\n\n"
                 "I re-ran the job and it reports OK now.\n\nTwo items are still open:\n"
                 "- **golfpreview:** tell me whether to drop it.")
        self.assertEqual(summarize.spoken_summary(reply),
                         "Codex is signed in on the mini. Two items are still open: golfpreview: tell me whether to drop it.")


class RewriteParseTests(unittest.TestCase):
    def test_parse(self):
        self.assertEqual(rewrite.parse("<think>hmm</think>\n[Auth fix] I need you to run the check script."),
                         ("Auth fix", "I need you to run the check script."))
        self.assertEqual(rewrite.parse("Spoken summary: The copy finished and the sizes match."),
                         ("", "The copy finished and the sizes match."))
        self.assertIsNone(rewrite.parse("[x] ok"))

    def test_disabled_or_unreachable_returns_none(self):
        self.assertIsNone(rewrite.rewrite("reply", {"rewrite": {"enabled": False}}))
        boom = mock.Mock(side_effect=OSError("down"))
        self.assertIsNone(rewrite.rewrite("reply", {"rewrite": {"enabled": True}}, opener=boom))


class RelayKeyTests(unittest.TestCase):
    def test_remote_keys_are_namespaced_by_host(self):
        self.assertEqual(relay.remote_keys({"host": "strix1", "keys": ["dsh:abc", "dsh@/home/ian/p"]}),
                         ["strix1:dsh:abc", "strix1:dsh@/home/ian/p"])
        self.assertEqual(relay.remote_keys({}), [])


if __name__ == "__main__":
    unittest.main()
