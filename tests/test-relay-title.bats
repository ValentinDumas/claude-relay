#!/usr/bin/env bats

HOOK="$BATS_TEST_DIRNAME/../scripts/relay-title.py"

setup() {
  export RELAY_ROOT="$BATS_TEST_TMPDIR/relay"
  unset CLAUDE_PLUGIN_ROOT
  export RELAY_INSTALLED_PLUGINS="$BATS_TEST_TMPDIR/installed_plugins.json"
  mkdir -p "$RELAY_ROOT"
}

prompt() { jq -cn --arg i "${1:-s2}" '{hook_event_name:"UserPromptSubmit", session_id:$i, prompt:"Reprends depuis le relay."}' | python3 -S "$HOOK"; }

@test "title handed over by the resume: set as session title, file consumed" {
  printf 'Refonte du filtre « contrats »' > "$RELAY_ROOT/.title-s2"
  run prompt
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | jq -r .hookSpecificOutput.hookEventName)" = "UserPromptSubmit" ]
  [ "$(echo "$output" | jq -r .hookSpecificOutput.sessionTitle)" = "Refonte du filtre « contrats »" ]
  [ ! -e "$RELAY_ROOT/.title-s2" ]
  run prompt
  [ "$status" -eq 0 ]; [ -z "$output" ]
}

@test "no title file: nothing" {
  run prompt
  [ "$status" -eq 0 ]; [ -z "$output" ]
}

@test "title of another session: left alone" {
  echo "Autre" > "$RELAY_ROOT/.title-s9"
  run prompt s2
  [ "$status" -eq 0 ]; [ -z "$output" ]; [ -e "$RELAY_ROOT/.title-s9" ]
}

@test "hook from an older cached copy than the installed one: title left for the current one" {
  CACHE="$BATS_TEST_TMPDIR/cache/claude-relay/relay"; mkdir -p "$CACHE/1.1.4" "$CACHE/1.2.0"
  jq -n --arg p "$CACHE/1.2.0" '{plugins:{"relay@claude-relay":[{installPath:$p}]}}' > "$RELAY_INSTALLED_PLUGINS"
  echo "Refonte" > "$RELAY_ROOT/.title-s2"
  CLAUDE_PLUGIN_ROOT="$CACHE/1.1.4" run prompt
  [ "$status" -eq 0 ]; [ -z "$output" ]; [ -e "$RELAY_ROOT/.title-s2" ]
}
