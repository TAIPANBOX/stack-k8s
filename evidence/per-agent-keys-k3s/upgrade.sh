#!/usr/bin/env bash
# stack-k8s#289 item 1: the upgrade from main before invariant 102 to this tree, on a real cluster.
#   1. the old tree (OLD_TREE, be990b6) is deployed on an empty cluster, as run.sh deploys a tree: one shared `agents` key.
#   2. this tree's deploy, run with no AGENT_KEYS, has to stop before it applies anything: the cluster is byte for byte
#      what it was (the same Secret and ConfigMap versions, the same gateway pod).
#   3. this tree's manifests are applied (the launcher's `apply -k`), then its deploy with AGENT_KEYS=alpha,beta: the old
#      `agents` key answers 401, every other key the cluster held is byte for byte the same, and the gateway rolls once
#      for the deploy (the revision moves by one after the apply).
# Usage: upgrade.sh OLD_TREE. KUBECONFIG must reach a k3s cluster that may be emptied of namespace agent-stack.
# Spends nothing: the gateway answers from tokenfuse's stub. Prints RUN_EXIT=0 only when every check held.
set -uo pipefail
cd "$(dirname "$0")/../.." || exit 2
ROOT="$PWD"
OLD="${1:?usage: upgrade.sh OLD_TREE}"
TREE="$ROOT"
NS=agent-stack
TD=site-a.example
HERE="$ROOT/evidence/per-agent-keys-k3s"
fail=0
W="$(mktemp -d)"
trap 'rm -rf "$W"; [ "${PF:-0}" -gt 0 ] && kill "$PF" 2>/dev/null' EXIT
step() { printf '\n== %s\n' "$*"; }
ok() { printf 'ok   %s\n' "$*"; }
bad() { printf 'FAIL %s\n' "$*"; fail=1; }
kc() { kubectl -n "$NS" "$@"; }
[ -r "$OLD/lib/identity-mint.sh" ] || { echo "OLD_TREE ($OLD) has no lib/identity-mint.sh: measured NOTHING"; echo "RUN_EXIT=2"; exit 2; }
kubectl get nodes >/dev/null 2>&1 || { echo "no cluster: measured NOTHING"; echo "RUN_EXIT=2"; exit 2; }
if kubectl get namespace "$NS" >/dev/null 2>&1; then
  kubectl delete namespace "$NS" --wait=true --timeout=300s >/dev/null || { echo "could not empty the cluster"; echo "RUN_EXIT=2"; exit 2; }
fi
cp "$HERE/deploy-path.sh" "$W/deploy.sh"
deploy() { # TREE LABEL [VAR=VALUE ...]
  local tree="$1" label="$2"; shift 2
  printf -- '-- deploy: %s\n' "$label"
  env -u AGENT_KEYS -u KEY_RPS -u KEY_BURST -u KEY_CONCURRENCY -u UNIT_BUDGETS ROOT="$W" TRUST_DOMAIN="$TD" "$@" bash "$W/deploy.sh" "$tree" >"$W/out" 2>&1
  DEPLOY_RC=$?
  sed 's/^/   | /' "$W/out"; printf '   exit %s\n' "$DEPLOY_RC"
}
# ONLY=all applies every object (a first install); ONLY=update leaves out what a re-apply must not touch: the claims, the
# Secret the launcher's installers mint, and the Job that already ran (its template is immutable).
apply_tree() {
  python3 "$HERE/objects.py" "$1" "$TD" "" >"$W/objects.json" || return 1
  if [ "${2:-all}" = update ]; then
    python3 - "$W/objects.json" <<'PY' || return 1
import json, sys
d = json.load(open(sys.argv[1]))
d["items"] = [i for i in d["items"] if i["kind"] not in ("Job", "PersistentVolumeClaim", "Secret", "Namespace")]
json.dump(d, open(sys.argv[1], "w"))
PY
  fi
  kubectl apply -f "$W/objects.json" >/dev/null
}
live_uid() { kc get pods -l "app=$1" -o json | python3 -c '
import json, sys
for p in json.load(sys.stdin)["items"]:
    st = p.get("status", {})
    if p["metadata"].get("deletionTimestamp") or st.get("phase") != "Running": continue
    if all(c.get("ready") for c in st.get("containerStatuses", [])): print(p["metadata"]["uid"]); break'; }
settled() {
  kc rollout status deployment/tokenfuse-gateway --timeout=300s >/dev/null 2>&1 || return 1
  kc rollout status deployment/genaryx-console --timeout=120s >/dev/null 2>&1 || return 1
  local i; for i in $(seq 60); do [ -n "$(live_uid tokenfuse-gateway)" ] && return 0; sleep 2; done; return 1
}
revision() { kc get deployment tokenfuse-gateway -o jsonpath='{.metadata.annotations.deployment\.kubernetes\.io/revision}' 2>/dev/null; }
spec_pairs() { kc get secret gateway-client-keys -o jsonpath='{.data.client_keys}' | base64 --decode | tr ',' '\n' | sort; }
forward() {
  [ "${PF:-0}" -gt 0 ] && kill "$PF" 2>/dev/null; PF=0; sleep 1
  # the one live, ready gateway pod by name: a Service forward may pick a pod that is still terminating
  local pod
  pod="$(kc get pods -l app=tokenfuse-gateway -o json | python3 -c '
import json, sys
for p in json.load(sys.stdin)["items"]:
    st = p.get("status", {})
    if p["metadata"].get("deletionTimestamp") or st.get("phase") != "Running": continue
    if all(c.get("ready") for c in st.get("containerStatuses", [])): print(p["metadata"]["name"]); break')"
  [ -n "$pod" ] || return 1
  echo "   port-forward to pod $pod"
  kubectl -n "$NS" port-forward "pod/$pod" 14100:4100 >"$W/pf.log" 2>&1 & PF=$!
  local i; for i in $(seq 30); do python3 -c 'import socket; socket.create_connection(("127.0.0.1",14100),1)' 2>/dev/null && return 0; sleep 1; done; return 1
}
ask() { # SECRET AGENT RUN -> "<code> <type>"
  SECRET="$1" AGENT="$2" RUN="$3" python3 - <<'PY'
import json, os, urllib.request, urllib.error
h = {"content-type": "application/json", "x-fuse-key": os.environ["SECRET"], "x-fuse-run-id": os.environ["RUN"], "x-fuse-agent-id": os.environ["AGENT"]}
body = json.dumps({"model": "claude-haiku-5-5", "max_tokens": 16, "messages": [{"role": "user", "content": "probe"}]}).encode()
try:
    r = urllib.request.urlopen(urllib.request.Request("http://127.0.0.1:14100/v1/messages", data=body, headers=h), timeout=15); print(r.status, "-")
except urllib.error.HTTPError as e:
    try:
        t = json.loads(e.read() or b"{}").get("error", {}); print(e.code, t.get("type") or t.get("code") or "-")
    except Exception: print(e.code, "-")
except Exception as e: print(0, type(e).__name__)
PY
}

step "1. the old tree ($(basename "$OLD")) on an empty cluster"
apply_tree "$OLD" || { echo "could not apply the old tree's objects"; echo "RUN_EXIT=2"; exit 2; }
kc wait --for=condition=complete job/bus-owner --timeout=180s >/dev/null 2>&1 || bad "the old tree's bus-owner Job did not complete"
deploy "$OLD" "the old tree"
[ "$DEPLOY_RC" = 0 ] && ok "the old tree's deploy ends green" || bad "the old tree's deploy failed (exit $DEPLOY_RC)"
settled && ok "the old tree's gateway is running" || bad "the old tree's gateway did not come up"
OLD_PAIRS="$(spec_pairs)"
printf '   key ids the old cluster holds: %s\n' "$(printf '%s\n' "$OLD_PAIRS" | sed 's/^.*://' | tr '\n' ' ')"
grep -q ':agents$' <<<"$OLD_PAIRS" && ok "the old cluster holds the shared agents key" || bad "the old cluster does not hold an agents key: the starting point is not the old tree"
OLD_AGENTS_SECRET="$(printf '%s\n' "$OLD_PAIRS" | sed -n 's/^\(.*\):agents$/\1/p')"
REV0="$(revision)"; UID0="$(live_uid tokenfuse-gateway)"
RV_KEYS0="$(kc get secret gateway-client-keys -o jsonpath='{.metadata.resourceVersion}')"
RV_MAP0="$(kc get configmap gateway-identity-map -o jsonpath='{.metadata.resourceVersion}' 2>/dev/null)"
forward || bad "no port-forward"
r="$(ask "$OLD_AGENTS_SECRET" "agent://$TD/agents/alpha" up-old-1)"; echo "   the old agents key as alpha, before: $r"
[ "$r" = "200 -" ] && ok "the old agents key is admitted before the upgrade" || bad "the old agents key was not admitted before the upgrade: $r"

step "2. this tree's deploy with no AGENT_KEYS stops before it applies anything"
deploy "$TREE" "this tree, no AGENT_KEYS"
[ "$DEPLOY_RC" != 0 ] && ok "the deploy stops (exit $DEPLOY_RC)" || bad "the deploy went through with no AGENT_KEYS over a cluster holding the shared agents key"
grep -q 'AGENT_KEYS' "$W/out" && ok "it says what to set: AGENT_KEYS" || bad "its refusal does not name AGENT_KEYS"
[ "$(kc get secret gateway-client-keys -o jsonpath='{.metadata.resourceVersion}')" = "$RV_KEYS0" ] \
  && [ "$(kc get configmap gateway-identity-map -o jsonpath='{.metadata.resourceVersion}' 2>/dev/null)" = "$RV_MAP0" ] \
  && [ "$(revision)" = "$REV0" ] && [ "$(live_uid tokenfuse-gateway)" = "$UID0" ] \
  && ok "nothing changed: the same keys Secret, the same map, the same gateway revision $REV0 and pod" \
  || bad "the refused deploy changed something on the cluster"

step "3. this tree's manifests and its deploy with AGENT_KEYS=alpha,beta"
apply_tree "$TREE" update && ok "this tree's manifests are applied (the launcher's apply)" || bad "could not apply this tree's objects"
REV1="$(revision)"
deploy "$TREE" "this tree, AGENT_KEYS=alpha,beta" AGENT_KEYS=alpha,beta
[ "$DEPLOY_RC" = 0 ] && ok "the upgrade deploy ends green" || bad "the upgrade deploy failed (exit $DEPLOY_RC)"
settled && ok "the gateway is running on the new keys" || bad "the gateway did not settle after the upgrade"
REV2="$(revision)"
echo "   gateway revision: old tree $REV0, after the apply $REV1, after the deploy $REV2"
[ "$((REV2 - REV1))" = 1 ] && ok "the deploy rolled the gateway exactly once (revision $REV1 to $REV2)" \
  || bad "the deploy rolled the gateway $((REV2 - REV1)) times, not once (revision $REV1 to $REV2)"
NEW_PAIRS="$(spec_pairs)"
printf '   key ids after: %s\n' "$(printf '%s\n' "$NEW_PAIRS" | sed 's/^.*://' | tr '\n' ' ')"
grep -q ':agents$' <<<"$NEW_PAIRS" && bad "the shared agents key is still on the gateway's list" || ok "the shared agents key is gone from the gateway's list"
kept=0; changed=0
while IFS= read -r line; do
  id="${line##*:}"; [ "$id" = agents ] && continue
  if grep -qxF -- "$line" <<<"$NEW_PAIRS"; then kept=$((kept + 1)); else changed=$((changed + 1)); echo "   changed: key id $id"; fi
done <<EOF2
$OLD_PAIRS
EOF2
[ "$kept" -ge 1 ] && [ "$changed" = 0 ] && ok "every other key the cluster held is byte for byte the same ($kept keys)" \
  || bad "$changed of the old cluster's other keys changed, $kept kept"
kc get pods -l app=tokenfuse-gateway -o wide | sed "s/^/   pods | /"
forward || bad "no port-forward after the roll"
sleep 2
r="$(ask "$OLD_AGENTS_SECRET" "agent://$TD/agents/alpha" up-old-2)"; echo "   the old agents key as alpha, after: $r"
case "$r" in 401*) ok "the old agents key now answers $r" ;; *) bad "the old agents key was not refused 401 after the upgrade: $r" ;; esac
ALPHA="$(cat "$W/agent-keys/alpha" 2>/dev/null)"
r="$(ask "$ALPHA" "agent://$TD/agents/alpha" up-new-1)"; echo "   alpha's new key as alpha: $r"
[ "$r" = "200 -" ] && ok "alpha's new key is admitted for alpha" || bad "alpha's new key was not admitted: $r"

echo
[ "$fail" = 0 ] && echo "RUN_EXIT=0" || echo "RUN_EXIT=1"
exit "$fail"
