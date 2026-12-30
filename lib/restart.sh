# shellcheck shell=bash
# rollout_restart CMD...: runs a `rollout restart`, and again after a second when kubectl refuses it because the same
# deployment was restarted within that second (CLAUDE.md invariant 116). Any other refusal ends at once, with kubectl's words
# on stderr. Sourced by every script that restarts something; not run. (gate: scripts/restarts-are-not-lost.sh)
#
#   rollout_restart k_ "-n agent-stack rollout restart deployment/wardryx" >/dev/null || die "..."
rollout_restart() {
  local said try=1
  { while ! said="$("$@" 2>&1 >&3)"; do
      case "$said" in
        *"restart has already been triggered within the past second"*) ;;
        *) try=5 ;;
      esac
      if [ "$try" -ge 5 ]; then printf '%s\n' "$said" >&2; return 1; fi
      sleep 1
      try=$((try + 1))
    done; } 3>&1
  [ -z "$said" ] || printf '%s\n' "$said" >&2
}
