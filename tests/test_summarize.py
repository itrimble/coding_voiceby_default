"""Tests for narrator/summarize.py. Run: python3 -m unittest discover tests"""
import os
import sys
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "narrator"))
from summarize import MAX_CHARS, clean_for_speech, spoken_summary  # noqa: E402


class SpokenSummaryLineTests(unittest.TestCase):
    def test_spoken_summary_line_wins_over_prose(self):
        reply = (
            "I refactored the parser and added tests.\n\n"
            "Lots of detail here.\n\n"
            "Spoken summary: The parser is faster now. Try opening a big file to check."
        )
        self.assertEqual(
            spoken_summary(reply), "The parser is faster now. Try opening a big file to check."
        )

    def test_bold_markdown_label_is_recognised(self):
        reply = "Work done.\n\n**Spoken summary:** Your app builds again. Run it once to be sure."
        self.assertEqual(spoken_summary(reply), "Your app builds again. Run it once to be sure.")

    def test_last_summary_line_is_used(self):
        reply = "Spoken summary: first draft.\nmore\nSpoken summary: Final answer is ready to check."
        self.assertEqual(spoken_summary(reply), "Final answer is ready to check.")

    def test_summary_line_is_capped_to_two_sentences(self):
        reply = "Spoken summary: One thing. Two things. Three things. Four."
        self.assertEqual(spoken_summary(reply), "One thing. Two things.")

    def test_paths_and_code_removed_from_summary_line(self):
        reply = "Spoken summary: I fixed `getUser` in src/auth/user.ts so login works again."
        out = spoken_summary(reply)
        self.assertNotIn("src/", out)
        self.assertNotIn("user.ts", out)
        self.assertNotIn("`", out)
        self.assertIn("login works again", out)


class FallbackTests(unittest.TestCase):
    def test_code_only_reply_is_silent(self):
        self.assertEqual(spoken_summary("```python\nprint('hi')\nx = 1\n```"), "")

    def test_very_short_reply_is_silent(self):
        self.assertEqual(spoken_summary("Done."), "")
        self.assertEqual(spoken_summary("   "), "")
        self.assertEqual(spoken_summary(None), "")

    def test_first_two_sentences_of_prose(self):
        reply = (
            "I added a dark mode toggle to the settings screen. It remembers your choice. "
            "I also cleaned up three old styles."
        )
        self.assertEqual(
            spoken_summary(reply),
            "I added a dark mode toggle to the settings screen. It remembers your choice.",
        )

    def test_skips_code_blocks_headings_and_tables(self):
        reply = (
            "## Result\n\n"
            "```bash\nnpm test\n```\n\n"
            "| file | status |\n|---|---|\n| a.py | ok |\n\n"
            "All forty tests pass now. Nothing else changed."
        )
        self.assertEqual(spoken_summary(reply), "All forty tests pass now. Nothing else changed.")

    def test_urls_and_paths_never_spoken(self):
        reply = (
            "I pushed the fix to https://github.com/me/repo/pull/12 and edited "
            "~/projects/app/main.swift so the window opens centred on launch."
        )
        out = spoken_summary(reply)
        self.assertNotIn("http", out)
        self.assertNotIn("main.swift", out)
        self.assertNotIn("~/", out)
        self.assertIn("window opens centred", out)

    def test_long_text_is_capped(self):
        reply = "This sentence is long. " * 2 + "word " * 200
        self.assertLessEqual(len(spoken_summary("Spoken summary: " + "word " * 200)), MAX_CHARS + 1)
        self.assertLessEqual(len(spoken_summary(reply)), MAX_CHARS + 1)

    def test_wrapped_lines_joined(self):
        reply = "The build\nworks again after the\nupdate. Please run it."
        self.assertEqual(spoken_summary(reply), "The build works again after the update. Please run it.")


class CleanTests(unittest.TestCase):
    def test_markdown_link_keeps_label(self):
        self.assertEqual(clean_for_speech("See [the guide](https://x.y/z) first."), "See the guide first.")

    def test_emphasis_removed(self):
        self.assertEqual(clean_for_speech("This is **really** _important_."), "This is really important.")


if __name__ == "__main__":
    unittest.main()
