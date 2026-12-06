#!/usr/bin/env python3
"""Add or remove the marked voice-stack block in an agent's global instruction file.

  instructions.py add FILE BLOCK_FILE [--backup-dir DIR] [--dry-run]
  instructions.py remove FILE [--backup-dir DIR] [--dry-run]

The block sits between <!-- voice-stack:start --> and <!-- voice-stack:end -->.
It goes just before an auto-generated lab guide block if the file has one
(lab_guide.py only rewrites its own markers), otherwise at the end. Re-running
replaces the block in place. Every change is backed up first and written
atomically with the file's original permissions.
"""
import os
import shutil
import sys
import tempfile
import time

START = "<!-- voice-stack:start -->"
END = "<!-- voice-stack:end -->"
ANCHOR = "<!-- lab-guide:start -->"


def strip_block(text):
    if START not in text or END not in text:
        return text
    head, rest = text.split(START, 1)
    tail = rest.split(END, 1)[1]
    head, tail = head.rstrip("\n"), tail.lstrip("\n")
    if not head:
        return tail
    return head + "\n" + ("\n" + tail if tail else "")


def with_block(text, block):
    block = block.strip("\n") + "\n"
    if START in text and END in text:
        head, rest = text.split(START, 1)
        tail = rest.split(END, 1)[1]
        return head + block.rstrip("\n") + tail
    if ANCHOR in text:
        head, tail = text.split(ANCHOR, 1)
        return head + block + "\n" + ANCHOR + tail
    if text and not text.endswith("\n"):
        text += "\n"
    return text + ("\n" if text else "") + block


def write(path, new, backup_dir, dry):
    old = open(path, encoding="utf-8").read() if os.path.exists(path) else None
    if old == new:
        print(f"  {path}: unchanged")
        return False
    if dry:
        print(f"  {path}: would update")
        return True
    if old is not None and backup_dir:
        os.makedirs(backup_dir, exist_ok=True)
        name = path.replace(os.path.expanduser("~"), "~").strip("~/").replace("/", "__")
        shutil.copy2(path, os.path.join(backup_dir, f"{name}.{time.strftime('%Y%m%d-%H%M%S')}"))
    mode = os.stat(path).st_mode & 0o777 if old is not None else 0o644
    target = os.path.realpath(path)
    os.makedirs(os.path.dirname(target), exist_ok=True)
    fd, tmp = tempfile.mkstemp(dir=os.path.dirname(target), prefix=".voice-stack-")
    with os.fdopen(fd, "w", encoding="utf-8") as fh:
        fh.write(new)
    os.chmod(tmp, mode)
    os.replace(tmp, target)
    print(f"  {path}: updated")
    return True


def main(argv):
    if len(argv) < 2 or argv[0] not in ("add", "remove"):
        print(__doc__)
        return 2
    dry = "--dry-run" in argv
    backup = argv[argv.index("--backup-dir") + 1] if "--backup-dir" in argv else None
    path = os.path.expanduser(argv[1])
    current = open(path, encoding="utf-8").read() if os.path.exists(path) else ""
    if argv[0] == "add":
        block = open(argv[2], encoding="utf-8").read()
        write(path, with_block(current, block), backup, dry)
    elif os.path.exists(path):
        write(path, strip_block(current), backup, dry)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
