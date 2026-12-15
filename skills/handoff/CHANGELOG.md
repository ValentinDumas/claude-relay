# Changelog — handoff

- 2026-12-15 — Relais repris archivé dans `<projet>/.consumed/` par `relay-resume.py`, fichiers de plus de 7 jours purgés à chaque SessionStart (`RELAY_TTL_DAYS`). La consigne « supprimer le fichier une fois le travail livré » adressée au modèle disparaît : il l'oubliait, ou le mode auto refusait le `rm` (40 fichiers accumulés au 2026-12-15).
- 2026-12-15 — Relay demandé par un avis `[relay auto]` : écrit dans le dossier que nomme l'avis. En worktree, le « Primary working directory » pointait ailleurs que les hooks (deux relais ratés le 2026-12-14).
- 2026-12-14 — Première version publiée dans le plugin `relay` : fichier de relais sous `~/.claude/relay/<projet>/`, sections fixes (objectif, fait, reste, décisions, pièges, références, reprise), pointeur `.pending` rechargé par `scripts/relay-resume.py`, relais automatique par `scripts/relay-auto.py`.
