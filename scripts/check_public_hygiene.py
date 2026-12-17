#!/usr/bin/env python3
"""Reject unresolved template placeholders in command files.

Usage: python3 scripts/check_public_hygiene.py [--root DIR]

Markdown files are not checked. Some guides intentionally contain placeholder
examples. Shell files are checked directly; .env and .ps1 files are not skipped.
The tool skips .git and fenced Markdown blocks. This tool does not find
credentials or certify release readiness.
"""

import re
import sys
from pathlib import Path

PLACEHOLDER_NAMES = (
    "account",
    "olas",
    "replacement",
    "tailnet",
    "tailscale-ip",
    "user",
    "vastai-node",
)
PLACEHOLDER_RE = re.compile(r"<(?:" + "|".join(PLACEHOLDER_NAMES) + r")(?:-[a-z0-9-]+)?>")
MARKDOWN_FENCE_RE = re.compile(r"^[ \t]*(`{3,}|~{3,})")
COMMAND_SUFFIXES = {".sh", ".py", ".ps1", ".env", ".service", ".patch"}
SKIP_FILES = {
    "scripts/tests/test_public_hygiene.py",
    # the substitution table legitimately contains the placeholder format
    "scripts/make-public-export.sh",
}


def check_file(path, text):
    """Return (line, column, placeholder) matches for one command file."""
    hits = []
    fence = None
    for lineno, line in enumerate(text.splitlines(), 1):
        if fence is not None:
            close = line.strip()
            if len(close) >= fence[1] and set(close) == {fence[0]}:
                fence = None
            continue
        if path.endswith(".md"):
            opened = MARKDOWN_FENCE_RE.match(line)
            if opened:
                fence = (opened.group(1)[0], len(opened.group(1)))
                continue
        for match in PLACEHOLDER_RE.finditer(line):
            hits.append((lineno, match.start() + 1, match.group(0)))
    return hits


def check_tree(files):
    """Return (path, line, column, placeholder) matches for the given files."""
    hits = []
    for path in sorted(files):
        if path in SKIP_FILES or Path(path).suffix.lower() not in COMMAND_SUFFIXES:
            continue
        text = files[path].read_text(encoding="utf-8", errors="replace")
        hits.extend((path, lineno, column, placeholder) for lineno, column, placeholder in check_file(path, text))
    return hits


def main():
    import argparse

    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument(
        "--root",
        type=Path,
        default=Path(__file__).resolve().parent.parent,
        help="repo root to scan (default: the repo containing this script)",
    )
    root = parser.parse_args().root.resolve()
    files = {
        path.relative_to(root).as_posix(): path
        for path in root.rglob("*")
        if path.is_file() and ".git" not in path.relative_to(root).parts
    }
    hits = check_tree(files)
    for path, lineno, column, placeholder in hits:
        print(f"{path}:{lineno}:{column} unresolved placeholder {placeholder}")
    if hits:
        print(f"{len(hits)} unresolved placeholder(s)")
        return 1
    print("no unresolved placeholders in command files")
    return 0


if __name__ == "__main__":
    sys.exit(main())
