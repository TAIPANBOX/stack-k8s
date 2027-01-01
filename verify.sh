#!/usr/bin/env bash
# Prove a cluster is actually running this stack, not merely green.
#
#   ./verify.sh                 # read-only checks
#   ./verify.sh --freeze        # also freeze an agent, restart the policy
#                               # plane, and prove the freeze survived
#
# Written to be cloud-agnostic on purpose: it speaks kubectl and nothing else,
# so the same run produces comparable output on Hetzner, on EKS and on GKE.
# See PORTABILITY.md for what the three runs are meant to be compared on.
#
# Exit status is the number of failed checks, so CI can use it directly.
set -uo pipefail

NS="${NS:-agent-stack}"
KUBECTL="${KUBECTL:-kubectl}"
DO_FREEZE=0
[ "${1:-}" = "--freeze" ] && DO_FREEZE=1

pass=0; fail=0; warn=0
ok()   { printf '  \033[32mok\033[0m   %s\n' "$*"; pass=$((pass+1)); }
bad()  { printf '  \033[31mFAIL\033[0m %s\n' "$*"; fail=$((fail+1)); }
# For a thing that is neither passing nor broken, usually because the cluster
# is smaller than the property being asked about. Counted separately so it
# cannot quietly inflate the pass count either.
note() { printf '  \033[33mnote\033[0m %s\n' "$*"; warn=$((warn+1)); }
head_() { printf '\n\033[1m%s\033[0m\n' "$*"; }
kc()   { $KUBECTL -n "$NS" "$@"; }

# Everything that talks to a plane runs INSIDE the console pod, because that is
# the only pod the NetworkPolicy admits to them. A check that had to weaken a
# policy to run would be checking a different cluster than the one you ship.
inpod() { kc exec deploy/genaryx-console -- python3 -c "$1" 2>/dev/null; }

# Whether there is a console pod to probe FROM at all.
#
# Every check below that reaches a plane runs inside the console, because that
# is the only pod the NetworkPolicy admits to them. When there is no console
# pod, `inpod` fails and prints NOTHING, and a check comparing that empty
# string against an expected answer concludes the worst.
#
# It did exactly that on a live AWS cluster on 2026-08-02: with the console in
# ImagePullBackOff, verify.sh reported "the console reached policy-db:5432 ():
# NetworkPolicy is not being enforced". Nothing had reached anything. The probe
# had not run. That is a check reporting a security failure it did not observe,
# on the single most important claim this deployment makes, which is worse than
# a check that stays silent: somebody would have gone looking for a hole that
# was never there, and somebody else would have stopped believing the suite.
#
# So the console's absence is established ONCE, up front, and the checks that
# need it say "could not run" instead of guessing.
CONSOLE_READY=0
if [ "$(kc get deploy genaryx-console -o jsonpath='{.status.readyReplicas}' 2>/dev/null)" -ge 1 ] 2>/dev/null; then
  CONSOLE_READY=1
fi

head_ "nodes"
$KUBECTL get nodes -o custom-columns=NAME:.metadata.name,READY:.status.conditions[-1].type,PROVIDER:.spec.providerID,IP:.status.addresses[0].address
notready="$($KUBECTL get nodes --no-headers 2>/dev/null | grep -cv ' Ready ')"
[ "${notready:-1}" = 0 ] && ok "every node Ready" || bad "$notready node(s) not Ready"

# One machine registered TWICE. A node name that is not pinned is re-derived at
# boot, and a machine that comes back under a different name leaves its old
# object behind: NotReady for the rest of the cluster's life, still holding the
# pod records it had when it left, and cleaned up by nothing
# (cloud/gcp/evidence/range-2026-08-27/FINDINGS.md, F3, where it held 17).
#
# The provider ID is what makes this exact rather than a guess: it names the
# INSTANCE, so two node objects carrying the same one are two names for one
# machine. Counting NotReady nodes cannot tell that apart from a node that is
# merely down, which is why it is a separate check.
dupe_provider="$($KUBECTL get nodes -o jsonpath='{range .items[*]}{.spec.providerID}{"\n"}{end}' 2>/dev/null \
  | grep -v '^$' | sort | uniq -d | grep -c . || true)"
if [ "${dupe_provider:-0}" = 0 ]; then
  ok "no machine is registered under two node names"
else
  bad "$dupe_provider machine(s) hold two node objects each: a stale name was left behind, see FINDINGS F3"
fi

# Cluster DNS at one replica means one dead node costs the full not-ready
# toleration in lost name resolution, measured at 298 s on 2026-08-27
# (FINDINGS.md, F2). The installers scale this to two, or three from five nodes; k3s re-applies its
# own manifest on a version change, so this is here to catch the revert.
dns_replicas="$($KUBECTL -n kube-system get deployment coredns -o jsonpath='{.status.readyReplicas}' 2>/dev/null)"
if [ "${nodes_total_early:-$($KUBECTL get nodes --no-headers 2>/dev/null | grep -c .)}" -le 1 ]; then
  note "single-node cluster: cluster DNS cannot be spread, and one replica is all there is to have"
elif [ -z "$dns_replicas" ]; then
  bad "cannot read the coredns replica count: is cluster DNS deployed?"
elif [ "$dns_replicas" -lt 3 ] && [ "$($KUBECTL get nodes --no-headers 2>/dev/null | grep -c .)" -ge 5 ]; then
  bad "cluster DNS has $dns_replicas ready replicas on five or more nodes: the installers ask for three (CLAUDE.md invariant 45)"
elif [ "$dns_replicas" -ge 2 ]; then
  ok "cluster DNS has $dns_replicas ready replicas"
else
  bad "cluster DNS has $dns_replicas ready replica: one dead node costs the full 300 s toleration in lost resolution"
fi
# The installers give cluster DNS a disruption budget so a drain never takes every replica
# (CLAUDE.md invariant 45). k3s ships none; a cluster installed before the budget, or one it
# was deleted from, shows here rather than in the next drain.
if [ "${nodes_total_early:-$($KUBECTL get nodes --no-headers 2>/dev/null | grep -c .)}" -gt 1 ]; then
  dns_pdb="$($KUBECTL -n kube-system get pdb coredns -o jsonpath='{.spec.minAvailable}' 2>/dev/null)"
  if [ "${dns_pdb:-0}" -ge 1 ] 2>/dev/null; then
    ok "cluster DNS keeps $dns_pdb replica(s) up through a drain (PodDisruptionBudget coredns)"
  else
    bad "cluster DNS has no disruption budget: a drain of two nodes at once can take every replica (re-run the installer)"
  fi
fi

head_ "pods"
kc get pods -o custom-columns=POD:.metadata.name,NODE:.spec.nodeName,READY:.status.containerStatuses[0].ready,STATUS:.status.phase
# `Completed` is not a failure: the CronJobs leave finished pods behind, and so
# does any probe pod a test left. Only count pods that are neither Running nor
# Succeeded.
# Nor is a pod the kubelet stopped for a node shutdown (CLAUDE.md invariant 46): it
# stays behind as a Failed object with the reason Terminated (NodeShutdown in older
# kubelets), and its controller has already started the replacement, which this
# count does judge. Found by its phase and reason, not by the STATUS column, which
# shows its container's exit reason instead. Noted, with the command that clears it.
# A pod of a ReplicaSet the deploy has just replaced (the run-budget patch after apply rolls
# the gateway again) can still be Terminating when the rollout reports done, and counted
# then it failed a healthy deploy (AWS run 2026-11-27, the old gateway pod). So the count
# waits up to 90 s for pods that are on their way out; one still Terminating after that
# is counted below like any other pod that is not Running.
for _ in $(seq 1 18); do
  kc get pods --no-headers 2>/dev/null | awk '$3 == "Terminating" { f = 1 } END { exit !f }' || break
  sleep 5
done
# pods: begin
shutdown_pods="$(kc get pods -o jsonpath='{range .items[*]}{.metadata.name}{" "}{.status.phase}{" "}{.status.reason}{"\n"}{end}' 2>/dev/null \
  | awk '$2 == "Failed" && ($3 == "Terminated" || $3 == "NodeShutdown") { printf "%s ", $1 }')"
notrunning="$(kc get pods --no-headers 2>/dev/null | awk -v skip="$shutdown_pods" '
  BEGIN { n = split(skip, s, " "); for (i = 1; i <= n; i++) gone[s[i]] = 1 }
  !($1 in gone) && $3 != "Running" && $3 != "Completed" { c++ }
  END { print c+0 }')"
[ "${notrunning:-1}" = 0 ] && ok "every pod Running (finished Job pods ignored)" \
  || bad "$notrunning pod(s) neither Running nor Completed"
if [ -n "$shutdown_pods" ]; then
  note "$(printf '%s' "$shutdown_pods" | wc -w | tr -d ' ') pod(s) stopped by a node shutdown and already replaced; clear them: kubectl -n $NS delete pod $shutdown_pods"
fi
# pods: end

# vouchryx refuses its WHOLE registry, or a peer key set, on one entry it cannot read: it exits 2 with
# `vouchryx: refusing to start: ...` and the site's own agents lose their tokens with the peer's. And a pod not
# restarted after a ConfigMap change keeps the registry it started on. So: up, and on the registry written,
# counted from its own start line (CLAUDE.md invariant 99; the same question the deploy asks after it settles).
# vouchryx-loaded: begin
# The launchers copy lib/ beside verify.sh onto the first node; a copy without it says so instead of passing quietly.
if [ -z "$(kc get deploy vouchryx -o name 2>/dev/null)" ]; then
  :
elif vxf_lib="$(dirname "${BASH_SOURCE[0]:-$0}")/lib/vouchryx-federation.sh"; [ ! -r "$vxf_lib" ] || ! . "$vxf_lib" 2>/dev/null; then
  bad "whether vouchryx runs on the registry written is measured NOTHING: lib/vouchryx-federation.sh is not beside verify.sh"
else
  VXF_NS="$NS"
  declare -F k_ >/dev/null || k_() { eval "$KUBECTL $1"; }
  vx_rc=0
  vx_said="$(VXF_ROLLOUT_TIMEOUT="${VXF_ROLLOUT_TIMEOUT:-60}" vouchryx_federation_loaded)" || vx_rc=$?
  case "$vx_rc" in
    0) ok "$vx_said" ;;
    2) note "$vx_said; restart vouchryx to compare it with what was written" ;;
    *) bad "$vx_said" ;;
  esac
fi
# vouchryx-loaded: end

# The browser, where 48 is applied, keeps Chromium's own sandbox under a Localhost seccomp profile
# that every installer writes to every node (CLAUDE.md invariant 84). A node without that file never
# runs the browser without it: the container waits in CreateContainerError, which the count above
# already reports as a pod not Running, and this says which file is missing and how it gets there.
if . "$(dirname "${BASH_SOURCE[0]:-$0}")/lib/browser-seccomp.sh" 2>/dev/null &&
  [ -n "$(kc get deploy scopyx -l backend=chromium -o name 2>/dev/null)" ]; then
  browser_waits="$(kc get pods -l app=scopyx -o jsonpath='{range .items[*]}{.status.containerStatuses[?(@.name=="scopyx")].state.waiting.message}{"\n"}{end}' 2>/dev/null)"
  browser_profile="$(kc get deploy scopyx -o jsonpath='{.spec.template.spec.containers[?(@.name=="scopyx")].securityContext.seccompProfile.localhostProfile}' 2>/dev/null)"
  browser_off="$(kc get deploy scopyx -o jsonpath='{.spec.template.spec.containers[?(@.name=="scopyx")].env[?(@.name=="SCOPYX_CHROMIUM_NO_SANDBOX")].value}' 2>/dev/null)"
  if grep -q 'seccomp profile' <<<"$browser_waits"; then
    bad "the browser cannot start: a node has no $BROWSER_SECCOMP_ROOT/$BROWSER_SECCOMP_NAME. Run the installer again, or put seccomp/chromium-v1.json there byte for byte on every node; the pod starts by itself once it is there"
  elif [ -n "$browser_off" ]; then
    bad "the browser runs with SCOPYX_CHROMIUM_NO_SANDBOX set, so Chromium's own sandbox is off"
  elif [ "$browser_profile" = "$BROWSER_SECCOMP_NAME" ]; then
    ok "the browser runs under its own seccomp profile, $BROWSER_SECCOMP_NAME, with Chromium's sandbox asked for"
  else
    bad "the browser does not run under $BROWSER_SECCOMP_NAME (it names '${browser_profile:-none}'), which is not what manifests/48-scopyx-browser.yaml ships"
  fi
fi

# One node holding every pod is a five-node cluster with one node's worth of
# resilience (GOTCHAS 17), so this is a check, not a cosmetic note.
#
# Unless the cluster HAS one node, which install.sh supports and says so:
# "one server means one etcd member. Fine for a demo, not HA." Reported as a
# failure there, this was a red line no arrangement of pods could turn green,
# on a topology the installer offers. A check that cannot pass is as useless as
# one that cannot fail; it is just louder.
nodes_total="$($KUBECTL get nodes --no-headers 2>/dev/null | grep -c .)"
nodes_used="$(kc get pods -o jsonpath='{.items[*].spec.nodeName}' 2>/dev/null | tr ' ' '\n' | sort -u | grep -c .)"
if [ "${nodes_total:-0}" -le 1 ]; then
  note "single-node cluster: nothing to spread over, and no resilience to claim"
elif [ "${nodes_used:-0}" -gt 1 ]; then
  ok "workload spread over $nodes_used nodes"
else
  bad "every pod is on one node of $nodes_total: check the podAntiAffinity patch"
fi

head_ "storage"
kc get pvc -o custom-columns=CLAIM:.metadata.name,MODE:.spec.accessModes,CLASS:.spec.storageClassName,STATUS:.status.phase,SIZE:.status.capacity.storage
rwx_status="$(kc get pvc stack-events -o jsonpath='{.status.phase}' 2>/dev/null)"
[ "$rwx_status" = "Bound" ] && ok "the RWX event volume is Bound" \
  || bad "stack-events is '$rwx_status': without RWX the planes cannot share the event log"
defaults="$($KUBECTL get sc -o jsonpath='{range .items[*]}{.metadata.annotations.storageclass\.kubernetes\.io/is-default-class}{"\n"}{end}' 2>/dev/null | grep -c true)"
[ "${defaults:-0}" -le 1 ] && ok "$defaults default StorageClass" \
  || bad "$defaults default StorageClasses: a claim with no class name is a coin toss (GOTCHAS 3)"

head_ "network policy is actually enforced"
np="$(kc get networkpolicy --no-headers 2>/dev/null | grep -c .)"
[ "${np:-0}" -gt 0 ] && ok "$np NetworkPolicies present" || bad "no NetworkPolicies"
# Accepted-but-ignored policies are the failure this checks for (GOTCHAS 2):
# the API server takes every NetworkPolicy, `get networkpolicy` lists them, and
# a CNI without an implementation enforces none of them.
#
# The probe runs from the console, which is allowed to reach the three planes
# and NOT the policy store - only wardryx may open 5432, because anything that
# can reach Postgres can rewrite what the fleet is permitted to do without
# passing the PDP. So a console that CAN connect there means the policies are
# decoration. It runs from the console because that is the one pod in the
# namespace with an interpreter: the planes are distroless by design and have
# no shell to probe from.
if [ "$CONSOLE_READY" = 0 ]; then
  note "no console pod: cannot probe the policy store from inside the namespace"
else
  denied="$(inpod "
import socket
s = socket.socket(); s.settimeout(5)
try:
    s.connect(('policy-db', 5432)); print('REACHED')
except Exception:
    print('blocked')
")"
  case "$denied" in
    blocked) ok "default-deny holds (the console cannot reach the policy store)" ;;
    REACHED) bad "the console reached policy-db:5432: NetworkPolicy is not being enforced" ;;
    *)       note "the probe produced no answer ('$denied'), so this says nothing either way" ;;
  esac
fi

head_ "every plane answers"
out="$(inpod "
import os, urllib.request
for n,u in [('cloud',   'http://tokenfuse-cloud:8080/healthz'),
            ('gateway', 'http://tokenfuse-gateway:4100/healthz'),
            ('wardryx', 'http://wardryx:8090/healthz'),
            ('wardryx store', 'http://wardryx:8090/readyz'),
            ('idryx',   'http://idryx:8081/healthz'),
            ('console', 'http://127.0.0.1:7420/healthz')]:
    try:
        print(n, urllib.request.urlopen(u, timeout=6).status)
    except Exception as e:
        print(n, 'FAIL', e)
")"
echo "$out" | sed 's/^/  /'
grep -q FAIL <<<"$out" && bad "a plane did not answer" || ok "all five planes answer 200, and wardryx reaches its store"

head_ "the data the console governs"
# Each plane with ITS OWN credential. The money plane and the policy plane do
# not share one, and asking wardryx with the cloud's admin key gets a 401.
#
# This section used to do exactly that, and the way it failed is the reason it
# now reports a verdict. One raised exception ended the whole script before any
# print, `inpod` swallowed stderr, and the section rendered as a heading with
# nothing under it while the run still ended in "14 passed, 0 failed". Silence
# from a check reads as success to everyone including the person who wrote it.
# Measured on a live cluster 2026-08-02, where two of the five calls had been
# 401 for as long as the section has existed.
#
# So: every call is attempted, each failure is named, and the section fails the
# run instead of disappearing from it. That is invariant 5 of this repo, which
# says a verification check must be able to fail.
gov="$(inpod "
import os, urllib.request, json
def g(host, path, key=''):
    h = {'Authorization': 'Bearer ' + os.environ.get(key,'')} if key else {}
    return json.loads(urllib.request.urlopen(urllib.request.Request(host+path, headers=h), timeout=30).read())
CLOUD, POLICY = 'TOKENFUSE_CLOUD_ADMIN_KEY', 'WARDRYX_ADMIN_KEY'
got, bad = {}, []
for name, host, path, key in [
        ('runs',      'http://tokenfuse-cloud:8080', '/v1/runs',       CLOUD),
        ('alerts',    'http://tokenfuse-cloud:8080', '/v1/alerts',     CLOUD),
        ('policies',  'http://wardryx:8090',         '/v1/policies',   POLICY),
        ('approvals', 'http://wardryx:8090',         '/v1/approvals',  POLICY),
        ('identities','http://idryx:8081',           '/api/identities', ''),
        ('risk',      'http://idryx:8081',           '/api/risk',       '')]:
    try:
        got[name] = g(host, path, key) or []
    except Exception as e:
        bad.append('%s: %s' % (name, e))
if 'runs' in got and 'alerts' in got:
    print('  money    %d runs, \$%.2f settled, %d budget alerts' % (len(got['runs']), sum(r.get('spent_microusd',0) for r in got['runs'])/1e6, len(got['alerts'])))
if 'policies' in got:
    print('  policy   %d policies (%d console blocks), %d approvals' % (len(got['policies']), sum(1 for p in got['policies'] if p['id'].startswith('console-block')), len(got.get('approvals', []))))
if 'identities' in got:
    print('  identity %d identities' % len(got['identities']))
if got.get('risk'):
    levels = [a['level'] for a in got['risk']['agents']]
    print('  risk     %s; not looked at: %s' % (', '.join('%d %s' % (levels.count(l), l) for l in ('critical', 'high', 'elevated', 'unknown', 'baseline')), ', '.join(got['risk']['declared_out']) or 'nothing'))
for b in bad:
    print('  UNREACHABLE ' + b)
")"
if [ -z "$gov" ]; then
  bad "the console could not be asked what it governs at all: no output from the probe"
else
  echo "$gov" | sed 's/^/  /' | sed 's/^  //'
  if grep -q UNREACHABLE <<<"$gov"; then
    bad "the console cannot read one of the planes it governs"
  else
    ok "the console can read all three planes it governs"
  fi
fi

# Reading the planes is still not the bus. The console keeps its history in
# a store it has to CREATE at startup; with TAIPAN_HOME pointed at a root-owned
# config mount it could not, logged one line and served on with an empty Bus
# Explorer, on every cluster from 2026-08-31 to 2026-09-14, and every check
# above was green throughout (genaryx#71, #82). The console's own startup line
# is the only place this shows, so it is read here, from the pod's log.
console_log="$(kc logs deploy/genaryx-console --tail=200 2>/dev/null || true)"
if [ -z "$console_log" ]; then
  bad "the console's log could not be read, so whether its bus is live is unknown"
elif grep -q 'bus startup failed' <<<"$console_log"; then
  bad "the console's bus did not start: its Bus Explorer is empty (genaryx#71, #82; a console older than v1.1.1, or GENARYX_STATE_DIR not writable)"
elif grep -q 'bus LIVE' <<<"$console_log"; then
  ok "the console's bus is live"
else
  bad "the console's log carries neither 'bus LIVE' nor 'bus startup failed': the line this check reads has moved"
fi

head_ "the gateway's admin key is enforced"
# This one MUST fail to pass, exactly like the "not reachable from the host"
# shape used elsewhere in this suite: a gateway that answers /v1/runs to
# nobody in particular has reopened the routes TOKENFUSE_ALLOW_OPEN_OBS used
# to hold open on purpose. The key itself is read from the console's own
# environment, TOKENFUSE_GATEWAY_ADMIN_KEY, which is the same gateway_admin
# value from the stack-keys Secret the gateway enforces (10-planes.yaml,
# 20-console.yaml), not a value this script mints or copies on its own.
if [ "$CONSOLE_READY" = 0 ]; then
  note "no console pod: cannot probe the gateway's admin routes from inside the namespace"
else
  admin="$(inpod "
import os, urllib.request, urllib.error
def code(url, key=None):
    h = {'Authorization': 'Bearer ' + key} if key else {}
    try:
        return urllib.request.urlopen(urllib.request.Request(url, headers=h), timeout=10).status
    except urllib.error.HTTPError as e:
        return e.code
GATEWAY = 'http://tokenfuse-gateway:4100/v1/runs'
print('nokey', code(GATEWAY))
print('withkey', code(GATEWAY, os.environ.get('TOKENFUSE_GATEWAY_ADMIN_KEY', '')))
")"
  echo "$admin" | sed 's/^/  /'
  nokey_code="$(echo "$admin" | awk '$1 == "nokey" { print $2 }')"
  withkey_code="$(echo "$admin" | awk '$1 == "withkey" { print $2 }')"
  case "$nokey_code" in
    401|403) ok "gateway refuses /v1/runs without the admin key ($nokey_code)" ;;
    *)       bad "gateway did not refuse /v1/runs without a key: got '$nokey_code', expected 401 or 403" ;;
  esac
  [ "$withkey_code" = 200 ] && ok "gateway serves /v1/runs with the admin key" \
    || bad "gateway did not serve /v1/runs with the admin key: got '$withkey_code', expected 200"
fi

head_ "files no scanner reads"
# One line a door (CLAUDE.md invariant 118); the launchers copy lib/ beside this file.
if . "$(dirname "${BASH_SOURCE[0]:-$0}")/lib/dlp-unread.sh" 2>/dev/null; then dlp_unread_told
else bad "what the gateways do with files no scanner reads is measured NOTHING: lib/dlp-unread.sh is not beside verify.sh"; fi

head_ "client keys and the identity map"
# identity/up.sh writes the gateway's client keys into the Secret
# gateway-client-keys and its identity map into the ConfigMap
# gateway-identity-map, then rolls the gateway by writing onto its pod template
# what it now reads: the map's sha256 and the Secret's resourceVersion. A Secret
# or ConfigMap changed by any other hand restarts nothing, and the gateway goes
# on with what it read at start while every object looks right. So the objects
# are compared with the template here, and while keys are on the running gateway
# is asked to refuse a metered call that carries none. Its own refusal is told
# from a provider's by the `x-fuse: unauthorized` header: a gateway that took no
# keys would forward the call, and the provider's 401 would read as a pass.
# CLAUDE.md invariant 39.
sha256_() { if command -v sha256sum >/dev/null 2>&1; then sha256sum | cut -d' ' -f1; else shasum -a 256 | cut -d' ' -f1; fi; }
id_ann_map="$(kc get deploy tokenfuse-gateway -o jsonpath='{.spec.template.metadata.annotations.taipanbox\.dev/identity-map-sha256}' 2>/dev/null)"
id_ann_keys="$(kc get deploy tokenfuse-gateway -o jsonpath='{.spec.template.metadata.annotations.taipanbox\.dev/client-keys-version}' 2>/dev/null)"
id_map_want=off
if kc get configmap gateway-identity-map -o name >/dev/null 2>&1; then
  id_map_want="$(kc get configmap gateway-identity-map -o jsonpath='{.data.identity\.json}' | sha256_)"
fi
id_keys_want=off
id_keys_on=0
id_minted=0
if kc get secret gateway-client-keys -o name >/dev/null 2>&1; then
  id_keys_on=1
  id_keys_want="$(kc get secret gateway-client-keys -o jsonpath='{.metadata.resourceVersion}')"
  [ "$(kc get secret gateway-client-keys -o jsonpath='{.metadata.labels.taipanbox\.dev/identity}')" = minted ] && id_minted=1
fi
if [ "${id_ann_map:-off}" != "$id_map_want" ]; then
  bad "the gateway was started on another identity map than ConfigMap gateway-identity-map holds (template ${id_ann_map:-off}, ConfigMap $id_map_want): run ./identity/up.sh"
elif [ "$id_map_want" = off ] && [ "$id_minted" = 1 ]; then
  bad "the client keys were minted by a deploy and their map is gone, so every key may speak as any agent: deploy again, or run ./identity/mint.sh, which puts it back (CLAUDE.md invariant 50)"
elif [ "$id_map_want" = off ]; then
  note "identity map: off, the operator's keys with no map (./identity/up.sh --identity-map-file turns it on)"
else
  ok "the gateway runs the identity map ConfigMap gateway-identity-map holds"
fi
# The MCP broker reads the same map (tokenfuse invariant 159) when the typed door runs it, and the deploy writes the map's
# sha256 onto its pod template as it does onto the gateway's. Nothing compared the two until now: a broker on an old map
# refuses or admits a key by a binding the gateway no longer holds.
if kc get deploy tokenfuse-mcp-broker -o name >/dev/null 2>&1; then
  id_bann="$(kc get deploy tokenfuse-mcp-broker -o jsonpath='{.spec.template.metadata.annotations.taipanbox\.dev/identity-map-sha256}' 2>/dev/null)"
  if [ "${id_bann:-off}" != "$id_map_want" ]; then
    bad "the MCP broker was started on another identity map than ConfigMap gateway-identity-map holds (template ${id_bann:-off}, ConfigMap $id_map_want): run ./identity/up.sh or deploy again"
  else
    ok "the MCP broker runs the identity map ConfigMap gateway-identity-map holds"
  fi
fi
if [ "${id_ann_keys:-off}" != "$id_keys_want" ]; then
  bad "the gateway was started on other client keys than Secret gateway-client-keys holds (template ${id_ann_keys:-off}, Secret $id_keys_want): run ./identity/up.sh"
elif [ "$id_keys_on" = 0 ]; then
  bad "the gateway has no client keys (Secret gateway-client-keys is missing), and it does not start without them: deploy again, or run ./identity/mint.sh or ./identity/up.sh (CLAUDE.md invariant 50)"
elif [ "$CONSOLE_READY" = 0 ]; then
  ok "the gateway runs the client keys Secret gateway-client-keys holds"
  note "no console pod: cannot ask the gateway to refuse a call with no client key"
else
  ok "the gateway runs the client keys Secret gateway-client-keys holds"
  idk="$(inpod "
import urllib.request, urllib.error
def ask(key):
    h = {'content-type': 'application/json', 'x-fuse-run-id': 'verify-client-keys'}
    if key:
        h['x-fuse-key'] = key
    body = b'{\"model\":\"probe\",\"max_tokens\":1,\"messages\":[{\"role\":\"user\",\"content\":\"probe\"}]}'
    try:
        r = urllib.request.urlopen(urllib.request.Request('http://tokenfuse-gateway:4100/v1/messages', data=body, headers=h), timeout=10)
        return r.status, r.headers.get('x-fuse', '')
    except urllib.error.HTTPError as e:
        return e.code, e.headers.get('x-fuse', '')
for name, key in (('nokey', ''), ('badkey', 'verify-not-a-client-key-0000000000')):
    code, fuse = ask(key)
    print(name, code, fuse or '-')
")"
  echo "$idk" | sed 's/^/  /'
  for probe in nokey badkey; do
    line="$(echo "$idk" | awk -v p="$probe" '$1 == p')"
    case "$line" in
      "$probe 401 unauthorized") ok "the gateway refuses a call with $( [ "$probe" = nokey ] && echo 'no client key' || echo 'an unknown client key') (401)" ;;
      *) bad "the gateway did not refuse a call with $( [ "$probe" = nokey ] && echo 'no client key' || echo 'an unknown client key'): got '${line#"$probe" }', expected 401 unauthorized from the gateway itself" ;;
    esac
  done
fi

head_ "each key speaks for one agent, per-key limits, a monthly budget per unit"
# CLAUDE.md invariant 102. A key the deploy minted speaks for the one agent it names, or it is
# one of the four process keys marked shared (drills, drills-broker, broker, costcrew); every
# unit of the map has a monthly budget, answered 402 past it; every key has per-key limits on
# the LLM doors, answered 429 over them. The limits are read from ConfigMap
# gateway-identity-settings, and the settings' digest on the pod template says the running
# gateway read the values the ConfigMap holds now. Nothing here spends: the calls that prove the
# refusals are security-tests.sh section 11d, which the gateway answers before any upstream.
if kc get configmap gateway-identity-settings -o name >/dev/null 2>&1; then
  id_rps="$(kc get configmap gateway-identity-settings -o jsonpath='{.data.key_rps}')"
  id_burst="$(kc get configmap gateway-identity-settings -o jsonpath='{.data.key_burst}')"
  id_conc="$(kc get configmap gateway-identity-settings -o jsonpath='{.data.key_concurrency}')"
  id_akeys="$(kc get configmap gateway-identity-settings -o jsonpath='{.data.agent_key_ids}')"
  id_budgets="$(kc get configmap gateway-identity-settings -o jsonpath='{.data.unit_budgets}')"
  id_set_want="$(printf '{"agent_key_ids":"%s","key_rps":"%s","key_burst":"%s","key_concurrency":"%s","unit_budgets":"%s"}' \
    "$id_akeys" "$id_rps" "$id_burst" "$id_conc" "$id_budgets" | sha256_)"
  id_set_ann="$(kc get deploy tokenfuse-gateway -o jsonpath='{.spec.template.metadata.annotations.taipanbox\.dev/identity-settings-sha256}' 2>/dev/null)"
  if [ -z "$id_rps" ] || [ -z "$id_burst" ] || [ -z "$id_conc" ]; then
    bad "ConfigMap gateway-identity-settings holds no per-key limits (key_rps '$id_rps', key_burst '$id_burst', key_concurrency '$id_conc'): deploy again, or run ./identity/mint.sh"
  elif [ "${id_set_ann:-off}" != "$id_set_want" ]; then
    bad "the gateway was started on other per-key limits or agent keys than ConfigMap gateway-identity-settings holds (template ${id_set_ann:-off}): deploy again, or run ./identity/mint.sh, which rolls it"
  else
    ok "per-key limits: $id_rps calls a second, a burst of $id_burst, $id_conc in flight, the values the running gateway read"
  fi
  id_gw_log="$(kc logs deploy/tokenfuse-gateway -c gateway 2>/dev/null | head -n 400)"
  if grep -q 'per-key limits' <<<"$id_gw_log"; then
    ok "the gateway's start-up says it holds the per-key limits on the LLM doors"
  elif grep -q 'tokenfuse gateway listening' <<<"$id_gw_log"; then
    bad "the gateway started without per-key limits (its start-up names none), so one leaked key can call as fast as it likes"
  else
    note "the gateway's start-up lines are no longer in its log, so its per-key limits are not read from there"
  fi
else
  bad "ConfigMap gateway-identity-settings is missing, so the gateway has no per-key limits and does not start: deploy again, or run ./identity/mint.sh (CLAUDE.md invariant 102)"
fi
if [ "$id_map_want" = off ]; then
  [ "$id_keys_on" = 0 ] || note "no identity map, so no key is bound to an agent and no unit has a monthly budget (./identity/up.sh --identity-map-file turns it on)"
elif [ "$CONSOLE_READY" = 0 ]; then
  note "no console pod: cannot read the identity map's key bindings and budgets"
else
  id_map_b64="$(kc get configmap gateway-identity-map -o jsonpath='{.data.identity\.json}' | base64 | tr -d '\n')"
  id_rule="$(inpod "
import base64, json
m = json.loads(base64.b64decode('$id_map_b64'))
shared_ok = {'drills', 'drills-broker', 'broker', 'costcrew'}
for k in m.get('keys', []):
    a = k.get('agents') or []
    one = len(a) == 1 and isinstance(a[0], str) and '*' not in a[0] and a[0].startswith('agent://')
    if k.get('key_id') == 'agents':
        print('retired', k.get('key_id'))
    elif one and not k.get('shared'):
        continue
    elif k.get('shared') is True and k.get('key_id') in shared_ok and a and not any(x in ('*', 'agent://*') for x in a):
        print('shared', k.get('key_id'))
    else:
        print('many', k.get('key_id'))
for u in m.get('units', []):
    b = u.get('budget_usd_month')
    print('budget' if not isinstance(b, bool) and isinstance(b, (int, float)) and b > 0 else 'nobudget', u.get('id'))
")"
  id_many="$(awk '$1 == "many" || $1 == "retired" { printf "%s ", $2 }' <<<"$id_rule")"
  id_nob="$(awk '$1 == "nobudget" { printf "%s ", $2 }' <<<"$id_rule")"
  id_nunits="$(awk '$1 == "budget" || $1 == "nobudget"' <<<"$id_rule" | wc -l | tr -d ' ')"
  if [ -z "$id_rule" ]; then
    bad "the console could not read the identity map, so its key bindings and budgets are unread"
  elif [ -n "$id_many" ] && [ "$id_minted" = 1 ]; then
    bad "a key the deploy minted may speak for more than one agent and is not a narrowed shared process key: $id_many(CLAUDE.md invariant 102)"
  elif [ -n "$id_many" ]; then
    note "the operator's map has keys that may speak for more than one agent: $id_many(a gateway from tokenfuse invariant 159 on refuses each unless it is marked shared)"
  else
    ok "each key speaks for one agent, or is a shared process key narrowed to the agents it serves ($(awk '$1 == "shared" { printf "%s ", $2 }' <<<"$id_rule"| sed 's/ $//'))"
  fi
  if [ -n "$id_nob" ] && [ "$id_minted" = 1 ]; then
    bad "a unit the deploy minted has no monthly budget: $id_nob(UNIT_BUDGETS, CLAUDE.md invariant 102)"
  elif [ -n "$id_nob" ]; then
    note "units of the operator's map with no monthly budget, held by no ceiling but the per-run one: $id_nob"
  elif [ -n "$id_rule" ]; then
    id_bsrc="${id_budgets:-figures from the operator}"
    ok "every unit of the identity map has a monthly budget ($id_nunits units, $id_bsrc)"
  fi
fi

# The typed risk signal's proxy (typed/mode.sh --typed-risk-signal) exports its own counters on 4331 (typryx v0.7.0): the
# decisions it could have signed and the ones that went to wardryx without a signal, by reason. Nothing admits a pod to that
# port by design (manifests/56), so they are read through the API server's service proxy. A proxy that runs and exports
# nothing is the case this exists for: its timeouts would pass as quiet.
if kc get deploy typryx-wardryx-proxy -o name >/dev/null 2>&1; then
  head_ "the typed risk signal's proxy exports its counters"
  if px="$(kc get --raw "/api/v1/namespaces/$NS/services/typryx-wardryx-proxy:metrics/proxy/metrics" 2>/dev/null)" \
      && grep -q '^typryx_proxy_decisions_total ' <<<"$px"; then
    ok "the typryx wardryx proxy exports its counters ($(sed -n 's/^typryx_proxy_decisions_total //p' <<<"$px" | head -n 1) decisions so far, ask timeout $(sed -n 's/^typryx_proxy_ask_timeout_seconds //p' <<<"$px" | head -n 1) s)"
  else
    bad "the typryx wardryx proxy exports no counters at /metrics on 4331 (service typryx-wardryx-proxy, port metrics): a timeout would not be seen, only felt as a hold with no signal"
  fi
fi

head_ "the console is reading a real environment, not fixtures"
# GOTCHAS 16: with no descriptor the bus serves DEMO fixtures and the Graph
# draws agents that do not exist. `kind` is the only thing that says so.
bus="$(kc exec deploy/genaryx-console -- sh -c 'echo' >/dev/null 2>&1; kc get cm stack-environment -o jsonpath='{.data}' 2>/dev/null | head -c 1)"
[ -n "$bus" ] && ok "an environment descriptor is mounted" \
  || bad "no stack-environment ConfigMap: the bus will run on demo fixtures"

# The trust domain is the one key the manifests deliberately ship invalid
# (invariant 14, GOTCHAS 90). Measured on GCP 2026-09-13: with the placeholder
# standing NOTHING else here goes red. Writers that take their agent id from
# the ConfigMap (finops runner, console) get sealed under
# `agent://set-me.invalid/...` with `foreign_trust_domain 0`, a signed history
# under a domain nobody owns; writers that carry their own id (the gateway's
# callers, the drills) are refused as foreign, the quiet night GOTCHAS 90
# describes. Neither is red anywhere else, which is why this line exists: the
# placeholder has to be red somewhere an operator looks, and this is where
# they look. `.invalid` is the RFC 2606 reserved TLD, so no real domain ends
# in it.
if domain="$(kc get cm stack-wiring -o jsonpath='{.data.TRAILRYX_TRUST_DOMAIN}' 2>&1)"; then
  case "$domain" in
    ""|*.invalid)
      bad "TRAILRYX_TRUST_DOMAIN is '${domain:-unset}': the record plane is sealing under a placeholder; pass --trust-domain to the deploy" ;;
    *) ok "trust domain is set: $domain" ;;
  esac
else
  bad "could not read ConfigMap stack-wiring, so the trust domain is unknown: $domain"
fi

if [ "$DO_FREEZE" = 1 ]; then
  head_ "freeze, restart, and check the freeze survived"
  AGENT="${AGENT:-agent://meridian.example/treasury/reconciliation-batch}"
  # This check has a PRECONDITION it never used to state: the agent has to be
  # frozen already, by somebody clicking Freeze in the console or by a policy
  # put through the admin API. It does not create the block itself, on purpose,
  # because what it is proving is that a block SOMEONE ELSE made survives.
  #
  # Without that precondition the probe answers "allow" both times and the old
  # code reported `the block did not survive`, which names a persistence bug
  # (GOTCHAS 14) that has not happened. Measured on the first GCP cluster,
  # 2026-07-26, on a cluster where nothing had ever been frozen: a clean stack
  # reported a failure, which is the most expensive kind of wrong.
  before="$(inpod "
import os, urllib.request, json
H={'Authorization':'Bearer ' + os.environ.get('WARDRYX_ADMIN_KEY',''),'Content-Type':'application/json'}
probe={'agent_id':'$AGENT','run_id':'verify-probe','model':'gpt-4o','est_cost_usd':0.42,'tool_names':['ledger_read'],'steps':3}
print(json.loads(urllib.request.urlopen(urllib.request.Request('http://wardryx:8090/v1/decide',data=json.dumps(probe).encode(),headers=H),timeout=15).read())['decision'])
")"
  echo "  before restart, the PDP says: $before"
fi

if [ "$DO_FREEZE" = 1 ] && [ "${before:-}" != "deny" ]; then
  note "nothing is frozen, so there is nothing for a restart to lose"
  echo "     Freeze $AGENT in the console (or PUT a policy that denies it) and"
  echo "     run this again. Reporting a pass here would prove nothing, and"
  echo "     reporting a failure would name a bug that has not happened."
  DO_FREEZE=0
fi

if [ "$DO_FREEZE" = 1 ]; then
  echo "  restarting the policy plane..."
  kc delete pod -l app=wardryx --wait=true >/dev/null 2>&1
  kc rollout status deploy/wardryx --timeout=180s >/dev/null 2>&1
  sleep 5
  after="$(inpod "
import os, urllib.request, json
H={'Authorization':'Bearer ' + os.environ.get('WARDRYX_ADMIN_KEY',''),'Content-Type':'application/json'}
probe={'agent_id':'$AGENT','run_id':'verify-probe-2','model':'gpt-4o','est_cost_usd':0.42,'tool_names':['ledger_read'],'steps':3}
r=json.loads(urllib.request.urlopen(urllib.request.Request('http://wardryx:8090/v1/decide',data=json.dumps(probe).encode(),headers=H),timeout=20).read())
print(r['decision'])
")"
  if [ "$after" = "deny" ]; then
    ok "the freeze survived a policy-plane restart"
  else
    bad "after the restart the PDP says '$after': the block did not survive (GOTCHAS 14)"
  fi
fi

head_ "the notifier"
# Opt-in, so "not deployed" is a correct deployment and not a failure: the
# operator was asked at install time and blank is a real answer.
if ! kc get deploy heraldyx >/dev/null 2>&1; then
  note "heraldyx is not deployed: this box was not asked to write to anyone"
else
  hready="$(kc get deploy heraldyx -o jsonpath='{.status.readyReplicas}' 2>/dev/null)"
  if [ "${hready:-0}" -ge 1 ]; then ok "the notifier is running"; else bad "heraldyx has no ready replica"; fi

  # The invariant made physical. heraldyx limits MESSAGES and never evidence,
  # and what holds that is not a promise in a README, it is this mount option.
  # Read off the LIVE spec rather than the file in git, because the cluster is
  # what an operator actually has.
  ro="$(kc get deploy heraldyx -o jsonpath='{.spec.template.spec.containers[0].volumeMounts[?(@.name=="events")].readOnly}' 2>/dev/null)"
  if [ "$ro" = "true" ]; then
    ok "the notifier mounts the event log read-only"
  else
    bad "heraldyx's events mount is not readOnly (got '${ro:-unset}'): it could write to the trail it reads"
  fi

  # Its own record, read by the process that owns it. The image has no shell,
  # so this is the only way to see the file without copying a volume out, and
  # the binary exits non-zero on a broken chain. An empty journal exits 0, so
  # reaching the failure branch means a real break rather than a quiet box.
  # The pod by selector, EXCLUDING anything wearing `role=security-probe`.
  #
  # `kc exec deploy/heraldyx` picks any pod matching the deployment's selector,
  # and the notifier's egress probe in security-tests.sh deliberately wears
  # `app: heraldyx`, because that label is how a NetworkPolicy selects it. So
  # while that probe exists, `deploy/heraldyx` can resolve to a pod running the
  # console image, and this check fails with
  # `exec: "/usr/local/bin/service": no such file or directory`, which reads
  # like the notifier is broken. Measured on a live cluster 2026-08-02.
  # Does this notifier have an INPUT at all. Asked as a configuration
  # question, not by looking at the log, because an empty log is ambiguous on
  # purpose: a fresh box that nothing has happened on yet looks exactly like a
  # box whose producers write nowhere. Measured on a live cluster 2026-08-02,
  # where the second was true and had been since the first deploy: the control
  # plane holds every detector worth mailing about and its exporter was never
  # given a path, so it wrote its incidents nowhere and heraldyx read an empty
  # directory for hours. Nothing here reported it.
  #
  # The state volume is the other half. It comes up root-owned, and without
  # fsGroup a process running as 65532 cannot write a file in it, which stays
  # invisible until the first event arrives and then costs the read offset and
  # the dedup counters on every restart.
  exporters=0
  for d in tokenfuse-cloud tokenfuse-gateway wardryx; do
    kc get deploy "$d" >/dev/null 2>&1 || continue
    # Three ways a plane can be told, and all three are read from the LIVE,
    # EFFECTIVE fields: a variable of its own, a serve flag (wardryx takes the
    # path as an argument), or `envFrom` the stack-wiring ConfigMap, which is
    # how the gateway gets it. Checking only a deployment's own env reports the
    # gateway as silent when it is not, and a check that cries wolf teaches an
    # operator to skip the section it lives in.
    #
    # Never `get -o yaml | grep`. That output carries
    # kubectl.kubernetes.io/last-applied-configuration, which is the full text
    # of a PREVIOUS manifest, so a variable that was applied once and removed
    # since still matches and the check passes on configuration that is no
    # longer there. Measured 2026-08-02: this check was written that way and
    # reported the exporter wired seconds after it had been deleted from the
    # deployment. See ../GOTCHAS.md, item 72.
    wired=0
    names="$(kc get deploy "$d" -o jsonpath='{range .spec.template.spec.containers[*].env[*]}{.name}{"\n"}{end}' 2>/dev/null)"
    args="$(kc get deploy "$d" -o jsonpath='{.spec.template.spec.containers[*].args}' 2>/dev/null)"
    froms="$(kc get deploy "$d" -o jsonpath='{range .spec.template.spec.containers[*].envFrom[*]}{.configMapRef.name}{"\n"}{end}' 2>/dev/null)"
    case "$names" in *EVENTS_PATH*) wired=1 ;; esac
    case "$args"  in *"/var/lib/stack/events/"*.ndjson*) wired=1 ;; esac
    if [ "$wired" = 0 ]; then
      case "$froms" in
        *stack-wiring*)
          grep -q 'EVENTS_PATH' <<<"$(kc get configmap stack-wiring -o jsonpath='{.data}' 2>/dev/null)" && wired=1 ;;
      esac
    fi
    if [ "$wired" = 1 ]; then
      exporters=$((exporters + 1))
    elif [ "$d" = tokenfuse-cloud ]; then
      # Not a note. This is the plane every incident worth mailing about comes
      # from: budget_exhausted, sustained_loop, fanout_explosion, spend_spike,
      # budget_threshold. Unwired, the notifier is installed, healthy, mounted,
      # authenticated to a mail server, and structurally incapable of ever
      # sending an alert. That is the exact state this cluster shipped in.
      bad "$d writes no agent-events: every incident the notifier exists for is detected there, so it can never send an alert"
    else
      note "$d writes no agent-events: nothing it detects can reach the notifier"
    fi
  done
  if [ "$exporters" -ge 1 ]; then
    ok "$exporters plane(s) are configured to write the shared event log"
  else
    bad "no plane writes the event log: the notifier has no input and will never send anything"
  fi

  fsg="$(kc get deploy heraldyx -o jsonpath='{.spec.template.spec.securityContext.fsGroup}' 2>/dev/null)"
  if [ -n "$fsg" ]; then
    ok "the notifier's state volume is writable by it (fsGroup $fsg)"
  else
    bad "heraldyx has no fsGroup: its state volume comes up root-owned, so read offsets and dedup counters cannot survive a restart"
  fi

  hpod="$(kc get pod -l 'app=heraldyx,role!=security-probe' -o jsonpath='{.items[0].metadata.name}' 2>/dev/null)"

  # Its own view of its input, against what is actually on the volume. Both
  # halves matter: a notifier watching nothing looks exactly like a quiet fleet
  # from every other angle, and this deployment has now produced that state
  # twice for two unrelated reasons (nothing writing the log, GOTCHAS earlier
  # today; and a shared volume failing stat on its own mount point while
  # listing its contents, GOTCHAS 74).
  if [ -n "$hpod" ] && [ "$CONSOLE_READY" = 1 ]; then
    watching="$(kc logs "$hpod" --tail=50 2>/dev/null | grep -o 'watching [0-9]* file(s)' | tail -1 | awk '{print $2}')"
    present="$(inpod "import glob; print(len(glob.glob('/var/lib/stack/events/*.ndjson')))")"
    # An ABSENT count and a count of zero are different answers, and this
    # check treated them as one. Measured on a live cluster 2026-08-03: a
    # notifier deliberately installed without mail printed no "watching" line
    # at all (fixed in heraldyx, which now reports what it reads whether or not
    # it can send), and this said it "sees none of the 3 event logs that
    # exist". It saw all three. A check must not report a state it did not
    # observe, which is GOTCHAS 73's rule pointed the other way.
    case "${watching:-}" in
      "") note "this notifier build does not report what it watches: nothing to compare against the ${present:-0} log(s) on the volume" ;;
      *)
        if [ "${watching:-0}" = 0 ] && [ "${present:-0}" -gt 0 ]; then
          bad "the notifier sees none of the ${present} event log(s) that exist: its mount answers but its directory does not (GOTCHAS 74)"
        elif [ "${watching:-0}" -lt "${present:-0}" ]; then
          note "the notifier watches ${watching} of ${present} event log(s): a file may have appeared since it last resolved"
        else
          ok "the notifier watches all ${present} event log(s) that exist"
        fi ;;
    esac
  fi
  if [ -z "$hpod" ]; then
    bad "heraldyx has no pod outside the security probe"
  elif jout="$(kc exec "$hpod" -- /usr/local/bin/service --journal 2>&1)"; then
    echo "$jout" | sed 's/^/    /'
    ok "the dispatch record is intact"
  else
    echo "$jout" | sed 's/^/    /'
    bad "heraldyx reports its own record is not intact"
  fi
fi

head_ "result"
if [ "${warn:-0}" -gt 0 ]; then
  printf '  %d passed, %d failed, %d noted\n\n' "$pass" "$fail" "$warn"
else
  printf '  %d passed, %d failed\n\n' "$pass" "$fail"
fi
exit "$fail"
