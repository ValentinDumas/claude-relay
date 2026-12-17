# relay — relais automatique avant l'auto-compaction de Claude Code

Plugin Claude Code. Quand le contexte d'une session approche de l'auto-compaction (~167k tokens
sur une fenêtre de 200k), Claude écrit l'état de la tâche dans un fichier (skill `handoff`), la
session sort, et une session vierge repart de ce fichier, sans rien taper. La compaction résume
la conversation avec perte ; le relais garde ce qui compte : objectif, fait, reste, décisions,
pièges, références.

Contexte : Claude Code **CLI** dans un terminal, macOS ou Linux, shell bash ou zsh. Ne relaie pas
dans l'extension IDE, l'app desktop ni claude.ai/code (voir « Pannes connues »).

## En bref

1. **Installer une fois** : `/plugin marketplace add https://github.com/ValentinDumas/claude-relay.git`,
   `/plugin install relay@claude-relay`, puis la ligne `source` dans `~/.zshrc` (§ Installation).
2. **Lancer `claude` comme d'habitude**, dans un nouveau terminal.
3. **Travailler sans y penser** : vers 115k tokens, Claude finit son étape et écrit un relais ;
   la session redémarre seule et reprend. Sa première réponse annonce la prochaine étape et les
   pièges : vérifier que c'est la bonne.
4. **Relayer à la main**, quand on veut repartir propre : `/relay:handoff <suite à faire>`, puis
   `/clear`.
5. **Retrouver un relais** : `ls ~/.claude/relay/<projet>/` (relais repris : `.consumed/`) ;
   reprise depuis n'importe quel terminal :
   `claude "Reprends depuis ~/.claude/relay/<projet>/<fichier>.md"`. Rien à supprimer à la main :
   les fichiers de plus de 7 jours sont purgés (voir ci-dessous).
6. **Mettre à jour** : `/plugin marketplace update claude-relay`, `/plugin update
   relay@claude-relay`, puis un nouveau terminal.

Pas de relais alors que le contexte a grossi : voir « Pannes connues ».

## Ce qui se passe, sans rien faire

| Contexte | Ce que fait le hook `relay-auto.py`                                |
|----------|--------------------------------------------------------------------|
| 115k     | après un outil : « termine l'étape en cours, puis lance handoff »  |
| 135k     | après un outil, ou en fin de tour : « lance handoff maintenant »   |
| 140k     | avant un outil : tout est refusé sauf les appels de la handoff     |

Ces alertes ne partent que si une relance est possible : Claude lancé par `claude_relay`, ou
sous tmux, ou sous iTerm. Ailleurs, le hook se tait, et seul le filet de compaction reste.

Une fois la handoff écrite (`~/.claude/relay/<projet>/<date>-<slug>.md` et son pointeur
`.pending-<session id>`), le tour se termine, puis :

1. le hook attend la vraie fin du tour (transcript immobile 3 s) ;
2. **sous `claude_relay`** (cas normal, tout terminal) : il arrête Claude, la fonction shell le
   relance avec « Reprends depuis le relay. » dans le même dossier, et le hook `relay-resume.py`
   injecte le fichier de relais au démarrage (chemin du pointeur noté dans
   `~/.claude/relay/.resume-<pid du shell>`) ;
3. **sinon sous tmux** : il vide la ligne de saisie (ctrl-U), puis tape `/clear` et la reprise
   dans le pane ;
   **sinon sous iTerm** (macOS) : la même chose par AppleScript ;
4. sinon : rien ; la compaction a lieu, et `relay-on-compact.py` garde son résumé dans
   `~/.claude/relay/<projet>/<date>-compaction.md`.

La session reprise annonce d'abord la prochaine étape et les pièges : comparer avec l'attendu.

**Titre conservé.** La session reprise garde le titre de celle qu'elle remplace (le dernier
`/rename`, sinon le titre généré par Claude), au lieu de « Reprise depuis le relay ». Au
démarrage, `relay-resume.py` lit ce titre dans le transcript remplacé et le dépose dans
`~/.claude/relay/.title-<id de la session neuve>` ; au premier prompt, `relay-title.py`
(UserPromptSubmit) le pose comme titre de session (champ `sessionTitle`), puis supprime le fichier.
Claude ignore un titre posé au démarrage après un `/clear`, d'où ce passage par le premier prompt,
commun à toutes les reprises. Une chaîne de relais garde donc le même titre.

**Une session, un pointeur.** Le pointeur porte l'id de la session qui l'écrit : deux sessions
ouvertes sur le même dépôt (ou sur deux dépôts de même nom) ne se prennent jamais leur relais.
Après un `/clear`, Claude change d'id de session sans changer de processus ; `relay-resume.py`
retrouve l'ancien id dans `~/.claude/relay/.sid-<pid de claude>`, qu'il tient à jour à chaque
démarrage de session.

**Nettoyage.** Un relais injecté passe dans `~/.claude/relay/<projet>/.consumed/`, daté de la
reprise : c'est un secours si la session reprise meurt avant sa propre handoff. À chaque démarrage
de session, `relay-resume.py` supprime les fichiers de relais (`.consumed/` et résumés de
compaction compris), pointeurs, `.resume-*` et `.title-*` de plus de `RELAY_TTL_DAYS` jours (7 par défaut,
`0` = jamais), sauf le relais que nomme un pointeur encore valide, et les `.sid-*` d'un processus
terminé, puis retire les dossiers de projet restés vides. Un pointeur orphelin (plus vieux
d'une heure, session absente de tout `.sid-*` vivant, nommé par aucun `.resume-*` : session
fermée sans `/clear`) voit son relais archivé dans `.consumed/` et disparaît, sans injection.

## Installation

Prérequis : Claude Code CLI en installation native (binaire `claude`, pas le paquet npm : la
détection des sessions imbriquées cherche un processus nommé `claude`), `python3` dans le `PATH`,
`git`, `ps`. `tmux`, iTerm, `bats` et `jq` sont facultatifs.

1. Dans une session Claude Code :

   ```
   /plugin marketplace add https://github.com/ValentinDumas/claude-relay.git
   /plugin install relay@claude-relay
   ```

   Ajouter la marketplace par son URL git : elle est alors clonée sous
   `~/.claude/plugins/marketplaces/claude-relay/`, d'où l'étape 2 source la fonction shell.
   Ajoutée par un chemin local, elle n'est pas clonée : sourcer alors
   `<chemin local>/shell/claude-relay.sh`.

2. Dans `~/.zshrc` (ou `~/.bashrc`), charger la fonction de relance, **après** toute fonction
   `claude` perso :

   ```sh
   [ -f ~/.claude/plugins/marketplaces/claude-relay/shell/claude-relay.sh ] &&
     source ~/.claude/plugins/marketplaces/claude-relay/shell/claude-relay.sh
   ```

   Le fichier définit `claude_relay`, et une fonction `claude` qui l'appelle si aucune n'existe
   encore. Une fonction `claude` perso qui lance `command claude` **court-circuite** la relance :
   elle doit appeler `claude_relay "$@"` à la place. Un **alias** `claude` empêche zsh de
   définir la fonction : le retirer (`unalias claude`) avant la ligne `source`.

3. Recommandé : rester sur une fenêtre de 200k, sur laquelle les seuils sont calés. Dans
   `~/.claude/settings.json` :

   ```json
   { "env": { "CLAUDE_CODE_DISABLE_1M_CONTEXT": "1" } }
   ```

   Avec la fenêtre de 1M, le relais marche aussi, mais part bien avant la compaction.

Ouvrir un nouveau terminal (les hooks d'un plugin ne se chargent qu'au lancement de Claude),
puis vérifier :

```sh
ls ~/.claude/plugins/marketplaces/claude-relay/shell/claude-relay.sh   # le fichier existe
typeset -f claude | grep -c claude_relay                                # au moins 1
```

Dans Claude, `/plugin` doit lister `relay` comme activé, et `/relay:handoff` doit être proposé.

## Relais à la main

À tout moment : `/relay:handoff` (avec, en argument, ce que fera la prochaine session), puis `/clear`.
Le contexte vierge recharge le fichier de relais. Depuis un autre terminal, la dernière ligne
écrite par la handoff donne la commande de reprise.

## Réglages

Variables d'environnement lues par les hooks (bloc `env` de `~/.claude/settings.json` ; effet
aux sessions lancées ensuite) :

| Variable                 | Défaut  | Rôle                                         |
|--------------------------|---------|----------------------------------------------|
| `RELAY_SOFT_TOKENS`      | 115000  | « termine l'étape, puis handoff »            |
| `RELAY_AUTO_TOKENS`      | 135000  | « handoff maintenant »                       |
| `RELAY_GATE_TOKENS`      | 140000  | seuls les appels de la handoff passent       |
| `RELAY_AUTO_IDLE`        | 3       | secondes de transcript immobile avant sortie |
| `RELAY_AUTO_QUIET_LIMIT` | 120     | secondes avant d'abandonner la sortie        |

Marge : le plus gros saut mesuré pour un seul appel d'outil est de 25k tokens (deux captures
PNG), d'où 140k + 25k = 165k, sous les 167k de l'auto-compaction. Sur une autre fenêtre, garder
`RELAY_GATE_TOKENS` + 25k sous le seuil de compaction.

Après le verrou passent : la skill `handoff`, ses `Read`, les `Write` et `Edit` sous le dossier
de relais, les Bash `git rev-parse` (aussi `git -C <dossier> rev-parse`), `date`, `pwd`, sans
chaînage, et l'écriture du pointeur `printf … > <relais>/…/.pending-<id>` (suivie au besoin de
`&& cat` du même fichier).

## Pannes connues

- **Aucun relais, la compaction passe** : extension IDE, app desktop, claude.ai/code, ou terminal
  sans `claude_relay`, tmux ni iTerm. Le hook n'a aucun moyen de relancer : il ne demande rien.
  Relais à la main : `/relay:handoff`, puis `/clear`.
- **`/clear` tapé dans la session au lieu d'une relance** : Claude lancé par `command claude`
  sous tmux ou iTerm. Le repli par frappe reprend le relais, sans recharger réglages ni hooks.
- **Texte en cours de frappe effacé** (repli tmux ou iTerm) : chaque ligne tapée est précédée
  d'un ctrl-U, sinon `/clear` se collait au prompt que l'user écrivait et partait avec lui
  (session du 2026-12-15). Ce qui était en cours de frappe est perdu ; vérifié sur une saisie
  d'une ligne, pas sur une saisie multiligne. `claude_relay` n'a pas ce risque, il ne tape rien.
- **Le tour reprend après la fin** (un autre hook Stop qui bloque, par exemple) : la sortie
  attend la fin réelle du tour ; au-delà de 120 s elle abandonne et réessaie au Stop suivant.
- **Session lancée depuis un dossier parent, puis `cd` dans un sous-dépôt** : sans effet, tout
  est rangé sous le dossier de lancement (`CLAUDE_PROJECT_DIR`).
- **Session passée en worktree** (`EnterWorktree`) : `CLAUDE_PROJECT_DIR` reste le dépôt
  d'origine, le « Primary working directory » du modèle devient le worktree. Chaque avis
  `[relay auto]` nomme donc le dossier du relay et le chemin du pointeur. Après un `/handoff` manuel,
  la reprise cherche le pointeur du dépôt d'origine, puis celui du worktree.
- **Fichier `-compaction.md` alors que la session n'a pas compacté** : la compaction d'un
  sous-agent ne l'écrit plus (depuis la 1.0.2).
- **`claude` lancé depuis l'outil Bash d'une session** (`claude -p`, evals) : la session
  imbriquée ne relaie jamais et n'arrête pas la session hôte.
- **Relance sans les options d'origine** : la relance est `claude "Reprends depuis le relay."`,
  sans `--model`, `--permission-mode` ni `--add-dir`.
- **iTerm : rien n'est tapé dans la session** : macOS demande, au premier relais, d'autoriser le
  terminal à piloter iTerm (Réglages Système › Confidentialité et sécurité › Automatisation). Si
  la demande est refusée, l'AppleScript échoue sans message : l'autoriser, ou lancer Claude par
  `claude_relay`.
- **Fonction shell en retard sur le plugin** : la fonction vient du clone de la marketplace, les
  hooks du cache de la version installée. Après `/plugin marketplace update claude-relay`, ouvrir
  un nouveau terminal.
- **Plugin mis à jour en cours de session** : aucun relais automatique, ou un `/clear` qui ne
  réinjecte rien. Claude garde les hooks des versions chargées à son lancement, et la nouvelle
  version ne s'y ajoute qu'en partie ; deux protocoles se croisent alors (session du 2026-12-16 :
  hooks 1.0.0 à 1.1.1 contre une handoff 1.1.2). Depuis la 1.1.3, un hook lancé depuis une copie
  du cache plus ancienne que la version installée ne fait rien, et la reprise affiche
  `[relay] plugin mis à jour depuis le lancement de Claude : relance la session…`. Relancer
  `claude`. Les versions d'avant la 1.1.3 n'ont pas ce garde-fou : une session ouverte avant la
  mise à jour vers la 1.1.3 se relance aussi.
- **`python3: command not found` dans les hooks** : le `PATH` vu par Claude Code n'a pas
  `python3` ; l'installer ou l'ajouter au `PATH` du shell qui lance `claude`.

## Désinstaller

`/plugin uninstall relay@claude-relay`, retirer la ligne `source` du `~/.zshrc`, puis, au besoin,
`rm -r ~/.claude/relay`.

## Développement

```
skills/handoff/      skill qui écrit le fichier de relais (+ evals/)
hooks/hooks.json     branchement des hooks
scripts/             relay-auto.py (alertes, verrou, sortie), relay-resume.py (SessionStart),
                     relay-title.py (UserPromptSubmit, titre), relay-on-compact.py (PostCompact),
                     relay_version.py (version périmée)
shell/               fonction claude_relay
tests/               contrats bats : bats tests/   (requiert bats et jq)
```

Licence : MIT.
