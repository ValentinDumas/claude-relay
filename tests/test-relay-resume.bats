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
  [ "$status" -eq 0 ]; [[ "$output" == *'## Objectif'* ]]; [[ "$output" == *'2026-10-27-1600-x.md'* ]]
  [ ! -e "$RELAY_ROOT/monprojet/.pending" ]
  [ -e "$RELAY_ROOT/monprojet/2026-10-27-1600-x.md" ]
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
