"""PostCompact — saves the compaction summary as a relay file, the automatic `/handoff`.

The summary keeps Claude Code's own sections (request, pending tasks, current work, errors);
steering them through a `Compact Instructions` section of CLAUDE.md had no effect on 2026-12-13
(headless `/compact force`). Written to `~/.claude/relay/<projet>/<AAAA-MM-JJ-HHMM>-compaction.md`,
`<projet>` as in relay-resume.py, so another terminal can resume it. The summary comes from the
event (`compact_summary`, else `summary`), else from the last `isCompactSummary` row of the
transcript. Contract: tests/test-relay-on-compact.bats.
"""
import datetime
import json
import os
import subprocess
import sys

RELAY_ROOT = os.environ.get("RELAY_ROOT", os.path.expanduser("~/.claude/relay"))
TAIL_BYTES = 2 * 1024 * 1024


def project(cwd):
    top = subprocess.run(["git", "-C", cwd, "rev-parse", "--show-toplevel"],
                         capture_output=True, text=True).stdout.strip()
    return os.path.basename(top or cwd.rstrip("/"))


def text_of(content):
    if isinstance(content, str):
        return content
    if isinstance(content, list):
        return "\n".join(part.get("text", "") for part in content if isinstance(part, dict))
    return ""


def summary_from_transcript(path):
    if not path or not os.path.isfile(path):
        return ""
    with open(path, "rb") as f:
        f.seek(max(0, os.path.getsize(path) - TAIL_BYTES))
        lines = f.read().decode("utf-8", "replace").splitlines()
    for line in reversed(lines):
        if '"isCompactSummary"' not in line:
            continue
        try:
            row = json.loads(line)
        except ValueError:
            continue
        if row.get("isCompactSummary"):
            return text_of(row.get("message", {}).get("content"))
    return ""


def main():
    event = json.load(sys.stdin)
    if event.get("agent_id") or "/subagents/" in (event.get("transcript_path") or ""):
        return  # a subagent's compaction is not the session's state
    summary = (event.get("compact_summary") or event.get("summary")
               or summary_from_transcript(event.get("transcript_path"))).strip()
    if not summary:
        return
    cwd = os.environ.get("CLAUDE_PROJECT_DIR") or event.get("cwd") or os.getcwd()
    folder = os.path.join(RELAY_ROOT, project(cwd))
    os.makedirs(folder, exist_ok=True)
    name = f"{datetime.datetime.now():%Y-%m-%d-%H%M}-compaction.md"
    with open(os.path.join(folder, name), "w") as f:
        f.write(summary + "\n")


main()
