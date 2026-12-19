# The gateway's client keys when the operator brought none: minted here, once, and
# never rewritten. Sourced by deploy.sh, cloud/gcp/deploy-gcp.sh,
# cloud/aws/deploy-aws.sh and identity/mint.sh, not run. CLAUDE.md invariants 50 and 102.
#
# @decided 2026-10-17 (paraphrased): close the agent-security findings of the
# 2026-10-17 review, starting with the defaults. The gateway never answers an
# unnamed caller: manifests/10-planes.yaml reads TOKENFUSE_CLIENT_KEYS from the
# Secret gateway-client-keys and that reference is not optional, so a gateway with
# no keys does not start.
#
# @decided 2026-12-10 (paraphrased, the 2026-12-10 cluster run, finding K1): a client
# key speaks for the one agent it names; one process that genuinely speaks for many
# agents is marked shared and narrowed to them; every minted unit has a monthly budget;
# each key has a rate limit on by default; every one of those is a setting with a default.
# CLAUDE.md invariant 102. The keys a cluster given no files by identity/up.sh gets:
#
#   felyx          the console's copilot, bound to exactly agent://<td>/genaryx/felyx, in
#                  unit `console`; its secret is also in the Secret felyx-client-key
#   agent-<name>   one key per operator agent named in AGENT_KEYS, bound to exactly
#                  agent://<td>/agents/<name>, in unit `agents`; each secret is written to
#                  <dir>/<name> on this machine, 0600, whose PATH the deploy prints
#   drills         the scheduled drills, agent://mockryx.local/*, unit `drills`, SHARED
#   costcrew       the CostCrew crew, agent://<td>/costcrew/* (every analyst the operator
#                  hires), unit `costcrew`, SHARED; also in the Secret costcrew-client-key
#   broker         the MCP broker's own key for its tool-call check when it relays an agent
#                  token: agent://<td>/agents/* (the operator's agents, whose tokens it
#                  relays; never a peer site's), unit `broker`, SHARED; also in broker-taint-key
#   drills-broker  the drills' key for the MCP broker, agent://mockryx.local/* and
#                  agent://ungranted.invalid/rehearsal/* (the id the tool-hold drill sends,
#                  which no grant names, CLAUDE.md invariant 85), unit `drills`,
#                  SHARED; also in the Secret drills-broker-key
#   broker-caller  the typed door's caller key, bound to exactly agent://<td>/typed-broker,
#                  in unit `broker`; the broker's door Secret holds the same entry
#
# "Shared" is tokenfuse's `"shared": true` (its invariant 159): an entry that may speak as
# more than one agent loads only with it. Only those four carry it, each a process that
# speaks for many agents and none of them an agent. tokenfuse v1.29.0 and earlier ignore the
# field (their map reader takes unknown fields) and v1.30.0, the pin, requires it, so the
# same map loads on both. Two prefixes name the units agent tokens carry: agent://<td>/agents/*
# in `agents`, which the broker's pattern also matches (tokenfuse refuses an agent token whose
# unit is not one the map names for its subject, unit_contradicts_map, and without the prefix
# the broker's unit would be the only one), and agent://peer.<td>/* in `peer`, so a peer
# site's agents are held to the peer unit's budget, apart from the operator's.
#
# The shared `agents` key (one key for every agent under agents/, until 2026-12-10) is
# retired only on the operator's word: a minted cluster that still holds it stops the
# deploy before anything is applied until AGENT_KEYS is set (a list, or `none`).
#
# Why drills-broker and broker-caller are gateway keys at all (CLAUDE.md invariant 85):
# the MCP broker asks the gateway's tool-call check about every tool call, and for a
# static key it asks with the CALLER's own key (tokenfuse invariant 118). One secret and
# one id at both doors. A cluster whose typed door was minted before them keeps the
# broker's secret: a missing entry is taken from the broker's Secret (or from
# drills-broker-key) before a new one is minted.
#
# SETTINGS, from the environment, each kept in ConfigMap gateway-identity-settings so a
# deploy that names none keeps them (identity_settings_check refuses a bad one before
# anything is installed):
#   AGENT_KEYS        a,b,c: one key each (lower-case letters, digits and -, at most 48);
#                     `none`: no agent keys (agents use agent tokens, invariant 54).
#                     Unset: the agents the minted Secret already holds keys for.
#   KEY_RPS           calls per second per key (TOKENFUSE_KEY_RPS), default 2
#   KEY_BURST         the most calls a key's bucket holds (TOKENFUSE_KEY_BURST), default 10
#   KEY_CONCURRENCY   calls in flight per key (TOKENFUSE_KEY_CONCURRENCY), default 8
#   UNIT_BUDGETS      unit=usd,... monthly budgets for the units console, agents, peer,
#                     drills, broker, costcrew and bedrock (the Bedrock door's agents);
#                     defaults below. A unit not named keeps its value.
# The limits apply on the operator's own keys too; the budgets live in the minted map only
# (an operator's own map carries its own).
#
# A run id is the caller's, in tokenfuse v1.30.0: nothing assigns one and the map cannot
# bind one. A fresh run id per call escapes the per-run ceiling (invariant 28) and not the
# unit's monthly budget, which is the bound this file adds for every unit it mints; run
# ownership (tokenfuse invariant 120) keeps another key out of a run.
#
# THE PREFLIGHT. Before a map is put in force, the gateway image manifests/10-planes.yaml
# pins reads it in a one-shot pod (identity_map_preflight). A map that image would refuse
# stops the run with the gateway's own words, before the map is written, so a pin that
# brings a stricter rule never meets a map it refuses on a live gateway.
#
# WHAT A RUN DOES, by what the cluster holds:
#   nothing                     mints the keys, creates the Secret (labelled
#                               taipanbox.dev/identity=minted), the per-key Secrets
#                               and the map's ConfigMap
#   the minted Secret           keeps every secret byte for byte; adds the agents
#                               AGENT_KEYS names and drops those it no longer names;
#                               puts back a deleted per-key Secret or map; rewrites the
#                               map when the domain, the agents or a budget moved
#   the operator's Secret       its keys and map alone: identity/up.sh owns them
#   a map and no Secret         refuses: a map's bindings name keys the cluster
#                               does not have, and the gateway needs keys
# Then it writes onto the gateway's pod template the map's sha256, the Secret's
# resourceVersion and the settings' sha256, and onto the console's the
# felyx-client-key resourceVersion, so each rolls exactly when what it reads changed.
#
# Every document goes to `kubectl create -f -` or `patch --patch-file /dev/stdin`
# on stdin: no secret is on a command line, and never `apply`, whose
# last-applied annotation would keep a second copy of every value.
#
#   . "$ROOT/lib/gen.sh" || die "no lib/gen.sh in $ROOT"
#   . "$ROOT/lib/identity-mint.sh" || die "no lib/identity-mint.sh in $ROOT"
#   identity_settings_check                   # before anything is installed
#   identity_mint_guard                       # before the first apply
#   identity_mint_settle "$ROOT/agent-keys"   # after `apply -k` and the trust-domain patch
#
# Needs in scope, from the caller: die() and k_ (its kubectl runner, given ONE
# string, as the deploy scripts' runner over ssh is), and python3. It sources the one
# generator itself (CLAUDE.md invariant 41), so a caller cannot reach the mint without it.
IDM_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")/.." && pwd)"
. "$IDM_ROOT/lib/gen.sh" || return 1
# identity-mint: begin
# The deploy scripts print with say(); a note is one indented line, as identity/up.sh prints it.
if ! declare -F note >/dev/null; then note() { printf '   %s\n' "$*"; }; fi
IDM_NS=agent-stack
IDM_SECRET=gateway-client-keys
IDM_SECRET_KEY=client_keys
IDM_FELYX_SECRET=felyx-client-key
IDM_FELYX_KEY=client_key
IDM_DRILLS_SECRET=drills-client-key
IDM_BROKER_SECRET=broker-taint-key
IDM_BROKER_KEY=client_key
IDM_COSTCREW_SECRET=costcrew-client-key
IDM_COSTCREW_KEY=client_key
IDM_DRILLS_KEY=client_key
IDM_DBROKER_SECRET=drills-broker-key
IDM_DBROKER_KEY=broker_key
IDM_DOOR_SECRET=tokenfuse-mcp-broker-keys
IDM_DOOR_KEY=TOKENFUSE_MCP_KEYS
IDM_CM=gateway-identity-map
IDM_MAP_KEY=identity.json
IDM_PATH_KEY=map_path
IDM_MAP_DIR=/etc/tokenfuse/identity
IDM_SETTINGS_CM=gateway-identity-settings
IDM_LABEL=taipanbox.dev/identity
IDM_ANN_MAP=taipanbox.dev/identity-map-sha256
IDM_ANN_KEYS=taipanbox.dev/client-keys-version
IDM_ANN_SETTINGS=taipanbox.dev/identity-settings-sha256
IDM_ANN_FELYX=taipanbox.dev/felyx-key-version
IDM_PREFLIGHT=identity-map-preflight
IDM_PREFLIGHT_REC=identity-map-checked  # ConfigMap: "<map sha256> <image>" of the last map the pinned gateway loaded
# The key ids that may carry "shared": true, and nothing else (CLAUDE.md invariant 102).
IDM_SHARED_IDS="drills drills-broker broker costcrew"
# The units this file mints, each with its monthly budget in USD (bedrock is the Bedrock door's unit).
IDM_UNITS="console agents peer drills broker costcrew bedrock"
IDM_DEFAULT_BUDGETS="console=50,agents=100,peer=50,drills=10,broker=25,costcrew=50,bedrock=100"
IDM_DEFAULT_RPS=2
IDM_DEFAULT_BURST=10
IDM_DEFAULT_CONCURRENCY=8
IDM_MAX_AGENTS=64
IDM_MINTED=0       # 1 when the gateway runs keys this settle minted or kept as minted
IDM_DOMAIN=""      # the trust domain the minted map names
IDM_AGENTS=""      # the agent names the minted keys speak for, space separated
IDM_PREFLIGHT_DONE=0
IDM_RPS="" IDM_BURST="" IDM_CONCURRENCY="" IDM_BUDGETS=""

# ---- settings ------------------------------------------------------------------------------

# NAME: 0 when NAME is an agent name a key may be minted for.
idm_name_ok() {
  case "$1" in ""|-*|*-|*[!a-z0-9-]*) return 1 ;; esac
  [ "${#1}" -le 48 ]
}
# VALUE MIN MAX GRAMMAR: 0 when VALUE is a decimal in the grammar and within [MIN, MAX].
idm_num_in() {
  [[ "$1" =~ $4 ]] || return 1
  awk -v v="$1" -v lo="$2" -v hi="$3" 'BEGIN { exit !(v + 0 >= lo + 0 && v + 0 <= hi + 0) }'
}
# No sign, no exponent, no leading zero: the budgets go into the map as JSON numbers.
idm_rps_ok()  { idm_num_in "$1" 0.001 1000000 '^(0|[1-9][0-9]{0,6})(\.[0-9]{1,3})?$'; }
idm_burst_ok() { idm_num_in "$1" 1 1000000 '^[1-9][0-9]{0,6}(\.[0-9]{1,3})?$'; }
idm_conc_ok() { idm_num_in "$1" 1 1000000 '^[1-9][0-9]{0,6}$'; }
idm_usd_ok()  { idm_num_in "$1" 0.000001 10000000 '^(0|[1-9][0-9]{0,7})(\.[0-9]{1,6})?$'; }

# The AGENT_KEYS list, one name per line on stdout (nothing for `none`). Refuses a bad list.
idm_agent_list() {
  local rest="$1," n seen=" " count=0
  [ "$1" = none ] && return 0
  [ -n "$1" ] || die "AGENT_KEYS is empty: name the agents (a,b,c) or say none. Nothing was installed."
  while [ -n "$rest" ]; do
    n="${rest%%,*}"
    rest="${rest#*,}"
    [ "$n" != none ] || die "AGENT_KEYS names 'none' inside a list: none alone means no agent keys, and an agent is not called none. Nothing was installed."
    idm_name_ok "$n" || die "AGENT_KEYS names '$n', not an agent name (lower-case letters, digits and -, not at either end, at most 48). Nothing was installed."
    case "$seen" in *" $n "*) die "AGENT_KEYS names '$n' twice. Nothing was installed." ;; esac
    seen="$seen$n "
    count=$((count + 1))
    printf '%s\n' "$n"
  done
  [ "$count" -le "$IDM_MAX_AGENTS" ] || die "AGENT_KEYS names $count agents, more than $IDM_MAX_AGENTS. Nothing was installed."
}

# BUDGETS: refuses a UNIT_BUDGETS list that is not unit=usd,... over the units this file mints.
idm_budgets_ok() {
  local rest="$1," e u v seen=" "
  [ -n "$1" ] || die "UNIT_BUDGETS is empty: unset it to keep the budgets in force. Nothing was installed."
  while [ -n "$rest" ]; do
    e="${rest%%,*}"
    rest="${rest#*,}"
    u="${e%%=*}"
    v="${e#*=}"
    case " $IDM_UNITS " in *" $u "*) ;; *) die "UNIT_BUDGETS names unit '$u', not one of: $IDM_UNITS. Nothing was installed." ;; esac
    [ "$e" != "$u" ] && idm_usd_ok "$v" \
      || die "UNIT_BUDGETS gives unit $u the budget '$v', not a number of US dollars a month above 0 (at most six decimals). Nothing was installed."
    case "$seen" in *" $u "*) die "UNIT_BUDGETS names unit $u twice. Nothing was installed." ;; esac
    seen="$seen$u "
  done
}

# The settings a launcher was given, refused BEFORE anything is installed. Names the variable.
identity_settings_check() {
  if [ -n "${AGENT_KEYS+x}" ]; then idm_agent_list "$AGENT_KEYS" >/dev/null; fi
  if [ -n "${KEY_RPS:-}" ]; then idm_rps_ok "$KEY_RPS" || die "KEY_RPS is '$KEY_RPS', not a number of calls per second above 0 and at most 1000000 (at most three decimals). Nothing was installed."; fi
  if [ -n "${KEY_BURST:-}" ]; then idm_burst_ok "$KEY_BURST" || die "KEY_BURST is '$KEY_BURST', not a number from 1 to 1000000 (at most three decimals). Nothing was installed."; fi
  if [ -n "${KEY_CONCURRENCY:-}" ]; then idm_conc_ok "$KEY_CONCURRENCY" || die "KEY_CONCURRENCY is '$KEY_CONCURRENCY', not a whole number from 1 to 1000000. Nothing was installed."; fi
  if [ -n "${UNIT_BUDGETS+x}" ]; then idm_budgets_ok "$UNIT_BUDGETS"; fi
  return 0
}

# BUDGETS UNIT: UNIT's figure in a canonical unit=usd list.
idm_budget_of() {
  local rest="$1," e
  while [ -n "$rest" ]; do
    e="${rest%%,*}"
    rest="${rest#*,}"
    [ "${e%%=*}" = "$2" ] && { printf '%s' "${e#*=}"; return 0; }
  done
  return 1
}

# HAVE: the settings in force after this run, from the environment over the kept
# ConfigMap over the defaults, into IDM_RPS, IDM_BURST, IDM_CONCURRENCY and IDM_BUDGETS
# (every unit, in IDM_UNITS order). A kept value edited by hand into one the gateway
# would refuse stops the run.
identity_settings_resolve() {
  local have="$1" kr="" kb="" kc="" ku="" u v out=""
  identity_settings_check
  case "$have" in
    *"configmap/$IDM_SETTINGS_CM"*)
      kr="$(k_ "-n $IDM_NS get configmap $IDM_SETTINGS_CM -o jsonpath='{.data.key_rps}'")" || die "could not read ConfigMap $IDM_SETTINGS_CM"
      kb="$(k_ "-n $IDM_NS get configmap $IDM_SETTINGS_CM -o jsonpath='{.data.key_burst}'")" || die "could not read ConfigMap $IDM_SETTINGS_CM"
      kc="$(k_ "-n $IDM_NS get configmap $IDM_SETTINGS_CM -o jsonpath='{.data.key_concurrency}'")" || die "could not read ConfigMap $IDM_SETTINGS_CM"
      ku="$(k_ "-n $IDM_NS get configmap $IDM_SETTINGS_CM -o jsonpath='{.data.unit_budgets}'")" || die "could not read ConfigMap $IDM_SETTINGS_CM" ;;
  esac
  IDM_RPS="${KEY_RPS:-${kr:-$IDM_DEFAULT_RPS}}"
  IDM_BURST="${KEY_BURST:-${kb:-$IDM_DEFAULT_BURST}}"
  IDM_CONCURRENCY="${KEY_CONCURRENCY:-${kc:-$IDM_DEFAULT_CONCURRENCY}}"
  idm_rps_ok "$IDM_RPS" && idm_burst_ok "$IDM_BURST" && idm_conc_ok "$IDM_CONCURRENCY" \
    || die "ConfigMap $IDM_SETTINGS_CM holds a key_rps, key_burst or key_concurrency the gateway would refuse, so it was edited by hand. Set KEY_RPS, KEY_BURST or KEY_CONCURRENCY to put it right. Nothing was changed."
  if [ -n "$ku" ]; then
    ( idm_budgets_ok "$ku" ) >/dev/null 2>&1 \
      || die "ConfigMap $IDM_SETTINGS_CM holds unit_budgets that are not unit=usd,..., so it was edited by hand. Set UNIT_BUDGETS to put it right. Nothing was changed."
  fi
  for u in $IDM_UNITS; do
    v="$(idm_budget_of "${UNIT_BUDGETS:-}" "$u")" \
      || v="$(idm_budget_of "$ku" "$u")" \
      || v="$(idm_budget_of "$IDM_DEFAULT_BUDGETS" "$u")"
    out="$out${out:+,}$u=$v"
  done
  IDM_BUDGETS="$out"
}

# AGENTS: the settings document's data, one line of JSON. No secret in it.
idm_settings_data() {
  local ids="" n
  for n in $1; do ids="$ids,agent-$n"; done
  printf '{"agent_key_ids":"%s","key_rps":"%s","key_burst":"%s","key_concurrency":"%s","unit_budgets":"%s"}' \
    "$ids" "$IDM_RPS" "$IDM_BURST" "$IDM_CONCURRENCY" "$IDM_BUDGETS"
}

# ---- the map -------------------------------------------------------------------------------

# DOMAIN AGENTS BUDGETS: the map, one line, on stdout. No secret in it. AGENTS is a
# space-separated list of names, BUDGETS the canonical unit=usd list.
identity_mint_map() {
  local d="$1" b="$3" n keys=""
  for n in $2; do
    keys="$keys,{\"key_id\":\"agent-$n\",\"unit\":\"agents\",\"agents\":[\"agent://$d/agents/$n\"]}"
  done
  printf '{"units":[{"id":"console","name":"Felyx, the console copilot","budget_usd_month":%s},{"id":"agents","name":"The operator agents","budget_usd_month":%s},{"id":"peer","name":"A peer site agents","budget_usd_month":%s},{"id":"drills","name":"The scheduled drills","budget_usd_month":%s},{"id":"broker","name":"The MCP broker","budget_usd_month":%s},{"id":"costcrew","name":"The CostCrew crew","budget_usd_month":%s}],"keys":[{"key_id":"felyx","unit":"console","agents":["agent://%s/genaryx/felyx"]},{"key_id":"drills","unit":"drills","shared":true,"agents":["agent://mockryx.local/*"]},{"key_id":"broker","unit":"broker","shared":true,"agents":["agent://%s/agents/*"]},{"key_id":"costcrew","unit":"costcrew","shared":true,"agents":["agent://%s/costcrew/*"]},{"key_id":"drills-broker","unit":"drills","shared":true,"agents":["agent://mockryx.local/*","agent://ungranted.invalid/rehearsal/*"]},{"key_id":"broker-caller","unit":"broker","agents":["agent://%s/typed-broker"]}%s],"prefixes":[{"match":"agent://%s/agents/*","unit":"agents"},{"match":"agent://peer.%s/*","unit":"peer"}]}' \
    "$(idm_budget_of "$b" console)" "$(idm_budget_of "$b" agents)" "$(idm_budget_of "$b" peer)" \
    "$(idm_budget_of "$b" drills)" "$(idm_budget_of "$b" broker)" "$(idm_budget_of "$b" costcrew)" \
    "$d" "$d" "$d" "$d" "$keys" "$d" "$d"
}

# MAP on stdin: the rule this launcher holds itself to (CLAUDE.md invariant 102). Prints one
# line per problem and returns 1 when there is one: a keys[] entry speaks for exactly one
# literal agent, or it is one of IDM_SHARED_IDS and says "shared": true; a shared entry
# names no pattern wider than its own; every unit has a budget.
identity_map_rule() {
  IDM_RULE_SHARED="$IDM_SHARED_IDS" python3 -c '
import json, os, sys
shared_ok = set(os.environ["IDM_RULE_SHARED"].split())
try:
    m = json.load(sys.stdin)
except Exception as e:
    print("the map is not JSON: %s" % e); sys.exit(1)
bad = []
for k in m.get("keys", []):
    kid, agents, shared = k.get("key_id"), k.get("agents"), k.get("shared") is True
    one = isinstance(agents, list) and len(agents) == 1 and isinstance(agents[0], str) and "*" not in agents[0] and agents[0].startswith("agent://") and len(agents[0]) > len("agent://")
    if one and not shared:
        continue
    if not shared:
        bad.append("key %r may speak for more than one agent (%r) and is not marked shared" % (kid, agents))
    elif kid not in shared_ok:
        bad.append("key %r is marked shared, and only %s may be" % (kid, ", ".join(sorted(shared_ok))))
    elif not agents or any((not isinstance(a, str)) or a in ("*", "agent://*") for a in agents):
        bad.append("key %r is shared and names no narrower pattern than every agent (%r)" % (kid, agents))
for u in m.get("units", []):
    b = u.get("budget_usd_month")
    if isinstance(b, bool) or not isinstance(b, (int, float)) or b <= 0:
        bad.append("unit %r has no monthly budget" % u.get("id"))
for b in bad:
    print(b)
sys.exit(1 if bad else 0)'
}

# MAP: the gateway image manifests/10-planes.yaml pins (IDM_GATEWAY_IMAGE overrides it) reads
# MAP in a one-shot pod, with throwaway keys for the key ids it binds. It returns when the
# gateway listened; it stops the run, with the gateway's own words, when the gateway refused
# the map. Writes nothing it does not delete again.
identity_map_preflight() {
  local map="$1" img ids id spec="" s left logs="" phase="" verdict="" rec=""
  img="${IDM_GATEWAY_IMAGE:-$(sed -n 's/^ *image: \(ghcr\.io\/taipanbox\/tokenfuse:[^ ]*\)$/\1/p' "$IDM_ROOT/manifests/10-planes.yaml" | head -n 1)}"
  [ -n "$img" ] || die "could not tell which gateway image manifests/10-planes.yaml pins, so the identity map was not checked. Nothing was changed."
  # The same map read by the same image (digest included) gives the same answer, so a deploy that moved neither
  # does not start the pod again: it was 10 to 30 seconds and two objects on every deploy of a minted cluster.
  # Only a "listening" is ever recorded, and a map or an image that differs is asked about as before.
  rec="$(printf '%s' "$map" | identity_mint_sha) $img"
  if [ "$(k_ "-n $IDM_NS get configmap $IDM_PREFLIGHT_REC --ignore-not-found -o jsonpath='{.data.ok}'" 2>/dev/null || true)" = "$rec" ]; then
    IDM_PREFLIGHT_DONE=1
    note "identity map: unchanged since the pinned gateway ($img) last loaded it, so it is not run again"
    return 0
  fi
  ids="$(printf '%s' "$map" | python3 -c 'import json, sys; print("\n".join(str(k.get("key_id", "")) for k in json.load(sys.stdin).get("keys", [])))')" \
    || die "the identity map is not JSON. Nothing was changed."
  while IFS= read -r id; do
    [ -n "$id" ] || continue
    s="$(gen 40)" || die "could not make a throwaway key for the preflight"
    spec="$spec${spec:+,}$s:$id"
  done <<<"$ids"
  if [ -z "$spec" ]; then spec="$(gen 40):preflight" || die "could not make a throwaway key for the preflight"; fi
  k_ "-n $IDM_NS delete pod $IDM_PREFLIGHT --ignore-not-found --wait=true" >/dev/null 2>&1 || true
  k_ "-n $IDM_NS delete configmap $IDM_PREFLIGHT --ignore-not-found" >/dev/null 2>&1 || true
  # The keys are throwaway values made for this pod alone; they reach it in its spec, on stdin.
  printf '%s' "$map" | IDM_PF_IMG="$img" IDM_PF_SPEC="$spec" IDM_PF_NAME="$IDM_PREFLIGHT" IDM_PF_NS="$IDM_NS" python3 -c '
import json, os, sys
n, ns, img = os.environ["IDM_PF_NAME"], os.environ["IDM_PF_NS"], os.environ["IDM_PF_IMG"]
lbl = {"app.kubernetes.io/part-of": "agent-stack", "taipanbox.dev/preflight": "identity-map"}
cm = {"apiVersion": "v1", "kind": "ConfigMap", "metadata": {"name": n, "namespace": ns, "labels": lbl},
      "data": {"identity.json": sys.stdin.read()}}
env = [{"name": "TOKENFUSE_UPSTREAM", "value": "https://api.anthropic.com/v1/messages"},
       {"name": "TOKENFUSE_CLIENT_KEYS", "value": os.environ["IDM_PF_SPEC"]},
       {"name": "TOKENFUSE_IDENTITY_MAP", "value": "/etc/tokenfuse/identity/identity.json"},
       {"name": "TOKENFUSE_IDENTITY_STRICT", "value": "enforce"}]
pod = {"apiVersion": "v1", "kind": "Pod", "metadata": {"name": n, "namespace": ns, "labels": lbl},
       "spec": {"restartPolicy": "Never", "activeDeadlineSeconds": 300, "automountServiceAccountToken": False,
                "enableServiceLinks": False,
                "securityContext": {"runAsNonRoot": True, "runAsUser": 10001, "runAsGroup": 10001,
                                    "seccompProfile": {"type": "RuntimeDefault"}},
                "containers": [{"name": "gateway", "image": img, "imagePullPolicy": "IfNotPresent",
                                "command": ["/usr/local/bin/tokenfuse"], "env": env,
                                "securityContext": {"allowPrivilegeEscalation": False, "readOnlyRootFilesystem": True,
                                                    "capabilities": {"drop": ["ALL"]}},
                                "resources": {"limits": {"memory": "256Mi"}, "requests": {"cpu": "50m", "memory": "64Mi"}},
                                "volumeMounts": [{"name": "map", "mountPath": "/etc/tokenfuse/identity", "readOnly": True}]}],
                "volumes": [{"name": "map", "configMap": {"name": n, "defaultMode": 292}}]}}
print(json.dumps({"apiVersion": "v1", "kind": "List", "items": [cm, pod]}))' \
    | k_ "-n $IDM_NS create -f -" >/dev/null \
    || die "could not start the gateway image $img to check the identity map. Nothing was changed."
  spec=""
  left="${IDM_PREFLIGHT_WAIT:-150}"
  while [ "$left" -gt 0 ]; do
    logs="$(k_ "-n $IDM_NS logs $IDM_PREFLIGHT -c gateway" 2>/dev/null || true)"
    case "$logs" in *"tokenfuse gateway listening"*) verdict=listening; break ;; esac
    phase="$(k_ "-n $IDM_NS get pod $IDM_PREFLIGHT -o jsonpath='{.status.phase} {.status.containerStatuses[0].state.waiting.reason}'" 2>/dev/null || true)"
    case "$phase" in
      Failed*|Succeeded*) logs="$(k_ "-n $IDM_NS logs $IDM_PREFLIGHT -c gateway" 2>/dev/null || true)"; verdict=refused; break ;;
      *ErrImagePull*|*ImagePullBackOff*|*InvalidImageName*) verdict=nopull; break ;;
    esac
    sleep 2
    left=$((left - 2))
  done
  k_ "-n $IDM_NS delete pod $IDM_PREFLIGHT --ignore-not-found --wait=false" >/dev/null 2>&1 || true
  k_ "-n $IDM_NS delete configmap $IDM_PREFLIGHT --ignore-not-found" >/dev/null 2>&1 || true
  case "$verdict" in
    listening) IDM_PREFLIGHT_DONE=1; note "identity map: the pinned gateway ($img) loads it"; idm_preflight_record "$rec" ;;
    refused)
      printf '%s\n' "$logs" | grep '^tokenfuse: ' | sed 's/^/   /' >&2 || true
      die "the pinned gateway ($img) refuses this identity map (its own words are above), so it was not put in force and nothing was applied. Bind each key to exactly one agent, or mark a key that speaks for many agents \"shared\": true where that is intended, and deploy again (CLAUDE.md invariant 102)." ;;
    nopull) die "could not pull the pinned gateway image $img to check the identity map. Nothing was changed." ;;
    *) die "the pinned gateway image $img did not say within ${IDM_PREFLIGHT_WAIT:-150} s whether it loads the identity map. Nothing was changed." ;;
  esac
}

# REC: remembers which map and image the pinned gateway loaded. A failure to write it only means the next deploy asks again.
idm_preflight_record() {
  if [ -n "$(k_ "-n $IDM_NS get configmap $IDM_PREFLIGHT_REC --ignore-not-found -o name" 2>/dev/null || true)" ]; then
    printf '{"data":{"ok":"%s"}}\n' "$1" \
      | k_ "-n $IDM_NS patch configmap $IDM_PREFLIGHT_REC --type merge --patch-file /dev/stdin" >/dev/null 2>&1 \
      || note "identity map: could not record that the pinned gateway loaded it, so the next deploy asks again"
  else
    printf '{"apiVersion":"v1","kind":"ConfigMap","metadata":{"name":"%s","namespace":"%s","labels":{"app.kubernetes.io/part-of":"agent-stack","%s":"minted"}},"data":{"ok":"%s"}}\n' \
      "$IDM_PREFLIGHT_REC" "$IDM_NS" "$IDM_LABEL" "$1" \
      | k_ "-n $IDM_NS create -f -" >/dev/null 2>&1 \
      || note "identity map: could not record that the pinned gateway loaded it, so the next deploy asks again"
  fi
}

identity_mint_sha() { # the sha256 of stdin, hex
  if command -v sha256sum >/dev/null 2>&1; then sha256sum | cut -d' ' -f1; else shasum -a 256 | cut -d' ' -f1; fi
}

# SPEC ID: the secret of SPEC's first `secret:ID` entry, split on the LAST colon as tokenfuse
# splits it, on stdout; nothing when SPEC has none. A function, so the secret is on no
# process's command line.
identity_mint_entry() {
  local rest="$1," entry
  while [ -n "$rest" ]; do
    entry="${rest%%,*}"
    rest="${rest#*,}"
    if [ "$entry" != "$2" ] && [ "${entry##*:}" = "$2" ]; then
      printf '%s' "${entry%:*}"
      return 0
    fi
  done
}

# SPEC: the agent names SPEC holds `agent-<name>` keys for, space separated, in order.
idm_agents_in() {
  local rest="$1," entry id out=""
  while [ -n "$rest" ]; do
    entry="${rest%%,*}"
    rest="${rest#*,}"
    id="${entry##*:}"
    case "$id" in agent-*) out="$out${out:+ }${id#agent-}" ;; esac
  done
  printf '%s' "$out"
}

# HAVE ID: the secret for a mirrored key (drills-broker, broker-caller) on a cluster whose
# gateway lacks it: drills-broker-key for the drills' one, then the broker door's own entry
# of that id (tokenfuse-mcp-broker-keys, from an earlier typed deploy), then a new one. So
# a key the broker already admits keeps its secret, and nothing that holds it is refused.
identity_mint_mirrored() {
  local have="$1" id="$2" v="" door
  if [ "$id" = drills-broker ]; then
    case "$have" in
      *"secret/$IDM_DBROKER_SECRET"*)
        v="$(k_ "-n $IDM_NS get secret $IDM_DBROKER_SECRET -o jsonpath='{.data.$IDM_DBROKER_KEY}'" | base64 --decode)" \
          || die "could not read Secret $IDM_DBROKER_SECRET" ;;
    esac
  fi
  if [ -z "$v" ]; then
    case "$have" in
      *"secret/$IDM_DOOR_SECRET"*)
        door="$(k_ "-n $IDM_NS get secret $IDM_DOOR_SECRET -o jsonpath='{.data.$IDM_DOOR_KEY}'" | base64 --decode)" \
          || die "could not read Secret $IDM_DOOR_SECRET"
        v="$(identity_mint_entry "$door" "$id")"
        door="" ;;
    esac
  fi
  if [ -z "$v" ]; then
    v="$(gen 40)" || die "could not mint the $id client key"
  fi
  printf '%s' "$v"
}

# HAVE SECRET KEY: a kept per-key Secret's value, or a new one.
idm_kept_or_new() {
  local v=""
  case "$1" in
    *"secret/$2"*)
      v="$(k_ "-n $IDM_NS get secret $2 -o jsonpath='{.data.$3}'" | base64 --decode)" || die "could not read Secret $2" ;;
  esac
  if [ -z "$v" ]; then v="$(gen 40)" || die "could not mint the key kept in $2"; fi
  printf '%s' "$v"
}

# Before anything is applied. Three things stop the run here rather than on a live gateway:
#  - the operator's own Secret lacking drills-broker or broker-caller (CLAUDE.md invariant 85):
#    the gateway's static-key list names both, and a gateway whose list names a key it does
#    not hold refuses to start;
#  - a minted Secret still holding the shared `agents` key and no AGENT_KEYS (invariant 102):
#    retiring a key every agent may hold is the operator's word, not a deploy's;
#  - an identity map the pinned gateway would refuse (the preflight above), checked here
#    whenever the namespace already exists: the operator's map, or the map this run mints.
identity_mint_guard() {
  local have label spec id missing="" map domain names
  identity_settings_check
  have="$(k_ "-n $IDM_NS get secret/$IDM_SECRET configmap/$IDM_CM configmap/$IDM_SETTINGS_CM --ignore-not-found -o name")" \
    || die "could not ask the cluster whether the gateway's client keys exist, so nothing was applied"
  case "$have" in *"secret/$IDM_SECRET"*) ;; *) return 0 ;; esac
  label="$(k_ "-n $IDM_NS get secret $IDM_SECRET -o jsonpath='{.metadata.labels.taipanbox\.dev/identity}'")" \
    || die "could not read the labels of Secret $IDM_SECRET, so nothing was applied"
  spec="$(k_ "-n $IDM_NS get secret $IDM_SECRET -o jsonpath='{.data.$IDM_SECRET_KEY}'" | base64 --decode)" \
    || die "could not read Secret $IDM_SECRET, so nothing was applied"
  if [ "$label" = minted ]; then
    if [ -n "$(identity_mint_entry "$spec" agents)" ] && [ -z "${AGENT_KEYS+x}" ]; then
      spec=""
      die "Secret $IDM_SECRET holds the shared 'agents' key, which lets every agent that holds it speak as any other agent under agents/ and spend under its identity and budget. This release mints one key per agent instead (CLAUDE.md invariant 102), and retiring a key your agents may hold is your decision, so nothing was applied. Deploy again with AGENT_KEYS set to the agents that call the gateway with a key (AGENT_KEYS=support-bot,recon: each gets its own key file under agent-keys/), or AGENT_KEYS=none if every agent uses its agent token. The 'agents' key stops working with that deploy."
    fi
    spec=""
    identity_settings_resolve "$have"
    domain="$(k_ "-n $IDM_NS get configmap stack-wiring -o jsonpath='{.data.TRAILRYX_TRUST_DOMAIN}'" 2>/dev/null || true)"
    case "$domain" in ""|*[!A-Za-z0-9.-]*) domain=preflight.invalid ;; esac
    if [ -n "${AGENT_KEYS+x}" ]; then
      names="$(idm_agent_list "$AGENT_KEYS" | tr '\n' ' ')"
    else
      names="$(idm_agents_in "$(k_ "-n $IDM_NS get secret $IDM_SECRET -o jsonpath='{.data.$IDM_SECRET_KEY}'" | base64 --decode)")"
    fi
    identity_map_preflight "$(identity_mint_map "$domain" "$names" "$IDM_BUDGETS")"
    return 0
  fi
  for id in drills-broker broker-caller; do
    [ -n "$(identity_mint_entry "$spec" "$id")" ] || missing="$missing $id"
  done
  # A key of the operator's own called `agents` was on the stack's static list until this release; it no
  # longer is (invariant 102), so an agent holding it would be refused 401 agent_token_required with no
  # word. The operator names it on their own list, or gives each agent its own key.
  if [ -n "$(identity_mint_entry "$spec" agents)" ]; then
    names="$(k_ "-n $IDM_NS get configmap gateway-static-keys -o jsonpath='{.data.operator_key_ids}'" 2>/dev/null || true)"
    case ",$names," in
      *,agents,*|*", agents,"*) ;;
      *)
        spec=""
        die "Secret $IDM_SECRET holds your own key 'agents'. This release no longer admits it as a static key on its own (CLAUDE.md invariant 102), so the agents that hold it would be refused 401 agent_token_required, and nothing was applied. Keep admitting it: add agents to operator_key_ids in ConfigMap gateway-static-keys (the command is in the header of lib/static-keys.sh), and a key that speaks for many agents also needs \"shared\": true in your identity map under tokenfuse v1.30.0 and later; or give each agent its own key with its own id and bind it to that one agent, and deploy again." ;;
    esac
  fi
  spec=""
  if [ -n "$missing" ]; then
    die "Secret $IDM_SECRET holds your own client keys (identity/up.sh), and none for:$missing. This release's gateway admits both as static keys (CLAUDE.md invariant 85), and a gateway whose static-key list names a key it does not hold refuses to start, so nothing was applied. Add each as a line '<secret>:<id>' to your keys file, bind it in your identity map (drills-broker to agent://mockryx.local/* and agent://ungranted.invalid/rehearsal/* in unit drills, with \"shared\": true, because one drill process speaks for many ids; broker-caller to exactly agent://<trust domain>/typed-broker in unit broker), run identity/up.sh with both files, and deploy again. broker-caller's secret is the one your typed door already holds, when it has one. docs/releases/v1.9.0.md, Upgrade item 1, has the commands."
  fi
  case "$have" in
    *"configmap/$IDM_CM"*)
      map="$(k_ "-n $IDM_NS get configmap $IDM_CM -o jsonpath='{.data.identity\.json}'")" \
        || die "could not read ConfigMap $IDM_CM, so nothing was applied"
      [ -z "$map" ] || identity_map_preflight "$map" ;;
  esac
}

# AGENTS: the settings ConfigMap, created or brought to AGENTS and the resolved settings.
idm_settings_settle() {
  local want="" cur=""
  want="$(idm_settings_data "$1")"
  case "$IDM_HAVE" in
    *"configmap/$IDM_SETTINGS_CM"*)
      cur="$(k_ "-n $IDM_NS get configmap $IDM_SETTINGS_CM -o json" | python3 -c 'import json, sys; d = json.load(sys.stdin).get("data") or {}; print(json.dumps({k: d.get(k, "") for k in ("agent_key_ids", "key_rps", "key_burst", "key_concurrency", "unit_budgets")}, separators=(",", ":")))')" \
        || die "could not read ConfigMap $IDM_SETTINGS_CM"
      if [ "$cur" != "$want" ]; then
        printf '{"data":%s}\n' "$want" | k_ "-n $IDM_NS patch configmap $IDM_SETTINGS_CM --type merge --patch-file /dev/stdin" >/dev/null \
          || die "could not update ConfigMap $IDM_SETTINGS_CM"
      fi ;;
    *)
      printf '{"apiVersion":"v1","kind":"ConfigMap","metadata":{"name":"%s","namespace":"%s","labels":{"app.kubernetes.io/part-of":"agent-stack","%s":"minted"}},"data":%s}\n' \
        "$IDM_SETTINGS_CM" "$IDM_NS" "$IDM_LABEL" "$want" \
        | k_ "-n $IDM_NS create -f -" >/dev/null \
        || die "could not create ConfigMap $IDM_SETTINGS_CM" ;;
  esac
  note "per-key limits: $IDM_RPS calls a second, a burst of $IDM_BURST, $IDM_CONCURRENCY in flight (KEY_RPS, KEY_BURST, KEY_CONCURRENCY)"
  IDM_SETTINGS_SHA="$(printf '%s' "$want" | identity_mint_sha)"
}

# What the gateway reads, onto its pod template, so it rolls exactly when that changed.
idm_roll_gateway() { # MAPSHA KEYSVERSION
  local t=""
  t="$(k_ "-n $IDM_NS get deployment tokenfuse-gateway -o jsonpath='{.spec.template.metadata.annotations.taipanbox\.dev/identity-map-sha256} {.spec.template.metadata.annotations.taipanbox\.dev/client-keys-version} {.spec.template.metadata.annotations.taipanbox\.dev/identity-settings-sha256}'")" \
    || die "could not read the gateway's pod template"
  if [ "$t" != "$1 $2 $IDM_SETTINGS_SHA" ]; then
    k_ "-n $IDM_NS patch deployment tokenfuse-gateway --type merge -p '{\"spec\":{\"template\":{\"metadata\":{\"annotations\":{\"$IDM_ANN_MAP\":\"$1\",\"$IDM_ANN_KEYS\":\"$2\",\"$IDM_ANN_SETTINGS\":\"$IDM_SETTINGS_SHA\"}}}}}'" >/dev/null \
      || die "could not roll the gateway onto its client keys"
  fi
  # The MCP broker reads the same map (tokenfuse invariant 159), when the typed door runs it.
  if [ -n "$(k_ "-n $IDM_NS get deployment tokenfuse-mcp-broker --ignore-not-found -o name")" ]; then
    t="$(k_ "-n $IDM_NS get deployment tokenfuse-mcp-broker -o jsonpath='{.spec.template.metadata.annotations.taipanbox\.dev/identity-map-sha256}'")" \
      || die "could not read the broker's pod template"
    if [ "$t" != "$1" ]; then
      k_ "-n $IDM_NS patch deployment tokenfuse-mcp-broker --type merge -p '{\"spec\":{\"template\":{\"metadata\":{\"annotations\":{\"$IDM_ANN_MAP\":\"$1\"}}}}}'" >/dev/null \
        || die "could not roll the broker onto the identity map"
    fi
  fi
}

# KEYDIR: settle the gateway's client keys and the settings, then roll what reads them.
# Prints notes and never a secret. Each agent's key goes to KEYDIR/<name>, 0600.
identity_mint_settle() {
  local keydir="$1" have="" domain="" label="" spec="" felyx="" drills="" broker="" costcrew="" dbroker="" bcaller="" retired="" entry="" id="" rest="" want="" cur="" esc="" rv="" sha="" frv="" names="" n="" v="" agentspec="" newspec="" dup="" kept_names="" dropped="" removed=""
  identity_settings_check  # before any read: a bad setting is refused with nothing written, also from identity/mint.sh
  have="$(k_ "-n $IDM_NS get secret/$IDM_SECRET configmap/$IDM_CM configmap/$IDM_SETTINGS_CM secret/$IDM_FELYX_SECRET secret/$IDM_DRILLS_SECRET secret/$IDM_BROKER_SECRET secret/$IDM_COSTCREW_SECRET secret/$IDM_DBROKER_SECRET secret/$IDM_DOOR_SECRET --ignore-not-found -o name")" \
    || die "could not ask the cluster whether the gateway's client keys exist, so the identity step did not run"
  IDM_HAVE="$have"
  domain="$(k_ "-n $IDM_NS get configmap stack-wiring -o jsonpath='{.data.TRAILRYX_TRUST_DOMAIN}'")" \
    || die "could not read TRAILRYX_TRUST_DOMAIN from stack-wiring, which the minted keys are bound to"
  case "$domain" in
    ""|*[!A-Za-z0-9.-]*) die "TRAILRYX_TRUST_DOMAIN in stack-wiring is '$domain', not a name of A-Z a-z 0-9 . and -: the keys this deploy mints are bound to agent ids in it" ;;
  esac
  IDM_DOMAIN="$domain"
  IDM_MINTED=0
  identity_settings_resolve "$have"

  case "$have" in
    *"secret/$IDM_SECRET"*)
      label="$(k_ "-n $IDM_NS get secret $IDM_SECRET -o jsonpath='{.metadata.labels.taipanbox\.dev/identity}'")" \
        || die "could not read the labels of Secret $IDM_SECRET"
      if [ "$label" != minted ]; then
        note "client keys: Secret $IDM_SECRET is the operator's (identity/up.sh), left as it is"
        [ -z "${AGENT_KEYS+x}" ] || note "AGENT_KEYS is not used on the operator's own keys: identity/up.sh writes those, and its keys file names each agent's key"
        idm_settings_settle ""
        rv="$(k_ "-n $IDM_NS get secret $IDM_SECRET -o jsonpath='{.metadata.resourceVersion}'")" || die "could not read the version of Secret $IDM_SECRET"
        sha=off
        case "$have" in
          *"configmap/$IDM_CM"*)
            sha="$(k_ "-n $IDM_NS get configmap $IDM_CM -o jsonpath='{.data.identity\.json}'" | identity_mint_sha)" || die "could not read ConfigMap $IDM_CM" ;;
        esac
        idm_roll_gateway "$sha" "$rv"
        return 0
      fi
      spec="$(k_ "-n $IDM_NS get secret $IDM_SECRET -o jsonpath='{.data.$IDM_SECRET_KEY}'" | base64 --decode)" \
        || die "could not read Secret $IDM_SECRET"
      rest="$spec,"
      while [ -n "$rest" ]; do
        entry="${rest%%,*}"
        rest="${rest#*,}"
        id="${entry##*:}"
        case "$id" in
          felyx) [ -z "$felyx" ] || felyx=bad; [ "$felyx" = bad ] || felyx="${entry%:*}" ;;
          agents) [ -z "$retired" ] || felyx=bad; retired=1 ;;
          drills) [ -z "$drills" ] || drills=bad; [ "$drills" = bad ] || drills="${entry%:*}" ;;
          broker) [ -z "$broker" ] || broker=bad; [ "$broker" = bad ] || broker="${entry%:*}" ;;
          costcrew) [ -z "$costcrew" ] || costcrew=bad; [ "$costcrew" = bad ] || costcrew="${entry%:*}" ;;
          drills-broker) [ -z "$dbroker" ] || dbroker=bad; [ "$dbroker" = bad ] || dbroker="${entry%:*}" ;;
          broker-caller) [ -z "$bcaller" ] || bcaller=bad; [ "$bcaller" = bad ] || bcaller="${entry%:*}" ;;
          agent-*)
            n="${id#agent-}"
            idm_name_ok "$n" || felyx=bad
            case " $kept_names " in *" $n "*) felyx=bad ;; esac
            kept_names="$kept_names${kept_names:+ }$n" ;;
          *) felyx=bad ;;
        esac
      done
      if [ -z "$felyx" ] || [ "$felyx" = bad ] || [ "$drills" = bad ] || [ "$broker" = bad ] || [ "$costcrew" = bad ] || [ "$dbroker" = bad ] || [ "$bcaller" = bad ]; then
        die "Secret $IDM_SECRET is labelled $IDM_LABEL=minted and does not hold exactly the keys this deploy mints (felyx, drills, broker, costcrew, drills-broker, broker-caller and one agent-<name> per agent), so it was edited by hand. Remove the label to make it yours, or delete it and deploy again to mint new keys. Nothing was changed."
      fi
      if [ -n "$retired" ] && [ -z "${AGENT_KEYS+x}" ]; then
        die "Secret $IDM_SECRET holds the shared 'agents' key, and AGENT_KEYS was not given, so it was not retired. Deploy with AGENT_KEYS set (a list, or none): CLAUDE.md invariant 102. Nothing was changed."
      fi
      # A cluster minted before the drills key, the broker key, the CostCrew key or the two keys the
      # MCP broker admits (invariant 85): each missing key is made, or taken from its own Secret (the
      # broker's two also from the broker's door Secret); the others are kept byte for byte.
      [ -n "$drills" ] || drills="$(idm_kept_or_new "$have" "$IDM_DRILLS_SECRET" "$IDM_DRILLS_KEY")" || die "could not settle the drills' key"
      [ -n "$broker" ] || broker="$(idm_kept_or_new "$have" "$IDM_BROKER_SECRET" "$IDM_BROKER_KEY")" || die "could not settle the broker's key"
      [ -n "$costcrew" ] || costcrew="$(idm_kept_or_new "$have" "$IDM_COSTCREW_SECRET" "$IDM_COSTCREW_KEY")" || die "could not settle the CostCrew crew's key"
      [ -n "$dbroker" ] || dbroker="$(identity_mint_mirrored "$have" drills-broker)" || die "could not settle the drills-broker key"
      [ -n "$bcaller" ] || bcaller="$(identity_mint_mirrored "$have" broker-caller)" || die "could not settle the broker-caller key"
      ;;
    *)
      case "$have" in
        *"configmap/$IDM_CM"*)
          die "ConfigMap $IDM_CM holds an identity map and the cluster has no client keys, which the gateway requires. Give both files to identity/up.sh, or delete the ConfigMap and deploy again to mint keys and a map. Nothing was changed." ;;
      esac
      felyx="$(idm_kept_or_new "$have" "$IDM_FELYX_SECRET" "$IDM_FELYX_KEY")" || die "could not settle Felyx's client key"
      drills="$(idm_kept_or_new "$have" "$IDM_DRILLS_SECRET" "$IDM_DRILLS_KEY")" || die "could not settle the drills' client key"
      broker="$(idm_kept_or_new "$have" "$IDM_BROKER_SECRET" "$IDM_BROKER_KEY")" || die "could not settle the broker's client key"
      costcrew="$(idm_kept_or_new "$have" "$IDM_COSTCREW_SECRET" "$IDM_COSTCREW_KEY")" || die "could not settle the CostCrew crew's client key"
      dbroker="$(identity_mint_mirrored "$have" drills-broker)" || die "could not settle the drills-broker key"
      bcaller="$(identity_mint_mirrored "$have" broker-caller)" || die "could not settle the broker-caller key"
      ;;
  esac

  # The agents: AGENT_KEYS when given, otherwise the ones the Secret holds keys for.
  if [ -n "${AGENT_KEYS+x}" ]; then
    names="$(idm_agent_list "$AGENT_KEYS" | tr '\n' ' ')"
    names="${names% }"
  else
    names="$kept_names"
  fi
  for n in $kept_names; do
    case " $names " in *" $n "*) ;; *) dropped="$dropped${dropped:+ }$n" ;; esac
  done
  for n in $names; do
    v="$(identity_mint_entry "$spec" "agent-$n")"
    if [ -z "$v" ]; then v="$(gen 40)" || die "could not mint the key for agent $n"; fi
    agentspec="$agentspec,$v:agent-$n"
  done
  newspec="$felyx:felyx,$drills:drills,$broker:broker,$costcrew:costcrew,$dbroker:drills-broker,$bcaller:broker-caller$agentspec"
  dup="$(printf '%s' "$newspec" | tr ',' '\n' | sed 's/:[^:]*$//' | sort | uniq -d | wc -l | tr -d ' ')"
  [ "$dup" = 0 ] || die "two of the client keys came out the same; deploy again. Nothing was changed."
  IDM_AGENTS="$names"

  # Every per-key Secret is compared with what this run will write BEFORE the first write, so a stop writes
  # nothing (the review of #286, S8): foreign content in one of them used to be found after gateway-client-keys
  # had already been patched.
  idm_key_secret_check "$IDM_FELYX_SECRET" "$IDM_FELYX_KEY" "$felyx" "Felyx, so the console's copilot would be refused 401"
  idm_key_secret_check "$IDM_DRILLS_SECRET" "$IDM_DRILLS_KEY" "$drills" "the drills, so a drill would be refused 401"
  idm_key_secret_check "$IDM_BROKER_SECRET" "$IDM_BROKER_KEY" "$broker" "the broker, so the broker's taint check would be refused 401"
  idm_key_secret_check "$IDM_COSTCREW_SECRET" "$IDM_COSTCREW_KEY" "$costcrew" "the CostCrew crew, so the crew would be refused 401"
  idm_key_secret_check "$IDM_DBROKER_SECRET" "$IDM_DBROKER_KEY" "$dbroker" "drills-broker, so the broker drills would be refused at the gateway's tool-call check"

  # The map first: a map the pinned gateway refuses is never written, and neither are the keys it binds.
  want="$(identity_mint_map "$domain" "$names" "$IDM_BUDGETS")"
  rest="$(printf '%s' "$want" | identity_map_rule)" || die "the map this deploy would mint breaks CLAUDE.md invariant 102: $rest. Nothing was changed."
  [ "$IDM_PREFLIGHT_DONE" = 1 ] || identity_map_preflight "$want"

  # ORDER (the review of #286, S15). An add writes the Secret first and the settings second: the gateway's
  # static-key list never names a key the Secret does not hold. A drop is the reverse: the settings stop
  # listing the agent first, then the Secret loses its key, so a gateway pod that restarts between the two
  # never names a key it no longer holds (it would exit 2 until the settle ended).
  IDM_SETTLED=0
  if [ -n "$dropped" ]; then
    idm_settings_settle "$names"
    IDM_SETTLED=1
  fi

  case "$have" in
    *"secret/$IDM_SECRET"*)
      if [ "$newspec" != "$spec" ]; then
        printf '{"stringData":{"%s":"%s"}}\n' "$IDM_SECRET_KEY" "$newspec" \
          | k_ "-n $IDM_NS patch secret $IDM_SECRET --type merge --patch-file /dev/stdin" >/dev/null \
          || die "could not update the keys in Secret $IDM_SECRET"
        note "client keys: Secret $IDM_SECRET brought to the keys this release mints (never printed)"
        [ -z "$retired" ] || note "client keys: the shared 'agents' key is retired; an agent that still sends it is refused 401"
        [ -z "$dropped" ] || note "client keys: no longer minted for: $dropped (AGENT_KEYS); a call with those keys is refused 401"
      fi ;;
    *)
      printf '{"apiVersion":"v1","kind":"Secret","type":"Opaque","metadata":{"name":"%s","namespace":"%s","labels":{"app.kubernetes.io/part-of":"agent-stack","%s":"minted"}},"stringData":{"%s":"%s"}}\n' \
        "$IDM_SECRET" "$IDM_NS" "$IDM_LABEL" "$IDM_SECRET_KEY" "$newspec" \
        | k_ "-n $IDM_NS create -f -" >/dev/null \
        || die "could not create Secret $IDM_SECRET"
      note "client keys: minted for Felyx, the drills, the broker, CostCrew${names:+ and the agents $names}, in Secret $IDM_SECRET (never printed)"
      ;;
  esac
  newspec=""
  spec=""
  agentspec=""
  IDM_MINTED=1

  # Each key's own Secret, the one object its reader reads it from. A deleted one comes back
  # with the same secret; one that holds another secret stops the run.
  idm_key_secret "$IDM_FELYX_SECRET" "$IDM_FELYX_KEY" "$felyx" "Felyx, so the console's copilot would be refused 401"
  idm_key_secret "$IDM_DRILLS_SECRET" "$IDM_DRILLS_KEY" "$drills" "the drills, so a drill would be refused 401"
  idm_key_secret "$IDM_BROKER_SECRET" "$IDM_BROKER_KEY" "$broker" "the broker, so the broker's taint check would be refused 401"
  idm_key_secret "$IDM_COSTCREW_SECRET" "$IDM_COSTCREW_KEY" "$costcrew" "the CostCrew crew, so the crew would be refused 401"
  idm_key_secret "$IDM_DBROKER_SECRET" "$IDM_DBROKER_KEY" "$dbroker" "drills-broker, so the broker drills would be refused at the gateway's tool-call check"
  drills=""
  broker=""
  costcrew=""
  dbroker=""
  bcaller=""

  # The map, rebuilt on every run: the same bytes, unless the domain, the agents or a budget moved.
  esc="$(printf '%s' "$want" | sed 's/"/\\"/g')"
  case "$have" in
    *"configmap/$IDM_CM"*)
      cur="$(k_ "-n $IDM_NS get configmap $IDM_CM -o jsonpath='{.data.identity\.json}'")" \
        || die "could not read ConfigMap $IDM_CM"
      if [ "$cur" != "$want" ]; then
        printf '{"data":{"%s":"%s","%s":"%s/%s"}}\n' "$IDM_MAP_KEY" "$esc" "$IDM_PATH_KEY" "$IDM_MAP_DIR" "$IDM_MAP_KEY" \
          | k_ "-n $IDM_NS patch configmap $IDM_CM --type merge --patch-file /dev/stdin" >/dev/null \
          || die "could not update the identity map in ConfigMap $IDM_CM"
        note "identity map: rebound (trust domain $domain, agents: ${names:-none}, budgets $IDM_BUDGETS)"
      fi
      ;;
    *)
      printf '{"apiVersion":"v1","kind":"ConfigMap","metadata":{"name":"%s","namespace":"%s","labels":{"app.kubernetes.io/part-of":"agent-stack","%s":"minted"}},"data":{"%s":"%s","%s":"%s/%s"}}\n' \
        "$IDM_CM" "$IDM_NS" "$IDM_LABEL" "$IDM_MAP_KEY" "$esc" "$IDM_PATH_KEY" "$IDM_MAP_DIR" "$IDM_MAP_KEY" \
        | k_ "-n $IDM_NS create -f -" >/dev/null \
        || die "could not create ConfigMap $IDM_CM"
      note "identity map: felyx bound to agent://$domain/genaryx/felyx, each agent key to its own agent://$domain/agents/<name>; monthly budgets $IDM_BUDGETS"
      ;;
  esac
  [ "$IDM_SETTLED" = 1 ] || idm_settings_settle "$names"

  # The key files of the agents this run dropped: their keys are gone from the Secret, so a file holding one is a dead
  # key on disk (issue 292). Removed here, said once, and only the files named for the dropped agents, never the directory.
  removed=""
  for n in $dropped; do
    if [ -f "$keydir/$n" ]; then
      rm -f "$keydir/$n" || die "could not remove the dead key file $keydir/$n"
      removed="$removed${removed:+ }$n"
    fi
  done
  [ -z "$removed" ] || note "client keys: the key files of the dropped agents were removed from $keydir: $removed"

  # The agents' keys, one file each on this machine for the operator to hand out.
  if [ -n "$names" ]; then
    ( umask 077; mkdir -p "$keydir" ) || die "could not make the directory $keydir for the agents' keys"
    chmod 0700 "$keydir" || die "could not set the mode of $keydir"
    spec="$(k_ "-n $IDM_NS get secret $IDM_SECRET -o jsonpath='{.data.$IDM_SECRET_KEY}'" | base64 --decode)" \
      || die "could not read Secret $IDM_SECRET back"
    for n in $names; do
      v="$(identity_mint_entry "$spec" "agent-$n")"
      [ -n "$v" ] || die "Secret $IDM_SECRET holds no key for agent $n after it was written"
      if [ ! -f "$keydir/$n" ] || [ "$(cat "$keydir/$n")" != "$v" ]; then
        ( umask 077; printf '%s\n' "$v" >"$keydir/$n.tmp" ) || die "could not write agent $n's key to $keydir/$n"
        mv -f "$keydir/$n.tmp" "$keydir/$n" || die "could not put agent $n's key in place at $keydir/$n"
      fi
      chmod 0600 "$keydir/$n" || die "could not set the mode of $keydir/$n"
    done
    spec=""
    v=""
  fi
  felyx=""

  # What the gateway and the console read, onto their pod templates, so each rolls
  # exactly when it changed. The values are digests and versions, no secret.
  sha="$(printf '%s' "$want" | identity_mint_sha)"
  rv="$(k_ "-n $IDM_NS get secret $IDM_SECRET -o jsonpath='{.metadata.resourceVersion}'")" \
    || die "could not read the version of Secret $IDM_SECRET"
  idm_roll_gateway "$sha" "$rv"
  if [ -n "$(k_ "-n $IDM_NS get deployment genaryx-console --ignore-not-found -o name")" ]; then
    frv="$(k_ "-n $IDM_NS get secret $IDM_FELYX_SECRET -o jsonpath='{.metadata.resourceVersion}'")" \
      || die "could not read the version of Secret $IDM_FELYX_SECRET"
    cur="$(k_ "-n $IDM_NS get deployment genaryx-console -o jsonpath='{.spec.template.metadata.annotations.taipanbox\.dev/felyx-key-version}'")" \
      || die "could not read the console's pod template"
    if [ "$cur" != "$frv" ]; then
      k_ "-n $IDM_NS patch deployment genaryx-console --type merge -p '{\"spec\":{\"template\":{\"metadata\":{\"annotations\":{\"$IDM_ANN_FELYX\":\"$frv\"}}}}}'" >/dev/null \
        || die "could not roll the console onto Felyx's client key"
    fi
  fi
}

# SECRET KEY VALUE WHO: a per-key Secret holding VALUE, made when absent; one holding
# another value stops the run (its reader would be refused).
idm_key_secret_check() { # SECRET KEY VALUE WHO: refuses a per-key Secret holding another value, writes nothing
  case "$IDM_HAVE" in
    *"secret/$1"*)
      [ "$(k_ "-n $IDM_NS get secret $1 -o jsonpath='{.data.$2}'" | base64 --decode)" = "$3" ] \
        || die "Secret $1 does not hold the key Secret $IDM_SECRET binds to $4. Delete $1 and deploy again. Nothing was changed." ;;
  esac
}
idm_key_secret() {
  idm_key_secret_check "$@"
  case "$IDM_HAVE" in
    *"secret/$1"*) ;;
    *)
      printf '{"apiVersion":"v1","kind":"Secret","type":"Opaque","metadata":{"name":"%s","namespace":"%s","labels":{"app.kubernetes.io/part-of":"agent-stack","%s":"minted"}},"stringData":{"%s":"%s"}}\n' \
        "$1" "$IDM_NS" "$IDM_LABEL" "$2" "$3" \
        | k_ "-n $IDM_NS create -f -" >/dev/null \
        || die "could not create Secret $1" ;;
  esac
}

# What the end of a deploy says about the minted keys: the files and the ids, never a
# secret. Says nothing on a cluster running the operator's own keys.
identity_mint_note() { # KEYDIR
  local n=""
  [ "$IDM_MINTED" = 1 ] || return 0
  printf '\nClient keys are ON, minted by this deploy because identity/up.sh was given no files.\n'
  printf 'Each key speaks for one agent: a call names it in x-fuse-agent-id, and a key speaking\n'
  printf 'as another agent is refused 403 identity_mismatch. Agents call with their agent token\n'
  printf '(the default door credential) or with their own key:\n\n'
  if [ -z "$IDM_AGENTS" ]; then
    printf '    (no agent keys: AGENT_KEYS=a,b on the next deploy mints one per agent)\n'
  fi
  for n in $IDM_AGENTS; do
    printf '    agent://%s/agents/%s  x-fuse-key in %s/%s (it is not printed here)\n' "$IDM_DOMAIN" "$n" "$1" "$n"
  done
  printf '\nEvery call carries x-fuse-run-id. Each key is held to %s calls a second (a burst of %s,\n' "$IDM_RPS" "$IDM_BURST"
  printf '%s in flight) and is answered 429 over it; each unit to its monthly budget, 402 past it:\n' "$IDM_CONCURRENCY"
  printf '    %s (UNIT_BUDGETS, US dollars a month)\n' "$IDM_BUDGETS"
  printf 'A new run id per call does not escape the unit budget. To read a key again on another\n'
  printf 'machine: kubectl -n %s get secret %s -o jsonpath=%s | base64 --decode\n' "$IDM_NS" "$IDM_SECRET" "'{.data.client_keys}'"
  printf '(the entry ending :agent-<name>). Your own keys and map: identity/up.sh with both files.\n'
}
# identity-mint: end
