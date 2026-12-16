"""Plugin updated while Claude runs: the process keeps the hooks of the versions it loaded, and
they run stacked next to the new ones, each with its own protocol. Shared by relay-auto.py and
relay-resume.py. Contract: « Plugin updated during the session » in tests/test-relay-auto.bats and
tests/test-relay-resume.bats.

- stale(): this hook runs from an older copy of the plugin cache than the installed one; it must
  do nothing. A copy outside the cache (`--plugin-dir`, development) is never stale.
- updated_since_launch(pid): the plugin was installed or updated after process `pid` started;
  relay-resume.py tells the user to relaunch the session.
Installed versions: `~/.claude/plugins/installed_plugins.json` (RELAY_INSTALLED_PLUGINS in tests).
"""
import calendar
import json
import os
import subprocess
import time

KEY = "relay@claude-relay"


def entries():
    path = os.environ.get("RELAY_INSTALLED_PLUGINS",
                          os.path.expanduser("~/.claude/plugins/installed_plugins.json"))
    try:
        with open(path) as f:
            found = json.load(f).get("plugins", {}).get(KEY, [])
    except (OSError, ValueError, AttributeError):
        return []
    return [e for e in found if isinstance(e, dict)]


def stale():
    root = os.environ.get("CLAUDE_PLUGIN_ROOT")
    if not root:
        return False
    root = os.path.realpath(root)
    paths = [os.path.realpath(e["installPath"]) for e in entries() if e.get("installPath")]
    return root not in paths and any(os.path.dirname(root) == os.path.dirname(p) for p in paths)


def updated_since_launch(pid):
    out = subprocess.run(["ps", "-o", "lstart=", "-p", str(pid)], capture_output=True, text=True,
                         env={**os.environ, "LC_ALL": "C"}).stdout.strip()
    try:
        started = time.mktime(time.strptime(out, "%a %b %d %H:%M:%S %Y"))
    except ValueError:
        return False
    for e in entries():
        stamp = e.get("lastUpdated") or e.get("installedAt") or ""
        try:
            if calendar.timegm(time.strptime(stamp[:19], "%Y-%m-%dT%H:%M:%S")) > started:
                return True
        except ValueError:
            continue
    return False
