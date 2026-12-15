"""SessionStart (clear, compact, startup) — after `/handoff` then `/clear`, a compaction, or a
relaunch by the shell function `claude_relay` (startup with RELAY_RESUME=1, see relay-auto.py),
injects the pending relay file. A startup opened by hand leaves the pointer alone.

`/handoff` writes `~/.claude/relay/<projet>/.pending` holding the relay file name; this hook
consumes it once, so a later `/clear` starts empty. `<projet>` = basename of the git toplevel of
the launch folder (CLAUDE_PROJECT_DIR, which a `cd` in the Bash tool does not move), else of the
folder itself, as in the handoff skill. Without a pointer there, the one of the event's cwd
(a worktree session, whose manual handoff keys on the worktree) is used.
Contract: tests/test-relay-resume.bats.
"""
import json
import os
import subprocess
import sys

RELAY_ROOT = os.environ.get("RELAY_ROOT", os.path.expanduser("~/.claude/relay"))


def project(cwd):
    top = subprocess.run(["git", "-C", cwd, "rev-parse", "--show-toplevel"],
                         capture_output=True, text=True).stdout.strip()
    return os.path.basename(top or cwd.rstrip("/"))


def main():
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
    print(json.dumps({
        "hookSpecificOutput": {
            "hookEventName": "SessionStart",
            "additionalContext": f"[relay] Reprendre depuis {relay} (supprimer le fichier une "
                                 f"fois le travail livré) :\n\n{body}",
        }
    }, ensure_ascii=False))


main()
