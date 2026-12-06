"""Spoken labels: which project (and, when ambiguous, which agent) a summary came from."""
import os
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "narrator"))
import labels  # noqa: E402  (no player import: never touches the real ~/.voice-stack)

NAMES = {"escape-from-butcher-bay": "Escape from Butcher Bay", "coding_voiceby_default": "Voice by Default"}
CFG = {"narration": {"label": "project", "agent_window_minutes": 30}, "labels": {}}


class LabelTests(unittest.TestCase):
    def setUp(self):
        self.state = tempfile.mkdtemp(prefix="labels-test-")

    def label(self, cwd, source, now, cfg=CFG):
        return labels.label_for(cwd, source, cfg, self.state, now=now, names=NAMES)

    def test_project_name_from_projects_md(self):
        self.assertEqual(self.label("/Users/x/projects/escape-from-butcher-bay", "dsh", 1000), "Escape from Butcher Bay")

    def test_alias_wins(self):
        cfg = dict(CFG, labels={"escape-from-butcher-bay": "Butcher Bay"})
        self.assertEqual(self.label("/p/escape-from-butcher-bay", "dsh", 1000, cfg), "Butcher Bay")

    def test_unknown_folder_in_words(self):
        self.assertEqual(self.label("/p/MasterChief", "claude", 1000), "Master Chief")
        self.assertEqual(self.label("/p/my_cool-app", "claude", 1000), "my cool app")

    def test_home_or_no_project_uses_agent_name(self):
        self.assertEqual(self.label(os.path.expanduser("~"), "dsh", 1000), "DeepSeek")
        self.assertEqual(self.label("", "opencode", 1000), "OpenCode")

    def test_agent_added_only_when_two_agents_share_a_project(self):
        cwd = "/p/coding_voiceby_default"
        self.assertEqual(self.label(cwd, "claude", 1000), "Voice by Default")
        self.assertEqual(self.label(cwd, "claude", 1010), "Voice by Default")  # same agent again
        self.assertEqual(self.label(cwd, "dsh", 1020), "Voice by Default, DeepSeek")
        self.assertEqual(self.label(cwd, "claude", 1030), "Voice by Default, Claude")
        self.assertEqual(self.label(cwd, "claude", 1030 + 31 * 60), "Voice by Default")  # window passed

    def test_modes(self):
        off = {"narration": {"label": "off"}}
        both = {"narration": {"label": "project+agent"}, "labels": {}}
        self.assertEqual(self.label("/p/escape-from-butcher-bay", "dsh", 1000, off), "")
        self.assertEqual(self.label("/p/escape-from-butcher-bay", "dsh", 1000, both), "Escape from Butcher Bay, DeepSeek")

    def test_with_label(self):
        self.assertEqual(labels.with_label("Butcher Bay", "The sliders work."), "Butcher Bay. The sliders work.")
        self.assertEqual(labels.with_label("", "The sliders work."), "The sliders work.")
        self.assertEqual(labels.with_label("Butcher Bay", "Butcher Bay is done."), "Butcher Bay is done.")

    def test_projects_md_parsing(self):
        md = Path(self.state) / "PROJECTS.md"
        md.write_text("## now\n| root | folder | name | note |\n| ---- | ------ | ---- | ---- |\n"
                      "| hub | escape-from-butcher-bay | Escape from Butcher Bay | Mac port. |\n")
        self.assertEqual(labels.project_names(str(md)), {"escape-from-butcher-bay": "Escape from Butcher Bay"})


if __name__ == "__main__":
    unittest.main()
