"""PostToolUse · PreToolUse · Stop — automatic relay before auto-compaction (~167k / 200k).

A single autonomous turn can add 100k+ tokens, so the relay is asked during the turn, not only at
its end:
- PostToolUse past RELAY_SOFT_TOKENS (115k), once: "finish the current step, then handoff".
- PostToolUse past RELAY_AUTO_TOKENS (135k), once: "handoff now" (block). Stop does the same.
- PreToolUse past RELAY_GATE_TOKENS (140k): every tool denied except what the handoff needs
  (Skill handoff, its Read, Write/Edit under the relay folder, Bash `git rev-parse`, `date`, `pwd`).
  140k + the largest measured jump between two calls (25k) stays under 167k.
Once the `handoff` skill has armed this session's pointer `.pending-<session_id>` (never another
session's: two sessions of one project each keep their own), the next Stop leaves the session, through a
detached child that waits for the turn to be really over (last message `end_turn`, transcript
quiet), else gives up and keeps the marker for the next Stop:
- under the shell function `claude_relay` (`shell/claude-relay.sh`, which exports
  RELAY_WRAPPER_PID): writes `<relay>/.resume-<pid>` (path of the pointer), `<relay>/.relaunch-<pid>`,
  then sends SIGTERM to claude; the function relaunches `claude` on the resume prompt,
  `relay-resume.py` (SessionStart startup) injects the relay that `.resume-<pid>` points to. Any terminal. A claude nested in the session (its Bash tool) never kills the outer one.
- else under tmux: types `/clear` then the resume prompt into this pane (`tmux send-keys`);
- else under iTerm: the same into this iTerm session (AppleScript);
- else: nothing; compaction and relay-on-compact.py remain.
Marker and pointer live under the project of the launch folder (CLAUDE_PROJECT_DIR), never of
the current cwd. Subagent tool calls are ignored. A hook from an older copy of the plugin than the
installed one does nothing (relay_version.py). Contract: tests/test-relay-auto.bats.
How-to: README.md.
"""
import json
import os
import re
import signal
import subprocess
import sys
import time

from relay_version import stale

RELAY_ROOT = os.environ.get("RELAY_ROOT", os.path.expanduser("~/.claude/relay"))
SOFT = int(os.environ.get("RELAY_SOFT_TOKENS", "115000"))
HARD = int(os.environ.get("RELAY_AUTO_TOKENS", "135000"))
GATE = int(os.environ.get("RELAY_GATE_TOKENS", "140000"))
IDLE_S = float(os.environ.get("RELAY_AUTO_IDLE", "3"))
QUIET_LIMIT_S = float(os.environ.get("RELAY_AUTO_QUIET_LIMIT", "120"))
DRYRUN = os.environ.get("RELAY_AUTO_DRYRUN")  # tests: append typed lines / kills to this file
TAIL_BYTES = 512 * 1024
RESUME = "Reprends depuis le relay."
# Each notice names the relay folder: in a worktree the model's « Primary working directory »
# differs from CLAUDE_PROJECT_DIR, and a pointer written elsewhere is never seen by the Stop.
# The pointer {p} carries the session id: another session's pointer never triggers this one's exit.
SOFT_MSG = ("[relay auto] Contexte à ~{k}k : termine l'étape en cours sans en ouvrir une autre, "
            "puis lance la skill handoff, sans question, relay dans {d}, pointeur {p}. La sortie "
            "et la reprise suivent seules.")
HARD_MSG = ("[relay auto] Contexte à ~{k}k, avant l'auto-compaction : lance maintenant la skill "
            "handoff, sans question ni autre travail, relay dans {d}, pointeur {p}, puis termine "
            "le tour. La sortie et la reprise suivent seules.")
GATE_MSG = ("[relay auto] Contexte à ~{k}k : seuls les appels de la skill handoff passent. Lance "
            "handoff, relay dans {d}, pointeur {p} ; l'étape interrompue va en tête de Reste.")
# `git -C <dir> rev-parse` is the form skills/handoff/SKILL.md prescribes for <projet>.
SAFE_BASH = re.compile(r"""(git( -C ("[^"]*"|'[^']*'|\S+))? rev-parse|date|pwd)(\s|$)""")
# The skill arming its pointer through Bash: `printf '%s\n' <file> > <path>`, then maybe `&& cat <path>`.
PENDING_BASH = re.compile(r"""(?:printf|echo) [^;&|`$<>\n]*> *(\S+)(?: *&& *cat +(\S+))?""")
TYPE_SCRIPT = """on run argv
  tell application "iTerm2"
    repeat with w in windows
      repeat with t in tabs of w
        repeat with s in sessions of t
          if unique id of s is item 1 of argv then
            tell s to write text (character id 21) without newline
            tell s to write text (item 2 of argv)
          end if
        end repeat
      end repeat
    end repeat
  end tell
end run"""


def project(cwd):
    top = subprocess.run(["git", "-C", cwd, "rev-parse", "--show-toplevel"],
                         capture_output=True, text=True).stdout.strip()
    return os.path.basename(top or cwd.rstrip("/"))


def launch_dir(event):
    """Folder the session was launched in. The event's cwd follows the Bash tool's `cd`: keyed on
    it, a session moving between repos would scatter its marker and miss its `.pending`."""
    return os.environ.get("CLAUDE_PROJECT_DIR") or event.get("cwd") or os.getcwd()


def relay_folder(event):
    return os.path.join(RELAY_ROOT, project(launch_dir(event)))


def tail(path):
    if not path or not os.path.isfile(path):
        return []
    with open(path, "rb") as f:
        f.seek(max(0, os.path.getsize(path) - TAIL_BYTES))
        return f.read().decode("utf-8", "replace").splitlines()


def last_assistant(path):
    for line in reversed(tail(path)):
        if '"usage"' not in line:
            continue
        try:
            message = json.loads(line)["message"]
            usage = message["usage"]
        except (ValueError, KeyError, TypeError):
            continue
        return message, usage
    return {}, {}


def context_tokens(path):
    usage = last_assistant(path)[1]
    return (usage.get("input_tokens", 0) + usage.get("cache_read_input_tokens", 0)
            + usage.get("cache_creation_input_tokens", 0))


def turn_ended(path):
    """True if the last user or assistant entry is an assistant `end_turn`: a user line after it
    (Stop hook feedback, a new prompt) means the turn goes on."""
    for line in reversed(tail(path)):
        try:
            entry = json.loads(line)
        except ValueError:
            continue
        if entry.get("type") in ("user", "assistant"):
            return (entry.get("message") or {}).get("stop_reason") == "end_turn"
    return False


def wait_turn_over(transcript):
    """True once the last message ended the turn and the transcript is quiet for IDLE_S."""
    deadline = time.time() + QUIET_LIMIT_S
    size = -1
    while time.time() < deadline:
        now = os.path.getsize(transcript) if os.path.isfile(transcript) else 0
        if now == size and turn_ended(transcript):
            return True
        size = now
        time.sleep(IDLE_S)
    return False


def nested():
    """True if this hook runs in a claude started inside another one (its Bash tool, an eval):
    two ancestors run `claude`. Such a session never relays: it would act on the host's pane."""
    count, pid = 0, os.getppid()
    while pid > 1:
        out = subprocess.run(["ps", "-o", "ppid=,comm=", "-p", str(pid)],
                             capture_output=True, text=True).stdout.split(None, 1)
        if len(out) < 2:
            break
        count += os.path.basename(out[1].strip()) == "claude"
        pid = int(out[0])
    return count >= 2


def wrapper_target(wrapper):
    """Pid of the claude process launched by the wrapper shell, None if this hook runs in a
    claude nested inside it (an ancestor below the target runs the same program)."""
    seen, pid = [], os.getppid()
    while pid > 1:
        out = subprocess.run(["ps", "-o", "ppid=,comm=", "-p", str(pid)],
                             capture_output=True, text=True).stdout.split(None, 1)
        if len(out) < 2:
            return None
        ppid, comm = out[0], out[1].strip()
        if ppid == wrapper:
            return None if comm in seen else pid
        seen.append(comm)
        pid = int(ppid)
    return None


def type_line(kind, session, text):
    """Types `text` then Enter, after a ctrl-U that empties the input line: a prompt the user is
    typing would otherwise swallow `/clear` and be sent with it."""
    if DRYRUN:
        with open(DRYRUN, "a") as f:
            f.write(f"{session} {text}\n")
        return
    if kind == "tmux":
        subprocess.run(["tmux", "send-keys", "-t", session, "C-u"], timeout=30)
        subprocess.run(["tmux", "send-keys", "-t", session, "-l", text], timeout=30)
        subprocess.run(["tmux", "send-keys", "-t", session, "Enter"], timeout=30)
        return
    subprocess.run(["osascript", "-", session, text], input=TYPE_SCRIPT, text=True,
                   capture_output=True, timeout=30)


def pointer(event):
    return os.path.join(relay_folder(event), f".pending-{event.get('session_id', 'x')}")


def leave(kind, target, transcript, wrapper, marker, since, pending):
    """Detached child: once the turn is over, exits (wrapper) or clears (iTerm) the session."""
    if not wait_turn_over(transcript):
        mark(marker, "hard", since)  # turn went on: the next Stop retries
        return
    if kind != "wrapper":
        type_line(kind, target, "/clear")
        time.sleep(IDLE_S)
        type_line(kind, target, RESUME)
        return
    with open(os.path.join(RELAY_ROOT, f".resume-{wrapper}"), "w") as f:
        f.write(pending)  # the relaunched claude inherits RELAY_WRAPPER_PID: relay-resume.py reads it
    open(os.path.join(RELAY_ROOT, f".relaunch-{wrapper}"), "w").close()
    if DRYRUN:
        with open(DRYRUN, "a") as f:
            f.write(f"KILL {target}\n")
        return
    parent = subprocess.run(["ps", "-o", "ppid=", "-p", target],
                            capture_output=True, text=True).stdout.strip()
    if parent == wrapper:  # still the wrapper's claude, not a reused pid
        try:
            os.kill(int(target), signal.SIGTERM)
        except ProcessLookupError:
            pass


def spawn_leave(event, marker, since):
    wrapper = os.environ.get("RELAY_WRAPPER_PID", "")
    if wrapper:
        target, kind = wrapper_target(wrapper), "wrapper"
    elif os.environ.get("TMUX_PANE"):
        target, kind = os.environ["TMUX_PANE"], "tmux"
    else:
        target, kind = iterm_session(), "iterm"
    if not target:
        return
    subprocess.Popen([sys.executable, "-S", __file__, "--leave", kind, str(target),
                      event.get("transcript_path") or "", wrapper or "-", marker, str(since),
                      pointer(event)],
                     start_new_session=True, stdin=subprocess.DEVNULL,
                     stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


def iterm_session():
    return os.environ.get("ITERM_SESSION_ID", "").rpartition(":")[2]


def read_level(marker):
    """(level, time of the first notice) of this session's marker, (None, now) without one."""
    if not os.path.isfile(marker):
        return None, time.time()
    with open(marker) as f:
        parts = f.read().split()
    since = float(parts[1]) if len(parts) > 1 else os.path.getmtime(marker)
    return (parts[0] if parts else "hard"), since


def mark(marker, level, since):
    os.makedirs(os.path.dirname(marker), exist_ok=True)
    with open(marker, "w") as f:
        f.write(f"{level} {since}")


def in_relay(path):
    path = os.path.realpath(os.path.expanduser(path.strip("'\"")))
    return path.startswith(os.path.realpath(RELAY_ROOT) + os.sep)


def handoff_call(tool, data):
    if tool == "Skill":
        return (data.get("skill") or "").rpartition(":")[2] == "handoff"
    path = data.get("file_path") or "/"
    if tool in ("Write", "Edit"):
        return in_relay(path)
    if tool == "Read":
        return in_relay(path) or f"{os.sep}handoff{os.sep}" in os.path.realpath(os.path.expanduser(path))
    if tool == "Bash":
        cmd = (data.get("command") or "").strip()
        pending = PENDING_BASH.fullmatch(cmd)
        if pending:
            return all(in_relay(p) for p in pending.groups() if p)
        return bool(SAFE_BASH.match(cmd)) and not any(c in cmd for c in ";&|`$<>\n")
    return False


def main():
    if stale():
        return
    event = json.load(sys.stdin)
    if event.get("agent_id") or not (os.environ.get("RELAY_WRAPPER_PID")
                                     or os.environ.get("TMUX_PANE") or iterm_session()):
        return
    name = event.get("hook_event_name")
    tokens = context_tokens(event.get("transcript_path"))
    if name == "PreToolUse":
        if (tokens >= GATE and not handoff_call(event.get("tool_name"), event.get("tool_input") or {})
                and not nested()):
            print(json.dumps({"hookSpecificOutput": {
                "hookEventName": "PreToolUse", "permissionDecision": "deny",
                "permissionDecisionReason": GATE_MSG.format(
                    k=tokens // 1000, d=relay_folder(event), p=pointer(event))}},
                ensure_ascii=False))
        return
    if name == "PostToolUse" and (tokens < SOFT or handoff_call(event.get("tool_name"),
                                                                 event.get("tool_input") or {})):
        return
    folder = relay_folder(event)
    marker = os.path.join(folder, f".auto-{event.get('session_id', 'x')}")
    pending = pointer(event)
    level, since = read_level(marker)
    if (level is None and tokens < HARD) and name == "Stop":
        return
    if level is None and nested():  # a marker is only written once this check has passed
        return
    if name == "PostToolUse":
        if tokens >= HARD and level != "hard":
            mark(marker, "hard", since)
            print(json.dumps({"decision": "block", "reason": HARD_MSG.format(
                k=tokens // 1000, d=folder, p=pending)}, ensure_ascii=False))
        elif level is None:
            mark(marker, "soft", since)
            print(json.dumps({"hookSpecificOutput": {
                "hookEventName": "PostToolUse",
                "additionalContext": SOFT_MSG.format(k=tokens // 1000, d=folder, p=pending)}},
                ensure_ascii=False))
        return
    # Stop
    if level and os.path.isfile(pending) and os.path.getmtime(pending) >= since:
        os.remove(marker)
        spawn_leave(event, marker, since)
        return
    if level == "hard" or tokens < HARD:
        return
    mark(marker, "hard", since)
    print(json.dumps({"decision": "block", "reason": HARD_MSG.format(
        k=tokens // 1000, d=folder, p=pending)}, ensure_ascii=False))


if __name__ == "__main__":
    if sys.argv[1:2] == ["--leave"]:
        leave(*sys.argv[2:9])
    else:
        main()
