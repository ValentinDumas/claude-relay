#!/usr/bin/env bats

HOOK="$BATS_TEST_DIRNAME/../scripts/relay-resume.py"

setup() {
  export RELAY_ROOT="$BATS_TEST_TMPDIR/relay"
  unset RELAY_RESUME CLAUDE_PROJECT_DIR
  PROJ="$BATS_TEST_TMPDIR/monprojet"
  mkdir -p "$PROJ" "$RELAY_ROOT/monprojet"
}

start() { jq -cn --arg c "$PROJ" --arg s "${1:-clear}" '{hook_event_name:"SessionStart", source:$s, cwd:$c}' | python3 -S "$HOOK"; }

@test "pending relay: injected, pointer consumed" {
  echo "## Objectif" > "$RELAY_ROOT/monprojet/2026-10-27-1600-x.md"
  echo "2026-10-27-1600-x.md" > "$RELAY_ROOT/monprojet/.pending"
  run start
  [ "$status" -eq 0 ]; [[ "$output" == *'## Objectif'* ]]
  [[ "$output" == *'.consumed/2026-10-27-1600-x.md'* ]]
  [ ! -e "$RELAY_ROOT/monprojet/.pending" ]
  [ ! -e "$RELAY_ROOT/monprojet/2026-10-27-1600-x.md" ]
  [ -e "$RELAY_ROOT/monprojet/.consumed/2026-10-27-1600-x.md" ]
}

@test "archived relay: dated at archiving, so the purge delay runs from the resume" {
  echo "## Objectif" > "$RELAY_ROOT/monprojet/a.md"
  touch -t 202001010000 "$RELAY_ROOT/monprojet/a.md"
  echo "a.md" > "$RELAY_ROOT/monprojet/.pending"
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
  echo "a.md" > "$RELAY_ROOT/monprojet/.pending"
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
  echo "absent.md" > "$RELAY_ROOT/garde/.pending"
  run start
  [ ! -e "$RELAY_ROOT/vide" ]; [ -e "$RELAY_ROOT/garde/.pending" ]
}

@test "second /clear: nothing injected" {
  echo "## Objectif" > "$RELAY_ROOT/monprojet/a.md"
  echo "a.md" > "$RELAY_ROOT/monprojet/.pending"
  start
  run start
  [ "$status" -eq 0 ]; [ -z "$output" ]
}

@test "no pending: nothing injected" {
  run start
  [ "$status" -eq 0 ]; [ -z "$output" ]
}

@test "pointer to missing file: silent, pointer removed" {
  echo "absent.md" > "$RELAY_ROOT/monprojet/.pending"
  run start
  [ "$status" -eq 0 ]; [ -z "$output" ]; [ ! -e "$RELAY_ROOT/monprojet/.pending" ]
}

@test "startup opened by hand: a pending relay is left alone" {
  echo "## Objectif" > "$RELAY_ROOT/monprojet/a.md"
  echo "a.md" > "$RELAY_ROOT/monprojet/.pending"
  run start startup
  [ "$status" -eq 0 ]; [ -z "$output" ]; [ -e "$RELAY_ROOT/monprojet/.pending" ]
}

@test "startup relaunched by claude_relay (RELAY_RESUME=1): relay injected" {
  echo "## Objectif" > "$RELAY_ROOT/monprojet/a.md"
  echo "a.md" > "$RELAY_ROOT/monprojet/.pending"
  RELAY_RESUME=1 run start startup
  [ "$status" -eq 0 ]; [[ "$output" == *'## Objectif'* ]]; [ ! -e "$RELAY_ROOT/monprojet/.pending" ]
}

@test "cwd moved into a sub-repo: the pointer of the launch folder is still found" {
  export CLAUDE_PROJECT_DIR="$PROJ"
  git init -q "$PROJ/sous-depot"
  echo "## Objectif" > "$RELAY_ROOT/monprojet/a.md"
  echo "a.md" > "$RELAY_ROOT/monprojet/.pending"
  run bash -c "jq -cn --arg c '$PROJ/sous-depot' '{hook_event_name:\"SessionStart\", source:\"clear\", cwd:\$c}' | python3 -S '$HOOK'"
  [ "$status" -eq 0 ]; [[ "$output" == *'## Objectif'* ]]
}

@test "worktree session, manual handoff: the pointer under the cwd's repo is found" {
  export CLAUDE_PROJECT_DIR="$PROJ"
  git init -q "$BATS_TEST_TMPDIR/arbre"
  mkdir -p "$RELAY_ROOT/arbre"
  echo "## Objectif" > "$RELAY_ROOT/arbre/a.md"
  echo "a.md" > "$RELAY_ROOT/arbre/.pending"
  run bash -c "jq -cn --arg c '$BATS_TEST_TMPDIR/arbre' '{hook_event_name:\"SessionStart\", source:\"clear\", cwd:\$c}' | python3 -S '$HOOK'"
  [ "$status" -eq 0 ]; [[ "$output" == *'## Objectif'* ]]; [ ! -e "$RELAY_ROOT/arbre/.pending" ]
}
