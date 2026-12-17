"""UserPromptSubmit — the session that resumes a relay keeps the title of the one it replaces.

relay-resume.py (SessionStart) writes that title to `<relay>/.title-<session id>`; Claude ignores
a SessionStart title after `/clear`, so it is set here, at the first prompt, on every resume path
(relaunch by `claude_relay`, `/clear` typed under tmux or iTerm, `/clear` by hand). The file is
consumed once: a later `/rename` stays. A hook from an older copy of the plugin than the installed
one does nothing (relay_version.py).
Contract: tests/test-relay-title.bats.
"""
import json
import os
import sys

from relay_version import stale

RELAY_ROOT = os.environ.get("RELAY_ROOT", os.path.expanduser("~/.claude/relay"))


def main():
    if stale():
        return
    path = os.path.join(RELAY_ROOT, f".title-{json.load(sys.stdin).get('session_id', '')}")
    if not os.path.isfile(path):
        return
    with open(path) as f:
        title = f.read().strip()
    os.remove(path)
    if title:
        print(json.dumps({"hookSpecificOutput": {"hookEventName": "UserPromptSubmit",
                                                 "sessionTitle": title}}, ensure_ascii=False))


main()
