#!/usr/bin/env bash
# Enforces CLAUDE.md invariant 102: a client key the launcher mints speaks for the one agent
# it names, a key that speaks for many is marked shared and is one of the four processes that
# do, every minted unit has a monthly budget, every key is rate limited by default, each of
# those is a setting with a default, and the pinned gateway reads a map before it is put in force.
#
# WHY
#
# The 2026-12-10 cluster run (finding K1) found the launcher minting one `agents` key for every
# agent under agent://<td>/agents/*, a `broker` key that could name any agent of the domain, no
# unit budgets and no per-key rate: one leaked key could speak as any agent, spend under its
# identity, and at one call a second cost about USD 51 an hour, with nothing to stop it but the
# per-run ceiling, which a new run id per call escapes. tokenfuse invariant 159 (its #582) now
# refuses to load a map whose key entry speaks for more than one agent unless it says
# "shared": true, so the old map also stops the next gateway from starting at all.
#
# WHAT THIS CHECKS
#
# A. The manifests and the launchers: the gateway reads TOKENFUSE_KEY_RPS, _BURST and
#    _CONCURRENCY from ConfigMap gateway-identity-settings, not optional; its static-key list is
#    $(STACK_STATIC_KEY_IDS)$(MINTED_AGENT_KEY_IDS)$(OPERATOR_STATIC_KEY_IDS) and the stack's part
#    no longer names `agents`; the Bedrock door reads the same three; the MCP broker is handed the
#    gateway's map; each deploy script checks the settings before anything is installed, guards
#    before its first apply and mints into agent-keys/; agent-keys/ is ignored and denylisted.
# B. The map the library mints, read by the rule (identity_map_rule) and by this gate itself:
#    one literal agent per key, or shared on drills, drills-broker, broker or costcrew alone, each
#    narrowed (the broker to agent://<td>/agents/*, never a peer site's agents); a per-agent key for
#    each agent named and no `agents` key; the prefixes that keep an agent token's unit; a budget
#    on every unit, the defaults where nothing was set. The rule refuses the old map.
# C. The library against a stand-in cluster (scripts/lib/identity-standin.py): a fresh mint with
#    AGENT_KEYS; a re-run that writes nothing; an agent dropped; settings changed and kept; every
#    bad setting refused with nothing written; the shared `agents` key retired only on AGENT_KEYS;
#    the preflight: the map given to the pinned image, the pod restricted and its keys throwaway,
#    a refusal that stops the run before the map or the keys are written, the operator's map
#    checked before the first apply; no secret on a kubectl command line or in anything printed.
# D. The Bedrock door's map meets the same rule and carries the bedrock budget.
#
# It refuses to report OK on a subject that is gone. Needs bash and python3, no cluster.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 2
ROOT="$PWD"
fails=0
fail() { printf 'FAIL: %s\n' "$*"; fails=$((fails + 1)); }

for f in lib/identity-mint.sh lib/bedrock-door.sh lib/gen.sh manifests/10-planes.yaml manifests/52-tokenfuse-mcp-broker.yaml \
         manifests/61-tokenfuse-gateway-bedrock.yaml deploy.sh cloud/gcp/deploy-gcp.sh cloud/aws/deploy-aws.sh scripts/lib/identity-standin.py \
         verify.sh security-tests.sh .gitignore scripts/no-operator-files-tracked.sh; do
  [ -f "$f" ] || { echo "FAIL: $f is gone, so this measured NOTHING about the keys a cluster is given."; exit 1; }
done
grep -q '^# identity-mint: begin' lib/identity-mint.sh && grep -q '^identity_map_preflight()' lib/identity-mint.sh \
  && grep -q '^identity_map_rule()' lib/identity-mint.sh && grep -q '^identity_settings_check()' lib/identity-mint.sh \
  || { echo "FAIL: lib/identity-mint.sh defines no identity_map_preflight, identity_map_rule or identity_settings_check, so this measured NOTHING."; exit 1; }

# ---- A. manifests and launchers ------------------------------------------------------------
a_out="$(python3 - <<'PY'
import pathlib, re, sys
def live(p): return "\n".join(l for l in pathlib.Path(p).read_text().split("\n") if not l.lstrip().startswith("#"))
bad = []
gw, door, broker = live("manifests/10-planes.yaml"), live("manifests/61-tokenfuse-gateway-bedrock.yaml"), live("manifests/52-tokenfuse-mcp-broker.yaml")
def ref(text, var):
    m = re.findall(r"- name: " + var + r"\s*\n\s*valueFrom: \{ configMapKeyRef: \{([^}]*)\} \}", text)
    return m
for name, text in (("manifests/10-planes.yaml", gw), ("manifests/61-tokenfuse-gateway-bedrock.yaml", door)):
    for var, k in (("TOKENFUSE_KEY_RPS", "key_rps"), ("TOKENFUSE_KEY_BURST", "key_burst"), ("TOKENFUSE_KEY_CONCURRENCY", "key_concurrency")):
        r = ref(text, var)
        if len(r) != 1:
            bad.append("%s sets %s %d time(s) from a ConfigMap, not once: a key with no rate limit is how one leaked key spent USD 51 an hour" % (name, var, len(r)))
        elif "name: gateway-identity-settings" not in r[0] or ("key: " + k) not in r[0]:
            bad.append("%s reads %s from %r, not gateway-identity-settings/%s" % (name, var, r[0].strip(), k))
        elif "optional" in r[0]:
            bad.append("%s reads %s optionally, so a gateway without the settings would start with no limit" % (name, var))
        if re.search(r"name:\s*" + var + r"\s*,\s*value:", text):
            bad.append("%s also sets %s as a literal, which the settings could not move" % (name, var))
m = re.search(r'\{\s*name:\s*TOKENFUSE_AGENT_TOKENS_STATIC_KEYS\s*,\s*value:\s*"([^"]*)"\s*\}', gw)
if not m or m.group(1) != "$(STACK_STATIC_KEY_IDS)$(MINTED_AGENT_KEY_IDS)$(OPERATOR_STATIC_KEY_IDS)":
    bad.append("manifests/10-planes.yaml: the gateway's static-key list is %r, not $(STACK_STATIC_KEY_IDS)$(MINTED_AGENT_KEY_IDS)$(OPERATOR_STATIC_KEY_IDS)" % (m.group(1) if m else None))
r = ref(gw, "MINTED_AGENT_KEY_IDS")
if len(r) != 1 or "name: gateway-identity-settings" not in r[0] or "key: agent_key_ids" not in r[0] or "optional" in r[0]:
    bad.append("manifests/10-planes.yaml does not read MINTED_AGENT_KEY_IDS, not optional, from gateway-identity-settings/agent_key_ids")
m = re.search(r'\{\s*name:\s*STACK_STATIC_KEY_IDS\s*,\s*value:\s*"([^"]*)"\s*\}', gw)
if not m or "agents" in m.group(1).split(","):
    bad.append("manifests/10-planes.yaml: STACK_STATIC_KEY_IDS still admits the shared `agents` key (%r)" % (m.group(1) if m else None))
r = ref(broker, "TOKENFUSE_IDENTITY_MAP")
if len(r) != 1 or "name: gateway-identity-map" not in r[0] or "key: map_path" not in r[0]:
    bad.append("manifests/52-tokenfuse-mcp-broker.yaml is not handed the gateway's identity map (tokenfuse invariant 159 reads it at the broker too)")
if not re.search(r"configMap: \{ name: gateway-identity-map, optional: true,[^}]*items: \[\{ key: identity\.json, path: identity\.json \}\] \}", broker) \
        or "mountPath: /etc/tokenfuse/identity" not in broker:
    bad.append("manifests/52-tokenfuse-mcp-broker.yaml does not mount the gateway's identity map at /etc/tokenfuse/identity")
if not re.search(r'name: TOKENFUSE_IDENTITY_STRICT, value: "enforce"', broker):
    bad.append("manifests/52-tokenfuse-mcp-broker.yaml does not hold the broker's key binding at strict=enforce")
for d in ("deploy.sh", "cloud/gcp/deploy-gcp.sh", "cloud/aws/deploy-aws.sh"):
    lines = live(d).split("\n")
    def first(pat):
        return next((i for i, l in enumerate(lines) if re.search(pat, l)), None)
    chk, inst, apply_, guard, settle = (first(r"^identity_settings_check\b"), first(r"^\s*bash .*install(-gcp|-aws)?\.sh"),
                                        first(r'k_ "apply -k'), first(r"^identity_mint_guard\b"), first(r'^identity_mint_settle "\$ROOT/agent-keys"$'))
    if chk is None:
        bad.append("%s never calls identity_settings_check, so a bad AGENT_KEYS, KEY_RPS or UNIT_BUDGETS is found after the install" % d)
    elif inst is not None and chk > inst:
        bad.append("%s checks the client keys' settings after it starts installing" % d)
    if guard is None or apply_ is None or guard > apply_:
        bad.append("%s does not call identity_mint_guard before its first apply, so a map the pinned gateway refuses meets a live gateway" % d)
    if settle is None:
        bad.append('%s does not mint into "$ROOT/agent-keys" (identity_mint_settle), one file per agent' % d)
if not re.search(r"^agent-keys/$", pathlib.Path(".gitignore").read_text(), re.M):
    bad.append(".gitignore does not cover agent-keys/, where a deploy writes each agent's key")
if '"agent-keys"' not in pathlib.Path("scripts/no-operator-files-tracked.sh").read_text():
    bad.append("scripts/no-operator-files-tracked.sh does not refuse a tracked file under agent-keys/")
v = pathlib.Path("verify.sh").read_text()
for marker in ('ok "per-key limits: ', 'ok "each key speaks for one agent', 'ok "every unit of the identity map has a monthly budget', 'ok "the MCP broker runs the identity map'):
    if marker not in v:
        bad.append("verify.sh does not check the cluster for '%s'" % marker)
s = pathlib.Path("security-tests.sh").read_text()
for marker in ('ok "a key speaking as another agent is refused', 'calls over the per-key rate: $n429 refused 429 rate_limited'):
    if marker not in s:
        bad.append("security-tests.sh does not probe '%s' on the live gateway" % marker)
# The verdicts themselves, not only the words beside them: a verdict that is always ok proves nothing.
if '  elif [ "$n429" -gt 0 ] && [ "$nother" = 0 ]; then\n    ok "a burst of $sec_n calls over the per-key rate' not in s:
    bad.append("security-tests.sh's rate verdict is not 'some 429 and nothing else but 403' before its ok line")
if '  if [ -n "$id_nob" ] && [ "$id_minted" = 1 ]; then\n    bad "a unit the deploy minted has no monthly budget' not in v:
    bad.append("verify.sh does not fail a minted cluster whose unit has no monthly budget")
if "'nobudget'" not in v or "not isinstance(b, bool) and isinstance(b, (int, float)) and b > 0" not in v:
    bad.append("verify.sh does not tell a unit with a real budget from one with none, or from true")
up = pathlib.Path("identity/up.sh").read_text()
if "patch deployment tokenfuse-mcp-broker" not in up:
    bad.append("identity/up.sh rolls the gateway onto a new map and leaves the MCP broker on the old one (verify.sh would then fail it as started on another map)")
# A deploy leaves one key file per agent under agent-keys/ on the operator machine; neither teardown said so (issue 292).
for td in ("cloud/aws/teardown.sh", "cloud/gcp/teardown.sh"):
    if "agent-keys/" not in pathlib.Path(td).read_text():
        bad.append("%s does not say that the deploy left agent-keys/ on this machine and that it deletes nothing there" % td)
# No script calls identity/mint.sh with a flag it no longer has (issue 292): evidence/identity-kind/mint.sh did, and failed.
import subprocess
for f in subprocess.run(["git", "ls-files", "*.sh"], capture_output=True, text=True).stdout.split():
    if f.startswith("scripts/"):
        continue  # the gates name the flag to look for it
    txt = pathlib.Path(f).read_text(errors="replace")
    if "mint.sh\" --agent-key-file" in txt or "mint.sh --agent-key-file" in txt:
        if "RETIRED" not in "\n".join(txt.split("\n")[:30]):
            bad.append("%s calls identity/mint.sh --agent-key-file, which invariant 102 took out, and says nothing of being retired in its first lines" % f)
# The broker reads the map the gateway reads (tokenfuse invariant 159); its pod template carries the sha256 it started on (issue 290).
if "if [ \"${id_bann:-off}\" != \"$id_map_want\" ]; then\n    bad \"the MCP broker was started on another identity map" not in v:
    bad.append("verify.sh does not fail an MCP broker started on another identity map than ConfigMap gateway-identity-map holds")
if '[ "$sec_rate_probe" != 1 ]' not in s or '[ -z "$sec_map" ]' not in s:
    bad.append("security-tests.sh sends the key probe with no identity map, or fails a rate it cannot probe")
for b in bad:
    print(b)
PY
)"
while IFS= read -r l; do [ -n "$l" ] && fail "A: $l"; done <<<"$a_out"

scratch="$(mktemp -d)" || exit 2
trap 'rm -rf "$scratch"' EXIT

# ---- B. the minted map -----------------------------------------------------------------------
lib() { # run bash code with the library sourced, die() printing and exiting 1, k_ to the stand-in
  env -i PATH="$PATH" HOME="$HOME" K_STATE="${K_STATE:-/dev/null}" K_CALLS="${K_CALLS:-/dev/null}" ROOT="$ROOT" \
    ${AGENT_KEYS+AGENT_KEYS="$AGENT_KEYS"} ${KEY_RPS+KEY_RPS="$KEY_RPS"} ${KEY_BURST+KEY_BURST="$KEY_BURST"} \
    ${KEY_CONCURRENCY+KEY_CONCURRENCY="$KEY_CONCURRENCY"} ${UNIT_BUDGETS+UNIT_BUDGETS="$UNIT_BUDGETS"} \
    ${IDM_GATEWAY_IMAGE+IDM_GATEWAY_IMAGE="$IDM_GATEWAY_IMAGE"} IDM_PREFLIGHT_WAIT="${IDM_PREFLIGHT_WAIT:-150}" bash -c '
      set -uo pipefail
      say() { printf ">> %s\n" "$*"; }
      die() { printf "die: %s\n" "$*" >&2; exit 1; }
      k_() { python3 "$ROOT/scripts/lib/identity-standin.py" "$*"; }
      . "$ROOT/lib/identity-mint.sh" || exit 3
      . "$ROOT/lib/bedrock-door.sh" || exit 3
      '"$1" 2>&1
}
map="$(lib 'identity_mint_map acme.example "support-bot recon" "$IDM_DEFAULT_BUDGETS"')"
b_out="$(printf '%s' "$map" | python3 -c '
import json, sys
td = "acme.example"
try:
    m = json.load(sys.stdin)
except Exception as e:
    print("the minted map is not JSON: %s" % e); sys.exit(0)
keys = {k["key_id"]: k for k in m.get("keys", [])}
want_shared = {"drills": ["agent://mockryx.local/*"], "drills-broker": ["agent://mockryx.local/*", "agent://ungranted.invalid/rehearsal/*"],
               "broker": ["agent://%s/agents/*" % td], "costcrew": ["agent://%s/costcrew/*" % td]}
want_one = {"felyx": "agent://%s/genaryx/felyx" % td, "broker-caller": "agent://%s/typed-broker" % td,
            "agent-support-bot": "agent://%s/agents/support-bot" % td, "agent-recon": "agent://%s/agents/recon" % td}
if set(keys) != set(want_shared) | set(want_one):
    print("the minted map binds key ids %s, not %s" % (sorted(keys), sorted(set(want_shared) | set(want_one))))
for kid, pats in want_shared.items():
    k = keys.get(kid, {})
    if k.get("shared") is not True or k.get("agents") != pats:
        print("the minted map gives %s agents %r shared=%r, not exactly %r marked shared" % (kid, k.get("agents"), k.get("shared"), pats))
for kid, agent in want_one.items():
    k = keys.get(kid, {})
    if k.get("agents") != [agent] or "shared" in k:
        print("the minted map gives %s agents %r shared=%r, not exactly [%s] and unshared" % (kid, k.get("agents"), k.get("shared"), agent))
units = {u["id"]: u.get("budget_usd_month") for u in m.get("units", [])}
want_b = {"console": 50, "agents": 100, "peer": 50, "drills": 10, "broker": 25, "costcrew": 50}
if units != want_b:
    print("the minted map gives the units the budgets %r, not the defaults %r" % (units, want_b))
pre = [(p.get("match"), p.get("unit")) for p in m.get("prefixes", [])]
if pre != [("agent://%s/agents/*" % td, "agents"), ("agent://peer.%s/*" % td, "peer")]:
    print("the minted map has the prefixes %r, not agents/* in agents and peer.<td>/* in peer, so an agent token of unit agents or peer would be unit_contradicts_map" % pre)
')"
while IFS= read -r l; do [ -n "$l" ] && fail "B: $l"; done <<<"$b_out"
rule() { printf '%s' "$1" | lib 'identity_map_rule'; }
out="$(rule "$map")" || fail "B: identity_map_rule refuses the map the library mints: $out"
old='{"units":[{"id":"agents","budget_usd_month":1}],"keys":[{"key_id":"agents","unit":"agents","agents":["agent://acme.example/agents/*"]}]}'
out="$(rule "$old")" && fail "B: identity_map_rule accepts the 2026-12-10 map, one key for every agent under agents/ and not shared"
out="$(rule '{"units":[{"id":"console","budget_usd_month":1}],"keys":[{"key_id":"felyx","unit":"console","shared":true,"agents":["agent://a/genaryx/felyx"]}]}')" \
  && fail "B: identity_map_rule accepts a shared mark on felyx, which is not one of the processes that speak for many agents"
out="$(rule '{"units":[{"id":"broker","budget_usd_month":1}],"keys":[{"key_id":"broker","unit":"broker","shared":true,"agents":["agent://*"]}]}')" \
  && fail "B: identity_map_rule accepts a shared key that names every agent"
out="$(rule '{"units":[{"id":"agents"}],"keys":[{"key_id":"agent-a","unit":"agents","agents":["agent://a/agents/a"]}]}')" \
  && fail "B: identity_map_rule accepts a unit with no monthly budget"
out="$(rule '{"units":[{"id":"agents","budget_usd_month":1}],"keys":[{"key_id":"agent-a","unit":"agents","agents":["everyone"]}]}')" \
  && fail "B: identity_map_rule accepts a key bound to a literal that is not an agent id"
out="$(rule '{"units":[{"id":"agents","budget_usd_month":true}],"keys":[{"key_id":"agent-a","unit":"agents","agents":["agent://a/agents/a"]}]}')" \
  && fail "B: identity_map_rule accepts true as a monthly budget"

# ---- C. the library against a stand-in cluster -------------------------------------------------
new_cluster() { # FILE DOMAIN: the stack applied, nothing identity-related yet
  python3 - "$1" "$2" <<'PY'
import json, sys
dep = lambda n: {"kind": "Deployment", "metadata": {"name": n, "resourceVersion": "1"},
                 "spec": {"template": {"metadata": {"labels": {"app": n}}}}}
json.dump({"rv": 100, "writes": [], "rolls": {},
           "objects": {"configmap/stack-wiring": {"kind": "ConfigMap", "metadata": {"name": "stack-wiring", "resourceVersion": "2"},
                                                  "data": {"TRAILRYX_TRUST_DOMAIN": sys.argv[2]}},
                       "deployment/tokenfuse-gateway": dep("tokenfuse-gateway"),
                       "deployment/genaryx-console": dep("genaryx-console")}},
          open(sys.argv[1], "w"), indent=1)
PY
}
# q evaluates an expression this gate itself writes over the stand-in's own state file, never outside input.
q() { python3 -c 'import base64,json,sys;s=json.load(open(sys.argv[1]));o=s["objects"];print(eval(sys.argv[2]))' "$@"; }
data_of() { q "$1" "base64.b64decode(o['$2']['data']['$3']).decode() if '$2' in o else ''"; }
cm_of() { q "$1" "o['$2']['data'].get('$3', '') if '$2' in o else ''"; }
mode_of() { if stat -c %a "$1" >/dev/null 2>&1; then stat -c %a "$1"; else stat -f %Lp "$1"; fi; }
nwrites() { q "$1" 'len(s["writes"])'; }
rolls() { q "$1" "s['rolls'].get('$2', 0)"; }
setst() { python3 -c 'import json,sys;s=json.load(open(sys.argv[1]));s[sys.argv[2]]=json.loads(sys.argv[3]);json.dump(s,open(sys.argv[1],"w"))' "$1" "$2" "$3"; }
put_keys() { # STATE SPEC LABEL
  python3 -c '
import base64, json, sys
s = json.load(open(sys.argv[1]))
md = {"name": "gateway-client-keys", "resourceVersion": "9"}
if sys.argv[3]:
    md["labels"] = {"taipanbox.dev/identity": sys.argv[3]}
s["objects"]["secret/gateway-client-keys"] = {"kind": "Secret", "metadata": md,
                                              "data": {"client_keys": base64.b64encode(sys.argv[2].encode()).decode()}}
json.dump(s, open(sys.argv[1], "w"))' "$1" "$2" "$3"
}
secrets_of() { # STATE: every secret the cluster's identity Secrets hold, one per line
  { data_of "$1" secret/gateway-client-keys client_keys | tr ',' '\n' | sed 's/:[^:]*$//'
    for s in felyx-client-key:client_key drills-client-key:client_key broker-taint-key:client_key costcrew-client-key:client_key drills-broker-key:broker_key; do
      data_of "$1" "secret/${s%%:*}" "${s#*:}"; echo
    done; } | grep -v '^$'
}
leaks() { # STATE TEXT...: 0 when any cluster secret appears in TEXT
  local st="$1" s; shift
  while IFS= read -r s; do
    [ -n "$s" ] || continue
    if grep -qF -- "$s" <<<"$*"; then return 0; fi
  done < <(secrets_of "$st")
  return 1
}
settle() { K_STATE="$1" K_CALLS="$1.calls" lib 'identity_mint_settle "'"$2"'"; rc=$?; printf "rc=%s\n" "$rc"; identity_mint_note "'"$2"'"'; }
guard() { K_STATE="$1" K_CALLS="$1.calls" lib 'identity_mint_guard; printf "rc=%s\n" "$?"'; }
rc_of() { sed -n 's/^rc=//p' <<<"$1" | tail -1; }
[ -n "$(rc_of "rc=0")" ] || { echo "FAIL: the gate's own rc reader is broken"; exit 2; }

S="$scratch/c1.json"; KD="$scratch/agent-keys"
new_cluster "$S" acme.example
out="$(AGENT_KEYS=support-bot,recon settle "$S" "$KD")"
if [ "$(rc_of "$out")" != 0 ]; then
  fail "C: an empty cluster with AGENT_KEYS=support-bot,recon was refused: $(grep '^die' <<<"$out" | head -2)"
else
  spec="$(data_of "$S" secret/gateway-client-keys client_keys)"
  ids="$(tr ',' '\n' <<<"$spec" | sed 's/^.*://' | tr '\n' ' ')"
  [ "$ids" = "felyx drills broker costcrew drills-broker broker-caller agent-support-bot agent-recon " ] \
    || fail "C: the minted Secret holds the key ids '$ids', not felyx drills broker costcrew drills-broker broker-caller agent-support-bot agent-recon"
  [[ "$spec" =~ ^([A-Za-z0-9]{40}:[a-z-]+,){7}[A-Za-z0-9]{40}:[a-z-]+$ ]] || fail "C: a minted secret is not 40 letters and digits"
  for n in support-bot recon; do
    want="$(tr ',' '\n' <<<"$spec" | sed -n "s/:agent-$n\$//p")"
    [ -f "$KD/$n" ] || { fail "C: no key file $KD/$n for agent $n"; continue; }
    [ "$(mode_of "$KD/$n")" = 600 ] || fail "C: the key file for $n is mode $(mode_of "$KD/$n"), not 600"
    [ "$(cat "$KD/$n")" = "$want" ] || fail "C: the key file for $n does not hold the key bound to agent-$n"
  done
  [ "$(mode_of "$KD")" = 700 ] || fail "C: the agent-keys directory is mode $(mode_of "$KD"), not 700"
  [ "$(cm_of "$S" configmap/gateway-identity-settings agent_key_ids)" = ",agent-support-bot,agent-recon" ] \
    || fail "C: gateway-identity-settings lists the agent keys '$(cm_of "$S" configmap/gateway-identity-settings agent_key_ids)', not ,agent-support-bot,agent-recon, so the gateway would not admit them"
  r="$(cm_of "$S" configmap/gateway-identity-settings key_rps) $(cm_of "$S" configmap/gateway-identity-settings key_burst) $(cm_of "$S" configmap/gateway-identity-settings key_concurrency)"
  [ "$r" = "2 10 8" ] || fail "C: the default per-key limits are '$r', not 2 10 8 (calls a second, burst, in flight)"
  m="$(cm_of "$S" configmap/gateway-identity-map identity.json)"
  out2="$(rule "$m")" || fail "C: the map written to the cluster breaks the rule: $out2"
  grep -qF '"key_id":"agent-recon","unit":"agents","agents":["agent://acme.example/agents/recon"]' <<<"$m" || fail "C: the written map does not bind agent-recon to exactly agent://acme.example/agents/recon"
  grep -qF '"key_id":"agents"' <<<"$m" && fail "C: the written map still binds the shared agents key"
  [ "$(q "$S" 'len(s["preflight_maps"])')" = 1 ] || fail "C: the pinned gateway was asked about $(q "$S" 'len(s["preflight_maps"])') map(s) on a fresh mint, not once"
  [ "$(q "$S" 's["preflight_maps"][0] if s["preflight_maps"] else ""')" = "$m" ] || fail "C: the map the pinned gateway read is not the map that was written"
  pf="$(q "$S" 'json.dumps(s["preflight_pods"][0]) if s["preflight_pods"] else ""')"
  img="$(sed -n 's/^ *image: \(ghcr\.io\/taipanbox\/tokenfuse:[^ ]*\)$/\1/p' manifests/10-planes.yaml | head -n 1)"
  pf_out="$(printf '%s' "$pf" | IMG="$img" python3 -c '
import json, os, sys
try:
    p = json.load(sys.stdin)
except Exception:
    print("no preflight pod was created"); sys.exit(0)
sp = p["spec"]; c = sp["containers"][0]; sc = c.get("securityContext", {})
if c.get("image") != os.environ["IMG"]: print("the preflight runs %r, not the gateway image manifests/10-planes.yaml pins (%s)" % (c.get("image"), os.environ["IMG"]))
if sp.get("automountServiceAccountToken") is not False: print("the preflight pod mounts a service account token")
if sp.get("securityContext", {}).get("runAsNonRoot") is not True: print("the preflight pod may run as root")
if sc.get("readOnlyRootFilesystem") is not True or sc.get("allowPrivilegeEscalation") is not False or sc.get("capabilities", {}).get("drop") != ["ALL"]:
    print("the preflight container is not read-only, no-escalation and no-capability")
if sp.get("restartPolicy") != "Never" or not sp.get("activeDeadlineSeconds"): print("the preflight pod restarts or has no deadline")
env = {e["name"]: e.get("value") for e in c.get("env", [])}
if env.get("TOKENFUSE_IDENTITY_STRICT") != "enforce" or env.get("TOKENFUSE_IDENTITY_MAP") != "/etc/tokenfuse/identity/identity.json":
    print("the preflight does not read the map at strict=enforce")
print("KEYS=" + (env.get("TOKENFUSE_CLIENT_KEYS") or ""))
')"
  while IFS= read -r l; do case "$l" in KEYS=*|"") ;; *) fail "C: $l" ;; esac; done <<<"$pf_out"
  pfkeys="$(sed -n 's/^KEYS=//p' <<<"$pf_out")"
  if leaks "$S" "$pfkeys"; then fail "C: the preflight pod was given a real client key, not a throwaway one"; fi
  [ -z "$(q "$S" '[k for k in o if "preflight" in k]')" ] || [ "$(q "$S" '[k for k in o if "preflight" in k]')" = "[]" ] || fail "C: the preflight left its pod or ConfigMap behind"
  if leaks "$S" "$out" "$(cat "$S.calls")"; then fail "C: a minted secret appears in what the mint printed or on a kubectl command line"; fi
  [ "$(rolls "$S" tokenfuse-gateway)" = 1 ] || fail "C: the gateway rolled $(rolls "$S" tokenfuse-gateway) time(s) on the mint, not once"
  grep -qE '^[0-9a-f]{64}$' <<<"$(q "$S" "o['deployment/tokenfuse-gateway']['spec']['template']['metadata'].get('annotations', {}).get('taipanbox.dev/identity-settings-sha256', '')")" \
    || fail "C: the gateway's pod template carries no identity-settings sha256, so a changed limit would restart nothing"
  grep -qF "$KD/support-bot" <<<"$out" && grep -qF 'agent://acme.example/agents/recon' <<<"$out" \
    || fail "C: the closing note does not name each agent's key file and id"

  # C2. a re-run, naming nothing, writes nothing and rolls nothing
  w0="$(nwrites "$S")"; r0="$(rolls "$S" tokenfuse-gateway)"; cp "$KD/recon" "$scratch/recon.before"
  out="$(settle "$S" "$KD")"
  [ "$(rc_of "$out")" = 0 ] || fail "C: a re-run naming nothing was refused: $(grep '^die' <<<"$out" | head -1)"
  [ "$(nwrites "$S")" = "$w0" ] || fail "C: a re-run naming nothing wrote: $(q "$S" 's["writes"][int(sys.argv[3]):]' "$w0")"
  [ "$(rolls "$S" tokenfuse-gateway)" = "$r0" ] || fail "C: a re-run naming nothing rolled the gateway"
  cmp -s "$KD/recon" "$scratch/recon.before" || fail "C: a re-run changed an agent's key file"

  # C3. AGENT_KEYS=recon drops support-bot, keeps recon byte for byte
  out="$(AGENT_KEYS=recon settle "$S" "$KD")"
  spec2="$(data_of "$S" secret/gateway-client-keys client_keys)"
  [ "$(rc_of "$out")" = 0 ] || fail "C: AGENT_KEYS=recon was refused: $(grep '^die' <<<"$out" | head -1)"
  [ ! -e "$KD/support-bot" ] || fail "C: AGENT_KEYS=recon left the dead key file $KD/support-bot on disk (issue 292)"
  [ -f "$KD/recon" ] || fail "C: AGENT_KEYS=recon removed the key file of an agent it kept"
  grep -qF 'support-bot' <<<"$out" && grep -qi 'removed' <<<"$out" || fail "C: dropping an agent did not say its key file was removed"
  grep -q ':agent-support-bot' <<<"$spec2" && fail "C: AGENT_KEYS=recon left agent-support-bot's key in the Secret"
  [ "$(tr ',' '\n' <<<"$spec2" | grep ':agent-recon$')" = "$(tr ',' '\n' <<<"$spec" | grep ':agent-recon$')" ] || fail "C: dropping one agent changed another agent's key"
  [ "$(cm_of "$S" configmap/gateway-identity-settings agent_key_ids)" = ",agent-recon" ] || fail "C: the gateway would still admit a dropped agent's key (agent_key_ids $(cm_of "$S" configmap/gateway-identity-settings agent_key_ids))"
  grep -qF 'agents/support-bot' <<<"$(cm_of "$S" configmap/gateway-identity-map identity.json)" && fail "C: the map still binds a dropped agent"

  # C4. settings move and are kept: KEY_RPS and one budget, then a run naming nothing
  out="$(KEY_RPS=5 UNIT_BUDGETS=agents=7,peer=3 settle "$S" "$KD")"
  [ "$(rc_of "$out")" = 0 ] || fail "C: KEY_RPS=5 UNIT_BUDGETS=agents=7,peer=3 was refused: $(grep '^die' <<<"$out" | head -1)"
  out="$(UNIT_BUDGETS=drills=4 settle "$S" "$KD")"
  [ "$(cm_of "$S" configmap/gateway-identity-settings key_rps)" = 5 ] || fail "C: KEY_RPS was not kept for the next deploy"
  ub="$(cm_of "$S" configmap/gateway-identity-settings unit_budgets)"
  [ "$ub" = "console=50,agents=7,peer=3,drills=4,broker=25,costcrew=50,bedrock=100" ] || fail "C: the budgets kept are '$ub', not the ones set over two runs with the rest at their defaults"
  grep -qF '{"id":"agents","name":"The operator agents","budget_usd_month":7}' <<<"$(cm_of "$S" configmap/gateway-identity-map identity.json)" \
    || fail "C: the map does not carry UNIT_BUDGETS' agents=7"
fi

# C5. every bad setting is refused with nothing written
for bad in "KEY_RPS=0" "KEY_RPS=abc" "KEY_RPS=1e3" "KEY_BURST=0.5" "KEY_CONCURRENCY=1.5" "UNIT_BUDGETS=agents=-1" "UNIT_BUDGETS=agents=007" \
           "UNIT_BUDGETS=ghost=1" "UNIT_BUDGETS=agents=1,agents=2" "AGENT_KEYS=Bad" "AGENT_KEYS=a,a" "AGENT_KEYS=-a" "AGENT_KEYS=" "AGENT_KEYS=none,a" "AGENT_KEYS=a,none"; do
  S="$scratch/c5.json"; new_cluster "$S" acme.example
  # shellcheck disable=SC2163  # $bad is NAME=value, exported as such
  out="$(export "$bad"; settle "$S" "$scratch/k5")"
  if [ "$(rc_of "$out")" = 0 ] || ! grep -q "^die: ${bad%%=*}" <<<"$out"; then
    fail "C: $bad was not refused by name: $(grep '^die' <<<"$out" | head -1)"
  fi
  [ "$(nwrites "$S")" = 0 ] || fail "C: $bad was refused after something was written"
  unset "${bad%%=*}"
done
out="$(K_STATE=/dev/null lib 'KEY_RPS=0; identity_settings_check; echo rc=0')"
grep -q '^die: KEY_RPS' <<<"$out" || fail "C: identity_settings_check, which the launchers run before installing, takes KEY_RPS=0"

# C6. a minted cluster holding the shared agents key
S="$scratch/c6.json"; new_cluster "$S" acme.example
put_keys "$S" "gate-aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa:felyx,gate-bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb:agents,gate-cccccccccccccccccccccccccccccccccccccccc:drills,gate-dddddddddddddddddddddddddddddddddddddddd:broker,gate-eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee:costcrew,gate-ffffffffffffffffffffffffffffffffffffffff:drills-broker,gate-gggggggggggggggggggggggggggggggggggggggg:broker-caller" minted
out="$(guard "$S")"
{ [ "$(rc_of "$out")" != 0 ] && grep -q "holds the shared 'agents' key" <<<"$out"; } \
  || fail "C: the guard let a deploy over the shared agents key go on with no AGENT_KEYS: $(tail -1 <<<"$out")"
[ "$(nwrites "$S")" = 0 ] || fail "C: the guard wrote before it refused"
out="$(settle "$S" "$scratch/k6")"
[ "$(rc_of "$out")" != 0 ] || fail "C: identity/mint.sh's path (the settle alone) retired the shared agents key with no AGENT_KEYS"
out="$(AGENT_KEYS=none guard "$S")"
[ "$(rc_of "$out")" = 0 ] || fail "C: the guard refused AGENT_KEYS=none over the shared agents key: $(grep '^die' <<<"$out" | head -1)"
out="$(AGENT_KEYS=none settle "$S" "$scratch/k6")"
spec="$(data_of "$S" secret/gateway-client-keys client_keys)"
[ "$(rc_of "$out")" = 0 ] || fail "C: AGENT_KEYS=none over the shared agents key was refused: $(grep '^die' <<<"$out" | head -1)"
[ "$spec" = "gate-aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa:felyx,gate-cccccccccccccccccccccccccccccccccccccccc:drills,gate-dddddddddddddddddddddddddddddddddddddddd:broker,gate-eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee:costcrew,gate-ffffffffffffffffffffffffffffffffffffffff:drills-broker,gate-gggggggggggggggggggggggggggggggggggggggg:broker-caller" ] \
  || fail "C: retiring the agents key did not keep every other key byte for byte: $(tr ',' '\n' <<<"$spec" | sed 's/^.*://' | tr '\n' ' ')"
grep -q "retired" <<<"$out" || fail "C: retiring the shared agents key was not said"

# C7. the pinned gateway refuses the map: nothing written, its words shown
S="$scratch/c7.json"; new_cluster "$S" acme.example
setst "$S" preflight '"refused"'
setst "$S" preflight_log '"tokenfuse: TOKENFUSE_IDENTITY_MAP: keys[].key_id \"x\" names every agent (invariant 159)"'
out="$(AGENT_KEYS=a settle "$S" "$scratch/k7")"
[ "$(rc_of "$out")" != 0 ] || fail "C: the mint went on when the pinned gateway refused its map"
grep -qF 'invariant 159' <<<"$out" || fail "C: the gateway's own words were not shown when it refused the map"
[ -z "$(q "$S" '[k for k in o if k in ("secret/gateway-client-keys", "configmap/gateway-identity-map")]' | tr -d '[]')" ] \
  || fail "C: the keys or the map were written although the pinned gateway refused the map"
for v in nopull silent; do
  S="$scratch/c7$v.json"; new_cluster "$S" acme.example; setst "$S" preflight "\"$v\""
  out="$(IDM_PREFLIGHT_WAIT=1 settle "$S" "$scratch/k7")"
  [ "$(rc_of "$out")" != 0 ] || fail "C: the mint went on when the preflight said nothing ($v)"
done

# C8. the operator's own keys and map: checked before the first apply, refused there
S="$scratch/c8.json"; new_cluster "$S" acme.example
put_keys "$S" "op-aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa:drills-broker,op-bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb:broker-caller,op-cccccccccccccccccccccccccccccccc:mine" ""
opmap='{"units":[{"id":"u"}],"keys":[{"key_id":"mine","unit":"u","agents":["agent://acme.example/agents/*"]}]}'
python3 -c 'import json,sys;s=json.load(open(sys.argv[1]));s["objects"]["configmap/gateway-identity-map"]={"kind":"ConfigMap","metadata":{"name":"gateway-identity-map","resourceVersion":"8"},"data":{"identity.json":sys.argv[2],"map_path":"/etc/tokenfuse/identity/identity.json"}};json.dump(s,open(sys.argv[1],"w"))' "$S" "$opmap"
out="$(guard "$S")"
[ "$(rc_of "$out")" = 0 ] || fail "C: the guard refused the operator's map although the pinned gateway loads it: $(grep '^die' <<<"$out" | head -1)"
[ "$(q "$S" 's["preflight_maps"][-1] if s["preflight_maps"] else ""')" = "$opmap" ] || fail "C: the guard did not ask the pinned gateway about the operator's own map"
setst "$S" preflight '"refused"'
out="$(IDM_GATEWAY_IMAGE=ghcr.io/taipanbox/tokenfuse:v9.9.9@sha256:1111111111111111111111111111111111111111111111111111111111111111 guard "$S")"
[ "$(rc_of "$out")" != 0 ] || fail "C: the guard let a deploy go on although the pinned gateway refuses the operator's map"
setst "$S" preflight '"listening"'
out="$(settle "$S" "$scratch/k8")"
[ "$(rc_of "$out")" = 0 ] || fail "C: the settle refused a cluster on the operator's keys: $(grep '^die' <<<"$out" | head -1)"
[ "$(data_of "$S" secret/gateway-client-keys client_keys)" = "op-aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa:drills-broker,op-bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb:broker-caller,op-cccccccccccccccccccccccccccccccc:mine" ] \
  || fail "C: the settle rewrote the operator's own keys"
[ "$(cm_of "$S" configmap/gateway-identity-map identity.json)" = "$opmap" ] || fail "C: the settle rewrote the operator's own map"
[ "$(cm_of "$S" configmap/gateway-identity-settings key_rps)" = 2 ] || fail "C: the per-key limits are not set on a cluster on the operator's keys"

# C9 to C14: the parts of the settle that only a mutant would break (CLAUDE.md invariant 102, review 2026-12-10).
# C9. a minted cluster: the guard runs the pinned gateway's preflight before the first apply
S="$scratch/c9.json"; new_cluster "$S" acme.example
out="$(AGENT_KEYS=a settle "$S" "$scratch/k9")"; [ "$(rc_of "$out")" = 0 ] || fail "C: C9 setup: $(grep '^die' <<<"$out" | head -1)"
setst "$S" preflight '"refused"'; w0="$(nwrites "$S")"
out="$(IDM_GATEWAY_IMAGE=ghcr.io/taipanbox/tokenfuse:v9.9.9@sha256:1111111111111111111111111111111111111111111111111111111111111111 guard "$S")"
[ "$(rc_of "$out")" != 0 ] || fail "C: on a minted cluster the guard let a deploy go on although the pinned gateway refuses the map it holds (no preflight before the first apply)"
[ "$(nwrites "$S")" = "$w0" ] || fail "C: the guard wrote on a minted cluster"
# C10. a changed limit or budget rolls the gateway, once; an unchanged run rolls nothing
S="$scratch/c10.json"; new_cluster "$S" acme.example
python3 - "$S" <<'PY'
import json, sys
s = json.load(open(sys.argv[1]))
s["objects"]["deployment/tokenfuse-mcp-broker"] = {"kind": "Deployment", "metadata": {"name": "tokenfuse-mcp-broker", "resourceVersion": "1"}, "spec": {"template": {"metadata": {"labels": {"app": "tokenfuse-mcp-broker"}}}}}
json.dump(s, open(sys.argv[1], "w"))
PY
out="$(AGENT_KEYS=a settle "$S" "$scratch/k10")"; [ "$(rc_of "$out")" = 0 ] || fail "C: C10 setup: $(grep '^die' <<<"$out" | head -1)"
r0="$(rolls "$S" tokenfuse-gateway)"; b0="$(rolls "$S" tokenfuse-mcp-broker)"
out="$(KEY_RPS=7 settle "$S" "$scratch/k10")"
[ "$(rolls "$S" tokenfuse-gateway)" = $((r0 + 1)) ] || fail "C: a changed KEY_RPS did not roll the gateway exactly once ($r0 -> $(rolls "$S" tokenfuse-gateway)), so it would keep the old rate"
[ "$(rolls "$S" tokenfuse-mcp-broker)" = "$b0" ] || fail "C: a changed KEY_RPS rolled the MCP broker, which reads the map and not the limits"
r0="$(rolls "$S" tokenfuse-gateway)"; b0="$(rolls "$S" tokenfuse-mcp-broker)"
out="$(UNIT_BUDGETS=agents=3 settle "$S" "$scratch/k10")"
[ "$(rolls "$S" tokenfuse-gateway)" = $((r0 + 1)) ] || fail "C: a changed budget did not roll the gateway exactly once"
[ "$(rolls "$S" tokenfuse-mcp-broker)" = $((b0 + 1)) ] || fail "C: a changed map did not roll the MCP broker exactly once, so it would keep reading the old map"
gs="$(q "$S" "o['deployment/tokenfuse-gateway']['spec']['template']['metadata']['annotations']['taipanbox.dev/identity-map-sha256']")"
bs="$(q "$S" "o['deployment/tokenfuse-mcp-broker']['spec']['template']['metadata']['annotations']['taipanbox.dev/identity-map-sha256']")"
[ "$gs" = "$bs" ] || fail "C: the MCP broker's identity-map sha256 is not the gateway's"
r0="$(rolls "$S" tokenfuse-gateway)"; b0="$(rolls "$S" tokenfuse-mcp-broker)"
out="$(settle "$S" "$scratch/k10")"
{ [ "$(rolls "$S" tokenfuse-gateway)" = "$r0" ] && [ "$(rolls "$S" tokenfuse-mcp-broker)" = "$b0" ]; } || fail "C: a run that changed nothing rolled the gateway or the broker"
# C11. two keys with one secret are refused with nothing written
S="$scratch/c11.json"; new_cluster "$S" acme.example
dupsec="gate-aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
put_keys "$S" "$dupsec:felyx,$dupsec:drills,gate-cccccccccccccccccccccccccccccccccccccccc:broker,gate-dddddddddddddddddddddddddddddddddddddddd:costcrew,gate-eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee:drills-broker,gate-ffffffffffffffffffffffffffffffffffffffff:broker-caller" minted
w0="$(nwrites "$S")"; out="$(settle "$S" "$scratch/k11")"
{ [ "$(rc_of "$out")" != 0 ] && grep -q 'came out the same' <<<"$out"; } || fail "C: a minted Secret whose two keys share one secret was not refused as such: $(grep '^die' <<<"$out" | head -1)"
# C12. a limit edited by hand into one the gateway refuses stops the run
S="$scratch/c12.json"; new_cluster "$S" acme.example
out="$(AGENT_KEYS=a settle "$S" "$scratch/k12")"
python3 -c 'import json,sys;s=json.load(open(sys.argv[1]));s["objects"]["configmap/gateway-identity-settings"]["data"]["key_rps"]="0";json.dump(s,open(sys.argv[1],"w"))' "$S"
w0="$(nwrites "$S")"; out="$(settle "$S" "$scratch/k12")"
{ [ "$(rc_of "$out")" != 0 ] && grep -q 'edited by hand' <<<"$out"; } || fail "C: a kept key_rps of 0 did not stop the run: $(grep '^die' <<<"$out" | head -1)"
[ "$(nwrites "$S")" = "$w0" ] || fail "C: a run stopped on a hand-edited key_rps wrote before it stopped"
# C13. the most agents is 64: 64 are minted, 65 are refused with nothing written
S="$scratch/c13.json"; new_cluster "$S" acme.example
names64="$(python3 -c 'print(",".join("a%d" % i for i in range(64)))')"
out="$(AGENT_KEYS="$names64" settle "$S" "$scratch/k13")"
[ "$(rc_of "$out")" = 0 ] || fail "C: AGENT_KEYS of 64 agents was refused: $(grep '^die' <<<"$out" | head -1)"
S="$scratch/c13b.json"; new_cluster "$S" acme.example
out="$(AGENT_KEYS="$names64,a64" settle "$S" "$scratch/k13b")"
{ [ "$(rc_of "$out")" != 0 ] && [ "$(nwrites "$S")" = 0 ]; } || fail "C: AGENT_KEYS of 65 agents was not refused with nothing written"
# C14. the operator's own key called agents is not dropped in silence
S="$scratch/c14.json"; new_cluster "$S" acme.example
put_keys "$S" "op-aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa:drills-broker,op-bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb:broker-caller,op-cccccccccccccccccccccccccccccccc:agents" ""
out="$(guard "$S")"
{ [ "$(rc_of "$out")" != 0 ] && grep -q "holds your own key 'agents'" <<<"$out"; } || fail "C: the guard let a deploy go on although the operator's own key agents would be refused 401 with no word: $(tail -1 <<<"$out")"
python3 - "$S" <<'PY'
import json, sys
s = json.load(open(sys.argv[1]))
s["objects"]["configmap/gateway-static-keys"] = {"kind": "ConfigMap", "metadata": {"name": "gateway-static-keys", "resourceVersion": "9"}, "data": {"operator_key_ids": ",agents"}}
json.dump(s, open(sys.argv[1], "w"))
PY
out="$(guard "$S")"
[ "$(rc_of "$out")" = 0 ] || fail "C: the guard refused the operator's key agents although gateway-static-keys names it: $(grep '^die' <<<"$out" | head -1)"
# C15. the operator's Secret taken over by identity/up.sh leaves no minted agent keys on the gateway's list
grep -q 'agent_key_ids' identity/up.sh && grep -q '"data":{"agent_key_ids":""}' identity/up.sh \
  || fail "C: identity/up.sh does not empty agent_key_ids when it takes a minted Secret over, so the gateway would refuse its new keys"

# C16. a stop writes nothing (issue 288): foreign content in a per-key Secret stops a run that would also add
# an agent, and nothing is left behind: not the new agent's key in gateway-client-keys, not its id in the settings.
S="$scratch/c16.json"; new_cluster "$S" acme.example
out="$(AGENT_KEYS=a settle "$S" "$scratch/k16")"; [ "$(rc_of "$out")" = 0 ] || fail "C: C16 setup: $(grep '^die' <<<"$out" | head -1)"
python3 - "$S" <<'PY2'
import base64, json, sys
s = json.load(open(sys.argv[1]))
s["objects"]["secret/felyx-client-key"]["data"]["client_key"] = base64.b64encode(b"somebody-elses-key").decode()
json.dump(s, open(sys.argv[1], "w"))
PY2
w0="$(nwrites "$S")"; spec16="$(data_of "$S" secret/gateway-client-keys client_keys)"; ids16="$(cm_of "$S" configmap/gateway-identity-settings agent_key_ids)"
out="$(AGENT_KEYS=a,b settle "$S" "$scratch/k16")"
{ [ "$(rc_of "$out")" != 0 ] && grep -q 'Nothing was changed' <<<"$out"; } || fail "C: foreign content in felyx-client-key did not stop a run that adds an agent: $(grep '^die' <<<"$out" | head -1)"
[ "$(nwrites "$S")" = "$w0" ] || fail "C: a run stopped on a foreign per-key Secret left writes behind: $(q "$S" 's["writes"][int(sys.argv[3]):]' "$w0")"
[ "$(data_of "$S" secret/gateway-client-keys client_keys)" = "$spec16" ] || fail "C: a run stopped on a foreign per-key Secret changed gateway-client-keys"
[ "$(cm_of "$S" configmap/gateway-identity-settings agent_key_ids)" = "$ids16" ] || fail "C: a run stopped on a foreign per-key Secret changed the settings"
# C17. a drop writes the settings first and the Secret second (issue 288), the reverse of an add
S="$scratch/c17.json"; new_cluster "$S" acme.example
out="$(AGENT_KEYS=a,b settle "$S" "$scratch/k17")"; [ "$(rc_of "$out")" = 0 ] || fail "C: C17 setup: $(grep '^die' <<<"$out" | head -1)"
w0="$(nwrites "$S")"
out="$(AGENT_KEYS=a settle "$S" "$scratch/k17")"; [ "$(rc_of "$out")" = 0 ] || fail "C: C17 drop was refused: $(grep '^die' <<<"$out" | head -1)"
order="$(q "$S" '" ".join(w for w in s["writes"][int(sys.argv[3]):] if w.startswith("patch configmap/gateway-identity-settings") or w.startswith("patch secret/gateway-client-keys"))' "$w0")"
[ "$order" = "patch configmap/gateway-identity-settings patch secret/gateway-client-keys" ] \
  || fail "C: dropping an agent wrote '$order', not the settings ConfigMap first and the Secret second, so a gateway restarting between them would name a key it no longer holds"
# C18. an add writes the Secret first and the settings second (the other half of the order)
S="$scratch/c18.json"; new_cluster "$S" acme.example
out="$(AGENT_KEYS=a settle "$S" "$scratch/k18")"; [ "$(rc_of "$out")" = 0 ] || fail "C: C18 setup: $(grep '^die' <<<"$out" | head -1)"
w0="$(nwrites "$S")"
out="$(AGENT_KEYS=a,b settle "$S" "$scratch/k18")"; [ "$(rc_of "$out")" = 0 ] || fail "C: C18 add was refused: $(grep '^die' <<<"$out" | head -1)"
order="$(q "$S" '" ".join(w for w in s["writes"][int(sys.argv[3]):] if w.startswith("patch configmap/gateway-identity-settings") or w.startswith("patch secret/gateway-client-keys"))' "$w0")"
[ "$order" = "patch secret/gateway-client-keys patch configmap/gateway-identity-settings" ] \
  || fail "C: adding an agent wrote '$order', not the Secret first and the settings second, so the gateway would name a key it does not yet hold"

# C19. the preflight is skipped when the map's sha256 and the gateway image are the ones the last preflight loaded
# (issue 290): it is a pod and two objects, 10 to 30 seconds, on every deploy of a minted cluster otherwise.
IMG2=ghcr.io/taipanbox/tokenfuse:v9.9.9@sha256:2222222222222222222222222222222222222222222222222222222222222222
S="$scratch/c19.json"; new_cluster "$S" acme.example
out="$(AGENT_KEYS=a settle "$S" "$scratch/k19")"; [ "$(rc_of "$out")" = 0 ] || fail "C: C19 setup: $(grep '^die' <<<"$out" | head -1)"
pods() { q "$1" 'len(s["preflight_pods"])'; }
[ "$(pods "$S")" = 1 ] || fail "C: the first mint started $(pods "$S") preflight pod(s), not one"
rec="$(cm_of "$S" configmap/identity-map-checked ok)"
img0="$(sed -n 's/^ *image: \(ghcr\.io\/taipanbox\/tokenfuse:[^ ]*\)$/\1/p' manifests/10-planes.yaml | head -n 1)"
msha="$(cm_of "$S" configmap/gateway-identity-map identity.json | python3 -c 'import hashlib,sys;print(hashlib.sha256(sys.stdin.read().rstrip("\n").encode()).hexdigest())')"
[ "$rec" = "$msha $img0" ] || fail "C: the preflight left the record '$rec', not the map's sha256 and the image it loaded ('$msha $img0')"
out="$(settle "$S" "$scratch/k19")"
[ "$(pods "$S")" = 1 ] || fail "C: a re-run with the same map and image started another preflight pod ($(pods "$S"))"
out="$(guard "$S")"
[ "$(pods "$S")" = 1 ] || fail "C: the guard on an unchanged map and image started another preflight pod ($(pods "$S"))"
out="$(UNIT_BUDGETS=agents=3 settle "$S" "$scratch/k19")"; [ "$(rc_of "$out")" = 0 ] || fail "C: C19 a changed budget was refused: $(grep '^die' <<<"$out" | head -1)"
[ "$(pods "$S")" = 2 ] || fail "C: a changed map did not start a preflight pod ($(pods "$S")), so a map the gateway refuses would go unread"
out="$(IDM_GATEWAY_IMAGE=$IMG2 settle "$S" "$scratch/k19")"
[ "$(pods "$S")" = 3 ] || fail "C: another gateway image did not start a preflight pod ($(pods "$S")), so the new image's reading of the map would go unchecked"
S="$scratch/c19b.json"; new_cluster "$S" acme.example
setst "$S" preflight '"refused"'
out="$(AGENT_KEYS=a settle "$S" "$scratch/k19b")"
[ -z "$(cm_of "$S" configmap/identity-map-checked ok)" ] || fail "C: a map the pinned gateway refused was recorded as loaded"

# C20. every agent dropped (AGENT_KEYS=none): their key files go, the directory stays, and a file that is not a dropped agent's is not touched
S="$scratch/c20.json"; new_cluster "$S" acme.example; KD20="$scratch/k20"
out="$(AGENT_KEYS=a,b settle "$S" "$KD20")"; [ "$(rc_of "$out")" = 0 ] || fail "C: C20 setup: $(grep '^die' <<<"$out" | head -1)"
printf 'mine\n' > "$KD20/notes.txt"
out="$(AGENT_KEYS=none settle "$S" "$KD20")"; [ "$(rc_of "$out")" = 0 ] || fail "C: C20 AGENT_KEYS=none was refused: $(grep '^die' <<<"$out" | head -1)"
{ [ ! -e "$KD20/a" ] && [ ! -e "$KD20/b" ]; } || fail "C: AGENT_KEYS=none left the key files of the agents it dropped"
[ -f "$KD20/notes.txt" ] || fail "C: dropping agents removed a file in agent-keys/ that was not one of their key files"

# ---- D. the Bedrock door's map ---------------------------------------------------------------
dmap="$(lib 'bedrock_door_map acme.example 100')"
out="$(rule "$dmap")" || fail "D: the Bedrock door's map breaks the rule: $out"
grep -qF '"budget_usd_month":100' <<<"$dmap" || fail "D: the Bedrock door's map carries no monthly budget"
grep -qF '"agents":["agent://acme.example/agents/*"]' <<<"$dmap" && fail "D: the Bedrock door's key still speaks for every agent under agents/"
grep -qF '{"match":"agent://acme.example/agents/*","unit":"agents"}' <<<"$dmap" || fail "D: the Bedrock door's map no longer puts the operator's agents in unit agents"
grep -qF '{"match":"agent://peer.acme.example/*","unit":"agents"}' <<<"$dmap" || fail "D: the Bedrock door's map no longer keeps a peer site's agents out"
b="$(IDM_BUDGETS=x lib 'IDM_BUDGETS="console=1,agents=1,peer=1,drills=1,broker=1,costcrew=1,bedrock=9"; bedrock_door_budget')"
[ "$b" = 9 ] || fail "D: the Bedrock door's budget is '$b', not UNIT_BUDGETS' bedrock as this run resolved it"

if [ "$fails" -gt 0 ]; then
  echo
  echo "$fails way(s) a key speaks for more agents than it names, or spends without a bound. See CLAUDE.md invariant 102."
  exit 1
fi
echo "OK: each minted key speaks for one agent or is a shared process key narrowed to its agents (drills, drills-broker, broker, costcrew),"
echo "    every minted unit has a monthly budget, every key a rate, a burst and a number in flight, all settings checked before"
echo "    the install and kept, the shared agents key retired only on AGENT_KEYS, and the pinned gateway reads each map first."
