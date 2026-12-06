"""End-to-end: install hooks + instruction blocks into a fake HOME, then uninstall.

Runs the real scripts against fixtures only (HOME is a temp dir, no agent CLIs on PATH).
"""
import json
import os
import shutil
import subprocess
import tempfile
import unittest

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
VOICE = "~/.voice-stack/bin/voice hook"
LAB = "<!-- lab-guide:start -->\n## Lab\n<!-- lab-guide:end -->\n"
KIMI_BLOCK = (
    "# >>> voice-stack narrator (managed by coding_voiceby_default)\n"
    "[[hooks]]\nevent = \"Stop\"\ncommand = \"/x/.voice-stack/bin/voice hook kimi\"\n"
    "# <<< voice-stack narrator\n"
)


class UninstallTests(unittest.TestCase):
    def setUp(self):
        self.home = tempfile.mkdtemp(prefix="voice-home-")
        self.addCleanup(shutil.rmtree, self.home, True)
        self.env = {"HOME": self.home, "PATH": "/usr/bin:/bin"}

    def put(self, rel, text):
        path = os.path.join(self.home, rel)
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "w") as fh:
            fh.write(text)
        return path

    def read(self, rel):
        with open(os.path.join(self.home, rel)) as fh:
            return fh.read()

    def run_script(self, *args):
        return subprocess.run(["bash", *args], cwd=ROOT, env=self.env, capture_output=True, text=True, timeout=60)

    def test_uninstall_removes_only_voice_stack_and_is_repeatable(self):
        other = {"type": "command", "command": "echo keep-me"}
        settings = self.put(".claude/settings.json", json.dumps({"theme": "dark", "hooks": {
            "Stop": [{"hooks": [other]}]}}))
        claude_md = self.put(".claude/CLAUDE.md", "# Mine\n\n" + LAB)
        self.put(".kimi-code/config.toml", 'model = "k3"\n\n' + KIMI_BLOCK)
        self.put(".config/opencode/plugins/voice-narrator/index.js", "export default {}\n")
        self.put(".claude/commands/voice-off.md", "off\n")
        hm = os.path.join(ROOT, "scripts", "lib", "hookmerge.py")
        ins = os.path.join(ROOT, "scripts", "lib", "instructions.py")
        for ev in ("Stop", "UserPromptSubmit"):
            subprocess.run(["python3", hm, "add", settings, ev, f"{self.home}/.voice-stack/bin/voice hook claude"],
                           check=True, capture_output=True)
        subprocess.run(["python3", ins, "add", claude_md, os.path.join(ROOT, "config", "spoken-summary.md")],
                       check=True, capture_output=True)
        self.assertIn("voice-stack:start", self.read(".claude/CLAUDE.md"))

        for attempt in (1, 2):
            res = self.run_script("scripts/uninstall-voice-out.sh")
            self.assertEqual(res.returncode, 0, f"run {attempt}: {res.stdout}\n{res.stderr}")

        data = json.loads(self.read(".claude/settings.json"))
        self.assertEqual(data["theme"], "dark")
        self.assertEqual(data["hooks"], {"Stop": [{"hooks": [other]}]})
        self.assertEqual(self.read(".claude/CLAUDE.md"), "# Mine\n\n" + LAB)
        self.assertNotIn("voice-stack", self.read(".kimi-code/config.toml"))
        self.assertIn('model = "k3"', self.read(".kimi-code/config.toml"))
        self.assertFalse(os.path.exists(os.path.join(self.home, ".config/opencode/plugins/voice-narrator")))
        self.assertFalse(os.path.exists(os.path.join(self.home, ".claude/commands/voice-off.md")))
        self.assertTrue(os.listdir(os.path.join(self.home, ".voice-stack", "backups")))

    def test_dry_run_changes_nothing(self):
        before = self.put(".claude/CLAUDE.md", "# Mine\n")
        subprocess.run(["python3", os.path.join(ROOT, "scripts", "lib", "instructions.py"), "add", before,
                        os.path.join(ROOT, "config", "spoken-summary.md")], check=True, capture_output=True)
        snapshot = self.read(".claude/CLAUDE.md")
        res = self.run_script("scripts/uninstall-voice-out.sh", "--dry-run")
        self.assertEqual(res.returncode, 0, res.stderr)
        self.assertEqual(self.read(".claude/CLAUDE.md"), snapshot)


if __name__ == "__main__":
    unittest.main()
