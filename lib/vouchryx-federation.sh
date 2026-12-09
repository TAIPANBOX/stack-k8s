# The site's one vouchryx issuer, and a peer site's vouchryx trusted as `|peer`. Sourced by deploy.sh,
# cloud/gcp/deploy-gcp.sh and cloud/aws/deploy-aws.sh, not run. CLAUDE.md invariant 99.
#
# VOUCHRYX_ISSUER is what vouchryx puts on every token as `iss`, and the base it checks every DPoP `htu`
# against. Every door that accepts an agent token (the gateway, the MCP broker, the Bedrock door, and
# wardryx's own check) reads it from ConfigMap vouchryx-federation, key `issuer`, which this file writes on
# every deploy; no manifest names an issuer of its own. The operator's settings, from the environment:
#
#   VOUCHRYX_ISSUER          this site's own issuer: an absolute http or https URL with a host and no
#                            userinfo, query or fragment (vouchryx's validIssuerURL). Unset, it is
#                            http://vouchryx:4310, the in-cluster Service, which every default site shares;
#                            so it must be set, and unique per site, before any peer setting below.
#   VOUCHRYX_PEER_ISSUER     another site's vouchryx, trusted as a peer workload issuer (vouchryx
#   VOUCHRYX_PEER_JWKS_FILE  invariant 34): the line is `<peer>|<own issuer>|/etc/vouchryx/peer/jwks.json|peer`
#                            and the key set is the file named here, a public JWKS, mounted read only.
#   VOUCHRYX_PEER_AGENTS     comma-separated agent ids of that peer, each enrolled here as
#                            `<id>|agents|stack|workload:<peer>#<id>`. Each must sit in this site's agents
#                            namespace, agent://<trust domain>/agents/<name>, because the gateway's identity
#                            map binds that namespace and nothing else (lib/identity-mint.sh), and none may be
#                            an agent already enrolled here.
#   VOUCHRYX_PEER_AUDIENCE   an audience this site's vouchryx may also issue for: the peer's issuer, so an agent
#                            here can ask for a token addressed to the peer.
#
#   . "$ROOT/lib/vouchryx-federation.sh" || die "no lib/vouchryx-federation.sh in $ROOT"
#   vouchryx_federation_check "$ROOT"     # before anything is installed or applied; reads, writes nothing
#   vouchryx_federation_settle            # after `apply -k` and vouchryx_mint_settle
#
# Needs in scope, from the caller: die(), note() and k_ (its kubectl runner, given ONE string). A refusal
# names the variable and the rule, never the value it refused, so userinfo in a URL is not echoed.
if ! declare -F die >/dev/null; then die() { printf '!! %s\n' "$*" >&2; exit 1; }; fi
if ! declare -F note >/dev/null; then note() { printf '   %s\n' "$*"; }; fi

VXF_NS=agent-stack
VXF_DEFAULT_ISSUER="http://vouchryx:4310"
VXF_PEER_JWKS_PATH="/etc/vouchryx/peer/jwks.json"
VXF_ORG=stack
VXF_UNIT=agents
# Every workload that reads the issuer at start.
VXF_CONSUMERS="vouchryx tokenfuse-gateway wardryx tokenfuse-mcp-broker tokenfuse-gateway-bedrock"

# vxf_url_ok NAME VALUE: vouchryx's validIssuerURL, in shell. No `|` (the field separator of a workload
# line), no `,` (the separator of the audience list), no `$` (Kubernetes would read $(...) as a variable),
# no whitespace or quote.
vxf_url_ok() {
  local name="$1" v="$2" rest host
  case "$v" in
    http://*) rest="${v#http://}" ;;
    https://*) rest="${v#https://}" ;;
    *) die "$name must be an absolute http or https URL (vouchryx's own rule for an issuer). Nothing was applied." ;;
  esac
  case "$v" in
    *[[:space:]]*|*'|'*|*,*|*'$'*|*'"'*|*"'"*|*'\'*)
      die "$name carries a character an issuer cannot hold (whitespace, a quote, a backslash, |, , or \$). Nothing was applied." ;;
  esac
  host="${rest%%/*}"
  case "$host" in
    *@*) die "$name must carry no userinfo (user:password@): vouchryx would build every DPoP htu from it. Nothing was applied." ;;
  esac
  case "$v" in
    *'?'*|*'#'*) die "$name must carry no query or fragment. Nothing was applied." ;;
  esac
  [ -n "$host" ] && [ "${host#:}" = "$host" ] \
    || die "$name must be an absolute http or https URL with a host. Nothing was applied."
}

# Two issuers are the same when they differ only by a trailing slash.
vxf_same() { [ "${1%/}" = "${2%/}" ]; }

# The peer agents, one per line, trimmed.
vxf_peer_agents() { printf '%s' "${VOUCHRYX_PEER_AGENTS:-}" | tr ',' '\n' | sed 's/^[[:space:]]*//; s/[[:space:]]*$//' | grep -v '^$' || true; }

# vxf_agents_ok [TRUST_DOMAIN]: each peer agent is agent://<td>/agents/<name>, once, and not the operator's.
vxf_agents_ok() {
  local td="${1:-}" id seen=""
  while IFS= read -r id; do
    [ -n "$id" ] || continue
    if [ -n "$td" ]; then
      [[ "$id" =~ ^agent://([a-z0-9.-]+)/agents/[A-Za-z0-9._-]+$ ]] && [ "${BASH_REMATCH[1]}" = "$td" ] \
        || die "VOUCHRYX_PEER_AGENTS: '$id' is not in this site's agents namespace, agent://$td/agents/<name>, which the gateway's identity map binds and nothing else. Nothing was applied."
    else
      [[ "$id" =~ ^agent://[a-z0-9.-]+/agents/[A-Za-z0-9._-]+$ ]] \
        || die "VOUCHRYX_PEER_AGENTS: '$id' is not in an agents namespace, agent://<trust domain>/agents/<name>, which the gateway's identity map binds and nothing else. Nothing was applied."
    fi
    case "$id" in */agents/operator) die "VOUCHRYX_PEER_AGENTS: '$id' is the operator's own agent, already enrolled here. Nothing was applied." ;; esac
    case " $seen " in *" $id "*) die "VOUCHRYX_PEER_AGENTS names '$id' twice. Nothing was applied." ;; esac
    seen="$seen $id"
  done <<EOF
$(vxf_peer_agents)
EOF
}

# vxf_doors_ok ROOT: every door in the manifests reads the issuer from vouchryx-federation, none names its own.
vxf_doors_ok() {
  local root="$1" f bad
  [ -d "$root/manifests" ] || die "no manifests in $root: the doors' issuer cannot be checked. Nothing was applied."
  for f in "$root"/manifests/*.yaml; do
    bad="$(awk '
      /^[[:space:]]*#/ { next }
      want { if ($0 !~ /^[[:space:]]*valueFrom: \{ configMapKeyRef: \{ name: vouchryx-federation, key: issuer \} \}[[:space:]]*$/) print NR - 1; want = 0 }
      /name:[[:space:]]*(VOUCHRYX_ISSUER|TOKENFUSE_DELEGATION_ISSUER|WARDRYX_AGENT_TOKEN_ISSUER)([^A-Z_]|$)/ {
        if ($0 ~ /value:/) print NR; else want = 1
      }' "$f")"
    [ -z "$bad" ] || die "$(basename "$f") line(s) $(echo $bad): a door names an issuer of its own instead of VOUCHRYX_ISSUER from ConfigMap vouchryx-federation, so it would refuse every token this site's vouchryx mints (CLAUDE.md invariant 99). Nothing was applied."
  done
}

vouchryx_federation_check() {
  local root="${1:-}" own="${VOUCHRYX_ISSUER:-}" peer_any=""
  [ -n "${VOUCHRYX_PEER_ISSUER:-}${VOUCHRYX_PEER_JWKS_FILE:-}${VOUCHRYX_PEER_AGENTS:-}${VOUCHRYX_PEER_AUDIENCE:-}" ] && peer_any=1
  [ -z "$own" ] || vxf_url_ok VOUCHRYX_ISSUER "$own"
  if [ -n "$peer_any" ] && { [ -z "$own" ] || vxf_same "$own" "$VXF_DEFAULT_ISSUER"; }; then
    die "a peer setting (VOUCHRYX_PEER_*) needs VOUCHRYX_ISSUER set to this site's own unique issuer, and it is still the default $VXF_DEFAULT_ISSUER, which every site shares (CLAUDE.md invariant 99). Nothing was applied."
  fi
  own="${own:-$VXF_DEFAULT_ISSUER}"
  if [ -n "${VOUCHRYX_PEER_ISSUER:-}" ] || [ -n "${VOUCHRYX_PEER_JWKS_FILE:-}" ]; then
    [ -n "${VOUCHRYX_PEER_ISSUER:-}" ] || die "VOUCHRYX_PEER_JWKS_FILE needs VOUCHRYX_PEER_ISSUER, the peer it is the key set of. Nothing was applied."
    [ -n "${VOUCHRYX_PEER_JWKS_FILE:-}" ] || die "VOUCHRYX_PEER_ISSUER needs VOUCHRYX_PEER_JWKS_FILE, the peer's public key set. Nothing was applied."
    vxf_url_ok VOUCHRYX_PEER_ISSUER "$VOUCHRYX_PEER_ISSUER"
    ! vxf_same "$VOUCHRYX_PEER_ISSUER" "$own" \
      || die "VOUCHRYX_PEER_ISSUER is this site's own VOUCHRYX_ISSUER: a peer is another site, and vouchryx refuses a peer line naming its own issuer. Nothing was applied."
    [ -f "$VOUCHRYX_PEER_JWKS_FILE" ] && [ -r "$VOUCHRYX_PEER_JWKS_FILE" ] \
      || die "VOUCHRYX_PEER_JWKS_FILE is not a readable regular file. Nothing was applied."
    [ "$(wc -c < "$VOUCHRYX_PEER_JWKS_FILE")" -le 65536 ] \
      || die "VOUCHRYX_PEER_JWKS_FILE is over 64 KiB, which no key set is. Nothing was applied."
    grep -q '"keys"[[:space:]]*:[[:space:]]*\[' "$VOUCHRYX_PEER_JWKS_FILE" \
      || die "VOUCHRYX_PEER_JWKS_FILE is not a JSON key set (no \"keys\" list). Nothing was applied."
  fi
  if [ -n "${VOUCHRYX_PEER_AGENTS:-}" ]; then
    [ -n "${VOUCHRYX_PEER_ISSUER:-}" ] || die "VOUCHRYX_PEER_AGENTS needs VOUCHRYX_PEER_ISSUER, the peer they are bound to. Nothing was applied."
    vxf_agents_ok "${TRUST_DOMAIN:-}"
  fi
  if [ -n "${VOUCHRYX_PEER_AUDIENCE:-}" ]; then
    vxf_url_ok VOUCHRYX_PEER_AUDIENCE "$VOUCHRYX_PEER_AUDIENCE"
    ! vxf_same "$VOUCHRYX_PEER_AUDIENCE" "$own" \
      || die "VOUCHRYX_PEER_AUDIENCE is this site's own VOUCHRYX_ISSUER: it names the peer's issuer, an audience this site does not already serve. Nothing was applied."
  fi
  [ -z "$root" ] || vxf_doors_ok "$root"
}

# The sha256 of stdin, hex.
vxf_sha() { if command -v sha256sum >/dev/null 2>&1; then sha256sum | cut -d' ' -f1; else shasum -a 256 | cut -d' ' -f1; fi; }

# A YAML double-quoted value: every value written here was checked to hold no quote, backslash or `$`.
vxf_q() { printf '"%s"' "$1"; }

vouchryx_federation_settle() {
  vouchryx_federation_check ""
  local own="${VOUCHRYX_ISSUER:-$VXF_DEFAULT_ISSUER}" td peer_line="" peer_agents="" aud_entry="" id enrolled
  local old_issuer old_line old_agents old_aud old_sha changed="" jwks jwks_sha=""
  td="$(k_ "-n $VXF_NS get configmap stack-wiring -o jsonpath='{.data.TRAILRYX_TRUST_DOMAIN}'" 2>/dev/null)" || td=""
  if [ -n "${VOUCHRYX_PEER_ISSUER:-}" ]; then
    peer_line="$VOUCHRYX_PEER_ISSUER|$own|$VXF_PEER_JWKS_PATH|peer"
  fi
  if [ -n "${VOUCHRYX_PEER_AGENTS:-}" ]; then
    [ -n "$td" ] && [ "$td" != "set-me.invalid" ] \
      || die "the trust domain is not set in stack-wiring, so the peer agents' namespace cannot be checked. Nothing was applied."
    vxf_agents_ok "$td"
    enrolled="$(k_ "-n $VXF_NS get configmap vouchryx-agents -o jsonpath='{.data.agents}'" 2>/dev/null)" \
      || die "could not read ConfigMap vouchryx-agents to check the peer agents against the agents enrolled here. Nothing was applied."
    enrolled="$(printf '%s\n' "$enrolled" | cut -d'|' -f1 | sed 's/[[:space:]]//g')"
    while IFS= read -r id; do
      [ -n "$id" ] || continue
      if grep -qxF "$id" <<<"$enrolled"; then
        die "VOUCHRYX_PEER_AGENTS: '$id' is already enrolled here; a peer's agent must be an agent of its own, or vouchryx refuses the duplicate and stops. Nothing was applied."
      fi
      peer_agents="$peer_agents$id|$VXF_UNIT|$VXF_ORG|workload:$VOUCHRYX_PEER_ISSUER#$id"$'\n'
    done <<EOF
$(vxf_peer_agents)
EOF
    peer_agents="${peer_agents%$'\n'}"
  fi
  [ -z "${VOUCHRYX_PEER_AUDIENCE:-}" ] || aud_entry=",$VOUCHRYX_PEER_AUDIENCE"
  # The peer's key set is its trust anchor: a new one with every other setting unchanged must still restart
  # vouchryx, so its digest is recorded beside the settings and compared with them. Empty with no peer.
  if [ -n "${VOUCHRYX_PEER_JWKS_FILE:-}" ]; then
    jwks_sha="$(vxf_sha < "$VOUCHRYX_PEER_JWKS_FILE")" || die "could not digest VOUCHRYX_PEER_JWKS_FILE. Nothing was applied."
  fi

  # The cluster's own workload ConfigMap is read without `optional` (an unresolved $(VAR) would stay in the
  # value as written), so it exists from the first deploy: empty until agent-tokens/up.sh writes a line.
  if ! k_ "-n $VXF_NS get configmap vouchryx-workload -o name" >/dev/null 2>&1; then
    printf 'apiVersion: v1\nkind: ConfigMap\nmetadata:\n  name: vouchryx-workload\n  namespace: %s\ndata:\n  issuers: ""\n' "$VXF_NS" \
      | k_ "-n $VXF_NS create -f -" >/dev/null || die "could not create ConfigMap vouchryx-workload"
    note "created ConfigMap vouchryx-workload with no workload issuer (agent-tokens/up.sh writes the cluster's own)"
  fi

  if k_ "-n $VXF_NS get configmap vouchryx-federation -o name" >/dev/null 2>&1; then
    old_issuer="$(k_ "-n $VXF_NS get configmap vouchryx-federation -o jsonpath='{.data.issuer}'" 2>/dev/null)" || old_issuer=""
    old_line="$(k_ "-n $VXF_NS get configmap vouchryx-federation -o jsonpath='{.data.peer_workload}'" 2>/dev/null)" || old_line=""
    old_agents="$(k_ "-n $VXF_NS get configmap vouchryx-federation -o jsonpath='{.data.peer_agents}'" 2>/dev/null)" || old_agents=""
    old_aud="$(k_ "-n $VXF_NS get configmap vouchryx-federation -o jsonpath='{.data.peer_audience_entry}'" 2>/dev/null)" || old_aud=""
    old_sha="$(k_ "-n $VXF_NS get configmap vouchryx-federation -o jsonpath='{.data.peer_jwks_sha256}'" 2>/dev/null)" || old_sha=""
    if [ "$old_issuer" != "$own" ] || [ "$old_line" != "$peer_line" ] || [ "$old_agents" != "$peer_agents" ] \
       || [ "$old_aud" != "$aud_entry" ] || [ "$old_sha" != "$jwks_sha" ]; then
      changed=1
    fi
  fi

  if [ -n "${VOUCHRYX_PEER_JWKS_FILE:-}" ]; then jwks="$(cat "$VOUCHRYX_PEER_JWKS_FILE")"; else jwks='{"keys":[]}'; fi
  {
    printf 'apiVersion: v1\nkind: ConfigMap\nmetadata:\n  name: vouchryx-peer-jwks\n  namespace: %s\ndata:\n  jwks.json: |\n' "$VXF_NS"
    printf '%s\n' "$jwks" | sed 's/^/    /'
  } | k_ "-n $VXF_NS apply -f -" >/dev/null || die "could not write ConfigMap vouchryx-peer-jwks"
  {
    printf 'apiVersion: v1\nkind: ConfigMap\nmetadata:\n  name: vouchryx-federation\n  namespace: %s\ndata:\n' "$VXF_NS"
    printf '  issuer: %s\n' "$(vxf_q "$own")"
    printf '  peer_workload: %s\n' "$(vxf_q "$peer_line")"
    if [ -n "$peer_agents" ]; then
      printf '  peer_agents: |-\n'; printf '%s\n' "$peer_agents" | sed 's/^/    /'
    else
      printf '  peer_agents: ""\n'
    fi
    printf '  peer_audience_entry: %s\n' "$(vxf_q "$aud_entry")"
    printf '  peer_jwks_sha256: %s\n' "$(vxf_q "$jwks_sha")"
  } | k_ "-n $VXF_NS apply -f -" >/dev/null || die "could not write ConfigMap vouchryx-federation"
  note "vouchryx issuer: $own$([ -n "$peer_line" ] && printf '; peer %s trusted as |peer' "$VOUCHRYX_PEER_ISSUER")"

  if [ -n "$changed" ]; then
    local d
    for d in $VXF_CONSUMERS; do
      if k_ "-n $VXF_NS get deployment $d -o name" >/dev/null 2>&1; then
        k_ "-n $VXF_NS rollout restart deployment/$d" >/dev/null || die "could not restart $d onto the new issuer"
      fi
    done
    note "the issuer, the peer or its key set changed: vouchryx and every door restarted onto it"
  fi
}
