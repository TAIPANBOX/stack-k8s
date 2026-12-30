# shellcheck shell=bash
# The Bedrock door (CLAUDE.md invariant 100): one copy for the three launchers, which source this file and
# call bedrock_door_check before anything is installed and bedrock_door_settle after the kustomization.
#
#   WITH_BEDROCK=1        (--with-bedrock) runs the door, manifests/61-tokenfuse-gateway-bedrock.yaml, which is
#                         not in the kustomization. Unset or 0 runs none, and removes a door an earlier run left
#                         (its Deployment, Service and NetworkPolicies; its Secrets and its map are kept).
#   BEDROCK_KEY_FILE      (--bedrock-key-file) the file holding the Bedrock API key. Read once, on a cluster with no
#                         Secret gateway-bedrock-upstream-key, into that Secret on stdin; a re-run keeps the Secret.
#                         A key replaced in the Secret restarts the door (annotation taipanbox.dev/bedrock-key-sha256).
#                         Never printed, never an argument, never in a manifest.
#
# The door's client keys and identity map are its own (a unit's month counter lives in one gateway process,
# tokenfuse docs/20): this settle mints one key, `agents`, in Secret gateway-bedrock-client-keys, and a map
# whose prefixes put agent://<trust domain>/agents/* in unit `agents`, the unit vouchryx enrols the operator's
# agent in, with the monthly budget UNIT_BUDGETS gives `bedrock` (lib/identity-mint.sh, CLAUDE.md invariant 102),
# and a peer site's namespace there too, so a peer agent's token (unit peer) is refused. Under agent tokens
# required and no static-key list, the key only anchors the map and the door admits an agent's token alone, so
# its entry names exactly one id no agent has (tokenfuse invariant 159: a key entry speaks for one agent). A
# kept key is never rewritten; the map is rebuilt from the trust domain and the budget on every run. The
# per-key limits are the first gateway's, from ConfigMap gateway-identity-settings.
#
# The callers define die, say and k_ (kubectl, local or on the node, reading stdin). note is defined here
# when the caller has none.
. "$(dirname "${BASH_SOURCE[0]:-$0}")/restart.sh"

if ! declare -F note >/dev/null; then note() { printf '   %s\n' "$*"; }; fi
# The one secret generator (CLAUDE.md invariant 41), sourced here so a caller cannot reach the mint without it.
BRD_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")/.." && pwd)"
. "$BRD_ROOT/lib/gen.sh" || return 1
# The units' budgets and their defaults (CLAUDE.md invariant 102) live in the client keys' library.
if ! declare -F idm_budget_of >/dev/null; then . "$BRD_ROOT/lib/identity-mint.sh" || return 1; fi

BRD_NS=agent-stack
BRD_MANIFEST=manifests/61-tokenfuse-gateway-bedrock.yaml
BRD_DEPLOY=tokenfuse-gateway-bedrock
BRD_KEY_SECRET=gateway-bedrock-upstream-key
BRD_CLIENT_SECRET=gateway-bedrock-client-keys
BRD_MAP_CM=gateway-bedrock-identity-map
BRD_MAP_DIR=/etc/tokenfuse/identity
BRD_MAP_CHANGED=0   # 1 when this run wrote a map other than the one the cluster held

# The checks a launcher makes before it installs anything. Refusals name the flag, never the key.
bedrock_door_check() {
  case "${WITH_BEDROCK:-}" in
    ""|0|1) ;;
    *) die "--with-bedrock takes no value, and WITH_BEDROCK is 1 or 0; nothing was installed." ;;
  esac
  if [ "${WITH_BEDROCK:-}" != 1 ]; then
    [ -z "${BEDROCK_KEY_FILE:-}" ] || die "--bedrock-key-file was given without --with-bedrock; the Bedrock door is off by default. Nothing was installed."
    return 0
  fi
  if [ -n "${BEDROCK_KEY_FILE:-}" ]; then
    [ -f "$BEDROCK_KEY_FILE" ] && [ -s "$BEDROCK_KEY_FILE" ] \
      || die "--bedrock-key-file $BEDROCK_KEY_FILE is missing or empty. Nothing was installed."
  fi
}

# DOMAIN: the door's map, one line, on stdout. No secret in it.
# A peer site's agents (agent://peer.<domain>/<name>, unit peer, invariant 99) are kept out: the prefix names
# their namespace in unit agents, and tokenfuse refuses an agent token whose unit is not one the map names for
# its subject (403 unit_contradicts_map). The prefix gives no unkeyed caller anything: the door requires a
# credential on every call. Letting peer agents onto the door is a decision of its own.
# DOMAIN BUDGET: BUDGET is the unit's monthly budget in US dollars.
bedrock_door_map() {
  printf '{"units":[{"id":"agents","name":"The operator agents on the Bedrock door","budget_usd_month":%s}],"keys":[{"key_id":"agents","unit":"agents","agents":["agent://%s/bedrock-door/no-agent"]}],"prefixes":[{"match":"agent://%s/agents/*","unit":"agents"},{"match":"agent://peer.%s/*","unit":"agents"}]}' "$2" "$1" "$1" "$1"
}

# The door's monthly budget: UNIT_BUDGETS' bedrock as lib/identity-mint.sh resolved it in this run, else the
# one ConfigMap gateway-identity-settings keeps, else the default there.
bedrock_door_budget() {
  local kept v
  if [ -n "${IDM_BUDGETS:-}" ] && v="$(idm_budget_of "$IDM_BUDGETS" bedrock)"; then printf '%s' "$v"; return 0; fi
  kept="$(k_ "-n $BRD_NS get configmap gateway-identity-settings --ignore-not-found -o jsonpath='{.data.unit_budgets}'")"     || die "could not read ConfigMap gateway-identity-settings for the Bedrock door's budget"
  if v="$(idm_budget_of "$kept" bedrock)"; then printf '%s' "$v"; return 0; fi
  idm_budget_of "$IDM_DEFAULT_BUDGETS" bedrock
}

bedrock_door_sha() { if command -v sha256sum >/dev/null 2>&1; then sha256sum | cut -d' ' -f1; else shasum -a 256 | cut -d' ' -f1; fi; }

# The provider key: made once from the file, on stdin, and kept on every later run.
bedrock_door_key_settle() {
  local have value
  have="$(k_ "-n $BRD_NS get secret $BRD_KEY_SECRET --ignore-not-found -o name")" \
    || die "could not ask the cluster whether $BRD_KEY_SECRET exists"
  case "$have" in
    *"secret/$BRD_KEY_SECRET"*)
      if [ -n "${BEDROCK_KEY_FILE:-}" ]; then
        note "Bedrock key: Secret $BRD_KEY_SECRET already exists and is kept; the file given was not read (to replace the key: delete the Secret, deploy with the new file)"
      else
        note "Bedrock key: Secret $BRD_KEY_SECRET exists and is kept"
      fi
      return 0 ;;
  esac
  [ -n "${BEDROCK_KEY_FILE:-}" ] \
    || die "--with-bedrock needs --bedrock-key-file on a cluster with no Secret $BRD_KEY_SECRET: the door holds the Bedrock API key, no agent does. Nothing of the door was applied."
  value="$(tr -d '\r\n' < "$BEDROCK_KEY_FILE")"
  case "$value" in
    ""|*[!A-Za-z0-9._+/=-]*) die "the Bedrock API key in $BEDROCK_KEY_FILE is empty or holds a character such a key does not have; refused before anything was written" ;;
  esac
  printf '{"apiVersion":"v1","kind":"Secret","type":"Opaque","metadata":{"name":"%s","namespace":"%s","labels":{"app.kubernetes.io/part-of":"agent-stack"}},"stringData":{"bedrock_key":"%s"}}\n' \
    "$BRD_KEY_SECRET" "$BRD_NS" "$value" \
    | k_ "-n $BRD_NS create -f -" >/dev/null \
    || die "could not create Secret $BRD_KEY_SECRET"
  value=""
  note "Bedrock key: Secret $BRD_KEY_SECRET made from $BEDROCK_KEY_FILE (never printed); the door reads it as a file"
}

# The door's own client key and map: the key kept once minted, the map rebuilt from the trust domain.
bedrock_door_identity_settle() {
  local have domain secret map esc
  have="$(k_ "-n $BRD_NS get secret/$BRD_CLIENT_SECRET configmap/$BRD_MAP_CM --ignore-not-found -o name")" \
    || die "could not ask the cluster for the Bedrock door's client keys and map"
  domain="$(k_ "-n $BRD_NS get configmap stack-wiring -o jsonpath='{.data.TRAILRYX_TRUST_DOMAIN}'")" \
    || die "could not read the trust domain from stack-wiring"
  case "$domain" in
    ""|*[!A-Za-z0-9.-]*) die "the trust domain in stack-wiring ('$domain') is not a name, so the Bedrock door's map cannot bind the operator's agents. Nothing of the door was applied." ;;
  esac
  case "$have" in
    *"secret/$BRD_CLIENT_SECRET"*) note "Bedrock door: client keys kept" ;;
    *)
      secret="$(gen 40)" || die "could not mint the Bedrock door's client key"
      printf '{"apiVersion":"v1","kind":"Secret","type":"Opaque","metadata":{"name":"%s","namespace":"%s","labels":{"app.kubernetes.io/part-of":"agent-stack","taipanbox.dev/identity":"minted"}},"stringData":{"client_keys":"%s:agents"}}\n' \
        "$BRD_CLIENT_SECRET" "$BRD_NS" "$secret" \
        | k_ "-n $BRD_NS create -f -" >/dev/null \
        || die "could not create Secret $BRD_CLIENT_SECRET"
      secret=""
      note "Bedrock door: client key minted (never printed); it only anchors the map, agents call with their tokens" ;;
  esac
  map="$(bedrock_door_map "$domain" "$(bedrock_door_budget)")" || die "could not build the Bedrock door's map"
  case "$have" in
    *"configmap/$BRD_MAP_CM"*)
      [ "$(k_ "-n $BRD_NS get configmap $BRD_MAP_CM -o jsonpath='{.data.identity\.json}'")" = "$map" ] || BRD_MAP_CHANGED=1 ;;
  esac
  esc="$(printf '%s' "$map" | sed 's/\\/\\\\/g; s/"/\\"/g')"
  printf '{"apiVersion":"v1","kind":"ConfigMap","metadata":{"name":"%s","namespace":"%s","labels":{"app.kubernetes.io/part-of":"agent-stack"},"annotations":{"taipanbox.dev/identity-map-sha256":"%s"}},"data":{"identity.json":"%s","map_path":"%s/identity.json"}}\n' \
    "$BRD_MAP_CM" "$BRD_NS" "$(printf '%s' "$map" | bedrock_door_sha)" "$esc" "$BRD_MAP_DIR" \
    | k_ "-n $BRD_NS apply -f -" >/dev/null \
    || die "could not write ConfigMap $BRD_MAP_CM"
  note "Bedrock door: map puts agent://$domain/agents/* in unit agents (its own monthly budget); a peer site's agents are refused"
}

# ROOT: after the kustomization. On: the key, the identity, the manifest, then the run's own ceiling,
# firewall and PII mode, which `apply` would otherwise put back to the manifest's values. Off: the door's
# objects go, its Secrets and map stay.
bedrock_door_settle() {
  local root="$1"
  if [ "${WITH_BEDROCK:-}" != 1 ]; then
    if [ -n "$(k_ "-n $BRD_NS get deployment $BRD_DEPLOY --ignore-not-found -o name")" ]; then
      k_ "delete --ignore-not-found -f -" < "$root/$BRD_MANIFEST" >/dev/null \
        || die "could not remove the Bedrock door an earlier run left"
      note "Bedrock door: off, the door an earlier run left was removed (its Secrets and map are kept)"
    fi
    return 0
  fi
  say "Bedrock door: a second gateway on the OpenAI wire, in front of Amazon Bedrock (eu-central-1)"
  bedrock_door_key_settle
  bedrock_door_identity_settle
  k_ "apply -f -" < "$root/$BRD_MANIFEST" >/dev/null || die "could not apply $BRD_MANIFEST"
  # The door reads its key file and its map once, at start. The key's sha256 (of the Secret's data, never the
  # key in the clear, never an argument) is an annotation on the pod template: a replaced key moves it, which
  # rolls the door; `apply` leaves an annotation the manifest does not name alone.
  local data key_sha old_sha set_sha old_set
  data="$(k_ "-n $BRD_NS get secret $BRD_KEY_SECRET -o jsonpath='{.data.bedrock_key}'")" \
    || die "could not read Secret $BRD_KEY_SECRET to see whether the key changed"
  [ -n "$data" ] || die "Secret $BRD_KEY_SECRET holds no bedrock_key"
  key_sha="$(printf '%s' "$data" | bedrock_door_sha)"
  data=""
  # The per-key limits it reads from gateway-identity-settings, by the same token.
  set_sha="$(k_ "-n $BRD_NS get configmap gateway-identity-settings -o jsonpath='{.data.key_rps} {.data.key_burst} {.data.key_concurrency}'" | bedrock_door_sha)" \
    || die "could not read ConfigMap gateway-identity-settings for the Bedrock door's limits"
  old_sha="$(k_ "-n $BRD_NS get deployment $BRD_DEPLOY -o jsonpath='{.spec.template.metadata.annotations.taipanbox\.dev/bedrock-key-sha256}'")" || old_sha=""
  old_set="$(k_ "-n $BRD_NS get deployment $BRD_DEPLOY -o jsonpath='{.spec.template.metadata.annotations.taipanbox\.dev/identity-settings-sha256}'")" || old_set=""
  if [ "$old_sha" != "$key_sha" ] || [ "$old_set" != "$set_sha" ]; then
    k_ "-n $BRD_NS patch deployment $BRD_DEPLOY -p '{\"spec\":{\"template\":{\"metadata\":{\"annotations\":{\"taipanbox.dev/bedrock-key-sha256\":\"$key_sha\",\"taipanbox.dev/identity-settings-sha256\":\"$set_sha\"}}}}}'" >/dev/null \
      || die "could not roll the Bedrock door onto its key and limits"
    [ -z "$old_sha" ] || [ "$old_sha" = "$key_sha" ] || note "Bedrock key: the Secret holds a new key, the door restarted onto it"
  elif [ "$BRD_MAP_CHANGED" = 1 ]; then
    rollout_restart k_ "-n $BRD_NS rollout restart deployment/$BRD_DEPLOY" >/dev/null || die "could not restart the Bedrock door onto its new map"
  fi
  if [ -n "${RUN_BUDGET_CEILING:-}" ]; then
    k_ "-n $BRD_NS set env deploy/$BRD_DEPLOY -c gateway TOKENFUSE_MAX_RUN_BUDGET_USD=$RUN_BUDGET_CEILING" >/dev/null \
      || die "could not set the run-budget ceiling on the Bedrock door"
  fi
  if [ -n "${FIREWALL_MODE:-}" ]; then
    k_ "-n $BRD_NS set env deploy/$BRD_DEPLOY -c gateway TOKENFUSE_FIREWALL=$FIREWALL_MODE" >/dev/null \
      || die "could not set the agent firewall mode on the Bedrock door"
  fi
  if [ -n "${PII_MODE:-}" ]; then
    k_ "-n $BRD_NS set env deploy/$BRD_DEPLOY -c gateway TOKENFUSE_DLP_PII=$PII_MODE" >/dev/null \
      || die "could not set the PII scanners' mode on the Bedrock door"
  fi
  note "Bedrock door: tokenfuse-gateway-bedrock:4100, models openai.gpt-oss-20b-1:0, openai.gpt-oss-120b-1:0, amazon.nova-2-lite-v1:0 (no price row yet: charged at the price book's fallback, which overstates)"
}
