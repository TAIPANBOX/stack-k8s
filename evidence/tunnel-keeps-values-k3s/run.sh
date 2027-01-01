#!/usr/bin/env bash
# What tunnel/up.sh and tunnel/down.sh do to a cluster a launcher has already set up, on a real API server
# (CLAUDE.md invariant 107).
#
#   TREE=<a stack-k8s tree> ./evidence/tunnel-keeps-values-k3s/run.sh      # TREE defaults to this one
#
# It needs an empty cluster (evidence/per-agent-keys-k3s/k3s-up.sh makes one on a runner) and two names in
# /etc/hosts: 10.9.0.1 box.stack.test and 127.0.0.1 gw.stack.test. Run by .github/workflows/tunnel-keeps-values.yml.
#
# WHAT IT RUNS. `kubectl apply -k manifests`, then what a launcher sets after it: the blocks of deploy.sh for the
# trust domain, the run ceiling, the CostCrew ceiling, the firewall and the PII scanners, cut out of the script and
# run as they stand; the Keyryx patches; and the smaller ones (an annotation, a restart, an edited policy, a claim
# for the traces, a scaled Deployment, the label admission reads). Then the tree's own tunnel/up.sh and down.sh, with
# every object in agent-stack read before and after.
#
# WHAT IS NOT REAL. The node is cordoned, so no pod starts and no image is pulled: the question is what the API
# server is told, not what a pod does with it. A kubectl in front of the real one answers `rollout status`, `exec` and
# `get pod` and passes everything else on.
set -uo pipefail
cd "$(dirname "$0")/../.." || exit 1
HERE="$PWD/evidence/tunnel-keeps-values-k3s"
OWN_TREE=0
[ -n "${TREE:-}" ] || OWN_TREE=1
TREE="${TREE:-$PWD}"
fails=0
pass() { echo "PASS $*"; }
fail() { echo "FAIL $*"; fails=$((fails + 1)); }
nothing() { echo "FAIL $*, so this measured NOTHING"; echo "RUN_EXIT=2"; exit 2; }
head_() { printf '\n== %s\n' "$*"; }
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
REAL="$(command -v kubectl)" || nothing "no kubectl"
export REAL
k() { "$REAL" -n agent-stack "$@"; }
k_() { eval "$REAL $*"; }
say() { :; }
die() { nothing "a launcher step failed: $*"; }

if k get deploy genaryx-console >/dev/null 2>&1; then nothing "the cluster already holds a stack"; fi
grep -q 'box\.stack\.test' /etc/hosts && grep -q 'gw\.stack\.test' /etc/hosts || nothing "box.stack.test and gw.stack.test are not in /etc/hosts"
"$REAL" get nodes -o name | xargs "$REAL" cordon >/dev/null || nothing "could not cordon the node"

# The tree is copied, because site.yaml is the operator's and is written into tunnel/.
mkdir "$work/tree" "$work/bin" && cp -R "$TREE/." "$work/tree/" || nothing "could not copy $TREE"
sed -e 's/box\.example\.com/box.stack.test/g' -e 's/gw\.example\.com/gw.stack.test/g' \
  "$work/tree/tunnel/site.example.yaml" >"$work/tree/tunnel/site.yaml"
cat >"$work/bin/kubectl" <<'SH'
#!/usr/bin/env bash
case " $* " in
  *" rollout status "* | *" exec "*) exit 0 ;;
  *" get pod "*) echo console-pod; exit 0 ;;
  *" apply -k "*) if [ -n "${REFUSE_APPLY:-}" ]; then echo "error: refused by the test" >&2; exit 1; fi ;;
  *" patch "*) if [ -n "${REFUSE_PATCH:-}" ]; then echo "error: refused by the test" >&2; exit 1; fi ;;
esac
exec "$REAL" "$@"
SH
chmod +x "$work/bin/kubectl"
tunnel() { # SCRIPT [VAR=value ...]: the tree's own script, its output kept
  local s="$1"
  shift
  (cd "$work" && env PATH="$work/bin:$PATH" FIRST_DEVICE=0 CF_TOKEN_FILE=/nonexistent "$@" bash "$work/tree/tunnel/$s") >"$work/out.txt" 2>&1
}
take() { python3 "$HERE/objects.py" take "$work/$1.json" || nothing "could not read the cluster"; }
same() { # WHAT A B
  local d
  d="$(python3 "$HERE/objects.py" differ "$work/$2.json" "$work/$3.json")" || nothing "could not compare $2 and $3"
  if [ -z "$d" ]; then pass "$1"; else fail "$1"; sed 's/^/     /' <<<"$d"; fi
}
is() { # WHAT WANT GOT
  if [ "$2" = "$3" ]; then pass "$1: $3"; else fail "$1: '$3', want '$2'"; fi
}
gw_env() { k get deploy tokenfuse-gateway -o jsonpath="{.spec.template.spec.containers[?(@.name=='gateway')].env[?(@.name=='$1')].value}"; }
con_env() { k get deploy genaryx-console -o jsonpath="{.spec.template.spec.containers[?(@.name=='console')].env[?(@.name=='$1')]}"; }

# ---- a launcher -------------------------------------------------------------------------------------------------
# shellcheck disable=SC2034  # read by the blocks cut out of deploy.sh
TRUST_DOMAIN=run.example RUN_BUDGET_CEILING=2.50 COSTCREW_CEILING_ARG=0.75 FIREWALL_MODE=shadow PII_MODE=mask TYPED_EFFECTIVE=off
python3 - "$work/tree/deploy.sh" >"$work/launcher.sh" <<'PY' || nothing "deploy.sh does not hold the five blocks this cuts out of it"
import re, sys
text = open(sys.argv[1]).read()
for name in ("TRUST_DOMAIN", "RUN_BUDGET_CEILING", "COSTCREW_CEILING_ARG", "FIREWALL_MODE", "PII_MODE"):
    blocks = [b for b in re.findall(r'^if \[ -n "\$%s" \]; then\n.*?^fi$' % name, text, re.M | re.S)
              if re.search(r'k_ "-n agent-stack (?:set env|patch) ', b)]
    if len(blocks) != 1:
        sys.exit(f"{name}: {len(blocks)} blocks")
    print(blocks[0])
PY
# Files no scanner reads (invariant 118): the launcher's own library. The word is given once; every later launch is a run
# without the flag. A tree from before 1.33.0 has none, and only a run that was given that tree may go on without it.
UNREAD=0
# shellcheck disable=SC2034  # read by lib/dlp-unread.sh
TOKENFUSE_DLP_UNREAD=note
if [ -f "$work/tree/lib/dlp-unread.sh" ]; then . "$work/tree/lib/dlp-unread.sh"; UNREAD=1
elif [ "$OWN_TREE" = 1 ]; then nothing "no lib/dlp-unread.sh in this tree"; fi
unread() { if [ "$UNREAD" = 1 ]; then is "files no scanner reads, $1" note "$(gw_env TOKENFUSE_DLP_UNREAD)"; fi; }
launch() {
  if [ "$UNREAD" = 1 ]; then dlp_unread_settle before; fi
  "$REAL" apply -k "$work/tree/manifests" >"$work/apply.txt" 2>&1 || { cat "$work/apply.txt"; nothing "kubectl apply -k manifests failed"; }
  . "$work/launcher.sh"
  if [ "$UNREAD" = 1 ]; then dlp_unread_settle after; fi
  sed 's/@WARDRYX_APPROVAL_V2_UNTIL@/2026-01-01T00:00:00Z/' "$work/tree/keyryx/wardryx-patch.yaml" \
    | k patch deployment wardryx --type strategic --patch-file /dev/stdin >/dev/null || die "the wardryx Keyryx patch"
  k patch deployment genaryx-console --type strategic --patch-file "$work/tree/keyryx/console-findings-patch.yaml" >/dev/null || die "the console Keyryx patch"
  k patch cronjob record-seal --type strategic --patch-file "$work/tree/keyryx/record-seal-patch.yaml" >/dev/null || die "the record-seal Keyryx patch"
}
others() {
  k patch deployment genaryx-console --type merge -p '{"spec":{"template":{"metadata":{"annotations":{"taipanbox.dev/felyx-key-version":"7"}}}}}' >/dev/null \
    && k rollout restart deployment/wardryx >/dev/null \
    && k patch configmap wardryx-policy --type merge -p '{"data":{"policy.yaml":"# the operator wrote this\n"}}' >/dev/null \
    && k patch deployment tokenfuse-gateway --type strategic -p '{"spec":{"template":{"spec":{"volumes":[{"name":"traces","emptyDir":null,"persistentVolumeClaim":{"claimName":"gateway-traces"}}]}}}}' >/dev/null \
    && k scale deployment/tokenfuse-cloud --replicas=0 >/dev/null \
    && "$REAL" label namespace agent-stack policy.sigstore.dev/include=true --overwrite >/dev/null \
    || die "one of the smaller settings"
}
head_ "a launcher: manifests/, then the values it sets after them"
"$REAL" version 2>/dev/null | tail -1
launch
# shellcheck disable=SC2034
TOKENFUSE_DLP_UNREAD=""
unread "as the flag said"
others
# install.sh makes this one; what it holds is not read here.
printf 'apiVersion: v1\nkind: Secret\nmetadata: { name: stack-tunnel-proxy }\nstringData: { ca.crt: x, tls.crt: x, tls.key: x, token: x }\n' \
  | k create -f - >/dev/null || nothing "no proxy Secret"
is "the launcher's ceiling is on the gateway" 2.50 "$(gw_env TOKENFUSE_MAX_RUN_BUDGET_USD)"
take before

# ---- the tunnel ---------------------------------------------------------------------------------------------------
head_ "tunnel/up.sh"
tunnel up.sh || { cat "$work/out.txt"; nothing "tunnel/up.sh failed"; }
take after
python3 "$HERE/objects.py" without-tunnel "$work/after.json" "$work/after-own.json" || nothing "could not take the tunnel's additions out"
is "the run ceiling" 2.50 "$(gw_env TOKENFUSE_MAX_RUN_BUDGET_USD)"
is "the firewall" shadow "$(gw_env TOKENFUSE_FIREWALL)"
is "the PII scanners" mask "$(gw_env TOKENFUSE_DLP_PII)"
is "the trust domain" run.example "$(k get cm stack-wiring -o jsonpath='{.data.TRAILRYX_TRUST_DOMAIN}')"
is "the CostCrew ceiling" 0.75 "$(k get cm stack-wiring -o jsonpath='{.data.COSTCREW_CEILING}')"
is "the operator's policy" "# the operator wrote this" "$(k get cm wardryx-policy -o jsonpath='{.data.policy\.yaml}')"
same "nothing in agent-stack moved but what the tunnel adds" before after-own
is "the console reaches the daemon" '{"name":"GENARYX_WG_UAPI_SOCKET","value":"wg-uapi.agent-tunnel:9090"}' "$(con_env GENARYX_WG_UAPI_SOCKET)"
is "the console's origin is the tunnel's name" '{"name":"GENARYX_WEB_ORIGIN","valueFrom":{"configMapKeyRef":{"key":"console_origin","name":"stack-tunnel"}}}' "$(con_env GENARYX_WEB_ORIGIN)"
is "the tunnel's own namespace holds its pod" genaryx-tunnel "$("$REAL" -n agent-tunnel get deploy -o jsonpath='{.items[*].metadata.name}')"

head_ "tunnel/up.sh a second time"
tunnel up.sh || fail "the second tunnel/up.sh failed"
take again
same "a second run changes nothing" after again

head_ "the launcher again, over a cluster with a tunnel"
unread "after the tunnel"
"$REAL" apply -k "$work/tree/manifests" >/dev/null || nothing "kubectl apply -k manifests failed"
unread "after an apply on its own"
launch
unread "after a launcher without the flag"
if [ "$UNREAD" = 1 ]; then
  "$REAL" apply -f "$work/tree/manifests/61-tokenfuse-gateway-bedrock.yaml" >/dev/null || nothing "could not apply the Bedrock door"
  dlp_unread_settle after
  is "a door made later has the word" note "$(k get deploy tokenfuse-gateway-bedrock -o jsonpath="{.spec.template.spec.containers[?(@.name=='gateway')].env[?(@.name=='TOKENFUSE_DLP_UNREAD')].value}")"
  "$REAL" delete -f "$work/tree/manifests/61-tokenfuse-gateway-bedrock.yaml" >/dev/null || nothing "could not take the Bedrock door away"
fi
is "the console keeps its way to the daemon" '{"name":"GENARYX_WG_UAPI_SOCKET","value":"wg-uapi.agent-tunnel:9090"}' "$(con_env GENARYX_WG_UAPI_SOCKET)"

head_ "tunnel/down.sh"
others
take up
python3 "$HERE/objects.py" without-tunnel "$work/up.json" "$work/up-own.json" || nothing "could not take the tunnel's additions out"
tunnel down.sh || { cat "$work/out.txt"; fail "tunnel/down.sh failed"; }
take down
same "down.sh alone takes the tunnel's additions away and nothing else" up-own down
is "the tunnel's namespace is gone" "" "$("$REAL" get namespace agent-tunnel --ignore-not-found -o name)"

# ---- the GCP launcher names the console's origin itself -----------------------------------------------------------
head_ "a console whose origin a launcher wrote (cloud/gcp/deploy-gcp.sh)"
k set env deploy/genaryx-console GENARYX_WEB_ORIGIN=http://localhost:17420 GENARYX_WEB_RP_ID=localhost >/dev/null || nothing "could not write the origin"
if tunnel up.sh; then pass "tunnel/up.sh ends green"; else fail "tunnel/up.sh ended red"; tail -5 "$work/out.txt" | sed 's/^/     /'; fi
is "the console's origin is the tunnel's name" '{"name":"GENARYX_WEB_ORIGIN","valueFrom":{"configMapKeyRef":{"key":"console_origin","name":"stack-tunnel"}}}' "$(con_env GENARYX_WEB_ORIGIN)"

k set env deploy/genaryx-console -c console GENARYX_WEB_ORIGIN=http://localhost:17420 GENARYX_WEB_RP_ID=localhost >/dev/null || nothing "could not write the origin again"
tunnel down.sh || { cat "$work/out.txt"; fail "tunnel/down.sh failed"; }
is "down.sh leaves the origin the launcher wrote over the tunnel's" '{"name":"GENARYX_WEB_ORIGIN","value":"http://localhost:17420"}' "$(con_env GENARYX_WEB_ORIGIN)"

# ---- a refusal is not a success -----------------------------------------------------------------------------------
head_ "an API server that refuses"
if tunnel up.sh REFUSE_APPLY=1; then fail "tunnel/up.sh ended green over a refused apply"; else pass "a refused apply ends the run red"; fi
if ! grep -q ' patch deployment ' "$work/tree/tunnel/up.sh"; then echo "     this tree's up.sh patches nothing, so a refused patch is not asked about"
elif tunnel up.sh REFUSE_PATCH=1; then fail "tunnel/up.sh ended green over a refused patch"; else pass "a refused patch ends the run red"; fi

# ---- a cluster whose tunnel an older release brought up --------------------------------------------------------------
if [ -n "${OLD_TREE:-}" ]; then
  head_ "the tunnel of the release before, then this tree"
  mv "$work/tree/tunnel" "$work/tunnel-new" && cp -R "$OLD_TREE/tunnel" "$work/tree/tunnel" && cp "$work/tunnel-new/site.yaml" "$work/tree/tunnel/" || nothing "could not put the old tunnel in"
  k set env deploy/genaryx-console GENARYX_WEB_ORIGIN- GENARYX_WEB_RP_ID- >/dev/null
  tunnel up.sh || { tail -5 "$work/out.txt"; nothing "the old tunnel/up.sh failed"; }
  rm -rf "$work/tree/tunnel" && mv "$work/tunnel-new" "$work/tree/tunnel"
  tunnel up.sh || fail "tunnel/up.sh failed over an older tunnel"
  launch
  # GOTCHAS 173: the older script put these in the annotation apply reads, so the first apply takes them off, once.
  is "the first apply after the upgrade takes the console's way off, once" "" "$(con_env GENARYX_WG_UAPI_SOCKET)"
  tunnel up.sh || fail "tunnel/up.sh failed after the upgrade"
  launch
  is "the console reaches the daemon after the upgrade" '{"name":"GENARYX_WG_UAPI_SOCKET","value":"wg-uapi.agent-tunnel:9090"}' "$(con_env GENARYX_WG_UAPI_SOCKET)"
  is "the run ceiling after the upgrade" 2.50 "$(gw_env TOKENFUSE_MAX_RUN_BUDGET_USD)"
  unread "after the upgrade"
fi

# ---- the control of invariant 118 -----------------------------------------------------------------------------------
# A manifest that declares the word takes the operator's away, which is why none does: the check above can go red.
if [ "$UNREAD" = 1 ]; then
  head_ "a manifest that declares the word"
  python3 - "$work/tree/manifests/10-planes.yaml" <<'PY' || nothing "could not declare the word"
import sys
text = open(sys.argv[1]).read()
line = '            - { name: TOKENFUSE_DLP, value: "block" }\n'
assert text.count(line) == 1
open(sys.argv[1], "w").write(text.replace(line, line + '            - { name: TOKENFUSE_DLP_UNREAD, value: "pictures" }\n'))
PY
  "$REAL" apply -k "$work/tree/manifests" >/dev/null || nothing "kubectl apply -k manifests failed"
  is "a declared word takes the operator's away" pictures "$(gw_env TOKENFUSE_DLP_UNREAD)"
fi

echo
if [ "$fails" -eq 0 ]; then echo "every check passed"; echo "RUN_EXIT=0"; exit 0; fi
echo "$fails check(s) failed"
echo "RUN_EXIT=1"
exit 1
