"""Tests for scripts/lib/hookmerge.py. Run: python3 -m unittest discover tests"""
import json
import os
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "scripts", "lib"))
import hookmerge  # noqa: E402

CMD = "$HOME/.voice-stack/bin/voice hook claude"
EXISTING = {
    "model": "opus",
    "hooks": {
        "Stop": [{"hooks": [{"type": "command", "command": "claude-mem hook summarize", "timeout": 60}]}],
        "PreToolUse": [{"matcher": "Bash", "hooks": [{"type": "command", "command": "guard.sh"}]}],
    },
}


class HookMergeTests(unittest.TestCase):
    def test_add_appends_and_keeps_others(self):
        new, changed = hookmerge.add_hook(EXISTING, "Stop", CMD, 5)
        self.assertTrue(changed)
        self.assertEqual(len(new["hooks"]["Stop"]), 2)
        self.assertEqual(new["hooks"]["Stop"][0], EXISTING["hooks"]["Stop"][0])
        self.assertEqual(new["hooks"]["Stop"][1]["hooks"][0], {"type": "command", "command": CMD, "timeout": 5})
        self.assertEqual(new["hooks"]["PreToolUse"], EXISTING["hooks"]["PreToolUse"])
        self.assertEqual(new["model"], "opus")
        self.assertEqual(len(EXISTING["hooks"]["Stop"]), 1, "input must not be mutated")

    def test_add_is_idempotent(self):
        once, _ = hookmerge.add_hook(EXISTING, "Stop", CMD)
        twice, changed = hookmerge.add_hook(once, "Stop", CMD)
        self.assertFalse(changed)
        self.assertEqual(once, twice)

    def test_add_creates_missing_event(self):
        new, changed = hookmerge.add_hook({}, "UserPromptSubmit", CMD)
        self.assertTrue(changed)
        self.assertEqual(new["hooks"]["UserPromptSubmit"][0]["hooks"][0]["command"], CMD)

    def test_remove_takes_only_ours(self):
        added, _ = hookmerge.add_hook(EXISTING, "Stop", CMD)
        added, _ = hookmerge.add_hook(added, "UserPromptSubmit", CMD)
        removed, changed = hookmerge.remove_hooks(added, ".voice-stack/bin/voice")
        self.assertTrue(changed)
        self.assertEqual(removed, EXISTING)

    def test_cli_backs_up_and_keeps_mode(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = os.path.join(tmp, "hooks.json")
            with open(path, "w") as fh:
                json.dump(EXISTING, fh)
            os.chmod(path, 0o600)
            backups = os.path.join(tmp, "bk")
            rc = hookmerge.main(["add", path, "Stop", CMD, "--backup-dir", backups])
            self.assertEqual(rc, 0)
            self.assertEqual(len(os.listdir(backups)), 1)
            self.assertEqual(os.stat(path).st_mode & 0o777, 0o600)
            with open(path) as fh:
                self.assertEqual(len(json.load(fh)["hooks"]["Stop"]), 2)


if __name__ == "__main__":
    unittest.main()
