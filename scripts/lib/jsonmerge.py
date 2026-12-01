#!/usr/bin/env python3
"""Deep-merge a JSON patch into a JSON settings file, keeping everything else.

Usage:
  jsonmerge.py TARGET PATCH [--under KEY] [--backup-dir DIR] [--dry-run]

- Objects merge recursively; any other value in PATCH replaces the target's.
- --under KEY merges the patch into TARGET[KEY] (Handy keeps its settings
  under "settings").
- Before writing, the original file is copied to BACKUP-DIR with a timestamp.
- Prints the keys that changed, so the installer can report what it did.
"""
import argparse
import datetime
import json
import os
import shutil
import sys
import tempfile


def deep_merge(base, patch, path="", changes=None):
    """Return (merged, changes). Never mutates the inputs."""
    if changes is None:
        changes = []
    out = dict(base)
    for key, new in patch.items():
        here = f"{path}.{key}" if path else key
        old = out.get(key)
        if isinstance(old, dict) and isinstance(new, dict):
            out[key], _ = deep_merge(old, new, here, changes)
        elif old != new:
            changes.append((here, old, new))
            out[key] = new
    return out, changes


def load_json(path):
    with open(path, encoding="utf-8") as fh:
        data = json.load(fh)
    if not isinstance(data, dict):
        raise ValueError(f"{path}: top level is not a JSON object")
    return data


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("target")
    ap.add_argument("patch")
    ap.add_argument("--under", default=None)
    ap.add_argument("--backup-dir", default=None)
    ap.add_argument("--dry-run", action="store_true")
    args = ap.parse_args(argv)

    target = load_json(args.target) if os.path.exists(args.target) else {}
    patch = load_json(args.patch)
    patch = {k: v for k, v in patch.items() if not k.startswith("//")}

    if args.under:
        inner = target.get(args.under, {})
        if not isinstance(inner, dict):
            raise ValueError(f"{args.target}: '{args.under}' is not an object")
        merged_inner, changes = deep_merge(inner, patch, args.under)
        merged = dict(target)
        merged[args.under] = merged_inner
    else:
        merged, changes = deep_merge(target, patch)

    for key, old, new in changes:
        print(f"  {key}: {json.dumps(old)} -> {json.dumps(new)}")
    if not changes:
        print("  (already up to date)")
    if args.dry_run or not changes:
        return 0

    if args.backup_dir and os.path.exists(args.target):
        os.makedirs(args.backup_dir, exist_ok=True)
        stamp = datetime.datetime.now().strftime("%Y%m%d-%H%M%S")
        name = os.path.basename(args.target)
        shutil.copy2(args.target, os.path.join(args.backup_dir, f"{name}.{stamp}"))

    # Write atomically so a crash never leaves a half-written settings file.
    folder = os.path.dirname(os.path.abspath(args.target))
    fd, tmp = tempfile.mkstemp(dir=folder, prefix=".jsonmerge-")
    with os.fdopen(fd, "w", encoding="utf-8") as fh:
        json.dump(merged, fh, indent=2, ensure_ascii=False)
        fh.write("\n")
    os.replace(tmp, args.target)
    return 0


if __name__ == "__main__":
    sys.exit(main())
