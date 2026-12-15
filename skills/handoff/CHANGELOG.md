# Changelog — handoff

- 2026-12-15 — Relay demandé par un avis `[relay auto]` : écrit dans le dossier que nomme l'avis. En worktree, le « Primary working directory » pointait ailleurs que les hooks (deux relais ratés le 2026-12-14).
- 2026-12-14 — Première version publiée dans le plugin `relay` : fichier de relais sous `~/.claude/relay/<projet>/`, sections fixes (objectif, fait, reste, décisions, pièges, références, reprise), pointeur `.pending` rechargé par `scripts/relay-resume.py`, relais automatique par `scripts/relay-auto.py`.
