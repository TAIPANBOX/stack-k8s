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

# vxf_jwks_ok NAME TEXT: a public key set with at least one key and no private or symmetric member.
vxf_jwks_ok() {
  local name="$1" flat
  flat="$(printf '%s' "$2" | tr -d '\n\r')"
  [ "${#flat}" -le 65536 ] || die "$name is over 64 KiB, which no key set is. Nothing was applied."
  [[ "$flat" =~ \"keys\"[[:space:]]*:[[:space:]]*\[ ]] || die "$name is not a JSON key set (no \"keys\" list). Nothing was applied."
  if [[ "$flat" =~ \"keys\"[[:space:]]*:[[:space:]]*\[[[:space:]]*\] ]] || ! [[ "$flat" =~ \"kty\" ]]; then
    die "$name holds no key: a peer with an empty key set is trusted for nothing and fails every token. Nothing was applied."
  fi
  if [[ "$flat" =~ \"(d|p|q|dp|dq|qi|k|oth)\"[[:space:]]*: ]]; then
    die "$name carries a private or symmetric key member (d, p, q, dp, dq, qi, k or oth): a peer's key set is public, and its private key never leaves the peer. Nothing was applied."
  fi
  return 0
}

# The peer pairs of SPEC (comma-separated local=subject), one `local subject` per line, trimmed.
vxf_pairs() {
  printf '%s' "$1" | tr ',' '\n' | sed 's/^[[:space:]]*//; s/[[:space:]]*$//' | grep -v '^$' | sed 's/[[:space:]]*=[[:space:]]*/ /' || true
}

# vxf_agents_ok SPEC [TRUST_DOMAIN]: each pair is `agent://peer.<td>/<name>=agent://<host>/<path>`, each side once.
vxf_agents_ok() {
  local spec="$1" td="${2:-}" raw locs="" subs="" loc sub
  while IFS= read -r raw; do
    [ -n "$raw" ] || continue
    case "$raw" in *=*|*' '*' '*) die "VOUCHRYX_PEER_AGENTS: an entry is not one '<local id>=<peer subject>' pair. Nothing was applied." ;; esac
    loc="${raw%% *}"; sub="${raw#* }"
    [ "$loc" != "$raw" ] && [ -n "$sub" ] || die "VOUCHRYX_PEER_AGENTS: '$raw' is not a '<local id>=<peer subject>' pair. Nothing was applied."
    if [ -n "$td" ]; then
      [[ "$loc" =~ ^agent://peer\.([a-z0-9.-]+)/[A-Za-z0-9._-]+$ ]] && [ "${BASH_REMATCH[1]}" = "$td" ] \
        || die "VOUCHRYX_PEER_AGENTS: the local id '$loc' is not in this site's peer namespace, agent://peer.$td/<name>, apart from its own agents. Nothing was applied."
    else
      [[ "$loc" =~ ^agent://peer\.[a-z0-9.-]+/[A-Za-z0-9._-]+$ ]] \
        || die "VOUCHRYX_PEER_AGENTS: the local id '$loc' is not in a peer namespace, agent://peer.<trust domain>/<name>, apart from this site's own agents. Nothing was applied."
    fi
    [[ "$sub" =~ ^agent://[a-z0-9]([a-z0-9.-]*[a-z0-9])?/[A-Za-z0-9._-]+(/[A-Za-z0-9._-]+)*$ ]] \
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
  {
    printf 'apiVersion: v1\nkind: ConfigMap\nmetadata:\n  name: vouchryx-peer-jwks\n  namespace: %s\ndata:\n  jwks.json: |\n' "$VXF_NS"
    printf '%s\n' "$jwks" | sed 's/^/    /'
  } | k_ "-n $VXF_NS apply -f -" >/dev/null || die "could not write ConfigMap vouchryx-peer-jwks"
  # applied_sha256 is the digest of the settings every consumer has been restarted onto. On a cluster with no
  # vouchryx-federation yet no consumer can have started on other settings (each reads the ConfigMap, not
  # optional), so it is this run's; otherwise it moves only after every restart below went through, so a run
  # cut short restarts them again next time instead of leaving a door on the old trust anchor.
  if [ -n "$fresh" ]; then applied="$new_sha"; else applied="$old_applied"; fi
  {
    printf 'apiVersion: v1\nkind: ConfigMap\nmetadata:\n  name: vouchryx-federation\n  namespace: %s\ndata:\n' "$VXF_NS"
    printf '  issuer: %s\n' "$(vxf_q "$own")"
    printf '  peer_issuer: %s\n' "$(vxf_q "$peer")"
    printf '  peer_agents_spec: %s\n' "$(vxf_q "$spec")"
    printf '  peer_workload: %s\n' "$(vxf_q "$peer_line")"
    if [ -n "$peer_agents" ]; then
      printf '  peer_agents: |-\n'; printf '%s\n' "$peer_agents" | sed 's/^/    /'
    else
      printf '  peer_agents: ""\n'
    fi
    printf '  peer_audience_entry: %s\n' "$(vxf_q "$aud_entry")"
    printf '  peer_jwks_sha256: %s\n' "$(vxf_q "$jwks_sha")"
    printf '  applied_sha256: %s\n' "$(vxf_q "$applied")"
  } | k_ "-n $VXF_NS apply -f -" >/dev/null || die "could not write ConfigMap vouchryx-federation"
  note "vouchryx issuer: $own$([ -n "$peer_line" ] && printf '; peer %s trusted as |peer' "$peer")"

  if [ "$applied" != "$new_sha" ]; then
    for d in $VXF_CONSUMERS; do
      if k_ "-n $VXF_NS get deployment $d -o name" >/dev/null 2>&1; then
        k_ "-n $VXF_NS rollout restart deployment/$d" >/dev/null \
          || die "could not restart $d onto the new issuer settings; the next deploy restarts every consumer again"
      fi
    done
    k_ "-n $VXF_NS patch configmap vouchryx-federation --type merge -p '{\"data\":{\"applied_sha256\":\"$new_sha\"}}'" >/dev/null \
      || die "could not record the applied settings in vouchryx-federation; the next deploy restarts every consumer again"
    note "the issuer, the peer, its agents or its key set changed: vouchryx and every door restarted onto it"
  fi
}
