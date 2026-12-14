# handoff under Claude

- `<relais>` = `~/.claude/relay`.
- Launch folder = the « Primary working directory » of the session's environment. The hooks key
  on the same folder (`CLAUDE_PROJECT_DIR`).
- Fallback command of **Reprise**:
  `cd <racine absolue> && claude "Reprends depuis ~/.claude/relay/<projet>/<fichier>.md"`
- Resume pointer: write the file name alone into `~/.claude/relay/<projet>/.pending`. On the next
  `/clear`, compaction or relaunch by `claude_relay`, `scripts/relay-resume.py`
  (SessionStart) injects the relay file into the fresh context and deletes the pointer.
- Automatic relay: `scripts/relay-auto.py` asks for this skill during the turn
  (115k: finish the step first; 135k: now; past 140k only this skill's calls pass), then ends the
  session and resumes it alone (relaunch by `claude_relay`, else `/clear` typed under tmux or
  iTerm). Ask nothing; keep the final line short. How-to: the plugin README.md.
- Fallback: every compaction writes its summary as
  `<relais>/<projet>/<AAAA-MM-JJ-HHMM>-compaction.md` (`scripts/relay-on-compact.py`).
- How to resume, in the final line: asked by a `[relay auto]` notice, `Reprise automatique ; à
  défaut, /clear puis « reprends »` (the hook does it, the user has nothing to do); on a manual
  `/handoff`, `/clear puis « reprends »`.
