"""SessionStart (startup, clear, compact, resume) — after `/handoff` then `/clear`, a compaction,
or a relaunch by the shell function `claude_relay` (startup with RELAY_RESUME=1, see
relay-auto.py), injects the relay file of the session being replaced, never another one's. A
startup opened by hand leaves every pointer alone.

`/handoff` writes `~/.claude/relay/<projet>/.pending-<session_id>` holding the relay file name;
this hook consumes it once, so a later `/clear` starts empty. `<projet>` = basename of the git
toplevel of the launch folder (CLAUDE_PROJECT_DIR, which a `cd` in the Bash tool does not move),
else of the folder itself, as in the handoff skill. Without a pointer there, the one of the
event's cwd (a worktree session, whose manual handoff keys on the worktree) is used.

Which session is replaced:
- relaunch: relay-auto.py wrote the pointer path in `<relay>/.resume-<RELAY_WRAPPER_PID>`, which
  the relaunched claude inherits;
- `/clear` gives a new session id in the same process: every SessionStart records the session id
  in `<relay>/.sid-<claude pid>`, so the previous one is still known.

The injected relay moves to `<projet>/.consumed/`, dated at that moment: a backup if the resumed
session dies before its own handoff. On every SessionStart, before anything else, relay files
(`.consumed/` included, compaction summaries too) older than RELAY_TTL_DAYS (default 7, 0 = never)
are deleted, except the one a `.pending` names; project folders left empty are removed. After the
resume, an orphan pointer (older than an hour, its session in no live `.sid-*`, named by no
`.resume-*`: a session closed without `/clear`) is removed and its relay archived, not injected.
Title: the session that resumes a relay keeps the title of the one it replaces (last `/rename`,
else last generated title, read from the replaced transcript next to the event's
`transcript_path`), written to `<relay>/.title-<new session id>`. Claude ignores a SessionStart
title after `/clear`: relay-title.py sets it at the first prompt. A compaction keeps its session,
hence its title.
A hook from an older copy of the plugin than the installed one does nothing; when the plugin was
updated after this claude process started, the current one tells the user to relaunch the
session (relay_version.py).
Contract: tests/test-relay-resume.bats.
"""
import json
import os
import subprocess
import sys
import time

from relay_version import stale, updated_since_launch

RELAY_ROOT = os.environ.get("RELAY_ROOT", os.path.expanduser("~/.claude/relay"))
TTL_DAYS = float(os.environ.get("RELAY_TTL_DAYS", "7"))
ORPHAN_AGE = 3600  # seconds: covers a live session whose .sid is missing


def project(cwd):
    top = subprocess.run(["git", "-C", cwd, "rev-parse", "--show-toplevel"],
                         capture_output=True, text=True).stdout.strip()
    return os.path.basename(top or cwd.rstrip("/"))


def claude_pid():
    """Pid of the claude process running this hook: the same before and after a `/clear`."""
    pid = os.getppid()
    while pid > 1:
        out = subprocess.run(["ps", "-o", "ppid=,comm=", "-p", str(pid)],
                             capture_output=True, text=True).stdout.split(None, 1)
        if len(out) < 2:
            break
        if os.path.basename(out[1].strip()) == "claude":
            return pid
        pid = int(out[0])
    return 0


def alive(pid):
    try:
        os.kill(int(pid), 0)
    except (ValueError, ProcessLookupError):
        return False
    except PermissionError:
        pass
    return True


def purge():
    if TTL_DAYS <= 0 or not os.path.isdir(RELAY_ROOT):
        return
    limit = time.time() - TTL_DAYS * 86400
    for e in os.scandir(RELAY_ROOT):
        if e.is_file() and (e.name.startswith((".resume-", ".title-")) and e.stat().st_mtime < limit
                            or e.name.startswith(".sid-") and not alive(e.name[5:])):
            os.remove(e.path)
    for proj in os.scandir(RELAY_ROOT):
        if not proj.is_dir():
            continue
        kept = set()
        for e in os.scandir(proj.path):
            if e.is_file() and e.name.startswith(".pending"):
                if e.stat().st_mtime < limit:
                    os.remove(e.path)
                    continue
                with open(e.path) as f:
                    kept.add(f.read().strip())
        for folder in (os.path.join(proj.path, ".consumed"), proj.path):
            if not os.path.isdir(folder):
                continue
            for e in os.scandir(folder):
                if (e.is_file() and e.name.endswith(".md") and e.stat().st_mtime < limit
                        and not (folder == proj.path and e.name in kept)):
                    os.remove(e.path)
            try:
                os.rmdir(folder)  # only if empty
            except OSError:
                pass


def archive(relay):
    """Moves a relay file to its project's `.consumed/`, dated now; returns the new path."""
    path = os.path.join(os.path.dirname(relay), ".consumed", os.path.basename(relay))
    os.makedirs(os.path.dirname(path), exist_ok=True)
    os.replace(relay, path)
    os.utime(path)
    return path


def read(path):
    try:
        with open(path) as f:
            return f.read().strip()
    except OSError:
        return ""


def archive_orphans():
    """A pointer older than ORPHAN_AGE whose session lives in no `.sid-*` and that no `.resume-*`
    names will never be consumed (session ended without `/clear`): its relay is archived."""
    if not os.path.isdir(RELAY_ROOT):
        return
    live, resuming = set(), set()
    for e in os.scandir(RELAY_ROOT):
        if e.name.startswith(".sid-") and alive(e.name[5:]):
            live.add(read(e.path))
        elif e.name.startswith(".resume-"):
            resuming.add(read(e.path))
    limit = time.time() - ORPHAN_AGE
    for proj in os.scandir(RELAY_ROOT):
        if not proj.is_dir():
            continue
        for e in os.scandir(proj.path):
            if (e.is_file() and e.name.startswith(".pending-") and e.stat().st_mtime < limit
                    and e.name[9:] not in live and e.path not in resuming):
                relay = os.path.join(proj.path, read(e.path))
                os.remove(e.path)
                if os.path.isfile(relay):
                    archive(relay)


def replaced_pointer(event):
    """Pointer of the session this one replaces, None if there is none."""
    source = event.get("source")
    sid_file = os.path.join(RELAY_ROOT, f".sid-{claude_pid()}")
    try:
        with open(sid_file) as f:
            previous = f.read().strip()
    except OSError:
        previous = ""
    os.makedirs(RELAY_ROOT, exist_ok=True)
    with open(sid_file, "w") as f:
        f.write(event.get("session_id", ""))
    if source == "startup":
        if os.environ.get("RELAY_RESUME") != "1":
            return None
        resume = os.path.join(RELAY_ROOT, f".resume-{os.environ.get('RELAY_WRAPPER_PID', '')}")
        if not os.path.isfile(resume):
            return None
        with open(resume) as f:
            path = f.read().strip()
        os.remove(resume)
        return path
    if source not in ("clear", "compact"):
        return None
    cwd = os.environ.get("CLAUDE_PROJECT_DIR") or event.get("cwd") or os.getcwd()
    # Session in a worktree: a manual /handoff keys on the worktree, not CLAUDE_PROJECT_DIR.
    folders = [project(cwd)] + ([project(event["cwd"])] if event.get("cwd") else [])
    for folder in folders:
        for sid in (previous, event.get("session_id")):
            path = os.path.join(RELAY_ROOT, folder, f".pending-{sid}")
            if sid and os.path.isfile(path):
                return path
    return None


def last_title(transcript):
    """Last `/rename` title of a transcript, else its last generated title, "" if none. Searched
    from the end: a long transcript is not parsed line by line."""
    try:
        with open(transcript, "rb") as f:
            data = f.read()
    except OSError:
        return ""
    for kind, field in (("custom-title", "customTitle"), ("ai-title", "aiTitle")):
        end = len(data)
        while (hit := data.rfind(kind.encode(), 0, end)) >= 0:
            start = data.rfind(b"\n", 0, hit) + 1
            stop = data.find(b"\n", hit)
            end = start
            try:
                entry = json.loads(data[start:None if stop < 0 else stop])
            except ValueError:
                continue
            if isinstance(entry, dict) and entry.get("type") == kind and entry.get(field):
                return entry[field]
    return ""


def keep_title(event, pending):
    """Hands the replaced session's title to relay-title.py, keyed on the new session id."""
    old, new = os.path.basename(pending)[len(".pending-"):], event.get("session_id")
    if not (old and new and old != new and event.get("transcript_path")):
        return
    title = last_title(os.path.join(os.path.dirname(event["transcript_path"]), f"{old}.jsonl"))
    if title:
        with open(os.path.join(RELAY_ROOT, f".title-{new}"), "w") as f:
            f.write(title)


UPDATED_MSG = ("[relay] plugin mis à jour depuis le lancement de Claude : relance la session pour que "
               "le relais automatique marche")


def resume_context():
    """The relay of the replaced session, archived; None if there is none."""
    event = json.load(sys.stdin)
    pending = replaced_pointer(event)
    if not pending or not os.path.isfile(pending):
        return None
    with open(pending) as f:
        relay = os.path.join(os.path.dirname(pending), f.read().strip())
    os.remove(pending)
    if not os.path.isfile(relay):
        return None
    keep_title(event, pending)
    with open(relay) as f:
        body = f.read()
    archived = archive(relay)
    purge_note = f"purgé après {TTL_DAYS:g} jours" if TTL_DAYS > 0 else "jamais purgé"
    return f"[relay] Reprendre depuis {archived} (archivé par le hook, {purge_note}) :\n\n{body}"


def main():
    if stale():
        return
    purge()
    context = resume_context()
    archive_orphans()
    notice = UPDATED_MSG if updated_since_launch(claude_pid() or os.getppid()) else None
    if not (context or notice):
        return
    out = {"hookSpecificOutput": {"hookEventName": "SessionStart",
                                  "additionalContext": "\n\n".join(filter(None, (notice, context)))}}
    if notice:
        out["systemMessage"] = notice
    print(json.dumps(out, ensure_ascii=False))


main()
