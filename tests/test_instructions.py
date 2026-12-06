"""Tests for scripts/lib/instructions.py (the marked block in agent instruction files)."""
import os
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "scripts", "lib"))
import instructions as ins  # noqa: E402

BLOCK = f"{ins.START}\n## Spoken summary\n- say it plainly\n{ins.END}\n"
LAB = "<!-- lab-guide:start -->\n## Lab\n<!-- lab-guide:end -->\n"


class InstructionsTests(unittest.TestCase):
    def test_appends_to_plain_file_and_is_idempotent(self):
        once = ins.with_block("# Mine\n\nrule\n", BLOCK)
        self.assertTrue(once.startswith("# Mine\n\nrule\n\n" + ins.START))
        self.assertEqual(ins.with_block(once, BLOCK), once)

    def test_goes_before_generated_lab_guide(self):
        out = ins.with_block("# Mine\n\n" + LAB, BLOCK)
        self.assertLess(out.index(ins.START), out.index("<!-- lab-guide:start -->"))
        self.assertIn(LAB, out)

    def test_replaces_old_block_in_place(self):
        old = ins.with_block("top\n" + LAB, BLOCK.replace("plainly", "loudly"))
        new = ins.with_block(old, BLOCK)
        self.assertNotIn("loudly", new)
        self.assertEqual(new.count(ins.START), 1)
        self.assertLess(new.index(ins.START), new.index("<!-- lab-guide:start -->"))

    def test_remove_restores_original(self):
        for original in ("# Mine\n\nrule\n", "# Mine\n\n" + LAB, LAB):
            self.assertEqual(ins.strip_block(ins.with_block(original, BLOCK)), original, repr(original))

    def test_write_backs_up_and_keeps_mode(self):
        d = tempfile.mkdtemp()
        path, block_file, backups = os.path.join(d, "AGENTS.md"), os.path.join(d, "b.md"), os.path.join(d, "bk")
        open(path, "w").write("# Mine\n")
        os.chmod(path, 0o600)
        open(block_file, "w").write(BLOCK)
        ins.main(["add", path, block_file, "--backup-dir", backups])
        self.assertIn(ins.START, open(path).read())
        self.assertEqual(os.stat(path).st_mode & 0o777, 0o600)
        self.assertEqual(len(os.listdir(backups)), 1)
        ins.main(["remove", path, "--backup-dir", backups])
        self.assertEqual(open(path).read(), "# Mine\n")


if __name__ == "__main__":
    unittest.main()
