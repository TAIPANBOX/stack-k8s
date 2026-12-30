#!/usr/bin/env bash
# CLAUDE.md invariants 113, 114 and 117 on a real cluster: one held tool call from the hold to its one pass, with the floor that asks
# for the arguments to be opened (invariant 83), the gateway's call trace read from the console's own pod,
# and an agent's risk level on the bus after the gateway refused it a tool.
#
# Run by the job `held-call` of .github/workflows/per-agent-keys.yml on a GitHub-hosted runner with k3s on it, or by hand
# where kubectl reaches an EMPTY k3s cluster on this machine. Spends nothing: the gateway answers from tokenfuse's own
# stub and holds no provider key, and typryx runs on its stub backend (typed/mode.sh --with-typed), so no call here has a
# provider to reach.
#
# The order is a launcher's: the hold's guard on the empty cluster, the apply, the mints (client keys, approver key, preview
# key), the typed plane with its broker, the hold's settle. Each is the launchers' own library, sourced. The objects are the
# manifests' (objects.py says what differs). The walk is held-call.py, beside this file.
set -uo pipefail
cd "$(dirname "$0")/../.." || exit 2
NS=agent-stack
TD=site-a.example
fail=0
W="$(mktemp -d)" || exit 2
PF=0
trap '[ "$PF" -gt 0 ] && kill "$PF" 2>/dev/null; rm -rf "$W"' EXIT
step() { printf '\n== %s\n' "$*"; }
ok() { printf 'ok   %s\n' "$*"; }
bad() { printf 'FAIL %s\n' "$*"; fail=1; }
stop() { bad "$*"; echo "RUN_EXIT=1"; exit 1; }
kc() { kubectl -n "$NS" "$@"; }
kubectl get nodes >/dev/null 2>&1 || { echo "no cluster reachable through KUBECONFIG: measured NOTHING"; exit 2; }
if kubectl get namespace "$NS" >/dev/null 2>&1; then echo "namespace $NS exists: this starts from an empty cluster only. measured NOTHING"; exit 2; fi

step "a launcher's order, on an empty cluster"
TRACES_DIR="$(mktemp -d /tmp/gateway-traces.XXXXXX)" && chmod 0777 "$TRACES_DIR" || exit 2
export TRACES_DIR
( umask 077; python3 evidence/held-call-k3s/objects.py "$TD" >"$W/objects.json" ) || stop "could not build the objects"
if grep -qE 'sk-ant|TOKENFUSE_UPSTREAM' "$W/objects.json"; then stop "an object of this run names a provider"; fi
mkdir "$W/keys"
cat >"$W/launch.sh" <<'SH'
set -euo pipefail
W="$1"; ROOT="$PWD"
die() { printf '!! %s\n' "$*" >&2; exit 1; }
note() { printf '   %s\n' "$*"; }
say() { printf '>> %s\n' "$*"; }
k_() { eval "kubectl $1"; }
for l in gen secret-doc approver-mint preview-mint site-facts tool-hold; do . "lib/$l.sh"; done
tool_hold_guard
kubectl apply -f "$W/objects.json" >/dev/null
tool_hold_fresh_mark
kubectl -n agent-stack wait --for=condition=complete job/bus-owner --timeout=180s >/dev/null
( ROOT="$W/keys" AGENT_KEYS=alpha bash evidence/per-agent-keys-k3s/deploy-path.sh "$ROOT" )
approver_mint_settle
preview_mint_settle
site_facts_settle "https://console.$TRUST_DOMAIN"
gw="$(kubectl -n agent-stack get secret gateway-client-keys -o jsonpath='{.data.client_keys}')"
printf '\n%s\n' "$gw" | ./typed/mode.sh door-secrets --with-typed --have "" --trust-domain "$TRUST_DOMAIN" \
  | kubectl -n agent-stack create -f - >/dev/null
./typed/mode.sh render --with-typed | kubectl apply -f - >/dev/null
tool_hold_settle
SH
TRUST_DOMAIN="$TD" bash "$W/launch.sh" "$W" >"$W/launch.out" 2>&1; rc=$?
sed 's/^/   | /' "$W/launch.out"
[ "$rc" = 0 ] || stop "the deploy ended with $rc"
for d in statefulset/policy-db deployment/vouchryx deployment/wardryx deployment/idryx deployment/tokenfuse-gateway deployment/typryx deployment/tokenfuse-mcp-broker deployment/genaryx-console; do
  kc rollout status "$d" --timeout=300s >/dev/null 2>&1 || {
    kc describe "$d" | tail -15; kc logs "$d" --all-containers | head -60
    echo "-- the container before it, if it was restarted"; kc logs "$d" --all-containers --previous 2>/dev/null | head -80
    kc get pods -o jsonpath='{range .items[*]}{.metadata.name}{" "}{range .status.containerStatuses[*]}{.name}{" restarts "}{.restartCount}{" last "}{.lastState}{"; "}{end}{"\n"}{end}'
    stop "$d did not come up"; }
done
ok "the policy and identity planes, the gateway, the broker, typryx on its stub and the console are up"
floor="$(kc get configmap wardryx-tool-hold -o jsonpath='{.data.tool-hold\.yaml}')"
grep -q '^  require_preview: true$' <<<"$floor" && ok "the floor of this new cluster asks for the arguments to be opened (invariant 83)" \
  || stop "the floor of a new cluster does not ask for the argument preview"

step "one held call, walked"
mkdir -m 0700 "$W/box" "$W/box/drills" "$W/box/approver" "$W/box/approver-public"
part() { kc get "$1" "$2" -o go-template="{{index .data \"$3\"}}"; }
( umask 077
  part secret drills-broker-key broker_key | base64 -d >"$W/box/drills/broker.key"
  part secret console-approver-key approver.pem | base64 -d >"$W/box/approver/approver.pem"
  part configmap wardryx-approver-jwks approver-jwks.json >"$W/box/approver-public/approver-jwks.json" ) || stop "could not read the keys of this cluster"
forward() { # SERVICE LOCAL REMOTE
  [ "$PF" -gt 0 ] && kill "$PF" 2>/dev/null
  kc port-forward "svc/$1" "$2:$3" >"$W/pf.log" 2>&1 &
  PF=$!
  for _ in $(seq 30); do python3 -c 'import socket, sys; socket.create_connection(("127.0.0.1", int(sys.argv[1])), 1)' "$2" 2>/dev/null && return 0; sleep 1; done
  stop "no port-forward to $1: $(tail -1 "$W/pf.log")"
}
forward tokenfuse-mcp-broker 14200 4200
if BROKER_URL=http://127.0.0.1:14200/mcp RELAY="kubectl -n $NS exec -i deploy/genaryx-console -c console --" \
  python3 evidence/held-call-k3s/held-call.py "$W/box"; then
  ok "held, approved by a person who saw it, passed once"
else
  bad "the walk of a held call stopped"
  for d in tokenfuse-mcp-broker wardryx typryx; do kc logs "deploy/$d" --all-containers --tail=80 2>&1 | sed "s/^/   $d | /"; done
fi
if BROKER_URL=http://127.0.0.1:14200/mcp python3 evidence/held-call-k3s/risk-level.py asked "$W/box/drills/broker.key" "https://console.$TD"; then
  ok "the broker names the console's address (invariant 117)"
else
  bad "a held call names no address to approve it at"
fi

step "the gateway's call trace, read by the console"
# deploy/... execs into the pod that is there; a rollout has ended before each of these.
console() { kc exec deploy/genaryx-console -c console -- "$@" 2>&1; }
[ -z "$(console printenv TOKENFUSE_DATA_DIR)" ] && ok "by default the console names no trace directory" || bad "the console names a trace directory before there is one"
./traces/up.sh >"$W/traces.out" 2>&1; rc=$?
sed 's/^/   traces\/up.sh | /' "$W/traces.out"
[ "$rc" = 0 ] && grep -q '^the console reads it, read only$' "$W/traces.out" || bad "traces/up.sh did not give the console the trace (exit $rc)"
forward tokenfuse-gateway 14100 4100
python3 - "$W/keys/agent-keys/alpha" "agent://$TD/agents/alpha" <<'PY' || bad "the stub gateway did not answer the call the trace is read for"
import json, sys, urllib.request
h = {"content-type": "application/json", "x-fuse-key": open(sys.argv[1]).read().strip(), "x-fuse-run-id": "trace-1", "x-fuse-agent-id": sys.argv[2]}
b = {"model": "claude-haiku-5-5", "max_tokens": 16, "messages": [{"role": "user", "content": "probe"}]}
urllib.request.urlopen(urllib.request.Request("http://127.0.0.1:14100/v1/messages", data=json.dumps(b).encode(), headers=h), timeout=15)
PY
sleep 4   # the gateway writes a file every two seconds
got="$(console tokenfuse sql "select run_id, count(*) as n from calls where run_id = 'trace-1' group by run_id")"
sed 's/^/   | /' <<<"$got"
grep -q 'trace-1' <<<"$got" && ok "the console, uid $(console id -u), reads the call the gateway wrote" || bad "the console does not read the gateway's call"
if console touch /var/lib/stack/traces/gateway/x >/dev/null; then bad "the console can write in the gateway's trace"; else ok "and cannot write there"; fi
./traces/down.sh >/dev/null 2>&1
[ -z "$(console printenv TOKENFUSE_DATA_DIR)" ] && ok "traces/down.sh puts the console back" || bad "traces/down.sh leaves the console naming the trace"

step "the risk level of an agent, on the bus and in the API"
ALPHA="agent://$TD/agents/alpha"
BUS=/var/lib/stack/events/idryx-risk.ndjson
levels() { # what the bus says of alpha, a record a line: level, the level before it, reasons
  console cat "$BUS" | python3 -c '
import json, sys
for l in sys.stdin:
    try: e = json.loads(l)
    except ValueError: continue
    if e.get("type") == "agent_risk" and e.get("agent_id") == sys.argv[1]:
        print(e["data"]["level"], e["data"].get("previous", "-"), ",".join(e["data"]["reasons"]) or "-", "refresh" if e["data"]["refresh"] else "change")' "$ALPHA"
}
rises() { # waits up to a minute, four readings of the sources, for a level of alpha that stands on the refused tool
  for _ in $(seq 12); do grep -q '^high .*tainted_agent:high' <<<"$(levels)" && return 0; sleep 5; done
  return 1
}
forward tokenfuse-gateway 14100 4100
if GATEWAY_URL=http://127.0.0.1:14100 python3 evidence/held-call-k3s/risk-level.py taint "$W/keys/agent-keys/alpha" "$ALPHA" && rises; then
  ok "an agent refused a tool after it read the web is high on the bus within a minute"
else
  bad "no level on the bus stands on the refused tool"; kc logs deploy/idryx --tail=40 2>&1 | sed 's/^/   idryx | /'
fi
levels | sed 's/^/   | /'
api="$(console python3 -c '
import json, sys, urllib.request
r = json.load(urllib.request.urlopen("http://idryx:8081/api/risk", timeout=20))
print(r["schema"], next((a["level"] for a in r["agents"] if a["agent"] == sys.argv[1]), "none"), ",".join(sorted(r["declared_out"])))' "$ALPHA")"
echo "   | $api"
[ "$api" = "idryx.risk/v1 high egress,mcp,permissions,registry,skills" ] && ok "the API the console reads says the same, and names the five planes nobody feeds" || bad "the API and the bus disagree, or a plane is not declared out"
before="$(levels | grep -c .)"
kc rollout restart deployment/idryx >/dev/null && kc rollout status deployment/idryx --timeout=180s >/dev/null 2>&1 || bad "idryx does not come back"
sleep 35   # two readings of the sources by the new process
[ "$(levels | grep -c .)" = "$before" ] && ok "a restart of idryx repeats no level" || bad "a restart of idryx wrote alpha's level again"
# While the old pod still held the file the new one says so once, and again when it has taken over: the last word counts.
said="$(kc logs deploy/idryx --tail=60 2>&1 | grep 'the risk levels are' | tail -n 1)"
case "$said" in *"not on the bus"*) bad "idryx cannot write its journal: $said" ;; *) ok "and idryx writes its journal" ;; esac

echo
echo "RUN_EXIT=$fail"
exit "$fail"
