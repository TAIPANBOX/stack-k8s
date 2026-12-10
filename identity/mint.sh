#!/usr/bin/env bash
# Mint the gateway's client keys on a cluster that was applied by hand.
#
#   KUBECONFIG=./kubeconfig.yaml [AGENT_KEYS=a,b] ./identity/mint.sh [--agent-key-dir D]
#
# The three deploy scripts do this themselves after `kubectl apply -k`
# (lib/identity-mint.sh, CLAUDE.md invariant 50). This is the same step for a
# cluster brought up the other way, `install.sh` then `kubectl apply -k manifests/`:
# the gateway reads its client keys from a Secret that reference does not mark
# optional, so it does not start until the keys exist. Given no files, this mints a
# key for the console's copilot, the drills, the broker and CostCrew, and one key per
# agent AGENT_KEYS names, each bound to its own agent id (CLAUDE.md invariant 102),
# writes each agent's key to D/<name> (./agent-keys by default, 0600) and prints the
# paths, never a key. KEY_RPS, KEY_BURST, KEY_CONCURRENCY and UNIT_BUDGETS are read as a
# deploy reads them. A cluster that already holds keys keeps them: the operator's from
# identity/up.sh are left alone, and minted ones are never rewritten.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
ROOT="$(cd "$HERE/.." && pwd)"
say()  { printf '\n\033[1m== %s\033[0m\n' "$*"; }
note() { printf '   %s\n' "$*"; }
die()  { printf '\n!! %s\n' "$*" >&2; exit 1; }

KEYDIR="$ROOT/agent-keys"
while [ $# -gt 0 ]; do
  case "$1" in
    --agent-key-dir) [ -n "${2:-}" ] || die "--agent-key-dir needs a path"; KEYDIR="$2"; shift 2 ;;
    -h|--help)        awk 'NR > 1 && /^set -euo pipefail/ { exit } NR > 1' "$0" | sed -E 's/^# ?//'; exit 0 ;;
    *)                die "unknown flag: $1" ;;
  esac
done

. "$ROOT/lib/gen.sh" || die "no lib/gen.sh in $ROOT"
. "$ROOT/lib/identity-mint.sh" || die "no lib/identity-mint.sh in $ROOT"
command -v kubectl >/dev/null || die "kubectl not found"
kubectl version -o json >/dev/null 2>&1 || die "no cluster: set KUBECONFIG"
# One string, read by a shell, as the deploy scripts' runner over ssh reads it.
k_() { eval "kubectl $*"; }

identity_settings_check
say "the gateway's client keys"
identity_mint_settle "$KEYDIR"
identity_mint_note "$KEYDIR"
