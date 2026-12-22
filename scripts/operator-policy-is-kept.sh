#!/usr/bin/env bash
# Enforces invariant 106 of CLAUDE.md: a deploy leaves an operator's own policy file in the cluster,
# and replaces only a file this repository shipped.
#
# WHAT IS CHECKED
#
# A. The wiring, in every script outside scripts/ that applies manifests/ through a launcher's k_: it
#    sources lib/policy-kept.sh, asks before tool_hold_guard (whose question is about the file kept
#    here), and ships the tree with policy_tree_tar and no other tar of manifests/.
# B. The list: the starter this tree ships is on it, so the next release still knows it as its own.
# C. The answers, on a stub kubectl: no ConfigMap, each kind of file, a cluster that does not answer.
#    When the file is kept, the tree shipped is this tree without that one document, byte for byte.
#
# WHAT THIS DOES NOT SHOW
#
# A real API server. That `kubectl apply -k` leaves alone an object it is not given is kubectl's own
# contract (no --prune here); `kubectl apply -k manifests/` by hand puts the starter back.
#
# No library, no starter or no launcher is reported as measuring nothing.
# (teeth cases: scripts/gates-have-teeth.sh, "operator-policy-is-kept: ...";
#  scenarios: features/an-operators-policy-survives-a-deploy.feature)
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"
status=0
fail() {
  printf 'FAIL: %s\n' "$*"
  status=1
}
nothing() {
  printf 'FAIL: %s, so this measured NOTHING.\n' "$*"
  exit 1
}
LIB=lib/policy-kept.sh
if [ ! -f "$LIB" ] || ! grep -q '^policy_kept_guard() {' "$LIB" || ! grep -q '^policy_tree_tar() {' "$LIB"; then
  nothing "$LIB does not define policy_kept_guard and policy_tree_tar"
fi

# ---- A. the wiring
# In two pieces, because deploy-flags-agree.sh takes any script that spells this out for a launcher.
APPLY='^k_ "apply'" -k .*/manifests\""
line() { grep -nE -m1 "$2" "$1" | cut -d: -f1 || true; }
launchers="$(git ls-files '*.sh' | grep -v '^scripts/' | xargs grep -lE "$APPLY" || true)"
[ -n "$launchers" ] || nothing "no launcher applies manifests/"
for f in $launchers; do
  src="$(line "$f" '^\. "\$ROOT/lib/policy-kept\.sh"')"
  ask="$(line "$f" '^policy_kept_guard( |$)')"
  hold="$(line "$f" '^tool_hold_guard( |$)')"
  ship="$(line "$f" '^policy_tree_tar \| ')"
  apply="$(line "$f" "$APPLY")"
  if [ -z "$src" ] || [ -z "$ask" ] || [ -z "$hold" ] || [ -z "$ship" ]; then
    fail "A: $f does not source, ask, and ship the tree through $LIB"
    continue
  fi
  if ! { [ "$src" -lt "$ask" ] && [ "$ask" -lt "$hold" ] && [ "$hold" -lt "$ship" ] && [ "$ship" -lt "$apply" ]; }; then
    fail "A: $f does not ask before the tool hold and ship before the apply (source $src, ask $ask, hold $hold, ship $ship, apply $apply)"
  fi
  if grep -qE '^tar .*manifests policy' "$f"; then
    fail "A: $f also ships manifests/ whole, so the starter goes over the operator's file"
  fi
done

# ---- B and C. the library, with a stub for the cluster
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
cat >"$scratch/run.sh" <<'SH'
set -euo pipefail
die() { printf 'die: %s\n' "$*" >&2; exit 1; }
note() { printf 'note: %s\n' "$*"; }
k_() {
  case "$*" in *"get configmap wardryx-policy "*) ;; *) return 0 ;; esac
  [ "$LIVE" != unreachable ] || return 1
  [ "$LIVE" = absent ] || cat "$LIVE"
}
. "$ROOT/lib/policy-kept.sh"
. "$ROOT/lib/tool-hold.sh"
SH
lib() { # LIVE SCRIPT
  ROOT="$ROOT" LIVE="$1" OUT="$scratch/out" bash -c ". '$scratch/run.sh'; $2" 2>&1 || printf 'stopped\n'
}
lib absent policy_starter >"$scratch/starter"
grep -q '^- name: slo-burn-hold$' "$scratch/starter" || nothing "manifests/00-base.yaml ships no starter policy this could read"
sum="$(lib absent 'policy_starter | policy_sha256')"
grep -qx "$sum" <(sed -n '/^POLICY_STARTERS="/,/^"/p' "$LIB") \
  || fail "B: the starter this tree ships ($sum) is not in POLICY_STARTERS, so the next release would take it for the operator's and never update it"

ship='policy_kept_guard; mkdir -p "$OUT"; policy_tree_tar | tar -xz -C "$OUT"; echo shipped'
shipped() { # LIVE: what a run over that cluster would apply, in $scratch/out
  rm -rf "$scratch/out"
  lib "$1" "$ship"
}
# The same content with no trailing newline, as jsonpath prints it.
printf '%s' "$(cat "$scratch/starter")" >"$scratch/ours"
for live in absent "$scratch/ours"; do
  out="$(shipped "$live")"
  grep -qx shipped <<<"$out" || fail "C: a cluster with $(basename "$live") stopped the run: $out"
  grep -q 'of your own' <<<"$out" && fail "C: a file this repository shipped is called the operator's ($(basename "$live"))"
  diff -r manifests "$scratch/out/manifests" >/dev/null || fail "C: with nothing to keep, the tree shipped is not this tree"
done

sed 's|target: "agent://\*"|target: "agent://acme.example/support/*"|' "$scratch/starter" | grep -v '^- name: mockryx-allow-list' >"$scratch/edited"
cmp -s "$scratch/starter" "$scratch/edited" && nothing "the edit the operator makes in this test changed no line"
out="$(shipped "$scratch/edited")"
grep -qx shipped <<<"$out" || fail "C: a cluster with an edited policy stopped the run: $out"
grep -q 'of your own' <<<"$out" || fail "C: an edited file is kept with no word"
grep -q 'no rule named mockryx-allow-list,' <<<"$out" || fail "C: the run does not say which rule of the starter the operator's file lacks"
python3 - "$scratch/out/manifests" <<'PY' || status=1
import os, sys
def docs(path):
    return ("\n" + open(path).read()).split("\n---\n")
before, after = docs("manifests/00-base.yaml"), docs(sys.argv[1] + "/00-base.yaml") if os.path.exists(sys.argv[1] + "/00-base.yaml") else []
mine = [d for d in before if "\n  name: wardryx-policy\n" in d]
if len(mine) != 1:
    print("FAIL: manifests/00-base.yaml does not hold one ConfigMap wardryx-policy, so this measured NOTHING."); sys.exit(1)
if any("\n  name: wardryx-policy\n" in d for d in after):
    print("FAIL: C: the starter is still in the tree applied over an operator's file"); sys.exit(1)
if [d.strip() for d in before if d is not mine[0]] != [d.strip() for d in after]:
    print("FAIL: C: leaving the policy out changed something else in 00-base.yaml"); sys.exit(1)
PY
diff -r -x 00-base.yaml manifests "$scratch/out/manifests" >/dev/null || fail "C: leaving the policy out changed another manifest"
diff -r policy "$scratch/out/policy" >/dev/null || fail "C: policy/ is not shipped whole"
grep -q 'support/\*' <<<"$(lib "$scratch/edited" 'policy_kept_guard >/dev/null; tool_hold_starter')" \
  || fail "C: the tool hold asks about the starter, and the operator's file is what will be in force"

out="$(shipped unreachable)"
grep -qx stopped <<<"$out" || fail "C: a cluster that cannot be read goes on, and the starter may go over the operator's file"
[ ! -e "$scratch/out" ] || fail "C: a run that could not read the cluster shipped a tree"

if [ "$status" = 0 ]; then
  printf 'OK: %s launcher(s) leave an operator policy file out of the apply, replace only a starter this repository shipped, and stop when they cannot tell (invariant 106).\n' "$(wc -w <<<"$launchers" | tr -d ' ')"
fi
exit "$status"
