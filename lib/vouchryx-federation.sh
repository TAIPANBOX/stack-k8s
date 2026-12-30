# The site's one vouchryx issuer, and a peer site's vouchryx trusted as `|peer`. Sourced by deploy.sh,
# cloud/gcp/deploy-gcp.sh and cloud/aws/deploy-aws.sh, not run. CLAUDE.md invariant 99.
#
# VOUCHRYX_ISSUER is what vouchryx puts on every token as `iss`, and the base it checks every DPoP `htu`
# against. Every door that accepts an agent token (the gateway, the MCP broker, the Bedrock door, and
# wardryx's own check) and every agent template reads it from ConfigMap vouchryx-federation, key `issuer`,
# which this file writes on every deploy; no manifest names an issuer of its own. The operator's settings
# come from the environment, and each is kept in that ConfigMap, so a later deploy that names none keeps them:
#
#   VOUCHRYX_ISSUER          this site's own issuer: http or https, a host of lower-case labels with no
#                            trailing dot, an optional port 1 to 65535 with no leading zero, an optional path
#                            with no trailing slash, and no userinfo, query or fragment. Unset, the deploy keeps
#                            the issuer it wrote last, else http://vouchryx:4310, the in-cluster Service, which
#                            every default site shares; so it must be given, unique per site, with a peer.
#   VOUCHRYX_PEER_ISSUER     another site's vouchryx, trusted as a peer workload issuer (vouchryx invariant 34),
#   VOUCHRYX_PEER_JWKS_FILE  with its public key set: the line is `<peer>|<own issuer>|/etc/vouchryx/peer/jwks.json|peer`,
#                            the key set is mounted read only, and the peer's issuer is also an audience this
#                            site's vouchryx may issue for, so an agent here can ask for a token to the peer.
#                            Both come together, with VOUCHRYX_ISSUER, or not at all; `VOUCHRYX_PEER_ISSUER=none`
#                            takes a kept peer away.
#   VOUCHRYX_PEER_AGENTS     comma-separated `<local id>=<peer subject>` pairs. The peer subject is the `sub` of
#                            the peer's agent token (vouchryx's ForWorkload(iss, sub)); for a forge agent,
#                            `agent://<forge trust domain>/agents/<name>`. The local id is the agent's name here,
#                            `agent://peer.<trust domain>/<name>`, enrolled as
#                            `<local id>|peer|stack|workload:<peer>#<peer subject>`: unit `peer`, apart from this
#                            site's own agents and their budget. No minted gateway map names `peer.<trust domain>`,
#                            so the gateway takes the token's unit; the Bedrock door's map refuses it (lib/bedrock-door.sh).
#
#   . "$ROOT/lib/vouchryx-federation.sh" || die "no lib/vouchryx-federation.sh in $ROOT"
#   vouchryx_federation_check "$ROOT"     # before anything is installed or applied; reads, writes nothing
#   vouchryx_federation_settle            # after `apply -k` and vouchryx_mint_settle
#
# Needs in scope, from the caller: die(), note() and k_ (its kubectl runner, given ONE string). A refusal
# names the variable and the rule, never the value it refused, so userinfo in a URL is not echoed.
. "$(dirname "${BASH_SOURCE[0]:-$0}")/restart.sh"
if ! declare -F die >/dev/null; then die() { printf '!! %s\n' "$*" >&2; exit 1; }; fi
if ! declare -F note >/dev/null; then note() { printf '   %s\n' "$*"; }; fi

VXF_NS=agent-stack
VXF_DEFAULT_ISSUER="http://vouchryx:4310"
VXF_PEER_JWKS_PATH="/etc/vouchryx/peer/jwks.json"
VXF_ORG=stack
VXF_UNIT=peer
# Every workload that reads the issuer at start.
VXF_CONSUMERS="vouchryx tokenfuse-gateway wardryx tokenfuse-mcp-broker tokenfuse-gateway-bedrock"

# vxf_url_ok NAME VALUE: vouchryx's validIssuerURL, narrowed to what a DNS name and an htu base can be.
vxf_url_ok() {
  local name="$1" v="$2" rest host port label='[a-z0-9]([a-z0-9-]*[a-z0-9])?'
  case "$v" in
    http://*) rest="${v#http://}" ;;
    https://*) rest="${v#https://}" ;;
    *) die "$name must be an absolute http or https URL (vouchryx's own rule for an issuer). Nothing was applied." ;;
  esac
  case "$v" in
    *[[:space:]]*|*'|'*|*,*|*'$'*|*'"'*|*"'"*|*'\'*|*=*)
      die "$name carries a character an issuer cannot hold (whitespace, a quote, a backslash, |, ,, = or \$). Nothing was applied." ;;
  esac
  host="${rest%%/*}"
  case "$host" in
    *@*) die "$name must carry no userinfo (user:password@): vouchryx would build every DPoP htu from it. Nothing was applied." ;;
  esac
  case "$v" in
    *'?'*|*'#'*) die "$name must carry no query or fragment. Nothing was applied." ;;
  esac
  [[ "$v" =~ ^https?://$label(\.$label)*(:[1-9][0-9]{0,4})?(/[A-Za-z0-9._~-]+)*$ ]] \
    || die "$name must be http or https, a host of lower-case labels with no trailing dot, a port with no leading zero, and no trailing slash. Nothing was applied."
  port=""
  case "$host" in *:*) port="${host##*:}" ;; esac
  [ -z "$port" ] || [ "$port" -le 65535 ] || die "$name names a port above 65535. Nothing was applied."
}

# vxf_jwks_ok NAME TEXT: what vouchryx's parseKeySet takes (internal/config/keysource.go): a JSON object whose
# "keys" is a list of at least one object, each with a non-empty string kty and a non-empty string kid (vouchryx
# matches by kid and refuses a key with none), and, narrower, no private or symmetric member. Go's JSON reader
# matches a member name in any letter case and keeps the last of two, so a member named twice, or a kid, kty or
# private member spelled in another case, is refused here rather than read one way here and another there.
vxf_jwks_ok() {
  local name="$1" verdict
  [ "${#2}" -le 65536 ] || die "$name is over 64 KiB, which no key set is. Nothing was applied."
  command -v python3 >/dev/null 2>&1 || die "python3 is needed to read $name as vouchryx reads it. Nothing was applied."
  verdict="$(printf '%s' "$2" | python3 -c '
import json, sys
PRIVATE = {"d", "p", "q", "dp", "dq", "qi", "k", "oth"}
WATCH = PRIVATE | {"kid", "kty", "keys"}
# Members agent-stack-go decodes into Go strings (delegation/jose.go): another JSON type refuses the whole set.
STRINGS = {"kty", "crv", "x", "y", "n", "e", "kid", "use", "alg"}
def no_constant(name):
    raise ValueError("json")
def pairs(items):
    seen = set()
    for k, _ in items:
        if k in seen:
            raise ValueError("twice")
        seen.add(k)
        if k.casefold() in WATCH and k != k.casefold():
            raise ValueError("case")
    return dict(items)
try:
    doc = json.loads(sys.stdin.buffer.read().decode("utf-8"), object_pairs_hook=pairs, parse_constant=no_constant)
except ValueError as e:
    print({"twice": "twice", "case": "case"}.get(str(e), "json")); sys.exit()
keys = doc.get("keys") if isinstance(doc, dict) else None
if not isinstance(keys, list) or any(not isinstance(k, dict) for k in keys):
    print("json"); sys.exit()
if not keys:
    print("empty"); sys.exit()
for k in keys:
    if PRIVATE & set(k):
        print("private"); sys.exit()
    if any(n.casefold() in STRINGS and v is not None and not isinstance(v, str) for n, v in k.items()):
        print("type"); sys.exit()
    if not isinstance(k.get("kty"), str) or not k["kty"]:
        print("kty"); sys.exit()
    if not isinstance(k.get("kid"), str) or not k["kid"]:
        print("kid"); sys.exit()
print("ok")
' 2>/dev/null)" || verdict=json
  case "$verdict" in
    ok) return 0 ;;
    empty) die "$name holds no key: a peer with an empty key set is trusted for nothing and fails every token. Nothing was applied." ;;
    private) die "$name carries a private or symmetric key member (d, p, q, dp, dq, qi, k or oth): a peer's key set is public, and its private key never leaves the peer. Nothing was applied." ;;
    kty) die "$name has a key with no kty (a string): vouchryx refuses the whole key set, a key with no type verifies nothing. Nothing was applied." ;;
    kid) die "$name has a key with no kid (a non-empty string): vouchryx matches by kid and refuses the whole key set. Nothing was applied." ;;
    twice) die "$name names a member twice in one object: vouchryx's JSON reader keeps the last, and this check would judge another. Nothing was applied." ;;
    type) die "$name has a key whose kty, crv, x, y, n, e, kid, use or alg is of another JSON type than a string: vouchryx reads each as one and refuses the whole key set. Nothing was applied." ;;
    case) die "$name spells kid, kty, keys or a private member in another letter case: vouchryx's JSON reader folds case and would read it as that member. Nothing was applied." ;;
    *) die "$name is not a JSON key set (a UTF-8 JSON object whose \"keys\" is a list of key objects). Nothing was applied." ;;
  esac
}

# The peer pairs of SPEC (comma-separated local=subject), one `local subject` per line, trimmed.
vxf_pairs() {
  printf '%s' "$1" | tr ',' '\n' | sed 's/^[[:space:]]*//; s/[[:space:]]*$//' | grep -v '^$' | sed 's/[[:space:]]*=[[:space:]]*/ /' || true
}

# vxf_agents_ok SPEC [TRUST_DOMAIN]: each pair is `agent://peer.<td>/<name>=agent://<host>/<path>`, each side once.
vxf_agents_ok() {
  local spec="$1" td="${2:-}" raw locs="" subs="" loc sub
  case "$spec" in
    *$'\n'*|*$'\r'*) die "VOUCHRYX_PEER_AGENTS carries a line break: pairs are separated by commas, and a line break would be saved folded into a space that every later deploy refuses. Nothing was applied." ;;
  esac
  while IFS= read -r raw; do
    [ -n "$raw" ] || continue
    case "$raw" in *=*|*' '*' '*) die "VOUCHRYX_PEER_AGENTS: an entry is not one '<local id>=<peer subject>' pair. Nothing was applied." ;; esac
    loc="${raw%% *}"; sub="${raw#* }"
    [ "$loc" != "$raw" ] && [ -n "$sub" ] || die "VOUCHRYX_PEER_AGENTS: '$raw' is not a '<local id>=<peer subject>' pair. Nothing was applied."
    # vouchryx's agentEntry, ^agent://[a-z0-9.-]+/[a-z0-9._/-]+$ (internal/agents): lower-case, and one line
    # outside it refuses the WHOLE registry, so the site's own agents would lose their tokens with it.
    [[ ! "$loc$sub" =~ [A-Z] ]] \
      || die "VOUCHRYX_PEER_AGENTS: '$loc' or '$sub' carries an upper-case letter; vouchryx takes lower-case agent ids only, and one it refuses refuses its whole registry. Nothing was applied."
    if [ -n "$td" ]; then
      [[ "$loc" =~ ^agent://peer\.([a-z0-9.-]+)/[a-z0-9._-]+$ ]] && [ "${BASH_REMATCH[1]}" = "$td" ] \
        || die "VOUCHRYX_PEER_AGENTS: the local id '$loc' is not in this site's peer namespace, agent://peer.$td/<name>, apart from its own agents. Nothing was applied."
    else
      [[ "$loc" =~ ^agent://peer\.[a-z0-9.-]+/[a-z0-9._-]+$ ]] \
        || die "VOUCHRYX_PEER_AGENTS: the local id '$loc' is not in a peer namespace, agent://peer.<trust domain>/<name>, apart from this site's own agents. Nothing was applied."
    fi
    [[ "$sub" =~ ^agent://[a-z0-9]([a-z0-9.-]*[a-z0-9])?/[a-z0-9._-]+(/[a-z0-9._-]+)*$ ]] \
      || die "VOUCHRYX_PEER_AGENTS: the peer subject '$sub' is not an agent id, agent://<peer trust domain>/<path>, the sub of the peer's token. Nothing was applied."
    case " $locs " in *" $loc "*) die "VOUCHRYX_PEER_AGENTS names the local id '$loc' twice. Nothing was applied." ;; esac
    case " $subs " in *" $sub "*) die "VOUCHRYX_PEER_AGENTS binds the peer subject '$sub' twice. Nothing was applied." ;; esac
    locs="$locs $loc"; subs="$subs $sub"
  done <<EOF
$(vxf_pairs "$spec")
EOF
}

# vxf_doors_ok ROOT: every door in the manifests and every agent template reads the issuer from
# vouchryx-federation, none names its own, and none names it twice in one document.
vxf_doors_ok() {
  local root="$1" f bad
  [ -d "$root/manifests" ] || die "no manifests in $root: the doors' issuer cannot be checked. Nothing was applied."
  for f in "$root"/manifests/*.yaml "$root"/agent-tokens/*.yaml "$root"/agent-tokens/*/*.yaml; do
    [ -f "$f" ] || continue
    bad="$(awk '
      /^---/ { split("", n); next }
      /^[[:space:]]*#/ { next }
      want { if ($0 !~ /^[[:space:]]*valueFrom: \{ configMapKeyRef: \{ name: vouchryx-federation, key: issuer \} \}[[:space:]]*$/) print NR - 1; want = 0 }
      match($0, /name:[[:space:]]*(VOUCHRYX_ISSUER|TOKENFUSE_DELEGATION_ISSUER|WARDRYX_AGENT_TOKEN_ISSUER)([^A-Z_]|$)/) {
        v = substr($0, RSTART, RLENGTH); sub(/name:[[:space:]]*/, "", v); gsub(/[^A-Z_]/, "", v)
        if (++n[v] > 1) print NR
        if ($0 ~ /value:/) print NR; else want = 1
      }' "$f")"
    [ -z "$bad" ] || die "$(basename "$f") line(s) $(echo $bad): a door or an agent names an issuer of its own, or names it twice, instead of VOUCHRYX_ISSUER from ConfigMap vouchryx-federation once (CLAUDE.md invariant 99). Nothing was applied."
  done
}

# Before anything is installed: what the environment gives, judged alone. The kept settings are judged at settle.
vouchryx_federation_check() {
  local root="${1:-}" own="${VOUCHRYX_ISSUER:-}" peer="${VOUCHRYX_PEER_ISSUER:-}"
  [ -z "${VOUCHRYX_PEER_AUDIENCE:-}" ] \
    || die "VOUCHRYX_PEER_AUDIENCE is gone: the peer's audience is VOUCHRYX_PEER_ISSUER, added by itself. Unset it. Nothing was applied."
  [ -z "$own" ] || vxf_url_ok VOUCHRYX_ISSUER "$own"
  if [ "$peer" = none ]; then
    [ -z "${VOUCHRYX_PEER_JWKS_FILE:-}${VOUCHRYX_PEER_AGENTS:-}" ] \
      || die "VOUCHRYX_PEER_ISSUER=none takes the peer away, and a peer key set or peer agents were given with it. Nothing was applied."
  elif [ -n "$peer" ]; then
    { [ -n "$own" ] && [ "$own" != "$VXF_DEFAULT_ISSUER" ]; } \
      || die "a peer (VOUCHRYX_PEER_ISSUER) needs VOUCHRYX_ISSUER given with it, this site's own unique issuer, not the default $VXF_DEFAULT_ISSUER every site shares (CLAUDE.md invariant 99). Nothing was applied."
    vxf_url_ok VOUCHRYX_PEER_ISSUER "$peer"
    [ "$peer" != "$VXF_DEFAULT_ISSUER" ] \
      || die "VOUCHRYX_PEER_ISSUER is the default $VXF_DEFAULT_ISSUER, which every default site shares, so it names no site. Nothing was applied."
    [ "$peer" != "$own" ] \
      || die "VOUCHRYX_PEER_ISSUER is this site's own VOUCHRYX_ISSUER: a peer is another site, and vouchryx refuses a peer line naming its own issuer. Nothing was applied."
    [ -n "${VOUCHRYX_PEER_JWKS_FILE:-}" ] || die "VOUCHRYX_PEER_ISSUER needs VOUCHRYX_PEER_JWKS_FILE, the peer's public key set. Nothing was applied."
    [ -f "$VOUCHRYX_PEER_JWKS_FILE" ] && [ -r "$VOUCHRYX_PEER_JWKS_FILE" ] \
      || die "VOUCHRYX_PEER_JWKS_FILE is not a readable regular file. Nothing was applied."
    [ "$(wc -c < "$VOUCHRYX_PEER_JWKS_FILE")" -le 65536 ] || die "VOUCHRYX_PEER_JWKS_FILE is over 64 KiB, which no key set is. Nothing was applied."
    vxf_jwks_ok VOUCHRYX_PEER_JWKS_FILE "$(cat "$VOUCHRYX_PEER_JWKS_FILE")"
    [ -z "${VOUCHRYX_PEER_AGENTS:-}" ] || vxf_agents_ok "$VOUCHRYX_PEER_AGENTS" "${TRUST_DOMAIN:-}"
  else
    [ -z "${VOUCHRYX_PEER_JWKS_FILE:-}" ] || die "VOUCHRYX_PEER_JWKS_FILE needs VOUCHRYX_PEER_ISSUER, the peer it is the key set of. Nothing was applied."
    [ -z "${VOUCHRYX_PEER_AGENTS:-}" ] || die "VOUCHRYX_PEER_AGENTS needs VOUCHRYX_PEER_ISSUER, the peer they are bound to. Nothing was applied."
  fi
  [ -z "$root" ] || vxf_doors_ok "$root"
}

# The sha256 of stdin, hex.
vxf_sha() { if command -v sha256sum >/dev/null 2>&1; then sha256sum | cut -d' ' -f1; else shasum -a 256 | cut -d' ' -f1; fi; }

# A YAML double-quoted value: every value written here was checked to hold no quote, backslash or `$`.
vxf_q() { printf '"%s"' "$1"; }

# KEY: the kept value of one key of vouchryx-federation, empty when absent.
vxf_kept() { k_ "-n $VXF_NS get configmap vouchryx-federation -o jsonpath='{.data.$1}'" 2>/dev/null || true; }

# vxf_nonblank TEXT: how many lines of TEXT hold more than blanks, the way vouchryx's splitLines counts entries.
vxf_nonblank() { printf '%s\n' "$1" | grep -c '[^[:space:]]' || true; }

# vouchryx_federation_loaded [--after-restart]: whether vouchryx is up on what the ConfigMaps hold. It waits for
# the rollout (VXF_ROLLOUT_TIMEOUT seconds, 180 by default), then reads vouchryx's start line, `the
# client_credentials grant is open: N agent(s) enrolled, M workload issuer(s)`, and compares N and M with the
# enrolled agents plus the peer's and the cluster's workload lines plus the peer line. vouchryx refuses its WHOLE
# registry on one line it cannot read and exits 2 with `vouchryx: refusing to start: ...`; that line is printed.
# Prints one sentence and returns 0 (up on it), 1 (refused to start, or on another registry), 2 (no start line to
# read, which --after-restart turns into 1: a pod that just started has one) or 3 (not ready within the wait, and no
# refusal in its log: still starting, which --after-restart turns into 1). verify.sh asks the same question.
vouchryx_federation_loaded() {
  local after="${1:-}" logs prev line want_a want_w got_a got_w
  if ! k_ "-n $VXF_NS rollout status deployment/vouchryx --timeout=${VXF_ROLLOUT_TIMEOUT:-180}s" >/dev/null 2>&1; then
    prev="$(k_ "-n $VXF_NS logs deployment/vouchryx -c vouchryx --previous --tail=20" 2>/dev/null; \
      k_ "-n $VXF_NS logs deployment/vouchryx -c vouchryx --tail=20" 2>/dev/null)" || true
    line="$(grep -m1 'refusing to start' <<<"$prev" | cut -c1-600)" || true
    if [ -n "$line" ]; then
      echo "vouchryx is not up: it says: ${line#*vouchryx: }"
    else
      echo "vouchryx did not become ready within ${VXF_ROLLOUT_TIMEOUT:-180} s, and its log says no refusal (kubectl -n $VXF_NS logs deployment/vouchryx)"
      [ "$after" = --after-restart ] && return 1
      return 3
    fi
    return 1
  fi
  # A log read through a node's tunnel fails more often than the API: read it again before calling it empty.
  local try
  for try in 1 2 3; do
    logs="$(k_ "-n $VXF_NS logs deployment/vouchryx -c vouchryx" 2>/dev/null)" || logs=""
    line="$(printf '%s\n' "$logs" | grep 'the client_credentials grant is open: ' | tail -n 1)" || true
    [ -n "$line" ] || [ "$try" = 3 ] || { sleep "${VXF_LOG_RETRY_SLEEP:-2}"; continue; }
    break
  done
  if [ -z "$line" ]; then
    echo "vouchryx is up, and its log has no start line counting the registry it loaded"
    [ "$after" = --after-restart ] && return 1
    return 2
  fi
  got_a="$(printf '%s' "$line" | sed -nE 's/.*grant is open: ([0-9]+) agent\(s\) enrolled, ([0-9]+) workload issuer\(s\).*/\1/p')"
  got_w="$(printf '%s' "$line" | sed -nE 's/.*grant is open: ([0-9]+) agent\(s\) enrolled, ([0-9]+) workload issuer\(s\).*/\2/p')"
  want_a=$(( $(vxf_nonblank "$(k_ "-n $VXF_NS get configmap vouchryx-agents -o jsonpath='{.data.agents}'" 2>/dev/null)") \
    + $(vxf_nonblank "$(vxf_kept peer_agents)") ))
  want_w=$(( $(vxf_nonblank "$(k_ "-n $VXF_NS get configmap vouchryx-workload -o jsonpath='{.data.issuers}'" 2>/dev/null)") \
    + $(vxf_nonblank "$(vxf_kept peer_workload)") ))
  if [ "$got_a" != "$want_a" ] || [ "$got_w" != "$want_w" ]; then
    echo "vouchryx runs on another registry than the one written: it loaded ${got_a:-?} agent(s) and ${got_w:-?} workload issuer(s), the ConfigMaps hold $want_a and $want_w (restart it: kubectl -n $VXF_NS rollout restart deployment/vouchryx)"
    return 1
  fi
  echo "vouchryx is up on the registry written: $got_a agent(s), $got_w workload issuer(s)"
}

vouchryx_federation_settle() {
  vouchryx_federation_check ""
  local fresh=1 own peer="" spec="" jwks="" td peer_line="" peer_agents="" aud_entry="" loc sub enrolled
  local old_applied="" jwks_sha="" new_sha applied d
  if k_ "-n $VXF_NS get configmap vouchryx-federation -o name" >/dev/null 2>&1; then
    fresh=""
    old_applied="$(vxf_kept applied_sha256)"
  fi
  # The issuer: the environment's, else the one written last, else the default.
  own="${VOUCHRYX_ISSUER:-}"
  [ -n "$own" ] || [ -n "$fresh" ] || own="$(vxf_kept issuer)"
  own="${own:-$VXF_DEFAULT_ISSUER}"
  vxf_url_ok "VOUCHRYX_ISSUER (kept)" "$own"
  # The peer: the environment's, none, or the one kept, with its key set and agents.
  case "${VOUCHRYX_PEER_ISSUER:-}" in
    none) ;;
    "")
      if [ -z "$fresh" ]; then
        peer="$(vxf_kept peer_issuer)"
        if [ -n "$peer" ]; then
          spec="$(vxf_kept peer_agents_spec)"
          jwks="$(k_ "-n $VXF_NS get configmap vouchryx-peer-jwks -o jsonpath='{.data.jwks\.json}'" 2>/dev/null)" \
            || die "a peer is kept in vouchryx-federation and its key set could not be read from vouchryx-peer-jwks. Nothing was applied."
        fi
      fi ;;
    *) peer="$VOUCHRYX_PEER_ISSUER"; spec="${VOUCHRYX_PEER_AGENTS:-}"; jwks="$(cat "$VOUCHRYX_PEER_JWKS_FILE")" ;;
  esac
  if [ -n "$peer" ]; then
    [ "$own" != "$VXF_DEFAULT_ISSUER" ] \
      || die "a peer is kept in vouchryx-federation, and the issuer would be the default $VXF_DEFAULT_ISSUER every site shares. Take the peer away first (VOUCHRYX_PEER_ISSUER=none). Nothing was applied."
    vxf_url_ok "VOUCHRYX_PEER_ISSUER (kept)" "$peer"
    [ "$peer" != "$own" ] && [ "$peer" != "$VXF_DEFAULT_ISSUER" ] \
      || die "the kept VOUCHRYX_PEER_ISSUER is this site's issuer or the shared default. Nothing was applied."
    vxf_jwks_ok "the peer key set" "$jwks"
    peer_line="$peer|$own|$VXF_PEER_JWKS_PATH|peer"
    aud_entry=",$peer"
    jwks_sha="$(printf '%s' "$jwks" | vxf_sha)"
  fi
  if [ -n "$spec" ]; then
    td="$(k_ "-n $VXF_NS get configmap stack-wiring -o jsonpath='{.data.TRAILRYX_TRUST_DOMAIN}'" 2>/dev/null)" || td=""
    [ -n "$td" ] && [ "$td" != "set-me.invalid" ] \
      || die "the trust domain is not set in stack-wiring, so the peer agents' namespace cannot be checked. Nothing was applied."
    vxf_agents_ok "$spec" "$td"
    enrolled="$(k_ "-n $VXF_NS get configmap vouchryx-agents -o jsonpath='{.data.agents}'" 2>/dev/null)" \
      || die "could not read ConfigMap vouchryx-agents to check the peer agents against the agents enrolled here. Nothing was applied."
    enrolled="$(printf '%s\n' "$enrolled" | cut -d'|' -f1 | sed 's/[[:space:]]//g')"
    while IFS=' ' read -r loc sub; do
      [ -n "$loc" ] || continue
      if grep -qxF "$loc" <<<"$enrolled"; then
        die "VOUCHRYX_PEER_AGENTS: '$loc' is already enrolled here; a peer's agent must be an agent of its own, or vouchryx refuses the duplicate and stops. Nothing was applied."
      fi
      peer_agents="$peer_agents$loc|$VXF_UNIT|$VXF_ORG|workload:$peer#$sub"$'\n'
    done <<EOF
$(vxf_pairs "$spec")
EOF
    peer_agents="${peer_agents%$'\n'}"
  fi
  new_sha="$(printf '%s\n%s\n%s\n%s\n%s\n' "$own" "$peer_line" "$peer_agents" "$aud_entry" "$jwks_sha" | vxf_sha)"

  # The cluster's own workload ConfigMap is read without `optional` (an unresolved $(VAR) would stay in the
  # value as written), so it exists from the first deploy: empty until agent-tokens/up.sh writes a line.
  if ! k_ "-n $VXF_NS get configmap vouchryx-workload -o name" >/dev/null 2>&1; then
    printf 'apiVersion: v1\nkind: ConfigMap\nmetadata:\n  name: vouchryx-workload\n  namespace: %s\ndata:\n  issuers: ""\n' "$VXF_NS" \
      | k_ "-n $VXF_NS create -f -" >/dev/null || die "could not create ConfigMap vouchryx-workload"
    note "created ConfigMap vouchryx-workload with no workload issuer (agent-tokens/up.sh writes the cluster's own)"
  fi

  [ -n "$peer" ] || jwks='{"keys":[]}'
  # applied_sha256 is the digest of the settings every consumer has been restarted onto. On a cluster with no
  # vouchryx-federation yet no consumer can have started on other settings (each reads the ConfigMap, not
  # optional), so it is this run's; otherwise it moves only after every restart below went through, so a run
  # cut short restarts them again next time instead of leaving a door on the old trust anchor.
  if [ -n "$fresh" ]; then applied="$new_sha"; else applied="$old_applied"; fi
  # A change is written unapplied (applied_sha256 empty) BEFORE the first restart: a run cut short after vouchryx took
  # the new settings, then a deploy back to the old ones, would otherwise find old == applied and restart nothing,
  # leaving vouchryx on the settings that were rolled back.
  [ "$applied" = "$new_sha" ] || applied=""
  # The key set and the federation ConfigMap in one apply: vouchryx reads the key set file again every 30 s, so a key
  # set written alone would be trusted under the peer line still in force.
  {
    printf 'apiVersion: v1\nkind: ConfigMap\nmetadata:\n  name: vouchryx-peer-jwks\n  namespace: %s\ndata:\n  jwks.json: |\n' "$VXF_NS"
    printf '%s\n' "$jwks" | sed 's/^/    /'
    printf -- '---\n'
    printf 'apiVersion: v1\nkind: ConfigMap\nmetadata:\n  name: vouchryx-federation\n  namespace: %s\ndata:\n' "$VXF_NS"
    printf '  issuer: %s\n' "$(vxf_q "$own")"
    printf '  peer_issuer: %s\n' "$(vxf_q "$peer")"
    printf '  peer_agents_spec: %s\n' "$(vxf_q "$spec")"
    printf '  peer_workload: %s\n' "$(vxf_q "$peer_line")"
    # vouchryx 1.0 refuses to start on a |peer line with no revocation line for that peer (its invariant 36). This
    # launcher runs no carrier, so the line is the explicit decision `<peer>|unread`: a revocation at the peer site does
    # not reach this one by list, and vouchryx says so at every start. Empty when there is no peer.
    printf '  peer_revocations: %s\n' "$(vxf_q "${peer:+$peer|unread}")"
    if [ -n "$peer_agents" ]; then
      printf '  peer_agents: |-\n'; printf '%s\n' "$peer_agents" | sed 's/^/    /'
    else
      printf '  peer_agents: ""\n'
    fi
    printf '  peer_audience_entry: %s\n' "$(vxf_q "$aud_entry")"
    printf '  peer_jwks_sha256: %s\n' "$(vxf_q "$jwks_sha")"
    printf '  applied_sha256: %s\n' "$(vxf_q "$applied")"
  } | k_ "-n $VXF_NS apply -f -" >/dev/null || die "could not write ConfigMaps vouchryx-peer-jwks and vouchryx-federation"
  note "vouchryx issuer: $own$([ -n "$peer_line" ] && printf '; peer %s trusted as |peer' "$peer")"

  local said rc=0
  if [ "$applied" != "$new_sha" ]; then
    # vouchryx first, and the doors only once it is up on the new settings: a registry or a key set it refuses
    # stops it (exit 2, the Deployment is Recreate), and a deploy that went on would report green over it.
    for d in $VXF_CONSUMERS; do
      if k_ "-n $VXF_NS get deployment $d -o name" >/dev/null 2>&1; then
        rollout_restart k_ "-n $VXF_NS rollout restart deployment/$d" >/dev/null \
          || die "could not restart $d onto the new issuer settings; the next deploy restarts every consumer again"
        if [ "$d" = vouchryx ]; then
          said="$(vouchryx_federation_loaded --after-restart)" \
            || die "$said. The settings stay unapplied, and the next deploy restarts every consumer again; fix the setting it names, or take the peer away with VOUCHRYX_PEER_ISSUER=none."
          note "$said"
        fi
      fi
    done
    k_ "-n $VXF_NS patch configmap vouchryx-federation --type merge -p '{\"data\":{\"applied_sha256\":\"$new_sha\"}}'" >/dev/null \
      || die "could not record the applied settings in vouchryx-federation; the next deploy restarts every consumer again"
    note "the issuer, the peer, its agents or its key set changed: vouchryx and every door restarted onto it"
  elif k_ "-n $VXF_NS get deployment vouchryx -o name" >/dev/null 2>&1; then
    said="$(vouchryx_federation_loaded)" || rc=$?
    case "$rc" in
      0) note "$said" ;;
      2) note "$said; it cannot be compared with what was written (verify.sh asks again)" ;;
      3) note "$said; the deploy's own rollout wait and verify.sh ask again" ;;
      *)
        # Refused, or on another registry: one restart, so a pod in CrashLoopBackOff reads the settings now rather
        # than after its backoff, and a pod on an older registry reads the one written. Then it must come up on them.
        rollout_restart k_ "-n $VXF_NS rollout restart deployment/vouchryx" >/dev/null || die "$said. Restarting vouchryx failed too."
        said="$(vouchryx_federation_loaded --after-restart)" \
          || die "$said. vouchryx does not run on the issuer settings already in place, after a restart; fix the setting it names, or take the peer away with VOUCHRYX_PEER_ISSUER=none."
        note "$said (after one restart)" ;;
    esac
  fi
}
