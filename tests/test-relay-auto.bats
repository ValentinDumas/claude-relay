#!/usr/bin/env bats

HOOK="$BATS_TEST_DIRNAME/../scripts/relay-auto.py"

setup() {
  export RELAY_ROOT="$BATS_TEST_TMPDIR/relay" RELAY_SOFT_TOKENS=800 RELAY_AUTO_TOKENS=1000
  export RELAY_GATE_TOKENS=1500 RELAY_AUTO_IDLE=0.2 RELAY_AUTO_QUIET_LIMIT=3
  export RELAY_AUTO_DRYRUN="$BATS_TEST_TMPDIR/typed" ITERM_SESSION_ID="w0t0p0:SESS-1"
  unset RELAY_WRAPPER_PID TMUX_PANE CLAUDE_PROJECT_DIR CLAUDE_PLUGIN_ROOT
  export RELAY_INSTALLED_PLUGINS="$BATS_TEST_TMPDIR/installed_plugins.json"
  PROJ="$BATS_TEST_TMPDIR/monprojet"; T="$BATS_TEST_TMPDIR/t.jsonl"
  mkdir -p "$PROJ" "$RELAY_ROOT/monprojet"
}

# Last assistant message of the transcript: its context size and why it stopped.
usage() { echo "{\"type\":\"assistant\",\"message\":{\"stop_reason\":\"${2:-end_turn}\",\"usage\":{\"input_tokens\":$1}}}" > "$T"; }
event() { jq -cn --arg e "$1" --arg c "$PROJ" --arg t "$T" '{hook_event_name:$e, session_id:"s1", cwd:$c, transcript_path:$t}'; }
stop() { event Stop | python3 -S "$HOOK"; }
post() { event PostToolUse | python3 -S "$HOOK"; }
post_with() { event PostToolUse | jq -c "$@" | python3 -S "$HOOK"; }
pre() { event PreToolUse | jq -c --arg n "$1" --argjson i "$2" '. + {tool_name:$n, tool_input:$i}' | python3 -S "$HOOK"; }
typed() { for _ in $(seq 50); do [ "$(wc -l < "$RELAY_AUTO_DRYRUN" 2>/dev/null || echo 0)" -ge "$1" ] && break; sleep 0.1; done; }

# --- Stop -------------------------------------------------------------------------------------

@test "below the threshold: nothing" {
  usage 500
  run stop
  [ "$status" -eq 0 ]; [ -z "$output" ]; [ ! -e "$RELAY_ROOT/monprojet/.auto-s1" ]
}

@test "past the threshold: stop blocked, handoff asked, marker set" {
  usage 2000
  run stop
  [ "$status" -eq 0 ]; [[ "$output" == *'"decision": "block"'* ]]; [[ "$output" == *handoff* ]]
  [ -e "$RELAY_ROOT/monprojet/.auto-s1" ]
}

@test "handoff armed: /clear then resume typed into the iTerm session" {
  usage 2000
  stop
  echo "x.md" > "$RELAY_ROOT/monprojet/.pending-s1"
  run stop
  [ "$status" -eq 0 ]; [ -z "$output" ]; [ ! -e "$RELAY_ROOT/monprojet/.auto-s1" ]
  typed 2
  [ "$(sed -n 1p "$RELAY_AUTO_DRYRUN")" = "SESS-1 /clear" ]
  [ "$(sed -n 2p "$RELAY_AUTO_DRYRUN")" = "SESS-1 Reprends depuis le relay." ]
}

@test "handoff not written: no second block, nothing typed" {
  usage 2000
  stop
  run stop
  [ "$status" -eq 0 ]; [ -z "$output" ]; [ ! -e "$RELAY_AUTO_DRYRUN" ]
}

@test "outside iTerm, tmux and the wrapper: nothing" {
  unset ITERM_SESSION_ID
  usage 2000
  run stop
  [ "$status" -eq 0 ]; [ -z "$output" ]; [ ! -e "$RELAY_ROOT/monprojet/.auto-s1" ]
  run post
  [ -z "$output" ]
  run pre Bash '{"command":"ls"}'
  [ -z "$output" ]
}

@test "turn resumed after the Stop (stop-gate): nothing typed, marker restored" {
  usage 2000
  stop
  echo "x.md" > "$RELAY_ROOT/monprojet/.pending-s1"
  usage 2000 tool_use
  stop
  sleep 3.5
  [ ! -e "$RELAY_AUTO_DRYRUN" ]; [ -e "$RELAY_ROOT/monprojet/.auto-s1" ]
}

@test "under tmux: /clear then resume typed into this pane, before iTerm" {
  export TMUX_PANE=%7
  usage 2000
  stop
  echo "x.md" > "$RELAY_ROOT/monprojet/.pending-s1"
  stop
  typed 2
  [ "$(sed -n 1p "$RELAY_AUTO_DRYRUN")" = "%7 /clear" ]
  [ "$(sed -n 2p "$RELAY_AUTO_DRYRUN")" = "%7 Reprends depuis le relay." ]
}

@test "under tmux: the input line is cleared before each typed line (user typing)" {
  export TMUX_PANE=%7 LOG="$BATS_TEST_TMPDIR/keys"; unset RELAY_AUTO_DRYRUN
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  printf '#!/bin/sh\necho "$*" >> "$LOG"\n' > "$BATS_TEST_TMPDIR/bin/tmux"; chmod +x "$BATS_TEST_TMPDIR/bin/tmux"
  export PATH="$BATS_TEST_TMPDIR/bin:$PATH"
  usage 2000
  stop
  echo "x.md" > "$RELAY_ROOT/monprojet/.pending-s1"
  stop
  for _ in $(seq 50); do [ "$(wc -l < "$LOG" 2>/dev/null || echo 0)" -ge 6 ] && break; sleep 0.1; done
  [ "$(sed -n 1p "$LOG")" = "send-keys -t %7 C-u" ]
  [ "$(sed -n 2p "$LOG")" = "send-keys -t %7 -l /clear" ]
  [ "$(sed -n 4p "$LOG")" = "send-keys -t %7 C-u" ]
  [ "$(sed -n 5p "$LOG")" = "send-keys -t %7 -l Reprends depuis le relay." ]
}

@test "under iTerm: the input line is cleared (ctrl-U) before the typed text" {
  export LOG="$BATS_TEST_TMPDIR/script"; unset RELAY_AUTO_DRYRUN
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  printf '#!/bin/sh\ncat >> "$LOG"\n' > "$BATS_TEST_TMPDIR/bin/osascript"; chmod +x "$BATS_TEST_TMPDIR/bin/osascript"
  export PATH="$BATS_TEST_TMPDIR/bin:$PATH"
  usage 2000
  stop
  echo "x.md" > "$RELAY_ROOT/monprojet/.pending-s1"
  stop
  for _ in $(seq 50); do [ -s "$LOG" ] && break; sleep 0.1; done
  grep -q 'write text (character id 21) without newline' "$LOG"
}

# --- PostToolUse: relay asked in the middle of a turn ------------------------------------------

@test "post-tool, soft threshold: finish the step, then handoff, once" {
  usage 900 tool_use
  run post
  [[ "$output" == *additionalContext* ]]; [[ "$output" == *handoff* ]]
  [[ "$output" != *'"decision"'* ]]
  run post
  [ -z "$output" ]
}

@test "every notice names the relay folder: the skill writes where the Stop looks" {
  usage 900 tool_use
  run post
  [[ "$output" == *"$RELAY_ROOT/monprojet"* ]]
  usage 1100 tool_use
  run post
  [[ "$output" == *"$RELAY_ROOT/monprojet"* ]]
  usage 1600 tool_use
  run pre Bash '{"command":"mvn verify"}'
  [[ "$output" == *"$RELAY_ROOT/monprojet"* ]]
}

@test "post-tool, hard threshold: handoff now, once, even after the soft notice" {
  usage 900 tool_use
  post
  usage 1100 tool_use
  run post
  [[ "$output" == *'"decision": "block"'* ]]; [[ "$output" == *handoff* ]]
  run post
  [ -z "$output" ]
}

@test "soft notice then handoff written: the Stop relays without blocking" {
  usage 900 tool_use
  post
  echo "x.md" > "$RELAY_ROOT/monprojet/.pending-s1"
  usage 900
  run stop
  [ -z "$output" ]
  typed 2
  [ "$(sed -n 1p "$RELAY_AUTO_DRYRUN")" = "SESS-1 /clear" ]
}

@test "turn relaunched by a hook after end_turn, model still silent: nothing typed, marker kept" {
  usage 2000
  stop
  echo "x.md" > "$RELAY_ROOT/monprojet/.pending-s1"
  echo '{"type":"user","message":{"role":"user","content":"Stop hook feedback: tests red"}}' >> "$T"
  stop
  sleep 3.5
  [ ! -e "$RELAY_AUTO_DRYRUN" ]; [ -e "$RELAY_ROOT/monprojet/.auto-s1" ]
}

@test "cwd moved into a sub-repo, then back: one marker, keyed on the launch folder, relays" {
  export CLAUDE_PROJECT_DIR="$PROJ"
  git init -q "$PROJ/sous-depot"
  usage 900 tool_use
  post_with ". + {cwd:\"$PROJ/sous-depot\"}"
  echo "x.md" > "$RELAY_ROOT/monprojet/.pending-s1"
  post
  usage 900
  run stop
  [ -z "$output" ]
  typed 2
  [ "$(sed -n 1p "$RELAY_AUTO_DRYRUN")" = "SESS-1 /clear" ]
  [ ! -e "$RELAY_ROOT/sous-depot/.auto-s1" ]
}

@test "pointer older than this session's notice (manual handoff, other session): no exit" {
  echo "old.md" > "$RELAY_ROOT/monprojet/.pending-s1"
  touch -t 202601010000 "$RELAY_ROOT/monprojet/.pending-s1"
  usage 900 tool_use
  post
  usage 900
  run stop
  [ -z "$output" ]
  sleep 1
  [ ! -e "$RELAY_AUTO_DRYRUN" ]
}

@test "pointer of another session of the same project: no exit, the notice names this session's" {
  usage 2000
  run stop
  [[ "$output" == *"$RELAY_ROOT/monprojet/.pending-s1"* ]]
  echo "x.md" > "$RELAY_ROOT/monprojet/.pending-s2"
  run stop
  [ -z "$output" ]
  sleep 1
  [ ! -e "$RELAY_AUTO_DRYRUN" ]; [ -e "$RELAY_ROOT/monprojet/.auto-s1" ]
}

@test "notice, turn goes on, retry: the pointer written after the notice still relays" {
  usage 2000
  stop
  echo "x.md" > "$RELAY_ROOT/monprojet/.pending-s1"
  usage 2000 tool_use
  stop
  sleep 3.5
  usage 2000
  stop
  typed 2
  [ "$(sed -n 1p "$RELAY_AUTO_DRYRUN")" = "SESS-1 /clear" ]
}

@test "post-tool, hard threshold crossed by a handoff call: no block" {
  usage 1100 tool_use
  run post_with '. + {tool_name:"Skill", tool_input:{skill:"handoff"}}'
  [[ "$output" != *'"decision"'* ]]
}

@test "post-tool, hard threshold crossed by the Bash write of .pending: no block" {
  usage 1100 tool_use
  P="$RELAY_ROOT/monprojet/.pending-s1"
  run post_with --arg c "printf '%s\\n' x.md > $P && cat $P" '. + {tool_name:"Bash", tool_input:{command:$c}}'
  [[ "$output" != *'"decision"'* ]]
}

@test "post-tool, Bash writing outside the relay folder is not a handoff call" {
  usage 1100 tool_use
  run post_with --arg c "printf '%s\\n' x > /tmp/elsewhere" '. + {tool_name:"Bash", tool_input:{command:$c}}'
  [[ "$output" == *'"decision"'* ]]
}

@test "under tmux, a claude nested in the session (its Bash tool) types nothing" {
  export TMUX_PANE=%7
  ln -s /bin/bash "$BATS_TEST_TMPDIR/claude"
  printf '%s\n' "$(declare -f event)" "PROJ='$PROJ' T='$T'" "event Stop | python3 -S '$HOOK'" > "$BATS_TEST_TMPDIR/hook.sh"
  usage 2000
  nested() { "$BATS_TEST_TMPDIR/claude" -c "bash -c \"'$BATS_TEST_TMPDIR/claude' '$BATS_TEST_TMPDIR/hook.sh'; true\"; true"; }
  run nested
  [ -z "$output" ]
  echo "x.md" > "$RELAY_ROOT/monprojet/.pending-s1"
  nested
  sleep 1
  [ ! -e "$RELAY_AUTO_DRYRUN" ]
}

@test "post-tool from a subagent: ignored" {
  usage 2000 tool_use
  run post_with '. + {agent_id:"a1"}'
  [ -z "$output" ]
}

# --- PreToolUse: only the handoff passes past the gate -----------------------------------------

@test "gate: below it, every tool passes" {
  usage 1400 tool_use
  run pre Bash '{"command":"mvn verify"}'
  [ -z "$output" ]
}

@test "gate: past it, work is denied, the handoff passes" {
  usage 1600 tool_use
  run pre Bash '{"command":"mvn verify"}'
  [[ "$output" == *'"permissionDecision": "deny"'* ]]; [[ "$output" == *handoff* ]]
  run pre Read '{"file_path":"/tmp/src/Main.java"}'
  [[ "$output" == *deny* ]]
  run pre Write "{\"file_path\":\"$BATS_TEST_TMPDIR/elsewhere.md\"}"
  [[ "$output" == *deny* ]]
  run pre Bash '{"command":"git rev-parse --show-toplevel && rm -rf x"}'
  [[ "$output" == *deny* ]]
  run pre Skill '{"skill":"handoff"}'
  [ -z "$output" ]
  run pre Read '{"file_path":"/Users/x/.claude/plugins/cache/claude-relay/relay/1.0.0/skills/handoff/references/claude-code.md"}'
  [ -z "$output" ]
  run pre Write "{\"file_path\":\"$RELAY_ROOT/monprojet/2026-12-14-1500-x.md\"}"
  [ -z "$output" ]
  run pre Bash '{"command":"git rev-parse --show-toplevel"}'
  [ -z "$output" ]
  # the form prescribed by skills/handoff/SKILL.md
  run pre Bash '{"command":"git -C /Users/x/projet rev-parse --show-toplevel"}'
  [ -z "$output" ]
  run pre Bash '{"command":"git -C \"/Users/x/mon projet\" rev-parse --show-toplevel"}'
  [ -z "$output" ]
  run pre Bash '{"command":"git -C /tmp push"}'
  [[ "$output" == *deny* ]]
  run pre Bash '{"command":"git -C /tmp commit -m rev-parse"}'
  [[ "$output" == *deny* ]]
}

# --- Wrapper: the session exits, the shell function relaunches it ------------------------------

# Process chain: wrapper shell (pid exported) > shell standing for claude > hook.
# The scripts live in files: nested quoting through `bash -c` is unreadable.
wrapper_script() {
  local depth=$1 f="$BATS_TEST_TMPDIR/hook.sh" inner="$BATS_TEST_TMPDIR/claude.sh"
  printf '%s\n' "$(declare -f event)" "PROJ='$PROJ' T='$T'" "event Stop | python3 -S '$HOOK'" > "$f"
  if [ "$depth" = nested ]; then  # claude > shell of its Bash tool > nested claude > hook
    printf '#!/bin/bash\nbash -c "bash %s; true"; true\n' "$f" > "$inner"
  else                            # claude > hook
    cp "$f" "$inner"
  fi
  bash -c "export RELAY_WRAPPER_PID=\$\$; bash '$inner'; true"
}

@test "wrapper: handoff armed, relaunch flag written, claude sent SIGTERM" {
  unset ITERM_SESSION_ID
  usage 2000
  wrapper_script direct
  echo "x.md" > "$RELAY_ROOT/monprojet/.pending-s1"
  run wrapper_script direct
  [ -z "$output" ]
  typed 1
  [[ "$(cat "$RELAY_AUTO_DRYRUN")" == KILL* ]]
  ls "$RELAY_ROOT"/.relaunch-* >/dev/null
  [ "$(cat "$RELAY_ROOT"/.resume-*)" = "$RELAY_ROOT/monprojet/.pending-s1" ]
}

@test "wrapper: a claude nested inside the session never kills the outer one" {
  unset ITERM_SESSION_ID
  usage 2000
  wrapper_script nested
  echo "x.md" > "$RELAY_ROOT/monprojet/.pending-s1"
  wrapper_script nested
  sleep 1
  [ ! -e "$RELAY_AUTO_DRYRUN" ]
  ! ls "$RELAY_ROOT"/.relaunch-* 2>/dev/null
}

# --- Plugin updated during the session ----------------------------------------------------------

@test "hook from an older cached copy than the installed one: silent, no marker" {
  CACHE="$BATS_TEST_TMPDIR/cache/claude-relay/relay"; mkdir -p "$CACHE/1.1.2" "$CACHE/1.1.3"
  jq -n --arg p "$CACHE/1.1.3" '{plugins:{"relay@claude-relay":[{installPath:$p}]}}' > "$RELAY_INSTALLED_PLUGINS"
  usage 1200
  CLAUDE_PLUGIN_ROOT="$CACHE/1.1.2" run stop
  [ "$status" -eq 0 ]; [ -z "$output" ]
  [ -z "$(ls -A "$RELAY_ROOT/monprojet")" ]
  CLAUDE_PLUGIN_ROOT="$CACHE/1.1.3" run stop
  [[ "$output" == *'"decision": "block"'* ]]
}

@test "hook from a copy outside the plugin cache (--plugin-dir): not stale" {
  jq -n --arg p "$BATS_TEST_TMPDIR/cache/claude-relay/relay/1.1.3" '{plugins:{"relay@claude-relay":[{installPath:$p}]}}' > "$RELAY_INSTALLED_PLUGINS"
  usage 1200
  CLAUDE_PLUGIN_ROOT="$BATS_TEST_DIRNAME/.." run stop
  [[ "$output" == *'"decision": "block"'* ]]
}
