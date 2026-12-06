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
// Shapes from dsh 0.2.2-rc.5 (dsh-session types.d.ts): a live Session exposes `id`; cwd and lineage are on `header`.
const session = (header) => ({ get id() { return header.id }, header })
const main = session({ id: 's1', cwd: '/tmp/proj', isSeeded: false, delegationDepth: 0 })
const child = session({ id: 's2', cwd: '/tmp/proj', parentSession: 's1', origin: 'subagent', delegationDepth: 1 })
const oldFork = session({ id: 's3', cwd: '/tmp/fork', parentSession: 's1', isSeeded: true })
const typed = (s, text) => emit(s, 'user/message', { content: [{ type: 'text', text }], source: { kind: 'user' } })
// 1: completed turn with two steps; the last assistant text is spoken
emit(main, 'turn/start', { turn: 1 })
typed(main, 'run the tests')
emit(main, 'user/message', { content: [], source: { kind: 'time-context' } })
emit(main, 'assistant/message', { turn: 1, step: 1, message: { role: 'assistant', content: [{ type: 'text', text: 'Reading files.' }] } })
emit(main, 'assistant/message', { turn: 1, step: 2, message: { role: 'assistant', content: 'All done.\nSpoken summary: The tests pass now.' } })
emit(main, 'turn/end', { turn: 1, reason: { kind: 'completed' } })
// 2: aborted turn says nothing
emit(main, 'turn/start', { turn: 2 })
typed(main, 'again')
emit(main, 'assistant/message', { turn: 2, step: 1, message: { content: 'Half a thought' }, interrupted: true })
emit(main, 'turn/end', { turn: 2, reason: { kind: 'aborted', reason: { kind: 'user' } } })
// 3: a sub-agent session never speaks or hushes
emit(child, 'turn/start', { turn: 1 })
typed(child, 'task from the parent agent')
emit(child, 'assistant/message', { turn: 1, step: 1, message: { content: 'Sub-agent text' } })
emit(child, 'turn/end', { turn: 1, reason: { kind: 'completed' } })
// 4: the helper reporting in starts a parent turn; nobody typed, so nothing is hushed, but the reply is spoken
emit(main, 'turn/start', { turn: 3 })
emit(main, 'user/message', { content: [], source: { kind: 'subagent-settled', form: 'notice' } })
emit(main, 'assistant/message', { turn: 3, step: 1, message: { content: 'Helper result folded in.' } })
emit(main, 'turn/end', { turn: 3, reason: { kind: 'completed' } })
// a typed slash command (/goal) hushes, and so does each automatic round: the next one starts the moment
// the last one ends, so only the final round of a long goal is heard
emit(main, 'command/run', { commandId: 'c1', name: 'goal', source: { kind: 'user' } })
emit(main, 'turn/start', { turn: 4 })
emit(main, 'user/message', { content: [], source: { kind: 'goal' } })
emit(main, 'turn/end', { turn: 4, reason: { kind: 'completed' } })
// 5: an ordinary fork may keep parentSession; only origin marks a helper
emit(oldFork, 'turn/start', { turn: 1 })
typed(oldFork, 'carry on')
emit(oldFork, 'assistant/message', { turn: 1, step: 1, message: { content: 'Fork reply.' } })
emit(oldFork, 'turn/end', { turn: 1, reason: { kind: 'completed' } })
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
            if len(calls) >= 8:
                break
            time.sleep(0.1)
        time.sleep(0.3)
        return [p.read_text().strip() for p in (home / "calls").glob("call.??????")]

    def test_who_speaks_and_who_hushes(self):
        calls = self.run_driver()
        self.assertTrue(all(c.startswith("hook dsh ") for c in calls), calls)
        stops = [json.loads(c.split("--event stop ", 1)[1]) for c in calls if "--event stop" in c]
        prompts = [json.loads(c.split("--event prompt ", 1)[1]) for c in calls if "--event prompt" in c]
        self.assertEqual(
            sorted((p["session_id"], p.get("cwd"), p["text"]) for p in stops),
            [("s1", "/tmp/proj", "All done.\nSpoken summary: The tests pass now."),
             ("s1", "/tmp/proj", "Helper result folded in."),
             ("s3", "/tmp/fork", "Fork reply.")])
        # main: two messages, a command and a goal round; fork: one message; never the helper or its report
        self.assertEqual(sorted(p["session_id"] for p in prompts), ["s1", "s1", "s1", "s1", "s3"])
        self.assertFalse(any("Sub-agent" in c or "Half a thought" in c for c in calls))


class DshHeadlessTests(unittest.TestCase):
    def test_headless_subcommand_and_profile_are_scripted(self):
        self.assertIn("headless", _voice().headless_from_args("dsh", ["headless", "run the tests"]))
        self.assertIn("headless", _voice().headless_from_args("dsh", ["--profile", "headless"]))

    def test_tui_profile_is_live(self):
        self.assertEqual(_voice().headless_from_args("dsh", ["--profile", "dsh-tui"]), "")


if __name__ == "__main__":
    unittest.main()
