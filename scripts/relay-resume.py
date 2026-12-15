"""SessionStart (clear, compact, startup) — after `/handoff` then `/clear`, a compaction, or a
relaunch by the shell function `claude_relay` (startup with RELAY_RESUME=1, see relay-auto.py),
injects the pending relay file. A startup opened by hand leaves the pointer alone.

`/handoff` writes `~/.claude/relay/<projet>/.pending` holding the relay file name; this hook
consumes it once, so a later `/clear` starts empty. `<projet>` = basename of the git toplevel of
the launch folder (CLAUDE_PROJECT_DIR, which a `cd` in the Bash tool does not move), else of the
folder itself, as in the handoff skill. Without a pointer there, the one of the event's cwd
(a worktree session, whose manual handoff keys on the worktree) is used.

The injected relay moves to `<projet>/.consumed/`, dated at that moment: a backup if the resumed
session dies before its own handoff. On every SessionStart, before anything else, relay files
(`.consumed/` included, compaction summaries too) older than RELAY_TTL_DAYS (default 7, 0 = never)
are deleted, except the one a `.pending` names; project folders left empty are removed.
Contract: tests/test-relay-resume.bats.
"""
import json
import os
import subprocess
import sys
import time

RELAY_ROOT = os.environ.get("RELAY_ROOT", os.path.expanduser("~/.claude/relay"))
TTL_DAYS = float(os.environ.get("RELAY_TTL_DAYS", "7"))


def project(cwd):
    top = subprocess.run(["git", "-C", cwd, "rev-parse", "--show-toplevel"],
                         capture_output=True, text=True).stdout.strip()
    return os.path.basename(top or cwd.rstrip("/"))


def purge():
    if TTL_DAYS <= 0 or not os.path.isdir(RELAY_ROOT):
        return
    limit = time.time() - TTL_DAYS * 86400
    for proj in os.scandir(RELAY_ROOT):
        if not proj.is_dir():
            continue
        try:
            with open(os.path.join(proj.path, ".pending")) as f:
                kept = f.read().strip()
        except OSError:
            kept = None
        for folder in (os.path.join(proj.path, ".consumed"), proj.path):
            if not os.path.isdir(folder):
                continue
            for e in os.scandir(folder):
                if (e.is_file() and e.name.endswith(".md") and e.stat().st_mtime < limit
                        and not (folder == proj.path and e.name == kept)):
                    os.remove(e.path)
            try:
                os.rmdir(folder)  # only if empty
            except OSError:
                pass


def main():
    purge()
    event = json.load(sys.stdin)
    if event.get("source") == "startup" and os.environ.get("RELAY_RESUME") != "1":
        return
    cwd = os.environ.get("CLAUDE_PROJECT_DIR") or event.get("cwd") or os.getcwd()
    pending = os.path.join(RELAY_ROOT, project(cwd), ".pending")
    if not os.path.isfile(pending) and event.get("cwd"):
        # Session in a worktree: a manual /handoff keys on the worktree, not CLAUDE_PROJECT_DIR.
        pending = os.path.join(RELAY_ROOT, project(event["cwd"]), ".pending")
    if not os.path.isfile(pending):
        return
    with open(pending) as f:
        relay = os.path.join(os.path.dirname(pending), f.read().strip())
    os.remove(pending)
    if not os.path.isfile(relay):
        return
    with open(relay) as f:
        body = f.read()
    archive = os.path.join(os.path.dirname(relay), ".consumed", os.path.basename(relay))
    os.makedirs(os.path.dirname(archive), exist_ok=True)
    os.replace(relay, archive)
    os.utime(archive)
    purge_note = f"purgé après {TTL_DAYS:g} jours" if TTL_DAYS > 0 else "jamais purgé"
    print(json.dumps({
        "hookSpecificOutput": {
            "hookEventName": "SessionStart",
            "additionalContext": f"[relay] Reprendre depuis {archive} (archivé par le hook, "
                                 f"{purge_note}) :\n\n{body}",
        }
    }, ensure_ascii=False))


main()
