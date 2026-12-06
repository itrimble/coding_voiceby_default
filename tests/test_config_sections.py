"""config_sections.py: copy missing [sections] into an existing config, never touch the rest."""
import os
import subprocess
import sys
import tempfile
import tomllib
import unittest

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
SCRIPT = os.path.join(ROOT, "scripts", "lib", "config_sections.py")
TEMPLATE = os.path.join(ROOT, "config", "voice-stack.toml")


class ConfigSectionTests(unittest.TestCase):
    def run_it(self, live, *extra):
        fd, path = tempfile.mkstemp(suffix=".toml")
        with os.fdopen(fd, "w") as fh:
            fh.write(live)
        out = subprocess.run([sys.executable, SCRIPT, path, TEMPLATE, *extra], capture_output=True, text=True,
                             check=True).stdout
        with open(path) as fh:
            return out, fh.read()

    def test_adds_missing_sections_and_keeps_user_values(self):
        out, text = self.run_it('[voice]\nvoice = "bf_emma"\n\n[labels]\nfoo = "Bar"\n')
        cfg = tomllib.loads(text)
        self.assertEqual(cfg["voice"], {"voice": "bf_emma"})
        self.assertEqual(cfg["labels"], {"foo": "Bar"})  # existing section left alone
        self.assertTrue(cfg["rewrite"]["enabled"])
        self.assertIn("added [rewrite]", out)
        self.assertNotIn("[labels]", out)

    def test_second_run_adds_nothing_and_dry_run_writes_nothing(self):
        _, once = self.run_it("[voice]\n")
        out, twice = self.run_it(once)
        self.assertEqual((out, twice), ("", once))
        out, text = self.run_it("[voice]\n", "--dry-run")
        self.assertEqual(text, "[voice]\n")
        self.assertIn("would add [rewrite]", out)


if __name__ == "__main__":
    unittest.main()
