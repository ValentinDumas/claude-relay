#!/usr/bin/env bats

HOOK="$BATS_TEST_DIRNAME/../scripts/relay-resume.py"

setup() {
  export RELAY_ROOT="$BATS_TEST_TMPDIR/relay"
  unset RELAY_RESUME CLAUDE_PROJECT_DIR CLAUDE_PLUGIN_ROOT
  export RELAY_INSTALLED_PLUGINS="$BATS_TEST_TMPDIR/installed_plugins.json"
  PROJ="$BATS_TEST_TMPDIR/monprojet"
  mkdir -p "$PROJ" "$RELAY_ROOT/monprojet"
}

start() { jq -cn --arg c "$PROJ" --arg s "${1:-clear}" --arg i "${2:-s1}" '{hook_event_name:"SessionStart", source:$s, session_id:$i, cwd:$c}' | python3 -S "$HOOK"; }

@test "pending relay: injected, pointer consumed" {
  echo "## Objectif" > "$RELAY_ROOT/monprojet/2026-10-27-1600-x.md"
  echo "2026-10-27-1600-x.md" > "$RELAY_ROOT/monprojet/.pending-s1"
  run start
  [ "$status" -eq 0 ]; [[ "$output" == *'## Objectif'* ]]
  [[ "$output" == *'.consumed/2026-10-27-1600-x.md'* ]]
  [ ! -e "$RELAY_ROOT/monprojet/.pending-s1" ]
  [ ! -e "$RELAY_ROOT/monprojet/2026-10-27-1600-x.md" ]
  [ -e "$RELAY_ROOT/monprojet/.consumed/2026-10-27-1600-x.md" ]
}

@test "archived relay: dated at archiving, so the purge delay runs from the resume" {
  echo "## Objectif" > "$RELAY_ROOT/monprojet/a.md"
  touch -t 202001010000 "$RELAY_ROOT/monprojet/a.md"
  echo "a.md" > "$RELAY_ROOT/monprojet/.pending-s1"
  start >/dev/null
  [ -n "$(find "$RELAY_ROOT/monprojet/.consumed/a.md" -mmin -5)" ]
}

@test "purge: files older than 7 days go, at the root, in .consumed and compaction summaries" {
  mkdir -p "$RELAY_ROOT/monprojet/.consumed"
  for f in vieux.md 2020-01-01-0000-compaction.md .consumed/archive.md; do
    echo x > "$RELAY_ROOT/monprojet/$f"; touch -t 202001010000 "$RELAY_ROOT/monprojet/$f"
  done
  echo x > "$RELAY_ROOT/monprojet/recent.md"
  run start
  [ "$status" -eq 0 ]
  [ ! -e "$RELAY_ROOT/monprojet/vieux.md" ]
  [ ! -e "$RELAY_ROOT/monprojet/2020-01-01-0000-compaction.md" ]
  [ ! -e "$RELAY_ROOT/monprojet/.consumed/archive.md" ]
  [ -e "$RELAY_ROOT/monprojet/recent.md" ]
}

@test "purge: an old file named by .pending is kept, then injected" {
  echo "## Objectif" > "$RELAY_ROOT/monprojet/a.md"
  touch -t 202001010000 "$RELAY_ROOT/monprojet/a.md"
  echo "a.md" > "$RELAY_ROOT/monprojet/.pending-s1"
  run start
  [[ "$output" == *'## Objectif'* ]]; [ -e "$RELAY_ROOT/monprojet/.consumed/a.md" ]
}

@test "purge: also runs at a startup opened by hand" {
  mkdir -p "$RELAY_ROOT/autre"
  echo x > "$RELAY_ROOT/autre/vieux.md"; touch -t 202001010000 "$RELAY_ROOT/autre/vieux.md"
  run start startup
  [ "$status" -eq 0 ]; [ -z "$output" ]; [ ! -e "$RELAY_ROOT/autre/vieux.md" ]
}

@test "purge: RELAY_TTL_DAYS=0 disables it" {
  echo x > "$RELAY_ROOT/monprojet/vieux.md"; touch -t 202001010000 "$RELAY_ROOT/monprojet/vieux.md"
  RELAY_TTL_DAYS=0 run start
  [ -e "$RELAY_ROOT/monprojet/vieux.md" ]
}

@test "purge: an emptied project folder is removed, one holding a .pending is kept" {
  mkdir -p "$RELAY_ROOT/vide/.consumed" "$RELAY_ROOT/garde"
  echo x > "$RELAY_ROOT/vide/.consumed/v.md"; touch -t 202001010000 "$RELAY_ROOT/vide/.consumed/v.md"
  echo "absent.md" > "$RELAY_ROOT/garde/.pending-s1"
  run start
  [ ! -e "$RELAY_ROOT/vide" ]; [ -e "$RELAY_ROOT/garde/.pending-s1" ]
}

@test "second /clear: nothing injected" {
  echo "## Objectif" > "$RELAY_ROOT/monprojet/a.md"
  echo "a.md" > "$RELAY_ROOT/monprojet/.pending-s1"
  start
  run start
  [ "$status" -eq 0 ]; [ -z "$output" ]
}

@test "no pending: nothing injected" {
  run start
  [ "$status" -eq 0 ]; [ -z "$output" ]
}

@test "pointer to missing file: silent, pointer removed" {
  echo "absent.md" > "$RELAY_ROOT/monprojet/.pending-s1"
  run start
  [ "$status" -eq 0 ]; [ -z "$output" ]; [ ! -e "$RELAY_ROOT/monprojet/.pending-s1" ]
}

@test "startup opened by hand: a pending relay is left alone" {
  echo "## Objectif" > "$RELAY_ROOT/monprojet/a.md"
  echo "a.md" > "$RELAY_ROOT/monprojet/.pending-s1"
  run start startup
  [ "$status" -eq 0 ]; [ -z "$output" ]; [ -e "$RELAY_ROOT/monprojet/.pending-s1" ]
}

@test "startup relaunched by claude_relay: the pointer named by .resume-<wrapper pid> is injected" {
  echo "## Objectif" > "$RELAY_ROOT/monprojet/a.md"
  echo "a.md" > "$RELAY_ROOT/monprojet/.pending-s1"
  echo "b.md" > "$RELAY_ROOT/monprojet/.pending-s9"
  echo "$RELAY_ROOT/monprojet/.pending-s1" > "$RELAY_ROOT/.resume-777"
  RELAY_RESUME=1 RELAY_WRAPPER_PID=777 run start startup s2
  [ "$status" -eq 0 ]; [[ "$output" == *'## Objectif'* ]]
  [ ! -e "$RELAY_ROOT/monprojet/.pending-s1" ]; [ ! -e "$RELAY_ROOT/.resume-777" ]
  [ -e "$RELAY_ROOT/monprojet/.pending-s9" ]
}

@test "startup relaunched without .resume for its wrapper: nothing injected" {
  echo "a.md" > "$RELAY_ROOT/monprojet/.pending-s1"
  echo "$RELAY_ROOT/monprojet/.pending-s1" > "$RELAY_ROOT/.resume-888"
  RELAY_RESUME=1 RELAY_WRAPPER_PID=777 run start startup s2
  [ "$status" -eq 0 ]; [ -z "$output" ]; [ -e "$RELAY_ROOT/monprojet/.pending-s1" ]
}

@test "/clear: the new session id still finds the pointer of the session it replaces" {
  echo "## Objectif" > "$RELAY_ROOT/monprojet/a.md"
  echo "a.md" > "$RELAY_ROOT/monprojet/.pending-s1"
  start startup s1
  run start clear s2
  [ "$status" -eq 0 ]; [[ "$output" == *'## Objectif'* ]]; [ ! -e "$RELAY_ROOT/monprojet/.pending-s1" ]
}

@test "/clear: the pointer of another session of the same project is left alone" {
  echo "## Objectif" > "$RELAY_ROOT/monprojet/a.md"
  echo "a.md" > "$RELAY_ROOT/monprojet/.pending-s9"
  start startup s1
  run start clear s2
  [ "$status" -eq 0 ]; [ -z "$output" ]; [ -e "$RELAY_ROOT/monprojet/.pending-s9" ]
}

@test "purge: pointers and .resume older than 7 days go, .sid of a dead pid goes" {
  echo "absent.md" > "$RELAY_ROOT/monprojet/.pending-vieux"
  echo x > "$RELAY_ROOT/.resume-1"; echo s > "$RELAY_ROOT/.sid-999999"
  touch -t 202001010000 "$RELAY_ROOT/monprojet/.pending-vieux" "$RELAY_ROOT/.resume-1"
  run start startup
  [ ! -e "$RELAY_ROOT/monprojet/.pending-vieux" ]; [ ! -e "$RELAY_ROOT/.resume-1" ]
  [ ! -e "$RELAY_ROOT/.sid-999999" ]
}

@test "cwd moved into a sub-repo: the pointer of the launch folder is still found" {
  export CLAUDE_PROJECT_DIR="$PROJ"
  git init -q "$PROJ/sous-depot"
  echo "## Objectif" > "$RELAY_ROOT/monprojet/a.md"
  echo "a.md" > "$RELAY_ROOT/monprojet/.pending-s1"
  run bash -c "jq -cn --arg c '$PROJ/sous-depot' '{hook_event_name:\"SessionStart\", source:\"clear\", session_id:\"s1\", cwd:\$c}' | python3 -S '$HOOK'"
  [ "$status" -eq 0 ]; [[ "$output" == *'## Objectif'* ]]
}

@test "worktree session, manual handoff: the pointer under the cwd's repo is found" {
  export CLAUDE_PROJECT_DIR="$PROJ"
  git init -q "$BATS_TEST_TMPDIR/arbre"
  mkdir -p "$RELAY_ROOT/arbre"
  echo "## Objectif" > "$RELAY_ROOT/arbre/a.md"
  echo "a.md" > "$RELAY_ROOT/arbre/.pending-s1"
  run bash -c "jq -cn --arg c '$BATS_TEST_TMPDIR/arbre' '{hook_event_name:\"SessionStart\", source:\"clear\", session_id:\"s1\", cwd:\$c}' | python3 -S '$HOOK'"
  [ "$status" -eq 0 ]; [[ "$output" == *'## Objectif'* ]]; [ ! -e "$RELAY_ROOT/arbre/.pending-s1" ]
}

# --- Plugin updated during the session ----------------------------------------------------------

@test "hook from an older cached copy than the installed one: pointer left for the current one" {
  CACHE="$BATS_TEST_TMPDIR/cache/claude-relay/relay"; mkdir -p "$CACHE/1.1.2" "$CACHE/1.1.3"
  jq -n --arg p "$CACHE/1.1.3" '{plugins:{"relay@claude-relay":[{installPath:$p}]}}' > "$RELAY_INSTALLED_PLUGINS"
  echo "## Objectif" > "$RELAY_ROOT/monprojet/a.md"; echo "a.md" > "$RELAY_ROOT/monprojet/.pending-s1"
  CLAUDE_PLUGIN_ROOT="$CACHE/1.1.2" run start
  [ "$status" -eq 0 ]; [ -z "$output" ]; [ -e "$RELAY_ROOT/monprojet/.pending-s1" ]
  CLAUDE_PLUGIN_ROOT="$CACHE/1.1.3" run start
  [[ "$output" == *'## Objectif'* ]]; [ ! -e "$RELAY_ROOT/monprojet/.pending-s1" ]
}

@test "plugin updated after this process started: relaunch notice, relay still injected" {
  jq -n '{plugins:{"relay@claude-relay":[{installPath:"/x", lastUpdated:"2099-01-01T00:00:00.000Z"}]}}' > "$RELAY_INSTALLED_PLUGINS"
  echo "## Objectif" > "$RELAY_ROOT/monprojet/a.md"; echo "a.md" > "$RELAY_ROOT/monprojet/.pending-s1"
  run start
  [[ "$output" == *'"systemMessage": "[relay] plugin mis à jour depuis le lancement de Claude'* ]]
  [[ "$output" == *'## Objectif'* ]]
}

@test "plugin updated before this process started: no notice" {
  jq -n '{plugins:{"relay@claude-relay":[{installPath:"/x", lastUpdated:"2020-01-01T00:00:00.000Z"}]}}' > "$RELAY_INSTALLED_PLUGINS"
  run start startup
  [ "$status" -eq 0 ]; [ -z "$output" ]
}

aged() { python3 -c 'import os, sys, time; t = time.time() - 7200; [os.utime(p, (t, t)) for p in sys.argv[1:]]' "$@"; }

orphan_setup() {
  echo "## Objectif" > "$RELAY_ROOT/monprojet/a.md"
  echo "a.md" > "$RELAY_ROOT/monprojet/.pending-s9"
  aged "$RELAY_ROOT/monprojet/.pending-s9"
}

@test "orphan pointer (dead session, older than an hour): relay archived, pointer removed" {
  orphan_setup
  run start startup s1
  [ "$status" -eq 0 ]; [ -z "$output" ]
  [ ! -e "$RELAY_ROOT/monprojet/.pending-s9" ]; [ ! -e "$RELAY_ROOT/monprojet/a.md" ]
  [ -n "$(find "$RELAY_ROOT/monprojet/.consumed/a.md" -mmin -5)" ]
}

@test "orphan check: the pointer of a live session is kept" {
  orphan_setup
  echo s9 > "$RELAY_ROOT/.sid-$$"
  run start startup s1
  [ -e "$RELAY_ROOT/monprojet/.pending-s9" ]; [ -e "$RELAY_ROOT/monprojet/a.md" ]
}

@test "orphan check: a pointer named by .resume (relaunch under way) is kept" {
  orphan_setup
  echo "$RELAY_ROOT/monprojet/.pending-s9" > "$RELAY_ROOT/.resume-777"
  run start startup s1
  [ -e "$RELAY_ROOT/monprojet/.pending-s9" ]; [ -e "$RELAY_ROOT/monprojet/a.md" ]
}

@test "orphan check: a pointer younger than an hour is kept" {
  echo "a.md" > "$RELAY_ROOT/monprojet/.pending-s9"; echo x > "$RELAY_ROOT/monprojet/a.md"
  run start startup s1
  [ -e "$RELAY_ROOT/monprojet/.pending-s9" ]
}

# --- Title of the replaced session --------------------------------------------------------------

titled() {  # titled <source> <new sid>: SessionStart whose transcript sits next to the old one's
  jq -cn --arg c "$PROJ" --arg s "$1" --arg i "$2" --arg t "$BATS_TEST_TMPDIR/tr/$2.jsonl" \
    '{hook_event_name:"SessionStart", source:$s, session_id:$i, cwd:$c, transcript_path:$t}' | python3 -S "$HOOK"
}

title_setup() {  # title_setup <transcript lines…> of the replaced session s1
  mkdir -p "$BATS_TEST_TMPDIR/tr"
  printf '%s\n' "$@" > "$BATS_TEST_TMPDIR/tr/s1.jsonl"
  echo "## Objectif" > "$RELAY_ROOT/monprojet/a.md"
  echo "a.md" > "$RELAY_ROOT/monprojet/.pending-s1"
  start startup s1
}

@test "title: the last ai-title of the replaced session is kept for the new one" {
  title_setup '{"type":"ai-title","aiTitle":"Ancien"}' '{"type":"user"}' '{"type":"ai-title","aiTitle":"Refonte du filtre"}'
  run titled clear s2
  [[ "$output" == *'## Objectif'* ]]
  [ "$(cat "$RELAY_ROOT/.title-s2")" = "Refonte du filtre" ]
}

@test "title: a custom title (/rename) wins over a later ai-title" {
  title_setup '{"type":"custom-title","customTitle":"Mon objet"}' '{"type":"ai-title","aiTitle":"Autre"}'
  titled clear s2 >/dev/null
  [ "$(cat "$RELAY_ROOT/.title-s2")" = "Mon objet" ]
}

@test "title: relaunch by claude_relay (startup) keeps it too" {
  title_setup '{"type":"ai-title","aiTitle":"Refonte du filtre"}'
  echo "$RELAY_ROOT/monprojet/.pending-s1" > "$RELAY_ROOT/.resume-777"
  RELAY_RESUME=1 RELAY_WRAPPER_PID=777 titled startup s2 >/dev/null
  [ "$(cat "$RELAY_ROOT/.title-s2")" = "Refonte du filtre" ]
}

@test "title: none in the replaced transcript, or no transcript: no title file" {
  title_setup '{"type":"user"}'
  titled clear s2 >/dev/null
  [ ! -e "$RELAY_ROOT/.title-s2" ]
  rm "$BATS_TEST_TMPDIR/tr/s1.jsonl"; echo "a.md" > "$RELAY_ROOT/monprojet/.pending-s2"
  echo "## Objectif" > "$RELAY_ROOT/monprojet/a.md"
  titled clear s3 >/dev/null
  [ ! -e "$RELAY_ROOT/.title-s3" ]
}

@test "title: a compaction keeps its own session, no title file" {
  title_setup '{"type":"ai-title","aiTitle":"Refonte du filtre"}'
  run titled compact s1
  [[ "$output" == *'## Objectif'* ]]; [ ! -e "$RELAY_ROOT/.title-s1" ]
}

@test "purge: a .title older than 7 days goes" {
  echo x > "$RELAY_ROOT/.title-vieux"; touch -t 202001010000 "$RELAY_ROOT/.title-vieux"
  echo x > "$RELAY_ROOT/.title-recent"
  start >/dev/null
  [ ! -e "$RELAY_ROOT/.title-vieux" ]; [ -e "$RELAY_ROOT/.title-recent" ]
}
