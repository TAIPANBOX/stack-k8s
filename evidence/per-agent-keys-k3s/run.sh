#!/usr/bin/env bash
# CLAUDE.md invariant 102 on a real cluster: the keys the launcher mints, its per-key limits and its unit
# budgets, run against the pinned gateway on k3s, and the refusals they buy shown on the wire.
#
# Run by .github/workflows/per-agent-keys.yml on a GitHub-hosted runner with k3s installed on it (the version
# install.sh pins), or by hand on any machine whose kubectl reaches an empty k3s cluster. KUBECONFIG must point
# at that cluster. Spends nothing: the gateway answers from tokenfuse's own stub, no provider behind it.
#
# The deploy path is the launchers' own code, sourced, not a copy: lib/vouchryx-mint.sh,
# lib/vouchryx-federation.sh, lib/static-keys.sh and lib/identity-mint.sh, in deploy.sh's order (the settings
# check, the guard, the mints and settles), with k_ running kubectl on this machine instead of over ssh. The
# map is put in force only after the gateway image the manifests pin loaded it in a one-shot pod.
#
# Objects, all built FROM THE TREE'S MANIFESTS (TREE, this checkout by default), changing only what one node
# with no provider needs:
#   - the namespace (00-base.yaml), as shipped, Pod Security restricted; stack-events on the default class,
#     ReadWriteOnce; the bus owner (11-bus.yaml); vouchryx (54-delegation.yaml) as shipped;
#   - 30-network-policy.yaml's allow-dns, narrowed to the gateway: 54 makes the gateway egress-isolated, and the rest
#     of 30 is not applied because the console is a stand-in;
#   - stack-wiring from 00-base.yaml with the trust domain set and no Cloud; stack-keys with the four keys the
#     gateway reads, random;
#   - the gateway Deployment and Service from 10-planes.yaml at the pinned digest, with every hardened setting it
#     ships, except: its two sidecars dropped (focus-export, verdryx-slo: neither is on the call path), wardryx
#     off (the policy plane is not here), and tokenfuse's stub in place of the provider (TOKENFUSE_ALLOW_STUB=1,
#     no TOKENFUSE_UPSTREAM, no upstream key file);
#   - a stand-in console (genaryx-console): a pinned python image holding Felyx's minted key, as the console
#     does, so verify.sh's and security-tests.sh's own blocks run unchanged against this gateway.
#
# The stub meters a fixed 1000 input and 500 output tokens a call, which tokenfuse prices for claude-haiku-5-5 at
# about USD 0.00035, so the agents unit's budget here is USD 0.003: about eight calls, three of them before step 4.
#
# What it shows, each with a control: an agent's own key is admitted for its own id under agent tokens
# required (it is on the gateway's list through the minted settings); the same key naming another agent, or
# Felyx, is refused 403 identity_mismatch; a burst over the per-key rate is refused 429 rate_limited before
# identity, and another key is not held back by it; a unit at its monthly budget is refused 402
# unit_budget_exceeded, for both of its agents' keys and whatever run id each call names; a re-run writes
# nothing and restarts nothing; verify.sh's and security-tests.sh's blocks pass. Prints RUN_EXIT=0 only when
# every check held.
#
# TREE names another checkout to deploy (its lib/ and manifests/): the workflow passes main from before
# invariant 102 and requires that run to go red, or the checks prove nothing. IDM_GATEWAY_IMAGE runs another
# gateway image in place of the pinned one, preflight included (a gateway built from a tokenfuse commit that is not released yet).
set -uo pipefail
cd "$(dirname "$0")/../.." || exit 2
ROOT="$PWD"
TREE="${TREE:-$PWD}"
NS=agent-stack
TD=site-a.example
fail=0
W="$(mktemp -d)" || { echo "RUN_EXIT=2"; exit 2; }
# PF is the port-forward's pid once there is one; `kill 0` would signal this whole process group, so it is never sent.
trap 'rm -rf "$W"; [ "${PF:-0}" -gt 0 ] && kill "$PF" 2>/dev/null' EXIT
step() { printf '\n== %s\n' "$*"; }
ok() { printf 'ok   %s\n' "$*"; }
bad() { printf 'FAIL %s\n' "$*"; fail=1; }
kc() { kubectl -n "$NS" "$@"; }
for f in lib/identity-mint.sh lib/gen.sh manifests/10-planes.yaml manifests/00-base.yaml manifests/11-bus.yaml manifests/54-delegation.yaml manifests/30-network-policy.yaml; do
  [ -r "$TREE/$f" ] || { echo "TREE ($TREE) has no $f: measured NOTHING"; echo "RUN_EXIT=2"; exit 2; }
done
kubectl get nodes >/dev/null 2>&1 || { echo "no cluster reachable through KUBECONFIG: measured NOTHING"; echo "RUN_EXIT=2"; exit 2; }
if kubectl get namespace "$NS" >/dev/null 2>&1; then
  echo "namespace $NS already exists: this run starts from an empty cluster only. measured NOTHING"; echo "RUN_EXIT=2"; exit 2
fi

# ---- objects, from the tree's manifests ----
step "objects, derived from $( [ "$TREE" = "$ROOT" ] && echo "this checkout's" || echo "$TREE's") manifests/"
python3 "$ROOT/evidence/per-agent-keys-k3s/objects.py" "$TREE" "$TD" "${IDM_GATEWAY_IMAGE:-}" >"$W/objects.json" || { echo "could not build the objects: measured NOTHING"; echo "RUN_EXIT=2"; exit 2; }
python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print("\n".join(i["kind"]+" "+i["metadata"]["name"] for i in d["items"]))' "$W/objects.json"
GW_IMAGE="$(python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print(next(c["image"] for i in d["items"] if i["metadata"]["name"]=="tokenfuse-gateway" and i["kind"]=="Deployment" for c in i["spec"]["template"]["spec"]["containers"]))' "$W/objects.json")"
ok "the gateway runs $GW_IMAGE"
kubectl apply -f "$W/objects.json" >/dev/null || { bad "apply"; echo "RUN_EXIT=1"; exit 1; }
kc wait --for=condition=complete job/bus-owner --timeout=180s >/dev/null && ok "the bus owner made the bus" \
  || { bad "the bus-owner Job did not complete"; kc logs job/bus-owner --tail=20; }

# ---- the deploy path: the launchers' own libraries, sourced, in deploy.sh's order ----
cp "$ROOT/evidence/per-agent-keys-k3s/deploy-path.sh" "$W/deploy.sh"
DEPLOY_RC=0
deploy() { # LABEL [VAR=VALUE ...]
  local label="$1"; shift
  printf -- '-- deploy: %s\n' "$label"
  env -u AGENT_KEYS -u KEY_RPS -u KEY_BURST -u KEY_CONCURRENCY -u UNIT_BUDGETS \
    ROOT="$W" TRUST_DOMAIN="$TD" "$@" bash "$W/deploy.sh" "$TREE" >"$W/out" 2>&1
  DEPLOY_RC=$?
  sed 's/^/   | /' "$W/out"
  printf '   exit %s\n' "$DEPLOY_RC"
}
live_uid() { kc get pods -l "app=$1" -o json | python3 -c '
import json, sys
for p in json.load(sys.stdin)["items"]:
    st = p.get("status", {})
    if p["metadata"].get("deletionTimestamp") or st.get("phase") != "Running":
        continue
    if all(c.get("ready") for c in st.get("containerStatuses", [])):
        print(p["metadata"]["uid"]); break'; }
settled() {
  kc rollout status deployment/tokenfuse-gateway --timeout=300s >/dev/null 2>&1 || return 1
  kc rollout status deployment/genaryx-console --timeout=120s >/dev/null 2>&1 || return 1
  local i
  for i in $(seq 60); do [ -n "$(live_uid tokenfuse-gateway)" ] && return 0; sleep 2; done
  return 1
}
# The key a deploy gave agent NAME on this machine: its own file, or, from before invariant 102, the one
# shared key every agent held.
key_of() { if [ -f "$W/agent-keys/$1" ]; then cat "$W/agent-keys/$1"; elif [ -f "$W/agent-key" ]; then cat "$W/agent-key"; fi; }
# ask KEYNAME AGENT RUN: one call through a port-forward, printed as "<code> <error type>"; the key is read
# from its file by python and is on no command line.
PF=0
forward() {
  [ "$PF" -gt 0 ] && kill "$PF" 2>/dev/null; PF=0
  kubectl -n "$NS" port-forward svc/tokenfuse-gateway 14100:4100 >"$W/pf.log" 2>&1 &
  PF=$!
  local i
  for i in $(seq 30); do
    if python3 -c 'import socket; s=socket.create_connection(("127.0.0.1",14100),1)' 2>/dev/null; then return 0; fi
    sleep 1
  done
  return 1
}
ask() {
  KEYFILE="$1" AGENT="$2" RUN="$3" python3 - <<'PY'
import json, os, urllib.request, urllib.error
key = open(os.environ["KEYFILE"]).read().strip() if os.path.exists(os.environ["KEYFILE"]) else ""
h = {"content-type": "application/json", "x-fuse-key": key, "x-fuse-run-id": os.environ["RUN"],
     "x-fuse-agent-id": os.environ["AGENT"]}
body = json.dumps({"model": "claude-haiku-5-5", "max_tokens": 16, "messages": [{"role": "user", "content": "probe"}]}).encode()
try:
    r = urllib.request.urlopen(urllib.request.Request("http://127.0.0.1:14100/v1/messages", data=body, headers=h), timeout=15)
    print(r.status, "-")
except urllib.error.HTTPError as e:
    try:
        t = json.loads(e.read() or b"{}").get("error", {})
        print(e.code, t.get("type") or t.get("code") or "-")
    except Exception:
        print(e.code, "-")
except Exception as e:
    print(0, type(e).__name__)
PY
}

# ---- 1. a fresh deploy: two agents with their own keys, a tight rate and a tiny agents budget ----
step "1. a fresh deploy: AGENT_KEYS=alpha,beta, KEY_RPS=1, KEY_BURST=2, UNIT_BUDGETS=agents=0.003"
deploy "fresh" AGENT_KEYS=alpha,beta KEY_RPS=1 KEY_BURST=2 UNIT_BUDGETS=agents=0.003
[ "$DEPLOY_RC" = 0 ] && ok "the fresh deploy ends green" || bad "the fresh deploy failed (exit $DEPLOY_RC)"
grep -qF "identity map: the pinned gateway ($GW_IMAGE) loads it" "$W/out" \
  && ok "the map was loaded by the gateway image the manifests pin, in a one-shot pod, before it was put in force" \
  || bad "the deploy did not say the pinned gateway loaded the map first"
settled && ok "the gateway and the stand-in console are running on the minted keys" \
  || { bad "the gateway did not come up"; kc describe deploy/tokenfuse-gateway | tail -20; kc logs deploy/tokenfuse-gateway -c gateway --tail=30; }
kc get pods -o wide
kc logs deploy/tokenfuse-gateway -c gateway 2>/dev/null | grep -E 'client auth|identity map|per-key limits|listening' | sed 's/^/   gateway | /'
spec_ids="$(kc get secret gateway-client-keys -o jsonpath='{.data.client_keys}' | base64 --decode | tr ',' '\n' | sed 's/^.*://' | tr '\n' ' ')"
printf '   key ids the cluster holds: %s\n' "$spec_ids"
case " $spec_ids " in *" agents "*) bad "the cluster holds the shared agents key, which may speak for every agent under agents/" ;; *) ok "no key speaks for every agent: the cluster holds no shared agents key" ;; esac
kc get configmap gateway-identity-map -o jsonpath='{.data.identity\.json}' | python3 -m json.tool | sed 's/^/   map | /'

forward && ok "a port-forward reaches the gateway's Service" || bad "no port-forward to the gateway"
A="$W/agent-keys/alpha"; B="$W/agent-keys/beta"
[ -f "$A" ] || { key_of alpha >"$W/k-alpha"; A="$W/k-alpha"; }
[ -f "$B" ] || { key_of beta >"$W/k-beta"; B="$W/k-beta"; }

step "2. a key speaks for its own agent"
r="$(ask "$A" "agent://$TD/agents/alpha" own-1)"; echo "   alpha's key as alpha: $r"
[ "$r" = "200 -" ] && ok "alpha's own key is admitted for alpha, under agent tokens required (on the list through the minted settings)" \
  || bad "alpha's own key was not admitted for alpha: $r"
sleep 1.1
r="$(ask "$A" "agent://$TD/agents/beta" foreign-1)"; echo "   alpha's key as beta: $r"
[ "$r" = "403 identity_mismatch" ] && ok "alpha's key naming beta is refused 403 identity_mismatch" \
  || bad "alpha's key naming beta was not refused 403 identity_mismatch: $r (a foreign agent id must be refused)"
sleep 1.1
r="$(ask "$A" "agent://$TD/genaryx/felyx" foreign-2)"; echo "   alpha's key as Felyx: $r"
[ "$r" = "403 identity_mismatch" ] && ok "alpha's key naming Felyx is refused 403 identity_mismatch" \
  || bad "alpha's key naming Felyx was not refused 403 identity_mismatch: $r"
sleep 3

step "3. a burst over the per-key rate, with zero spend"
: >"$W/burst"
for i in 1 2 3 4 5 6 7 8; do ask "$B" "agent://$TD/agents/alpha" "burst-$i" >>"$W/burst"; done
sed 's/^/   beta as alpha: /' "$W/burst"
n429="$(grep -c '^429 rate_limited$' "$W/burst")"; n403="$(grep -c '^403 identity_mismatch$' "$W/burst")"
if [ "$n429" -gt 0 ] && [ $((n429 + n403)) = 8 ]; then
  ok "8 calls in quick succession on beta's key: $n429 refused 429 rate_limited, $n403 refused 403, none reached the upstream"
else
  bad "8 calls in quick succession on beta's key were not held to the per-key rate: $n429 answered 429 rate_limited, $n403 answered 403"
fi
r="$(ask "$A" "agent://$TD/agents/alpha" own-2)"; echo "   alpha's key as alpha, during beta's burst: $r"
[ "$r" = "200 -" ] && ok "the rate is per key: alpha's key is not held back by beta's burst" || bad "alpha's key was held back by beta's burst: $r"
sleep 4

step "4. the agents unit at its monthly budget, whatever run id a call names"
: >"$W/spend"
got402=0
for i in $(seq 1 40); do
  r="$(ask "$A" "agent://$TD/agents/alpha" "spend-$i")"; echo "$r" >>"$W/spend"
  case "$r" in "402 unit_budget_exceeded") got402=1; break ;; esac
  sleep 1.1
done
n200="$(grep -c '^200 -$' "$W/spend")"
printf '   alpha, a new run id per call: %s calls, %s answered 200, then: %s\n' "$(wc -l <"$W/spend" | tr -d ' ')" "$n200" "$(tail -1 "$W/spend")"
if [ "$got402" = 1 ] && [ "$n200" -ge 1 ]; then
  ok "the agents unit reached its USD 0.003 budget after $n200 call(s) and the next was refused 402 unit_budget_exceeded, each call on its own run id"
else
  bad "the agents unit was not held to its monthly budget: $(sort "$W/spend" | uniq -c | tr '\n' ';')"
fi
sleep 1.1
r="$(ask "$B" "agent://$TD/agents/beta" spend-beta)"; echo "   beta's own key, its own run id, same unit: $r"
[ "$r" = "402 unit_budget_exceeded" ] && ok "beta, in the same unit, is refused 402 too: the budget is the unit's, not the key's or the run's" \
  || bad "beta was not refused at the agents unit's budget: $r"

step "5. a re-run writes nothing and restarts nothing"
uid="$(live_uid tokenfuse-gateway)"
deploy "again, unchanged" AGENT_KEYS=alpha,beta KEY_RPS=1 KEY_BURST=2 UNIT_BUDGETS=agents=0.003
[ "$DEPLOY_RC" = 0 ] && ok "the re-run ends green" || bad "the re-run failed (exit $DEPLOY_RC)"
sleep 5
[ -n "$uid" ] && [ "$(live_uid tokenfuse-gateway)" = "$uid" ] && ok "the gateway pod is the same one: nothing changed, nothing restarted" \
  || bad "the gateway was restarted by a re-run that changed nothing"

step "6. verify.sh's and security-tests.sh's own blocks, against this cluster"
python3 - "$TREE" "$W" <<'PY' || { bad "verify.sh or security-tests.sh has no block to run"; }
import re, sys
tree, w = sys.argv[1], sys.argv[2]
v = open(tree + "/verify.sh").read()
m = re.search(r'(?ms)^head_ "client keys and the identity map"\n(.*?)^head_ "the console is reading', v)
s = open(tree + "/security-tests.sh").read()
n = re.search(r'(?ms)^head_ "11d\. (.*?)^head_ "11c\.', s)
pre = ('NS=agent-stack\nKUBECTL=kubectl\nCONSOLE_NS=agent-stack\nCONSOLE_READY=1\npass=0; fail=0; warn=0\n'
       'ok() { echo "check ok   $*"; }\nbad() { echo "check FAIL $*"; }\nnote() { echo "check note $*"; }\nhead_() { echo "-- $*"; }\n'
       'kc() { $KUBECTL -n "$NS" "$@"; }\nkcc() { $KUBECTL -n "$CONSOLE_NS" "$@"; }\n')
if m:
    open(w + "/verify-block.sh", "w").write(pre + 'inpod() { kc exec deploy/genaryx-console -- python3 -c "$1" 2>/dev/null; }\nhead_ "client keys and the identity map"\n' + m.group(1))
if n:
    open(w + "/sec-block.sh", "w").write(pre + 'inpod() { kcc exec -i deploy/genaryx-console -- python3 - 2>/dev/null; }\nhead_ "11d. ' + n.group(1))
sys.exit(0 if (m and n) else 1)
PY
sleep 3
for b in verify-block sec-block; do
  [ -f "$W/$b.sh" ] || { bad "$b: nothing to run"; continue; }
  bash "$W/$b.sh" >"$W/$b.out" 2>&1
  sed "s/^/   $b | /" "$W/$b.out"
  if grep -q '^check FAIL' "$W/$b.out"; then bad "$b: a check failed"; elif grep -q '^check ok' "$W/$b.out"; then ok "$b: every check passed"; else bad "$b: no check ran"; fi
done
grep -qF "check ok   per-key limits:" "$W/verify-block.out" 2>/dev/null || bad "verify.sh did not confirm the per-key limits the gateway runs"
grep -qF "check ok   each key speaks for one agent" "$W/verify-block.out" 2>/dev/null || bad "verify.sh did not confirm each key speaks for one agent"
grep -qF "check ok   every unit of the identity map has a monthly budget" "$W/verify-block.out" 2>/dev/null || bad "verify.sh did not confirm a monthly budget on every unit"
grep -qF "check ok   a key speaking as another agent is refused (403 identity_mismatch)" "$W/sec-block.out" 2>/dev/null || bad "security-tests.sh did not see a key speaking as another agent refused"
grep -qF "refused 429 rate_limited" "$W/sec-block.out" 2>/dev/null || bad "security-tests.sh did not see a burst refused over the per-key rate"

# ---- 7 and 8 only on a tree that feeds vouchryx a file (stack-k8s#287, #289 item 2) ----
if grep -q 'VOUCHRYX_AGENTS_FILE' "$TREE/manifests/54-delegation.yaml" 2>/dev/null && [ "$TREE" = "$ROOT" ]; then
step "7. the gateway on the DEFAULT per-key rate (2 a second, burst 10) and budgets: the limits the next two steps run on"
# Every setting a deploy names is kept for the next, so the defaults are named out loud, which is what a deploy that never
# set them reads.
deploy "the defaults" AGENT_KEYS=alpha,beta KEY_RPS=2 KEY_BURST=10 KEY_CONCURRENCY=8 UNIT_BUDGETS=agents=100
[ "$DEPLOY_RC" = 0 ] && ok "the deploy on the defaults ends green" || bad "the deploy on the defaults failed (exit $DEPLOY_RC)"
settled && ok "the gateway runs on the defaults" || bad "the gateway did not settle on the defaults"
forward || bad "no port-forward to the gateway"

step "7a. an agent taken out of the registry loses its tokens at vouchryx's own reread, with no pod roll (#287)"
vx_uid() { kc get pods -l app=vouchryx -o jsonpath='{.items[0].metadata.uid}' 2>/dev/null; }
vx_env="$(kc get pod -l app=vouchryx -o jsonpath='{.items[0].spec.containers[0].env}')"
grep -q VOUCHRYX_AGENTS_FILE <<<"$vx_env" \
  && ok "vouchryx reads its registry from VOUCHRYX_AGENTS_FILE" || bad "vouchryx does not read VOUCHRYX_AGENTS_FILE"
vx_names="$(kc get pod -l app=vouchryx -o jsonpath='{.items[0].spec.containers[*].name}')"
grep -q agents-compose <<<"$vx_names" \
  && ok "the agents-compose container is beside it" || bad "no agents-compose container in the vouchryx pod"
for who in gone kept; do
  python3 -c 'import secrets;print(secrets.token_urlsafe(24))' >"$W/probe-$who.secret"
done
digest() { printf %s "$(cat "$1")" | { sha256sum 2>/dev/null || shasum -a 256; } | cut -d' ' -f1; }
op="$(kc get configmap vouchryx-agents -o jsonpath='{.data.agents}' | grep -v '^[[:space:]]*$' | grep '/agents/operator|' || true)"
[ -n "$op" ] || bad "the operator's enrolled line is not in vouchryx-agents"
{ printf '%s\n' "$op"; printf 'agent://%s/agents/probe-gone|agents|stack|sha256:%s\n' "$TD" "$(digest "$W/probe-gone.secret")"
  printf 'agent://%s/agents/probe-kept|agents|stack|sha256:%s\n' "$TD" "$(digest "$W/probe-kept.secret")"; } >"$W/registry-with"
{ printf '%s\n' "$op"; printf 'agent://%s/agents/probe-kept|agents|stack|sha256:%s\n' "$TD" "$(digest "$W/probe-kept.secret")"; } >"$W/registry-without"
./agent-tokens/up.sh --registry "$W/registry-with" >"$W/up1.out" 2>&1; rc=$?
sed 's/^/   up.sh | /' "$W/up1.out"
[ "$rc" = 0 ] && ok "agent-tokens/up.sh enrols the two probes" || bad "agent-tokens/up.sh failed (exit $rc)"
kc rollout status deployment/vouchryx --timeout=180s >/dev/null 2>&1 || bad "vouchryx is not rolled out"
uid1="$(vx_uid)"
# the kubelet syncs a ConfigMap volume on its own period, so the registry file may be a minute behind the edit
kubectl -n "$NS" port-forward svc/vouchryx 24310:4310 >"$W/pf-vx.log" 2>&1 &
PFV=$!
for i in $(seq 40); do python3 -c 'import socket; socket.create_connection(("127.0.0.1",24310),1)' 2>/dev/null && break; sleep 1; done
got=0
for i in $(seq 120); do
  python3 - "$W" "$TD" <<'PY' >/dev/null 2>&1 && { got=1; break; }
import base64, json, os, sys, urllib.parse, urllib.request
sys.path.insert(0, "evidence/agent-tokens-kind"); import dpop
W, td = sys.argv[1], sys.argv[2]
a = f"agent://{td}/agents/probe-gone"; sec = open(W + "/probe-gone.secret").read().strip()
basic = "Basic " + base64.b64encode((urllib.parse.quote(a, safe="") + ":" + urllib.parse.quote(sec, safe="")).encode()).decode()
k = dpop.Key(W + "/dpop-gone.pem")
r = urllib.request.Request("http://127.0.0.1:24310/v1/token", data=urllib.parse.urlencode({"grant_type": "client_credentials", "resource": "https://vouchryx.agent-stack.invalid"}).encode(),
    method="POST", headers={"content-type": "application/x-www-form-urlencoded", "DPoP": dpop.proof(k, "POST", "http://vouchryx:4310/v1/token"), "Authorization": basic})
sys.exit(0 if urllib.request.urlopen(r, timeout=10).status == 200 else 1)
PY
  sleep 2
done
[ "$got" = 1 ] && ok "the enrolled probe gets a token once the registry file reaches the pod" || bad "the enrolled probe never got a token"
forward || bad "no port-forward to the gateway for the removal timing"
TD="$TD" python3 evidence/per-agent-keys-k3s/removal-timing.py "$W" "$W/registry-without" 2>&1 | tee "$W/removal.out" | sed 's/^/   /'
grep -q '^FAIL' "$W/removal.out" && { bad "the removal timing run failed"; sed 's/^/   pf | /' "$W/pf.log"; kc logs deploy/tokenfuse-gateway -c gateway --tail=15 | sed 's/^/   gateway | /'; } || ok "the removal was timed: see the numbers above"
grep '^MEASURED' "$W/removal.out" | sed 's/^/   /'
./agent-tokens/up.sh --registry "$W/registry-without" >"$W/up2.out" 2>&1; rc=$?
sed 's/^/   up.sh | /' "$W/up2.out"
[ "$rc" = 0 ] && grep -q 'vouchryx was not restarted' "$W/up2.out" && ok "agent-tokens/up.sh with the same registry restarts nothing" || bad "agent-tokens/up.sh restarted vouchryx for a registry change, or failed"
[ "$(vx_uid)" = "$uid1" ] && ok "the vouchryx pod is the same one from before the enrolment settled to after the removal: no roll" \
  || bad "the vouchryx pod changed during the removal"
kc logs deploy/vouchryx -c vouchryx 2>/dev/null | grep -iE 'enrolled agents changed|removed \[' | sed 's/^/   vouchryx | /'
kill "$PFV" 2>/dev/null

step "8. the gateway drills (the CronJob drills, as shipped) on the default per-key rate (#289 item 2)"
python3 evidence/per-agent-keys-k3s/drills-objects.py "$TREE" >"$W/drills.json" && kubectl apply -f "$W/drills.json" >/dev/null && ok "the CronJob drills and drills-scenarios are applied as shipped" \
  || bad "could not apply the drills objects"
kc create job drills-now --from=cronjob/drills >/dev/null 2>&1 || bad "could not create the drills-now job"
kc wait --for=condition=complete job/drills-now --timeout=300s >/dev/null 2>&1 || kc wait --for=condition=failed job/drills-now --timeout=10s >/dev/null 2>&1 || true
kc logs job/drills-now --tail=-1 >"$W/drills.log" 2>&1 || true
n429="$(grep -ciE '429|rate_limited' "$W/drills.log" || true)"
lines="$(wc -l <"$W/drills.log" | tr -d ' ')"
sed 's/^/   drills | /' "$W/drills.log" | tail -60
printf '   drills-now: %s log lines, %s mention 429 or rate_limited\n' "$lines" "$n429"
if [ "$lines" -gt 0 ] && [ "$n429" = 0 ]; then
  ok "one drills-now on the default rate (2 a second, burst 10) met no 429"
elif [ "$lines" -gt 0 ]; then
  echo "   the defaults held the drills back $n429 time(s): KEY_RPS and KEY_BURST are set for the run and the drills run again"
  deploy "a rate the drills fit" AGENT_KEYS=alpha,beta KEY_RPS=20 KEY_BURST=60 KEY_CONCURRENCY=8 UNIT_BUDGETS=agents=100
  settled || bad "the gateway did not settle on the raised rate"
  kc delete job drills-now --wait=true >/dev/null 2>&1
  kc create job drills-again --from=cronjob/drills >/dev/null 2>&1
  kc wait --for=condition=complete job/drills-again --timeout=300s >/dev/null 2>&1 || kc wait --for=condition=failed job/drills-again --timeout=10s >/dev/null 2>&1 || true
  kc logs job/drills-again --tail=-1 >"$W/drills2.log" 2>&1 || true
  m429="$(grep -ciE '429|rate_limited' "$W/drills2.log" || true)"
  sed 's/^/   drills again | /' "$W/drills2.log" | tail -60
  [ "$m429" = 0 ] && ok "on KEY_RPS=20 KEY_BURST=60 the same drills met no 429 ($n429 on the defaults)" \
    || bad "the drills still met $m429 429s on KEY_RPS=20 KEY_BURST=60"
else
  bad "the drills job left no log: measured nothing"
fi

step "9. the gateway's trace directory on a claim of its own survives a pod restart (#296): traces/up.sh, on k3s local-path"
BB="$(grep -m1 -o 'busybox@sha256:[0-9a-f]*' "$TREE/manifests/54-delegation.yaml")"
claimpod() { # NAME SHELL-COMMAND: a restricted pod that mounts the claim at /t and runs the command; its output
  kc delete pod "$1" --ignore-not-found --wait=true >/dev/null 2>&1
  kc run "$1" --restart=Never --image="$BB" --overrides='{"spec":{"securityContext":{"runAsNonRoot":true,"runAsUser":20010,"runAsGroup":20010,"fsGroup":10001,"seccompProfile":{"type":"RuntimeDefault"}},"containers":[{"name":"'"$1"'","image":"'"$BB"'","command":["sh","-c","'"$2"'"],"securityContext":{"allowPrivilegeEscalation":false,"readOnlyRootFilesystem":true,"capabilities":{"drop":["ALL"]}},"volumeMounts":[{"name":"t","mountPath":"/t"}]}],"volumes":[{"name":"t","persistentVolumeClaim":{"claimName":"gateway-traces"}}]}}' >/dev/null 2>&1
  kc wait --for=jsonpath='{.status.phase}'=Succeeded "pod/$1" --timeout=120s >/dev/null 2>&1
  kc logs "$1" 2>&1; kc delete pod "$1" --wait=false >/dev/null 2>&1
}
before="$(kc get deployment tokenfuse-gateway -o jsonpath='{.spec.template.spec.volumes[?(@.name=="traces")]}')"
printf '   the trace volume before: %s\n' "$before"
./traces/up.sh >"$W/traces-up.out" 2>&1; rc=$?
sed 's/^/   traces/up.sh | /' "$W/traces-up.out"
[ "$rc" = 0 ] && ok "traces/up.sh created the claim and rolled the gateway onto it" || bad "traces/up.sh failed (exit $rc)"
kc get pvc gateway-traces -o jsonpath='{.status.phase} {.spec.storageClassName} {.spec.resources.requests.storage}{"\n"}' | sed 's/^/   claim: /'
settled || bad "the gateway did not settle on the claim"
forward || bad "no port-forward"
sleep 3
r="$(ask "$A" "agent://$TD/agents/alpha" trace-1)"; echo "   a call on the claim: $r"
out="$(claimpod trace-mark 'echo kept-across-a-restart > /t/restart-marker && find /t -type f | wc -l')"
printf '   files in the claim after the call (the marker and what the gateway wrote): %s\n' "$out"
uid_old="$(live_uid tokenfuse-gateway)"
kc delete pod -l app=tokenfuse-gateway --wait=true >/dev/null 2>&1
settled && ok "the gateway pod was deleted and came back" || bad "the gateway did not come back after its pod was deleted"
[ -n "$(live_uid tokenfuse-gateway)" ] && [ "$(live_uid tokenfuse-gateway)" != "$uid_old" ] && ok "a new gateway pod is running" || bad "the gateway pod was not replaced"
out="$(claimpod trace-check 'cat /t/restart-marker; find /t -type f | wc -l')"
printf '   after the restart: %s\n' "$(printf '%s' "$out" | tr '\n' ' ')"
first_line="$(printf '%s\n' "$out" | head -n 1)"
[ "$first_line" = "kept-across-a-restart" ] && ok "what was in the trace directory survived the gateway pod's restart" \
  || bad "the marker in the claim did not survive the restart"
./traces/down.sh >"$W/traces-down.out" 2>&1; sed 's/^/   traces\/down.sh | /' "$W/traces-down.out"
[ "$(kc get deployment tokenfuse-gateway -o jsonpath='{.spec.template.spec.volumes[?(@.name=="traces")].emptyDir}')" != "" ] && ok "traces/down.sh put the emptyDir back, and kept the claim" || bad "traces/down.sh did not put the emptyDir back"
kc get pvc gateway-traces >/dev/null 2>&1 && ok "the claim is kept by down.sh without --delete-claim" || bad "down.sh deleted the claim"

fi

echo
[ "$fail" = 0 ] && echo "RUN_EXIT=0" || echo "RUN_EXIT=1"
exit "$fail"
