# shellcheck shell=bash
# The countries whose personal numbers are looked for (CLAUDE.md invariant 38): one copy for the three launchers, which
# source this file and call pii_config_check before anything is installed and pii_config_settle after the kustomization,
# the typed render and the Bedrock door.
#
#   PII_CONFIG=<file>     (--pii-config) tokenfuse's JSON file (its docs/13, from v1.42.0 on). It goes into ConfigMap
#                         tokenfuse-pii-config on stdin, and every gateway door and the MCP broker mount it read only and
#                         name it: TOKENFUSE_PII_CONFIG, TOKENFUSE_MCP_PII_CONFIG. How far it goes is --pii-mode.
#   PII_CONFIG=off        takes it from the doors and deletes the ConfigMap.
#   unset                 a cluster with no such ConfigMap is not touched. One that has it keeps it, and a door made since
#                         is given it, so a re-run never turns the countries off without a word.
#
# The file is read once, by the check: the ConfigMap is built there, from the bytes that were judged. A door reads the file
# at start only, so its sha256 stands on each pod template and is set on every run: a changed file rolls the pods, and a
# run cut short after the ConfigMap is finished by the next one. The file is no secret and may hold values the operator
# allows, so nothing prints it and it is never an argument.
#
# The callers define die, say and k_ (kubectl, local or on the node, reading stdin); note is defined here when the caller
# has none. (gate: scripts/pii-config-reaches-every-door.sh)
if ! declare -F note >/dev/null; then note() { printf '   %s\n' "$*"; }; fi

PIC_NS=agent-stack
PIC_CM=tokenfuse-pii-config
PIC_SHA=taipanbox.dev/pii-config-sha256
PIC_OBJECT=""   # the ConfigMap the check built, and the sha256 of the file in it
PIC_NEW=""
# deployment:container:variable, one for each door that has a PII mode.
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
print(json.dumps({"apiVersion": "v1", "kind": "ConfigMap", "metadata": {"name": name, "namespace": ns, "annotations": {note: sha}},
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
    vol="{\"name\":\"pii-config\",\"configMap\":{\"name\":\"$PIC_CM\"}}"
  fi
  printf '{"spec":{"template":{"metadata":{"annotations":{"%s":%s}},"spec":{"containers":[{"name":"%s","env":[%s],"volumeMounts":[%s]}],"volumes":[%s]}}}}\n' \
    "$PIC_SHA" "$note" "$1" "$env" "$mount" "$vol"
}

pii_config_settle() {
  local sha="" door name rest said doors=()
  case "${PII_CONFIG:-}" in
    "")
      sha="$(k_ "-n $PIC_NS get configmap $PIC_CM --ignore-not-found -o jsonpath='{.metadata.annotations.taipanbox\.dev/pii-config-sha256}'")" \
        || die "could not ask the cluster for ConfigMap $PIC_CM"
      [ -n "$sha" ] || return 0
      say "personal numbers of countries: the file an earlier run gave is kept (--pii-config off ends it)" ;;
    off)
      say "personal numbers of countries: off" ;;
    *)
      [ -n "$PIC_NEW" ] || die "internal: pii_config_settle ran before pii_config_check"
      sha="$PIC_NEW"
      say "personal numbers of countries: from the file given, on every gateway door and the MCP broker"
      # Server side: a client-side apply keeps a second copy in an annotation, and annotations hold 256 KiB in all.
      k_ "apply --server-side --force-conflicts --field-manager=stack-k8s-pii-config -f -" <<<"$PIC_OBJECT" >/dev/null \
        || die "could not write ConfigMap $PIC_CM" ;;
  esac
  for door in $PIC_DOORS; do
    name="${door%%:*}"; rest="${door#*:}"
    said="$(k_ "-n $PIC_NS get deployment $name --ignore-not-found -o name")" || die "could not ask the cluster for $name"
    [ -n "$said" ] || continue
    pii_config_patch "${rest%%:*}" "${rest#*:}" "$sha" \
      | k_ "-n $PIC_NS patch deployment $name --type=strategic --patch-file /dev/stdin" >/dev/null \
      || die "could not settle the file of countries on $name"
    doors+=("$name")
  done
  if [ -z "$sha" ]; then
    k_ "-n $PIC_NS delete configmap $PIC_CM --ignore-not-found" >/dev/null || die "could not delete ConfigMap $PIC_CM"
    return 0
  fi
  # tokenfuse does not start on a file it cannot use, one that names an unknown country say. The old pod serves on.
  for name in ${doors[@]+"${doors[@]}"}; do
    k_ "-n $PIC_NS rollout status deployment/$name --timeout=300s" >/dev/null && continue
    said="$(k_ "-n $PIC_NS logs -l app=$name --all-containers --tail=50")" || said=""
    said="$(sed -n '/refusing to start: TOKENFUSE_.*PII_CONFIG/{p;q;}' <<<"$said")"
    [ -z "$said" ] || die "$name refuses the file of countries, and its old pod serves on until it stops: $said. Give a corrected --pii-config, or --pii-config off."
    note "$name is not up with the file of countries yet; its log names no fault in it"
  done
}
