#!/usr/bin/env bash
# CLAUDE.md invariant 99 and GOTCHAS 171, on a real cluster: the launcher's peer settings, its check that
# vouchryx loaded them, and its recovery paths, run against vouchryx itself on k3s.
#
# Run by .github/workflows/vouchryx-federation.yml on a GitHub-hosted runner with k3s installed on it (the
# version install.sh pins), or by hand on any machine whose kubectl reaches an empty k3s cluster.
# KUBECONFIG must point at that cluster. Spends nothing on a public repository's standard runner.
#
# The deploy path is the launchers' own code, sourced, not a copy: lib/vouchryx-mint.sh and
# lib/vouchryx-federation.sh, with k_ running kubectl on this machine instead of over ssh. The status
# check is verify.sh's own vouchryx-loaded block, cut out of verify.sh and run beside a copy of
# lib/vouchryx-federation.sh, the layout the launchers copy to the first node.
#
# Objects, all built FROM THIS TREE'S MANIFESTS, changing only what one node needs:
#   - the namespace (00-base.yaml), as shipped, Pod Security restricted;
#   - stack-events on the cluster's default class, ReadWriteOnce (one node), and the bus owner (11-bus.yaml);
#   - everything in 54-delegation.yaml, as shipped: vouchryx at its pinned digest, its claim, Service and policies;
#   - stack-wiring with the one key the deploy path reads, the trust domain;
#   - two stand-in doors named as the consumers the settle restarts (tokenfuse-gateway, wardryx): busybox,
#     reading VOUCHRYX_ISSUER from vouchryx-federation exactly as the real doors do, and printing it.
#
# Four scenarios, each with its controls:
#   1. a fresh deploy with a peer site, run again unchanged, and run a third time naming nothing;
#   2. a bad peer key set (no kid, a number for x, a private member) and an upper-case peer agent: the deploy
#      fails loudly before anything is written, and vouchryx stays up, unrestarted, on the registry it had;
#   3. a run cut short after vouchryx took new settings, then a deploy back to the settings before it: every
#      consumer is restarted again and vouchryx ends on the settings in force (GOTCHAS 171, review item S2);
#   4. a key set broken behind the deploy's back: vouchryx refuses to start, the status check and the deploy
#      both fail loudly, and VOUCHRYX_PEER_ISSUER=none brings vouchryx back.
# Prints RUN_EXIT=0 only when every check held.
#
# VXF_LIB names another lib/vouchryx-federation.sh to deploy with; the workflow passes the one from before
# GOTCHAS 171's fix, on a second empty cluster, and requires that run to go red, or the checks prove nothing.
# VXF_DELEGATION names the manifests/54-delegation.yaml to apply with it. The library writes the ConfigMap keys that
# manifest reads, so an old library needs the manifest of its own commit: beside a newer one vouchryx does not start,
# and the run is red for a reason that says nothing about the library.
set -uo pipefail
cd "$(dirname "$0")/../.."
ROOT="$PWD"
NS=agent-stack
TD=site-a.example
VXF_LIB="${VXF_LIB:-$PWD/lib/vouchryx-federation.sh}"
VXF_DELEGATION="${VXF_DELEGATION:-manifests/54-delegation.yaml}"
[ -r "$VXF_DELEGATION" ] || { echo "VXF_DELEGATION names no readable file: measured NOTHING"; echo "RUN_EXIT=2"; exit 2; }
[ -r "$VXF_LIB" ] || { echo "VXF_LIB names no readable file: measured NOTHING"; echo "RUN_EXIT=2"; exit 2; }
OWN=https://vouchryx.site-a.example
PEER=https://vouchryx.site-b.example
fail=0
W="$(mktemp -d)" || { echo "RUN_EXIT=2"; exit 2; }
trap 'rm -rf "$W"' EXIT
step() { printf '\n== %s\n' "$*"; }
ok() { printf 'ok   %s\n' "$*"; }
bad() { printf 'FAIL %s\n' "$*"; fail=1; }
kc() { kubectl -n "$NS" "$@"; }

kubectl get nodes >/dev/null 2>&1 || { echo "no cluster reachable through KUBECONFIG: measured NOTHING"; echo "RUN_EXIT=2"; exit 2; }
if kubectl get namespace "$NS" >/dev/null 2>&1; then
  echo "namespace $NS already exists: this run starts from an empty cluster only. measured NOTHING"; echo "RUN_EXIT=2"; exit 2
fi

# ---- objects, from manifests/ ----
step "objects, derived from manifests/"
python3 - "$TD" "$VXF_DELEGATION" >"$W/objects.json" <<'PY' || { echo "could not build the objects: measured NOTHING"; echo "RUN_EXIT=2"; exit 2; }
import json, sys
sys.path.insert(0, "scripts/lib")
import miniyaml
td = sys.argv[1]
def load(p): return [d for d in miniyaml.load_all(open(p).read()) if isinstance(d, dict)]
def find(ds, kind, name): return next(d for d in ds if d.get("kind") == kind and d["metadata"]["name"] == name)
base = load("manifests/00-base.yaml")
out = [find(base, "Namespace", "agent-stack")]
ev = find(base, "PersistentVolumeClaim", "stack-events")
ev["spec"].pop("storageClassName", None); ev["spec"]["accessModes"] = ["ReadWriteOnce"]
out.append(ev)
bus = load("manifests/11-bus.yaml")
out += bus
out += load(sys.argv[2])
out.append({"apiVersion": "v1", "kind": "ConfigMap", "metadata": {"name": "stack-wiring", "namespace": "agent-stack"},
            "data": {"TRAILRYX_TRUST_DOMAIN": td}})
busybox = find(bus, "Job", "bus-owner")["spec"]["template"]["spec"]["containers"][0]["image"]
for app in ("tokenfuse-gateway", "wardryx"):
    out.append({"apiVersion": "apps/v1", "kind": "Deployment",
                "metadata": {"name": app, "namespace": "agent-stack", "labels": {"app": app, "stand-in": "door"}},
                "spec": {"replicas": 1, "selector": {"matchLabels": {"app": app}},
                         "template": {"metadata": {"labels": {"app": app, "stand-in": "door"}},
                                      "spec": {"automountServiceAccountToken": False,
                                               "securityContext": {"runAsNonRoot": True, "runAsUser": 65534, "runAsGroup": 65534,
                                                                   "seccompProfile": {"type": "RuntimeDefault"}},
                                               "terminationGracePeriodSeconds": 1,
                                               "containers": [{"name": "door", "image": busybox,
                                                               "command": ["sh", "-c", 'echo "issuer $VOUCHRYX_ISSUER"; exec sleep 1000000'],
                                                               "env": [{"name": "VOUCHRYX_ISSUER", "valueFrom": {"configMapKeyRef": {"name": "vouchryx-federation", "key": "issuer"}}}],
                                                               "securityContext": {"allowPrivilegeEscalation": False, "readOnlyRootFilesystem": True,
                                                                                   "capabilities": {"drop": ["ALL"]}},
                                                               "resources": {"limits": {"memory": "16Mi"}}}]}}}})
print(json.dumps({"apiVersion": "v1", "kind": "List", "items": out}))
PY
python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print("\n".join(i["kind"]+" "+i["metadata"]["name"] for i in d["items"]))' "$W/objects.json"
VX_IMAGE="$(python3 -c 'import re,sys; m=re.search(r"ghcr\.io/taipanbox/vouchryx:v[0-9.]+@sha256:[0-9a-f]{64}", open(sys.argv[1]).read()); print(m.group(0) if m else "")' "$W/objects.json")"
[ -n "$VX_IMAGE" ] && ok "vouchryx is the image $VXF_DELEGATION pins: $VX_IMAGE" || bad "$VXF_DELEGATION names no pinned vouchryx image"

kubectl apply -f "$W/objects.json" >/dev/null || { bad "apply"; echo "RUN_EXIT=1"; exit 1; }
kc wait --for=condition=complete job/bus-owner --timeout=180s >/dev/null && ok "the bus owner made the bus" \
  || { bad "the bus-owner Job did not complete"; kc logs job/bus-owner --tail=20; }

# ---- the peer key sets: real P-256 public keys, and the bad shapes ----
python3 - "$W" <<'PY' || { echo "could not make the key sets: measured NOTHING"; echo "RUN_EXIT=2"; exit 2; }
import base64, json, pathlib, subprocess, sys
w = pathlib.Path(sys.argv[1])
b64 = lambda b: base64.urlsafe_b64encode(b).rstrip(b"=").decode()
def point(name):
    key = w / (name + ".pem")
    subprocess.run(["openssl", "ecparam", "-name", "prime256v1", "-genkey", "-noout", "-out", str(key)], check=True, capture_output=True)
    der = subprocess.run(["openssl", "ec", "-in", str(key), "-pubout", "-outform", "DER"], check=True, capture_output=True).stdout
    key.unlink()
    pt = der[-65:]
    return b64(pt[1:33]), b64(pt[33:])
x1, y1 = point("b1"); x2, y2 = point("b2")
sets = {
    "peer-b1": {"keys": [{"kty": "EC", "crv": "P-256", "x": x1, "y": y1, "kid": "site-b-1", "use": "sig", "alg": "ES256"}]},
    "peer-b2": {"keys": [{"kty": "EC", "crv": "P-256", "x": x2, "y": y2, "kid": "site-b-2", "use": "sig", "alg": "ES256"}]},
    "bad-nokid": {"keys": [{"kty": "EC", "crv": "P-256", "x": x1, "y": y1}]},
    "bad-xnum": {"keys": [{"kty": "EC", "crv": "P-256", "x": 5, "y": y1, "kid": "site-b-1"}]},
    "bad-private": {"keys": [{"kty": "EC", "crv": "P-256", "x": x1, "y": y1, "kid": "site-b-1", "d": x2}]},
}
for name, s in sets.items():
    (w / (name + ".json")).write_text(json.dumps(s))
PY

# ---- the deploy path: the launchers' own libraries, sourced ----
cat >"$W/deploy.sh" <<'EOF'
#!/usr/bin/env bash
# What deploy.sh runs for the issuer, in its order: the check before anything is installed, the mint, the settle.
set -euo pipefail
CHECKOUT="$1"
VXF_LIB="$2"
die() { printf '!! %s\n' "$*" >&2; exit 1; }
note() { printf '   %s\n' "$*"; }
# One string, as the launchers' runner over ssh takes it. CUT_AT makes the command naming it fail, the way a
# dropped ssh session or a stopped deploy would, to cut a run short at that point.
k_() {
  if [ -n "${CUT_AT:-}" ] && [[ "$1" == *"$CUT_AT"* ]]; then printf 'cut short at: kubectl %s\n' "$1" >&2; return 1; fi
  eval "kubectl $1"
}
. "$CHECKOUT/lib/secret-doc.sh"
. "$CHECKOUT/lib/vouchryx-mint.sh"
. "$VXF_LIB"
vouchryx_federation_check "$CHECKOUT"
vouchryx_mint_settle
vouchryx_federation_settle
EOF
DEPLOY_RC=0
# deploy LABEL [VAR=VALUE ...]: one deploy, with only the variables named; its output is printed indented.
deploy() {
  local label="$1"; shift
  printf -- '-- deploy: %s\n' "$label"
  env -u VOUCHRYX_ISSUER -u VOUCHRYX_PEER_ISSUER -u VOUCHRYX_PEER_JWKS_FILE -u VOUCHRYX_PEER_AGENTS -u CUT_AT \
    ROOT="$W" TRUST_DOMAIN="$TD" "$@" bash "$W/deploy.sh" "$ROOT" "$VXF_LIB" >"$W/out" 2>&1
  DEPLOY_RC=$?
  sed 's/^/   | /' "$W/out"
  printf '   exit %s\n' "$DEPLOY_RC"
}
# The node's layout for the status check: verify.sh's own block, beside lib/vouchryx-federation.sh.
mkdir -p "$W/node/lib"
cp lib/vouchryx-federation.sh "$W/node/lib/"
python3 - "$W/node/status.sh" <<'PY' || { echo "verify.sh has no vouchryx-loaded block: measured NOTHING"; echo "RUN_EXIT=2"; exit 2; }
import re, sys
m = re.search(r"(?ms)^# vouchryx-loaded: begin\n(.*?)^# vouchryx-loaded: end\n", open("verify.sh").read())
if not m:
    sys.exit(1)
open(sys.argv[1], "w").write(
    'NS=agent-stack\nKUBECTL=kubectl\n'
    'ok() { echo "status ok   $*"; }\nbad() { echo "status FAIL $*"; }\nnote() { echo "status note $*"; }\n'
    'kc() { $KUBECTL -n "$NS" "$@"; }\n' + m.group(1))
PY
status() { ( cd "$W/node" && bash ./status.sh ) 2>&1 | tee "$W/status"; }

# The uid of the one Running, ready, not deleting pod of an app; empty when there is none.
live_pod() { kc get pods -l "app=$1" -o json | python3 -c '
import json, sys
for p in json.load(sys.stdin)["items"]:
    st = p.get("status", {})
    if p["metadata"].get("deletionTimestamp") or st.get("phase") != "Running":
        continue
    if all(c.get("ready") for c in st.get("containerStatuses", [])):
        print(p["metadata"]["uid"]); break'; }
# What the running vouchryx loaded, as N/M from its own start line.
vx_loaded() { kc logs deployment/vouchryx -c vouchryx 2>/dev/null \
  | sed -n 's/.*grant is open: \([0-9][0-9]*\) agent(s) enrolled, \([0-9][0-9]*\) workload issuer(s).*/\1\/\2/p' | tail -1; }
door_issuer() { kc logs "deployment/$1" 2>/dev/null | sed -n 's/^issuer //p' | tail -1; }
cm() { kc get configmap "$1" -o jsonpath="{.data.$2}" 2>/dev/null; }
rv() { kc get configmap "$1" -o jsonpath='{.metadata.resourceVersion}' 2>/dev/null; }
settled() { kc rollout status deployment/vouchryx --timeout=180s >/dev/null 2>&1; for d in tokenfuse-gateway wardryx; do kc rollout status "deployment/$d" --timeout=120s >/dev/null 2>&1; done; }
expect_rc() { if [ "$DEPLOY_RC" "$1" 0 ]; then ok "$2"; else bad "$2 (exit $DEPLOY_RC)"; fi; }
expect_out() { if grep -qF -- "$1" "$W/out"; then ok "$2"; else bad "$2: the deploy did not say '$1'"; fi; }

A_AGENTS="agent://peer.$TD/forge-1=agent://site-b.example/agents/forge-1,agent://peer.$TD/forge-2=agent://site-b.example/agents/forge-2"
B_AGENTS="agent://peer.$TD/forge-1=agent://site-b.example/agents/forge-1"

# ---- 1. a fresh deploy with a peer site ----
step "1. a fresh deploy with a peer site"
deploy "fresh, with a peer and two peer agents" VOUCHRYX_ISSUER="$OWN" VOUCHRYX_PEER_ISSUER="$PEER" \
  VOUCHRYX_PEER_JWKS_FILE="$W/peer-b1.json" VOUCHRYX_PEER_AGENTS="$A_AGENTS"
expect_rc -eq "the fresh deploy ends green"
expect_out "vouchryx is up on the registry written: 3 agent(s), 1 workload issuer(s)" "the deploy asked vouchryx and it loaded 3 agents (1 enrolled + 2 peer) and 1 workload issuer (the peer)"
settled
[ "$(vx_loaded)" = "3/1" ] && ok "vouchryx's own start line: 3 agent(s), 1 workload issuer(s)" || bad "vouchryx's own start line reads '$(vx_loaded)', not 3/1"
[ "$(door_issuer tokenfuse-gateway)" = "$OWN" ] && ok "the gateway stand-in started on the issuer $OWN" || bad "the gateway stand-in reads issuer '$(door_issuer tokenfuse-gateway)'"
[ "$(door_issuer wardryx)" = "$OWN" ] && ok "the wardryx stand-in started on the issuer $OWN" || bad "the wardryx stand-in reads issuer '$(door_issuer wardryx)'"
A_SHA="$(cm vouchryx-federation applied_sha256)"
[ -n "$A_SHA" ] && ok "the settings are recorded as applied ($A_SHA)" || bad "applied_sha256 is empty after a fresh deploy"
status; grep -q '^status ok   vouchryx is up on the registry written: 3 agent(s), 1 workload issuer(s)' "$W/status" \
  && ok "the status check says vouchryx is up on the registry written" || bad "the status check did not pass"
VX1="$(live_pod vouchryx)"; GW1="$(live_pod tokenfuse-gateway)"

deploy "the same settings again (the second run is the real test)" VOUCHRYX_ISSUER="$OWN" VOUCHRYX_PEER_ISSUER="$PEER" \
  VOUCHRYX_PEER_JWKS_FILE="$W/peer-b1.json" VOUCHRYX_PEER_AGENTS="$A_AGENTS"
expect_rc -eq "the second deploy ends green"
[ "$(live_pod vouchryx)" = "$VX1" ] && [ "$(live_pod tokenfuse-gateway)" = "$GW1" ] && ok "nothing was restarted: the same vouchryx and gateway pods" || bad "an unchanged deploy restarted vouchryx or a door"
deploy "naming nothing: every setting is kept"
expect_rc -eq "a deploy naming nothing ends green"
[ "$(cm vouchryx-federation issuer)" = "$OWN" ] && [ "$(cm vouchryx-federation peer_issuer)" = "$PEER" ] && ok "the issuer and the peer are kept" || bad "a deploy naming nothing lost the issuer or the peer"
[ "$(live_pod vouchryx)" = "$VX1" ] && ok "and nothing was restarted" || bad "a deploy naming nothing restarted vouchryx"

# ---- 2. a bad key set, and a bad peer agent: refused before anything is written ----
step "2. a bad peer key set or peer agent: the deploy fails loudly, vouchryx stays on the registry it has"
FED_RV="$(rv vouchryx-federation)"; JW_RV="$(rv vouchryx-peer-jwks)"
for shape in nokid xnum private; do
  deploy "a peer key set: $shape" VOUCHRYX_ISSUER="$OWN" VOUCHRYX_PEER_ISSUER="$PEER" \
    VOUCHRYX_PEER_JWKS_FILE="$W/bad-$shape.json" VOUCHRYX_PEER_AGENTS="$A_AGENTS"
  expect_rc -ne "the deploy with the key set '$shape' fails"
  expect_out "!! VOUCHRYX_PEER_JWKS_FILE" "and says which setting it refused"
done
deploy "an upper-case peer agent" VOUCHRYX_ISSUER="$OWN" VOUCHRYX_PEER_ISSUER="$PEER" \
  VOUCHRYX_PEER_JWKS_FILE="$W/peer-b1.json" VOUCHRYX_PEER_AGENTS="agent://peer.$TD/Forge-1=agent://site-b.example/agents/forge-1"
expect_rc -ne "the deploy with an upper-case peer agent fails"
expect_out "upper-case" "and says vouchryx takes lower-case agent ids only"
[ "$(rv vouchryx-federation)" = "$FED_RV" ] && [ "$(rv vouchryx-peer-jwks)" = "$JW_RV" ] && ok "nothing was written: vouchryx-federation and vouchryx-peer-jwks unchanged" || bad "a refused deploy wrote a ConfigMap"
[ "$(live_pod vouchryx)" = "$VX1" ] && ok "vouchryx was not restarted: the same pod, still ready" || bad "a refused deploy restarted vouchryx, or it is not ready"
[ "$(vx_loaded)" = "3/1" ] && ok "vouchryx still runs on the registry it had: 3 agent(s), 1 workload issuer(s)" || bad "vouchryx reads '$(vx_loaded)' after the refused deploys"

# ---- 3. a run cut short after vouchryx took new settings, then a deploy back (S2) ----
step "3. a run cut short after vouchryx took the new settings, then a deploy back to the settings before it"
deploy "new settings (another key set, one peer agent), cut short at the gateway's restart" VOUCHRYX_ISSUER="$OWN" VOUCHRYX_PEER_ISSUER="$PEER" \
  VOUCHRYX_PEER_JWKS_FILE="$W/peer-b2.json" VOUCHRYX_PEER_AGENTS="$B_AGENTS" CUT_AT="rollout restart deployment/tokenfuse-gateway"
expect_rc -ne "the cut-short run fails"
expect_out "vouchryx is up on the registry written: 2 agent(s), 1 workload issuer(s)" "vouchryx had restarted onto the new settings before the cut"
[ -z "$(cm vouchryx-federation applied_sha256)" ] && ok "the settings are recorded as not applied" || bad "applied_sha256 after the cut reads '$(cm vouchryx-federation applied_sha256)'"
[ "$(live_pod tokenfuse-gateway)" = "$GW1" ] && ok "the gateway was not restarted (the cut)" || bad "the gateway restarted although the run was cut there"
VX3="$(live_pod vouchryx)"
deploy "back to the settings before it" VOUCHRYX_ISSUER="$OWN" VOUCHRYX_PEER_ISSUER="$PEER" \
  VOUCHRYX_PEER_JWKS_FILE="$W/peer-b1.json" VOUCHRYX_PEER_AGENTS="$A_AGENTS"
expect_rc -eq "the deploy back ends green"
expect_out "vouchryx and every door restarted onto it" "it restarted vouchryx and every door again"
settled
[ "$(vx_loaded)" = "3/1" ] && ok "vouchryx runs on the settings in force: 3 agent(s), 1 workload issuer(s)" || bad "vouchryx reads '$(vx_loaded)', not the settings in force"
[ "$(live_pod vouchryx)" != "$VX3" ] && ok "vouchryx is a new pod" || bad "vouchryx was not restarted"
GW3="$(live_pod tokenfuse-gateway)"
[ -n "$GW3" ] && [ "$GW3" != "$GW1" ] && ok "the gateway is a new pod, on the issuer $(door_issuer tokenfuse-gateway)" || bad "the gateway was not restarted after the cut-short run"
[ "$(cm vouchryx-federation applied_sha256)" = "$A_SHA" ] && ok "the settings are recorded as applied again, the same digest as in 1" || bad "applied_sha256 reads '$(cm vouchryx-federation applied_sha256)', not '$A_SHA'"

# ---- 4. a key set broken behind the deploy's back; VOUCHRYX_PEER_ISSUER=none recovers ----
step "4. a kept key set broken by hand: vouchryx refuses to start, status and deploy fail, VOUCHRYX_PEER_ISSUER=none recovers"
python3 - "$W/bad-nokid.json" >"$W/patch.json" <<'PY'
import json, sys
print(json.dumps({"data": {"jwks.json": open(sys.argv[1]).read() + "\n"}}))
PY
kc patch configmap vouchryx-peer-jwks --type merge --patch-file "$W/patch.json" >/dev/null && ok "the kept key set now has a key with no kid" || bad "could not patch vouchryx-peer-jwks"
kc delete pod -l app=vouchryx --wait=false >/dev/null
refused=""
for _ in $(seq 60); do
  said="$(kc logs deployment/vouchryx -c vouchryx --tail=5 2>/dev/null; kc logs deployment/vouchryx -c vouchryx --previous --tail=5 2>/dev/null)" || true
  refused="$(sed -n '/refusing to start/{p;q;}' <<<"$said")"
  [ -z "$refused" ] || break
  sleep 3
done
[ -n "$refused" ] && ok "vouchryx refuses to start: $refused" || bad "vouchryx did not refuse the key set within three minutes"
VXF_ROLLOUT_TIMEOUT=20 status; grep -q '^status FAIL vouchryx is not up' "$W/status" && ok "the status check fails, and prints vouchryx's own refusal" || bad "the status check did not fail on a vouchryx that refuses to start"
deploy "naming nothing, over the broken key set"
expect_rc -ne "the deploy fails"
expect_out "!! the peer key set" "and names the kept key set it refused"
deploy "VOUCHRYX_PEER_ISSUER=none" VOUCHRYX_PEER_ISSUER=none
expect_rc -eq "taking the peer away ends green"
expect_out "vouchryx is up on the registry written: 1 agent(s), 0 workload issuer(s)" "vouchryx came back on the enrolled agent alone"
settled
[ "$(vx_loaded)" = "1/0" ] && ok "vouchryx's own start line: 1 agent(s), 0 workload issuer(s)" || bad "vouchryx reads '$(vx_loaded)', not 1/0"
[ -z "$(cm vouchryx-federation peer_issuer)" ] && [ "$(cm vouchryx-federation issuer)" = "$OWN" ] && ok "the peer is gone and the site's own issuer is kept" || bad "the peer or the issuer is wrong after none"
[ "$(door_issuer tokenfuse-gateway)" = "$OWN" ] && ok "the gateway restarted on the issuer $OWN" || bad "the gateway reads issuer '$(door_issuer tokenfuse-gateway)'"
status; grep -q '^status ok   vouchryx is up on the registry written: 1 agent(s), 0 workload issuer(s)' "$W/status" && ok "the status check passes again" || bad "the status check did not pass after the recovery"
deploy "naming nothing after the recovery (the second run)"
expect_rc -eq "a deploy naming nothing after the recovery ends green"

echo
[ "$fail" = 0 ] && echo "RUN_EXIT=0" || echo "RUN_EXIT=1"
exit "$fail"
