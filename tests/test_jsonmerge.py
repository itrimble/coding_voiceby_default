"""Tests for scripts/lib/jsonmerge.py. Run: python3 -m unittest discover tests"""
import contextlib
import io
import json
import os
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "scripts", "lib"))
import jsonmerge  # noqa: E402


def run(argv):
    buf = io.StringIO()
    with contextlib.redirect_stdout(buf):
        rc = jsonmerge.main(argv)
    return rc, buf.getvalue()


class DeepMergeTests(unittest.TestCase):
    def test_keeps_unrelated_keys_and_merges_nested(self):
        base = {"a": 1, "voice": {"enabled": False, "mode": "tap"}, "keep": [1]}
        merged, changes = jsonmerge.deep_merge(base, {"voice": {"enabled": True}})
        self.assertEqual(merged, {"a": 1, "voice": {"enabled": True, "mode": "tap"}, "keep": [1]})
        self.assertEqual(changes, [("voice.enabled", False, True)])
        self.assertFalse(base["voice"]["enabled"], "input must not be mutated")

    def test_lists_are_replaced_not_appended(self):
        merged, _ = jsonmerge.deep_merge({"w": ["x"]}, {"w": ["y", "z"]})
        self.assertEqual(merged["w"], ["y", "z"])


class CliTests(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.mkdtemp()
        self.target = os.path.join(self.dir, "settings.json")
        self.patch = os.path.join(self.dir, "patch.json")
        self.backups = os.path.join(self.dir, "backups")

    def write(self, path, data):
        with open(path, "w") as fh:
            json.dump(data, fh)

    def test_under_key_backup_and_comment_keys_skipped(self):
        self.write(self.target, {"settings": {"x": 1, "audio_feedback": False}, "other": True})
        self.write(self.patch, {"// note": "ignored", "audio_feedback": True})
        rc, out = run([self.target, self.patch, "--under", "settings", "--backup-dir", self.backups])
        self.assertEqual(rc, 0)
        self.assertIn("settings.audio_feedback", out)
        with open(self.target) as fh:
            data = json.load(fh)
        self.assertEqual(data, {"settings": {"x": 1, "audio_feedback": True}, "other": True})
        self.assertEqual(len(os.listdir(self.backups)), 1)

    def test_idempotent_second_run_writes_nothing(self):
        self.write(self.target, {"a": 1})
        self.write(self.patch, {"a": 2})
        run([self.target, self.patch, "--backup-dir", self.backups])
        rc, out = run([self.target, self.patch, "--backup-dir", self.backups])
        self.assertIn("already up to date", out)
        self.assertEqual(len(os.listdir(self.backups)), 1)

    def test_dry_run_does_not_write(self):
        self.write(self.target, {"a": 1})
        self.write(self.patch, {"a": 2})
        run([self.target, self.patch, "--dry-run"])
        with open(self.target) as fh:
            self.assertEqual(json.load(fh), {"a": 1})

    def test_missing_target_is_created(self):
        self.write(self.patch, {"voiceEnabled": True})
        run([self.target, self.patch])
        with open(self.target) as fh:
            self.assertEqual(json.load(fh), {"voiceEnabled": True})

    def test_rejects_non_object_target(self):
        self.write(self.target, [1, 2])
        self.write(self.patch, {"a": 1})
        with self.assertRaises(ValueError):
            run([self.target, self.patch])


if __name__ == "__main__":
    unittest.main()
