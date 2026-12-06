#!/usr/bin/env python3
"""Add or remove one command hook in a Claude-style hooks file, leaving every other hook alone.

Works for ~/.claude/settings.json, ~/.codex/hooks.json and ~/.qwen/settings.json,
which all use: {"hooks": {"Event": [{"matcher"?: ..., "hooks": [{"type": "command", "command": ...}]}]}}

Usage:
  hookmerge.py add    FILE EVENT COMMAND [--timeout N] [--backup-dir DIR] [--dry-run]
  hookmerge.py remove FILE MARKER [--backup-dir DIR] [--dry-run]

A hook is "ours" when its command contains MARKER (add uses the COMMAND itself
as the marker), so re-running add is a no-op and remove takes out only ours.
"""
import argparse
import datetime
import json
import os
import shutil
import sys
import tempfile


def _commands(group):
    return [h.get("command", "") for h in group.get("hooks", []) if isinstance(h, dict)]


def add_hook(data, event, command, timeout=None):
    """Return (new_data, changed). Never mutates the input."""
    data = json.loads(json.dumps(data))
    hooks = data.setdefault("hooks", {})
    groups = hooks.setdefault(event, [])
    if any(command in c for g in groups for c in _commands(g)):
        return data, False
    entry = {"type": "command", "command": command}
    if timeout:
        entry["timeout"] = timeout
    groups.append({"hooks": [entry]})
    return data, True


def remove_hooks(data, marker):
    data = json.loads(json.dumps(data))
    changed = False
    for event in list(data.get("hooks", {})):
        kept = []
        for group in data["hooks"][event]:
            inner = [h for h in group.get("hooks", []) if marker not in h.get("command", "")]
            if len(inner) != len(group.get("hooks", [])):
                changed = True
            if inner:
                kept.append({**group, "hooks": inner})
        if kept:
            data["hooks"][event] = kept
        else:
            del data["hooks"][event]
            changed = True
    return data, changed


def _write(path, data, backup_dir):
    if backup_dir and os.path.exists(path):
        os.makedirs(backup_dir, exist_ok=True)
        stamp = datetime.datetime.now().strftime("%Y%m%d-%H%M%S")
        parent = os.path.basename(os.path.dirname(os.path.abspath(path))).lstrip(".")
        shutil.copy2(path, os.path.join(backup_dir, f"{parent}-{os.path.basename(path)}.{stamp}"))
    folder = os.path.dirname(os.path.abspath(path))
    os.makedirs(folder, exist_ok=True)
    mode = os.stat(path).st_mode & 0o777 if os.path.exists(path) else 0o600
    fd, tmp = tempfile.mkstemp(dir=folder, prefix=".hookmerge-")
    with os.fdopen(fd, "w", encoding="utf-8") as fh:
        json.dump(data, fh, indent=2, ensure_ascii=False)
        fh.write("\n")
    os.chmod(tmp, mode)
    os.replace(tmp, path)


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("action", choices=["add", "remove"])
    ap.add_argument("file")
    ap.add_argument("args", nargs="+")
    ap.add_argument("--timeout", type=int, default=None)
    ap.add_argument("--backup-dir", default=None)
    ap.add_argument("--dry-run", action="store_true")
    a = ap.parse_args(argv)

    data = {}
    if os.path.exists(a.file):
        with open(a.file, encoding="utf-8") as fh:
            text = fh.read()
        data = json.loads(text) if text.strip() else {}
    if not isinstance(data, dict):
        print(f"{a.file}: top level is not a JSON object", file=sys.stderr)
        return 1

    if a.action == "add":
        if len(a.args) != 2:
            ap.error("add needs EVENT COMMAND")
        new, changed = add_hook(data, a.args[0], a.args[1], a.timeout)
        what = f"{a.args[0]} hook"
    else:
        new, changed = remove_hooks(data, a.args[0])
        what = "voice hooks"
    if not changed:
        print(f"  {a.file}: {what} already up to date")
        return 0
    print(f"  {a.file}: {'would ' if a.dry_run else ''}{a.action} {what}")
    if not a.dry_run:
        _write(a.file, new, a.backup_dir)
    return 0


if __name__ == "__main__":
    sys.exit(main())
