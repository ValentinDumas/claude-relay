#!/usr/bin/env bats

SNIPPET="$BATS_TEST_DIRNAME/../shell/claude-relay.sh"

setup() {
  export RELAY_ROOT="$BATS_TEST_TMPDIR/relay" LOG="$BATS_TEST_TMPDIR/log"
  mkdir -p "$RELAY_ROOT" "$BATS_TEST_TMPDIR/bin"
  # Fake claude: logs how it was launched; the first run ends "for a relay" (flag + 143).
  cat > "$BATS_TEST_TMPDIR/bin/claude" <<'FAKE'
#!/bin/bash
echo "ppid_is_wrapper=$([ "$PPID" = "$RELAY_WRAPPER_PID" ] && echo yes || echo no) resume=${RELAY_RESUME:-0} args=$*" >> "$LOG"
if [ ! -e "$LOG.once" ]; then touch "$LOG.once" "$RELAY_ROOT/.relaunch-$RELAY_WRAPPER_PID"; exit 143; fi
exit 0
FAKE
  chmod +x "$BATS_TEST_TMPDIR/bin/claude"
  export PATH="$BATS_TEST_TMPDIR/bin:$PATH"
}

for_shell() { "$1" -c "source '$SNIPPET'; claude --model x; echo rc=\$?"; }

@test "bash: relaunched once on the resume prompt, claude child of the shell" {
  run for_shell bash
  [[ "$output" == *rc=0* ]]
  [ "$(sed -n 1p "$LOG")" = "ppid_is_wrapper=yes resume=0 args=--model x" ]
  [ "$(sed -n 2p "$LOG")" = "ppid_is_wrapper=yes resume=1 args=Reprends depuis le relay." ]
  [ "$(wc -l < "$LOG")" -eq 2 ]
  ! ls "$RELAY_ROOT"/.relaunch-* 2>/dev/null
}

@test "zsh: same contract" {
  command -v zsh || skip "zsh absent"
  run for_shell zsh
  [[ "$output" == *rc=0* ]]
  [ "$(sed -n 2p "$LOG")" = "ppid_is_wrapper=yes resume=1 args=Reprends depuis le relay." ]
}

@test "no relay: a single run, its exit code kept" {
  touch "$LOG.once"
  run bash -c "source '$SNIPPET'; claude; echo rc=\$?"
  [[ "$output" == *rc=0* ]]; [ "$(wc -l < "$LOG")" -eq 1 ]
}

@test "an existing claude function is kept" {
  run bash -c "claude() { echo mine; }; source '$SNIPPET'; claude"
  [ "$output" = mine ]
}
