#!/usr/bin/env bats

HOOK="$BATS_TEST_DIRNAME/../scripts/relay-on-compact.py"

setup() {
  export RELAY_ROOT="$BATS_TEST_TMPDIR/relay"
  unset CLAUDE_PROJECT_DIR
  PROJ="$BATS_TEST_TMPDIR/monprojet"
  mkdir -p "$PROJ"
}

relays() { ls "$RELAY_ROOT/monprojet"/*-compaction.md 2>/dev/null; }

@test "summary in the event: written as a relay file" {
  run bash -c "jq -cn --arg c '$PROJ' '{hook_event_name:\"PostCompact\", trigger:\"auto\", cwd:\$c, compact_summary:\"## Objectif\nfinir\"}' | python3 -S '$HOOK'"
  [ "$status" -eq 0 ]
  [ "$(relays | wc -l | tr -d ' ')" -eq 1 ]
  grep -q '## Objectif' "$(relays)"
}

@test "no summary in the event: taken from the transcript" {
  T="$BATS_TEST_TMPDIR/t.jsonl"
  echo '{"type":"user","message":{"content":"vieux"}}' > "$T"
  echo '{"type":"user","isCompactSummary":true,"message":{"content":[{"type":"text","text":"## Reste\nétape 2"}]}}' >> "$T"
  run bash -c "jq -cn --arg c '$PROJ' --arg t '$T' '{hook_event_name:\"PostCompact\", trigger:\"auto\", cwd:\$c, transcript_path:\$t}' | python3 -S '$HOOK'"
  [ "$status" -eq 0 ]
  grep -q 'étape 2' "$(relays)"
}

@test "no summary anywhere: nothing written" {
  run bash -c "jq -cn --arg c '$PROJ' '{hook_event_name:\"PostCompact\", trigger:\"auto\", cwd:\$c}' | python3 -S '$HOOK'"
  [ "$status" -eq 0 ]; [ -z "$(relays)" ]
}

@test "subagent compaction: nothing written, by agent_id or by transcript path" {
  run bash -c "jq -cn --arg c '$PROJ' '{hook_event_name:\"PostCompact\", trigger:\"auto\", cwd:\$c, agent_id:\"a1\", compact_summary:\"## Objectif\"}' | python3 -S '$HOOK'"
  [ "$status" -eq 0 ]; [ -z "$(relays)" ]
  run bash -c "jq -cn --arg c '$PROJ' '{hook_event_name:\"PostCompact\", trigger:\"auto\", cwd:\$c, transcript_path:\"/x/s1/subagents/agent-a1.jsonl\", compact_summary:\"## Objectif\"}' | python3 -S '$HOOK'"
  [ "$status" -eq 0 ]; [ -z "$(relays)" ]
}
