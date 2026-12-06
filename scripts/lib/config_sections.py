"""Append template sections that an existing ~/.voice-stack/config.toml lacks.

  python3 config_sections.py LIVE TEMPLATE [--dry-run]

Never edits or reorders what is already there (your settings win); only whole missing
[sections] are copied, with their comments, from the template. Prints what it added.
"""
import re
import sys

HEADER = re.compile(r"^\[([A-Za-z0-9_.-]+)\]\s*$", re.MULTILINE)


def sections(text):
    """name -> text of that section, including the comment lines just above its header."""
    out = {}
    marks = list(HEADER.finditer(text))
    for i, m in enumerate(marks):
        end = marks[i + 1].start() if i + 1 < len(marks) else len(text)
        start = m.start()
        lines = text[:start].splitlines(keepends=True)
        while lines and lines[-1].lstrip().startswith("#"):
            start -= len(lines.pop())
        body = text[m.start():end]
        body_lines = body.splitlines(keepends=True)
        while body_lines and (body_lines[-1].lstrip().startswith("#") or not body_lines[-1].strip()):
            body_lines.pop()  # trailing comments belong to the next section
        out[m.group(1)] = text[start:m.start()] + "".join(body_lines)
    return out


def missing(live, template):
    have = {m.group(1) for m in HEADER.finditer(live)}
    return [(name, block) for name, block in sections(template).items() if name not in have]


def main(argv):
    live_path, template_path = argv[1], argv[2]
    dry = "--dry-run" in argv
    with open(live_path, encoding="utf-8") as fh:
        live = fh.read()
    with open(template_path, encoding="utf-8") as fh:
        template = fh.read()
    add = missing(live, template)
    if add and not dry:
        with open(live_path, "a", encoding="utf-8") as fh:
            fh.write("" if live.endswith("\n\n") else "\n" if live.endswith("\n") else "\n\n")
            fh.write("\n\n".join(block.rstrip("\n") for _, block in add) + "\n")
    for name, _ in add:
        print(("would add" if dry else "added") + f" [{name}]")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
