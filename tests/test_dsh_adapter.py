"""The dsh (DeepSeek Harness) plugin, driven by a fake cordis context and a stand-in `voice`."""
import json
import os
import shutil
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PLUGIN = ROOT / "narrator" / "adapters" / "dsh" / "voice-narrator.mjs"
sys.path.insert(0, str(ROOT / "narrator"))


def _voice():
    """Import the narrator only once VOICE_STACK_HOME points at a temp dir (never the real one)."""
    if "voice" not in sys.modules:
        os.environ.setdefault("VOICE_STACK_HOME", tempfile.mkdtemp(prefix="voice-test-"))
    import voice
    return voice

DRIVER = r"""
import { apply } from %(plugin)s
const handlers = []
apply({ on: (name, fn) => { if (name === 'session/event') handlers.push(fn) } })
const emit = (session, type, data) => handlers.forEach((fn) => fn(session, { type, data }))
const main = { id: 's1', cwd: '/tmp/proj' }
const child = { id: 's2', parentSession: main }
// 1: completed turn with two steps; the last assistant text is spoken
emit(main, 'turn/start', { turn: 1 })
emit(main, 'assistant/message', { turn: 1, step: 1, message: { role: 'assistant', content: [{ type: 'text', text: 'Reading files.' }] } })
emit(main, 'assistant/message', { turn: 1, step: 2, message: { role: 'assistant', content: 'All done.\nSpoken summary: The tests pass now.' } })
emit(main, 'turn/end', { turn: 1, reason: { kind: 'completed' } })
// 2: aborted turn says nothing
emit(main, 'turn/start', { turn: 2 })
emit(main, 'assistant/message', { turn: 2, step: 1, message: { content: 'Half a thought' }, interrupted: true })
emit(main, 'turn/end', { turn: 2, reason: { kind: 'aborted', reason: { kind: 'user' } } })
// 3: a sub-agent session never speaks or hushes
emit(child, 'turn/start', { turn: 1 })
emit(child, 'assistant/message', { turn: 1, step: 1, message: { content: 'Sub-agent text' } })
emit(child, 'turn/end', { turn: 1, reason: { kind: 'completed' } })
"""

FAKE_VOICE = """#!/bin/sh
f=$(mktemp "$HOME/calls/call.XXXXXX")
{ printf '%s ' "$@"; cat; echo; } > "$f.tmp" && mv "$f.tmp" "$f"
"""


@unittest.skipUnless(shutil.which("node"), "node not installed")
class DshPluginTests(unittest.TestCase):
    def run_driver(self):
        home = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, home, True)
        bin_dir = home / ".voice-stack" / "bin"
        bin_dir.mkdir(parents=True)
        (bin_dir / "voice").write_text(FAKE_VOICE)
        (bin_dir / "voice").chmod(0o755)
        script = home / "driver.mjs"
        script.write_text(DRIVER % {"plugin": json.dumps(PLUGIN.as_uri())})
        (home / "calls").mkdir()
        env = dict(os.environ, HOME=str(home))
        subprocess.run(["node", str(script)], env=env, check=True, timeout=30)
        calls = []
        for _ in range(50):  # the plugin does not wait for its children
            calls = [p.read_text().strip() for p in sorted((home / "calls").glob("call.??????"))]
            if len(calls) >= 3:
                break
            time.sleep(0.1)
        time.sleep(0.3)
        return [p.read_text().strip() for p in (home / "calls").glob("call.??????")]

    def test_completed_turn_speaks_last_text_and_others_stay_quiet(self):
        calls = self.run_driver()
        stops = [c for c in calls if "--event stop" in c]
        prompts = [c for c in calls if "--event prompt" in c]
        self.assertEqual(len(stops), 1, calls)
        payload = json.loads(stops[0].split("--event stop ", 1)[1])
        self.assertEqual(payload["text"], "All done.\nSpoken summary: The tests pass now.")
        self.assertEqual(payload["session_id"], "s1")
        self.assertEqual(payload["cwd"], "/tmp/proj")
        self.assertTrue(stops[0].startswith("hook dsh "))
        self.assertEqual(len(prompts), 2, calls)  # turns 1 and 2 of the main session only
        self.assertFalse(any("Sub-agent" in c or "Half a thought" in c for c in calls))


class DshHeadlessTests(unittest.TestCase):
    def test_headless_subcommand_and_profile_are_scripted(self):
        self.assertIn("headless", _voice().headless_from_args("dsh", ["headless", "run the tests"]))
        self.assertIn("headless", _voice().headless_from_args("dsh", ["--profile", "headless"]))

    def test_tui_profile_is_live(self):
        self.assertEqual(_voice().headless_from_args("dsh", ["--profile", "dsh-tui"]), "")


if __name__ == "__main__":
    unittest.main()
