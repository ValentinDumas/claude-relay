# Relay by relaunch, any terminal (bash, zsh). Load once from ~/.zshrc or ~/.bashrc:
#   source <plugin>/shell/claude-relay.sh   (see README.md)
# claude_relay runs claude as a direct child of this shell (RELAY_WRAPPER_PID = shell pid). When
# scripts/relay-auto.py ends the session for a relay, it writes <relay>/.relaunch-<pid> first: the
# loop then relaunches claude on the resume prompt, and relay-resume.py injects the relay file.
# Contract: tests/test-claude-relay.bats. How-to: README.md.
claude_relay() {
  local flag="${RELAY_ROOT:-$HOME/.claude/relay}/.relaunch-$$" rc
  rm -f "$flag"
  RELAY_WRAPPER_PID=$$ command claude "$@"
  rc=$?
  while [ -e "$flag" ]; do
    rm -f "$flag"
    RELAY_WRAPPER_PID=$$ RELAY_RESUME=1 command claude "Reprends depuis le relay."
    rc=$?
  done
  return $rc
}

# `claude` relays too, unless the shell already wraps it (then call claude_relay from there).
typeset -f claude >/dev/null 2>&1 || claude() { claude_relay "$@"; }
