#!/usr/bin/env bash
# Enforces CLAUDE.md invariant 105: the gateway's trace directory is an emptyDir by default, and a claim for it is an
# opt-in, billed disk that only traces/up.sh creates, from nothing a default apply or a launcher runs.
#
# WHAT THIS CHECKS
#  1. manifests/10-planes.yaml's `traces` volume is an emptyDir, and no tracked manifest names the claim gateway-traces.
#  2. traces/up.sh creates the claim with `kubectl create -f -` (a re-run keeps it), ReadWriteOnce, and patches the
#     volume `traces` onto it with emptyDir set to null; traces/down.sh puts the emptyDir back and deletes the claim only
#     with --delete-claim.
#  3. No launcher and no kustomization runs traces/up.sh.
#  4. docs/gateway.md says the claim is a billed disk on a cloud.
# It refuses to report OK on a missing subject. Not covered: a cluster; the k3s run (evidence/per-agent-keys-k3s, step 9)
# holds that the trail survives a pod restart.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
fails=0
fail() { echo "FAIL $*"; fails=$((fails + 1)); }
for f in manifests/10-planes.yaml traces/up.sh traces/down.sh docs/gateway.md manifests/kustomization.yaml; do
  [ -f "$f" ] || { echo "MEASURED NOTHING: $f is absent"; exit 1; }
done
grep -qE '^        - name: traces$' manifests/10-planes.yaml || fail "manifests/10-planes.yaml has no volume named traces"
traces_next="$(awk '/^        - name: traces$/{getline n; print n}' manifests/10-planes.yaml)"
grep -qE '^ +emptyDir: \{\}' <<<"$traces_next" \
  || fail "the gateway's traces volume is not an emptyDir by default: a claim there is a billed disk nobody chose"
named="$(git grep -l 'gateway-traces' -- manifests ':!manifests/10-planes.yaml' || true)"
if [ -n "$named" ]; then fail "a tracked manifest names the claim gateway-traces, so a default apply would create it"; fi
grep -q 'name: gateway-traces' manifests/10-planes.yaml && fail "manifests/10-planes.yaml names the claim gateway-traces"
grep -q 'kubectl create -f -' traces/up.sh || fail "traces/up.sh does not create the claim with kubectl create -f - (a re-run must keep an existing claim)"
grep -q 'accessModes: \[ReadWriteOnce\]' traces/up.sh || fail "traces/up.sh does not ask for a ReadWriteOnce claim"
grep -q '"emptyDir":null,"persistentVolumeClaim":{"claimName":"gateway-traces"}' traces/up.sh || fail "traces/up.sh does not move the traces volume onto the claim"
grep -q '"persistentVolumeClaim":null,"emptyDir":{}' traces/down.sh || fail "traces/down.sh does not put the emptyDir back"
grep -q -- '--delete-claim' traces/down.sh || fail "traces/down.sh has no --delete-claim"
before_delete="$(grep -B1 'delete pvc' traces/down.sh)"
grep -q 'DEL" = 1' <<<"$before_delete" || fail "traces/down.sh deletes the claim without --delete-claim"
runs_up="$(git grep -l 'traces/up.sh' -- 'deploy.sh' 'install.sh' 'cloud' 'manifests' || true)"
if [ -n "$runs_up" ]; then fail "a launcher or a manifest runs traces/up.sh: a billed disk must be asked for"; fi
grep -qi 'gateway-traces' docs/gateway.md && grep -qi 'billed' docs/gateway.md || fail "docs/gateway.md does not describe the gateway-traces claim as a billed disk"
if [ "$fails" -gt 0 ]; then echo "$fails problem(s). See CLAUDE.md invariant 105."; exit 1; fi
echo "OK: the gateway's traces are an emptyDir unless traces/up.sh is run; the claim is created once, ReadWriteOnce, from no launcher, and docs/gateway.md names it a billed disk."
