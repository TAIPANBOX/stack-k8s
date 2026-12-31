# shellcheck shell=bash
# The countries whose personal numbers are looked for (CLAUDE.md invariant 38): one copy for the three launchers, which
# source this file and call pii_config_check before anything is installed and pii_config_settle after the kustomization,
# the typed render and the Bedrock door.
#
#   PII_CONFIG=<file>     (--pii-config) tokenfuse's JSON file (its docs/13, from v1.42.0 on). It goes on stdin into an
#                         immutable ConfigMap, tokenfuse-pii-config-<first 12 of its sha256>, and every gateway door and
#                         the MCP broker mount it read only and name it: TOKENFUSE_PII_CONFIG, TOKENFUSE_MCP_PII_CONFIG.
#                         How far it goes is --pii-mode.
#   PII_CONFIG=off        takes it from the doors and deletes the ConfigMap.
#   unset                 a cluster whose doors name none is not touched. Where the gateway door names one it is kept, and a
#                         door made since is given it, so a re-run never turns the countries off without a word.
#
# The file is read once, by the check: the ConfigMap is built there, from the bytes that were judged. A door reads the file
# at start only, so the name and the sha256 on the pod template follow what the file holds: a changed file rolls the pods,
# and a pod that restarts reads the file it started with, also when the newer one is refused. Then every door is put back
# on what it had. The ConfigMaps no door names go once every door came up.
#
# What a cluster keeps is what its doors name, never what a ConfigMap says. The gateway door is written first, so after a
# run that was cut short a door may lack the gateway door's file and is given it, as a new door is. A door that names a file
# the gateway door does not was missed by an `off` or by a newer file, and a run without the flag stops there.
#
# The file is no secret and may hold values the operator allows, so nothing prints it and it is never an argument.
#
# The callers define die, say and k_ (kubectl, local or on the node, reading stdin); note is defined here when the caller
# has none. (gate: scripts/pii-config-reaches-every-door.sh)
if ! declare -F note >/dev/null; then note() { printf '   %s\n' "$*"; }; fi

PIC_NS=agent-stack
PIC_CM=tokenfuse-pii-config   # and "-" and the first 12 characters of the file's sha256
PIC_SHA=taipanbox.dev/pii-config-sha256
PIC_OBJECT=""   # the ConfigMap the check built, and the sha256 of the file in it
PIC_NEW=""
# deployment:container:variable, one for each door that has a PII mode. The gateway door comes first (see above).
PIC_DOORS="tokenfuse-gateway:gateway:TOKENFUSE_PII_CONFIG
tokenfuse-gateway-bedrock:gateway:TOKENFUSE_PII_CONFIG
tokenfuse-mcp-broker:broker:TOKENFUSE_MCP_PII_CONFIG"

# FILE: the sha256 of the file on one line and the ConfigMap on the next. Of a file that is of no use, exit 1 and why, never
# what it holds.
pii_config_read() {
  python3 -I - "$1" "$PIC_NS" "$PIC_CM" "$PIC_SHA" <<'PY'
import hashlib, json, os, stat, sys
path, ns, name, note = sys.argv[1:]
def no(_): raise ValueError
def out(why):
    print(why)
    sys.exit(1)
try:
    if not stat.S_ISREG(os.stat(path).st_mode): out("names something that is not a regular file")
    raw = open(path, "rb").read(262145)
except OSError as e:
    out("names a file that cannot be read: " + (e.strerror or "error"))
if not raw.strip(): out("names an empty file")
if len(raw) > 262144: out("names a file over 256 KiB, more than tokenfuse reads")
try:
    text = raw.decode("utf-8")
    whole = json.loads(text, parse_constant=no)
except json.JSONDecodeError as e:
    out("names a file that is not JSON: line %d, column %d" % (e.lineno, e.colno))
except (ValueError, RecursionError):
    out("names a file that is not JSON in UTF-8")
if not isinstance(whole, dict): out("names a file that is not a JSON object")
sha = hashlib.sha256(raw).hexdigest()
print(sha)
print(json.dumps({"apiVersion": "v1", "kind": "ConfigMap", "immutable": True, "metadata": {"name": name + "-" + sha[:12], "namespace": ns, "annotations": {note: sha}},
                  "data": {"pii.json": text}}))
PY
}

pii_config_check() {
  local said
  case "${PII_CONFIG:-}" in ""|off) return 0 ;; esac
  said="$(pii_config_read "$PII_CONFIG")" \
    || die "--pii-config ${said:-could not be checked}. It takes tokenfuse's JSON file of countries, or off (docs/running.md), and nothing has been installed yet."
  PIC_NEW="${said%%$'\n'*}"
  PIC_OBJECT="${said#*$'\n'}"
}

# The strategic merge patch that gives a door the file; with no SHA, the one that takes it away.
pii_config_patch() { # CONTAINER VARIABLE [SHA]
  local note=null env="{\"name\":\"$2\",\"\$patch\":\"delete\"}" mount='{"mountPath":"/etc/tokenfuse/pii","$patch":"delete"}'
  local vol='{"name":"pii-config","$patch":"delete"}'
  if [ -n "${3:-}" ]; then
    note="\"$3\""
    env="{\"name\":\"$2\",\"value\":\"/etc/tokenfuse/pii/pii.json\"}"
    mount='{"name":"pii-config","mountPath":"/etc/tokenfuse/pii","readOnly":true}'
    vol="{\"name\":\"pii-config\",\"configMap\":{\"name\":\"$PIC_CM-${3:0:12}\"}}"
  fi
  printf '{"spec":{"template":{"metadata":{"annotations":{"%s":%s}},"spec":{"containers":[{"name":"%s","env":[%s],"volumeMounts":[%s]}],"volumes":[%s]}}}}\n' \
    "$PIC_SHA" "$note" "$1" "$env" "$mount" "$vol"
}

# NAME: the sha256 of the file the door names, nothing when it names none or is not there. Sets PIC_THERE and PIC_HAS.
pii_config_has() {
  local said cm
  said="$(k_ "-n $PIC_NS get deployment $1 --ignore-not-found -o jsonpath='{.metadata.name}|{.spec.template.spec.volumes[?(@.name==\"pii-config\")].configMap.name}|{.spec.template.metadata.annotations.taipanbox\.dev/pii-config-sha256}'")" \
    || die "could not ask the cluster for $1"
  PIC_THERE="${said%%|*}"; cm="${said#*|}"; PIC_HAS="${cm#*|}"; cm="${cm%%|*}"
  [ -n "$cm$PIC_HAS" ] || return 0
  # Both go into a patch, so nothing but what this file writes is taken. A flag replaces it.
  [[ "$PIC_HAS" =~ ^[0-9a-f]{64}$ && "$cm" == "$PIC_CM-${PIC_HAS:0:12}" ]] && return 0
  [ -n "${PII_CONFIG:-}" ] || die "$1 names a file of countries this deploy did not write. Give --pii-config <file>, or --pii-config off."
  PIC_HAS=""
}

pii_config_give() { # DEPLOYMENT:CONTAINER:VARIABLE [SHA]
  local rest="${1#*:}"
  pii_config_patch "${rest%%:*}" "${rest#*:}" "${2:-}" \
    | k_ "-n $PIC_NS patch deployment ${1%%:*} --type=strategic --patch-file /dev/stdin" >/dev/null
}

pii_config_settle() {
  local sha="" door name said maps i back="" stay="" up=1 doors=() had=() names=()
  for door in $PIC_DOORS; do
    pii_config_has "${door%%:*}"
    [ -n "$PIC_THERE" ] || continue
    doors+=("$door"); names+=("${door%%:*}"); had+=("$PIC_HAS")
  done
  if [ "${#doors[@]}" = 0 ]; then
    [ -z "${PII_CONFIG:-}" ] || die "there is no gateway door and no MCP broker in this cluster to give --pii-config to"
    return 0
  fi
  maps="$(k_ "-n $PIC_NS get configmap -o name")" || die "could not ask the cluster for its ConfigMaps"
  maps="$(sed -n "s#^configmap/\($PIC_CM-[0-9a-f]\{12\}\)\$#\1#p" <<<"$maps")"
  case "${PII_CONFIG:-}" in
    "")
      [ "${names[0]}" != "${PIC_DOORS%%:*}" ] || sha="${had[0]}"
      for i in "${!doors[@]}"; do
        [ -z "${had[$i]}" ] || [ "${had[$i]}" = "$sha" ] \
          || die "${names[$i]} reads a file of countries that ${PIC_DOORS%%:*} does not: a run that changed it was cut short. Give --pii-config <file>, or --pii-config off, once more."
      done
      [ -n "$sha$maps" ] || return 0 ;;
    off) ;;
    *)
      [ -n "$PIC_NEW" ] || die "internal: pii_config_settle ran before pii_config_check"
      sha="$PIC_NEW"
      # Server side: a client-side apply keeps a second copy in an annotation, and annotations hold 256 KiB in all.
      k_ "apply --server-side --force-conflicts --field-manager=stack-k8s-pii-config -f -" <<<"$PIC_OBJECT" >/dev/null \
        || die "could not write ConfigMap $PIC_CM-${sha:0:12}" ;;
  esac
  if [ -n "$sha${PII_CONFIG:-}" ]; then
    for door in "${doors[@]}"; do
      pii_config_give "$door" "$sha" || die "could not settle the file of countries on ${door%%:*}"
    done
  fi
  said="the file given, on ${names[*]}"
  [ -n "${PII_CONFIG:-}" ] || said="the file an earlier run gave is kept, on ${names[*]} (--pii-config off ends it)"
  [ "${PII_MODE:-}" != off ] || said="$said. --pii-mode is off, so nothing is looked for"
  [ -n "$sha" ] || said=off
  say "personal numbers of countries: $said"
  # tokenfuse does not start on a file it cannot use, one that names an unknown country say. The old pod serves on.
  for name in "${names[@]}"; do
    k_ "-n $PIC_NS rollout status deployment/$name --timeout=300s" >/dev/null && continue
    up=0
    said=""
    # What was printed counts, also when one container of one pod had no log yet.
    [ -z "$sha" ] || said="$(k_ "-n $PIC_NS logs -l app=$name --all-containers --tail=50" 2>/dev/null || true)"
    said="$(sed -n '/refusing to start: TOKENFUSE_.*PII_CONFIG/{p;q;}' <<<"$said")"
    if [ -z "$said" ]; then
      note "$name has not come up yet; its log names no fault in the file of countries"
      continue
    fi
    for i in "${!doors[@]}"; do
      if [ "${had[$i]}" = "$sha" ]; then stay="$stay ${names[$i]}"; continue; fi
      pii_config_give "${doors[$i]}" "${had[$i]}" || die "$name refuses the file of countries: $said. ${names[$i]} could not be put back on what it had: give a corrected --pii-config, or --pii-config off, now."
      back="$back ${names[$i]}"
    done
    # A door that named this file before the run has nothing to go back to.
    die "$name refuses the file of countries: $said.${back:+ Put back on what they had:$back.}${stay:+ Still on the refused file:$stay, where an old pod serves only until it stops.} Give a corrected --pii-config, or --pii-config off."
  done
  # A pod that is not replaced yet still mounts the file before, so nothing is deleted until every door came up.
  if [ "$up" = 0 ]; then
    [ -z "$maps" ] || note "ConfigMaps $PIC_CM-* stay until a run in which every door comes up"
    return 0
  fi
  for name in $maps; do
    [ "$name" = "$PIC_CM-${sha:0:12}" ] || k_ "-n $PIC_NS delete configmap $name --ignore-not-found" >/dev/null || die "could not delete ConfigMap $name"
  done
}
