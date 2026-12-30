#!/usr/bin/env bash
# hub/add-site.sh reads the tokenfuse-cloud version from the Deployment's image. The manifests pin that image
# as name:tag@sha256:<64 hex>, so the reader must take the tag from before the digest, and must refuse a
# reference with no tag rather than read the digest as a tag. v1.5.3's reader took everything after the last
# colon, which is the digest, and refused every pinned image, so adding a site broke on the pinned install.
#
# This runs hub/add-site.sh up to the version check, against a stub kubectl that answers the three reads
# the script makes before that point and nothing else. The script then stops at the hub's public address,
# which the stub leaves unset, so no key is minted and nothing on any cluster is written.
#
#   1. name:tag                    -> the version is read (v1.19.0)
#   2. name:tag@sha256:<64 hex>    -> the version is read (v1.19.0), the form the manifests pin
#   3. host:port/name:tag@sha256:  -> the version is read; a registry port is not a tag
#   4. name@sha256:<64 hex>        -> refused: there is no tag to read
#   5. name:tag@sha256:<short>     -> refused: the digest is not 64 hex
#   6. a tag that is not vX.Y.Z    -> refused, and never run as text of a program
#
# The hub's public host is written into the site's settings file, one NAME=value a line, so it is held to a
# DNS name before anything is minted, by hub/up.sh, which stores it, and by hub/add-site.sh, which reads it
# back (hub/host-name.sh). A good one gets as far as the key lists, which the stub leaves empty.
#
# A subject that is absent is "measured NOTHING", never a pass.
set -uo pipefail

cd "$(dirname "$0")/.."

fail=0
bad() { printf 'FAIL: %s\n' "$*"; fail=$((fail + 1)); }

SCRIPT="hub/add-site.sh"
if [ ! -f "$SCRIPT" ]; then
  bad "$SCRIPT is absent: the pinned-image read is measured NOTHING"
  exit 1
fi

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin"
cat > "$tmp/bin/kubectl" <<'STUB'
#!/usr/bin/env bash
# A read-only stub. It answers the three reads add-site.sh makes before the hub address, and nothing else.
case "$*" in
  "version -o json") echo '{}' ;;
  *"get deployment tokenfuse-cloud"*) printf '%s' "$STUB_IMAGE" ;;
  *"get configmap stack-hub-entry"*) printf '%s' "${STUB_HOST:-}" ;;
  "apply -f "*) echo "APPLIED"; [ -n "${STUB_ADDR:-}" ] || exit 1 ;;
  *"ingress[0].ip"*) case "${STUB_ADDR:-}" in *[a-z]*) ;; *) printf '%s' "${STUB_ADDR:-}" ;; esac ;;
  *"ingress[0].hostname"*) printf '%s' "${STUB_ADDR:-}" ;;
  *"patch configmap stack-hub-entry"*) printf 'STORED %s\n' "$*" >&2 ;;
  *"rollout status"*) exit 1 ;;
  *) : ;;
esac
exit 0
STUB
chmod +x "$tmp/bin/kubectl"

DIGEST="201f4dc7faf556f16038a5cc380f5945dc7b87b79a8ab7940402988844b17949"
run() { # run IMAGE: sets OUT (stdout and stderr)
  OUT="$(STUB_IMAGE="$1" PATH="$tmp/bin:$PATH" bash "$SCRIPT" probe-site 2>&1)" || true
}

run "ghcr.io/taipanbox/tokenfuse-control-plane:v1.19.0"
if ! grep -qF "tokenfuse-cloud is v1.19.0, at or above v1.2.0" <<<"$OUT"; then
  bad "a bare name:tag is not read: $(printf '%s' "$OUT" | tail -1)"
fi

run "ghcr.io/taipanbox/tokenfuse-control-plane:v1.19.0@sha256:$DIGEST"
if ! grep -qF "tokenfuse-cloud is v1.19.0, at or above v1.2.0" <<<"$OUT"; then
  bad "a name:tag@sha256:<64 hex> reference, the form the manifests pin, is not read: $(printf '%s' "$OUT" | tail -1)"
fi

run "localhost:5000/tokenfuse-control-plane:v1.19.0@sha256:$DIGEST"
if ! grep -qF "tokenfuse-cloud is v1.19.0, at or above v1.2.0" <<<"$OUT"; then
  bad "a registry with a port is read as the tag: $(printf '%s' "$OUT" | tail -1)"
fi

run "ghcr.io/taipanbox/tokenfuse-control-plane@sha256:$DIGEST"
if ! grep -qF "has no vX.Y.Z tag this script can read" <<<"$OUT"; then
  bad "a digest with no tag is not refused: $(printf '%s' "$OUT" | tail -1)"
fi

run "ghcr.io/taipanbox/tokenfuse-control-plane:v1.19.0@sha256:abc123"
if ! grep -qF "is not a sha256 digest of 64 hex" <<<"$OUT"; then
  bad "a short digest is not refused: $(printf '%s' "$OUT" | tail -1)"
fi

run "ghcr.io/taipanbox/tokenfuse-control-plane:v1'+exec('raise SystemExit(0)')+'"
if ! grep -qF "has no vX.Y.Z tag this script can read" <<<"$OUT"; then
  bad "a tag that is not vX.Y.Z is not refused as text: $(printf '%s' "$OUT" | tail -1)"
fi

# ---- the hub's public host --------------------------------------------------------------------------------
long="$(printf 'a%.0s' {1..64})"
hosts=0
while IFS= read -r -d '|' host; do
  hosts=$((hosts + 1))
  STUB_HOST="$host" run "ghcr.io/taipanbox/tokenfuse-control-plane:v1.19.0"
  if ! grep -qF "is not a host name" <<<"$OUT"; then
    bad "add-site.sh takes a host that is not a DNS name (case $hosts): $(printf '%s' "$OUT" | tail -1)"
  fi
  OUT="$(PATH="$tmp/bin:$PATH" bash hub/up.sh --host "$host" 2>&1)" || true
  if ! grep -qF "is not a host name" <<<"$OUT" || grep -q APPLIED <<<"$OUT"; then
    bad "up.sh takes a host that is not a DNS name (case $hosts): $(printf '%s' "$OUT" | tail -1)"
  fi
done <<<"hub.example.com
TOKENFUSE_CLOUD_KEY=x|hub.example.com/path|hub example.com|hub.example.com:8443|\$(id).example.com|-hub.example.com|hub..example.com|hub|$long.example.com|"
[ "$hosts" = 9 ] || bad "$hosts hosts were tried, not 9"
for host in hub.example.com 203-0-113-7.sslip.io; do
  STUB_HOST="$host" run "ghcr.io/taipanbox/tokenfuse-control-plane:v1.19.0"
  grep -qF "stack-keys is missing cloud_keys" <<<"$OUT" || bad "add-site.sh refuses the good host $host: $(printf '%s' "$OUT" | tail -1)"
  OUT="$(PATH="$tmp/bin:$PATH" bash hub/up.sh --host "$host" 2>&1)" || true
  grep -q APPLIED <<<"$OUT" || bad "up.sh refuses the good host $host: $(printf '%s' "$OUT" | tail -1)"
done

OUT="$(STUB_ADDR=203.0.113.7 PATH="$tmp/bin:$PATH" bash hub/up.sh --host Hub.Example.COM 2>&1)" || true
grep -qF 'STORED -n agent-stack patch configmap stack-hub-entry --type merge -p {"data":{"host":"hub.example.com"}}' <<<"$OUT" || bad "up.sh does not store the host in lower case, and Caddy logs its names so: $OUT"
OUT="$(STUB_ADDR=203.0.113.7 PATH="$tmp/bin:$PATH" bash hub/up.sh 2>&1)" || true
grep -qF '"host":"203-0-113-7.sslip.io"' <<<"$OUT" || bad "up.sh does not derive a name from the address: $OUT"
OUT="$(STUB_ADDR=k8s-hub.elb.eu-west-2.amazonaws.com PATH="$tmp/bin:$PATH" bash hub/up.sh 2>&1)" || true
if ! grep -qF 'not an IPv4 address' <<<"$OUT" || grep -q STORED <<<"$OUT"; then bad "up.sh takes a load balancer's host name for an address: $OUT"; fi

if [ "$fail" -gt 0 ]; then
  printf '%d problem(s). The pinned image reference is read by hub/add-site.sh.\n' "$fail"
  exit 1
fi
echo "OK: hub/add-site.sh reads the tokenfuse-cloud version from a bare name:tag and from name:tag@sha256:<64 hex>, refuses a digest with no tag and a short digest, and holds the hub's host to a DNS name."
