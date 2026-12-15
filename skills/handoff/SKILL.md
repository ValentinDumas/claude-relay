---
name: handoff
description: Relay mode — write the task state to disk so a fresh session resumes it. Use on "/handoff", "passe en relay", "on continue dans une nouvelle session".
argument-hint: "What will the next session be used for?"
---

Write the relay file so a fresh session can continue the work without this conversation.

Under Claude, read `references/claude-code.md` first: it gives the relay folder `<relais>`, the
fallback command and the pointer that resumes the file in the same session.

Path: `<relais>/<projet>/<AAAA-MM-JJ-HHMM>-<slug>.md`, where `<projet>` is the basename of
`git -C <launch folder> rev-parse --show-toplevel` (else of the launch folder itself). The launch
folder is where the session started, not the current shell cwd: a `cd` into a sub-repo must not
move the relay, or the resume looks in the wrong folder. Outside the repo on purpose: nothing to
gitignore, survives worktree removal.

First line, addressed to the next session: `Avant d'agir, annonce en deux phrases la prochaine
étape et pourquoi, puis les pièges que tu ne retenteras pas.` That answer is the check that the
relay lost nothing: the user compares it with what was expected.

Sections, in this order, each short; write every one, `—` when it has nothing:

1. **Objectif** — the user's request, in their words when possible.
2. **Fait** — what is done and verified (command run, result). When a checked plan tracks the
   work, point to it and add only what it does not say.
3. **Reste** — remaining steps, the next one first. A step cut by the relay comes first, with its
   exact progress (what of it is done, the next item).
4. **Décisions** — choices made, with the user or alone, and why; include options ruled out
   without trying them. Nothing the next session should re-ask or re-propose.
5. **Pièges** — what failed, and the cause when known, so that close variants are not retried
   either.
6. **Références** — paths or URLs of plans, specs, tickets, branches, diffs. Reference, never copy:
   anything already in an artifact stays there.
7. **Reprise** — the skills to load, and the fallback command for another terminal: the tool's
   command that opens a session in `<racine absolue>` with the prompt
   `Reprends depuis <relais>/<projet>/<fichier>.md`.

If the user passed arguments, treat them as the focus of the next session and tailor the file.

Then arm the tool's resume pointer, if it has one, as its reference says. Session id, for tools
that key the pointer on it: `${CLAUDE_SESSION_ID}`.

Finish by printing the path and how to resume (fallback: the command above), nothing else. The
resume hook archives the relay file once injected and purges relay files after 7 days: nobody
deletes it by hand.
