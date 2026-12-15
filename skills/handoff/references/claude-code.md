# handoff under Claude

- `<relais>` = `~/.claude/relay`.
- Asked by a `[relay auto]` notice: write the relay file in the folder the notice names, and the
  pointer at the exact path it names, whatever the cwd. The hooks look only there
  (`CLAUDE_PROJECT_DIR`, which stays the original repo in a worktree session).
- Otherwise, launch folder = the « Primary working directory » of the session's environment.
- Fallback command of **Reprise**:
  `cd <racine absolue> && claude "Reprends depuis ~/.claude/relay/<projet>/<fichier>.md"`
- Resume pointer: write the file name alone into `~/.claude/relay/<projet>/.pending-<session id>`,
  the session id being the one SKILL.md gives. It is this session's own: another session of the
  same project never takes it. On the next `/clear`, compaction or relaunch by `claude_relay`,
  `scripts/relay-resume.py` (SessionStart) injects the relay file into the fresh context and
  deletes the pointer.
- Automatic relay: `scripts/relay-auto.py` asks for this skill during the turn
  (115k: finish the step first; 135k: now; past 140k only this skill's calls pass), then ends the
  session and resumes it alone (relaunch by `claude_relay`, else `/clear` typed under tmux or
  iTerm). Ask nothing; keep the final line short. How-to: the plugin README.md.
- Fallback: every compaction writes its summary as
  `<relais>/<projet>/<AAAA-MM-JJ-HHMM>-compaction.md` (`scripts/relay-on-compact.py`).
- How to resume, in the final line: asked by a `[relay auto]` notice, `Reprise automatique ; à
  défaut, /clear puis « reprends »` (the hook does it, the user has nothing to do); on a manual
  `/handoff`, `/clear puis « reprends »`.
