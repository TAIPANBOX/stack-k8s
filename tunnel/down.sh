#!/usr/bin/env bash
# Take the tunnel away and what it gave the console, and nothing else.
#
#   ./tunnel/down.sh
#
# The console goes back first, by the reverse of the patch up.sh gave it, so it
# is never left configured to reach a daemon that is being deleted. No apply of
# manifests/ follows: it would not take a patch back (GOTCHAS 113), and it would
# put every declared value over the ones a launcher set (CLAUDE.md invariant 107).
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
SRC_NS="${SRC_NS:-agent-stack}"
TUN_NS="${TUN_NS:-agent-tunnel}"
say() { printf '\n\033[1m== %s\033[0m\n' "$*"; }
die() { printf '\n!! %s\n' "$*" >&2; exit 1; }

say "the console, back to what it was before the tunnel"
FOUND="$(kubectl -n "$SRC_NS" get deployment genaryx-console --ignore-not-found -o name)" \
  || die "could not read the cluster. Nothing was removed."
if [ -n "$FOUND" ]; then
  # The origin goes only when it is the tunnel's: cloud/gcp/deploy-gcp.sh writes its own over it on every run.
  ORIGIN="$(kubectl -n "$SRC_NS" get deployment genaryx-console \
    -o jsonpath='{.spec.template.spec.containers[?(@.name=="console")].env[?(@.name=="GENARYX_WEB_ORIGIN")].valueFrom.configMapKeyRef.name}')" \
    || die "could not read the console. Nothing was removed."
  if [ "$ORIGIN" = stack-tunnel ]; then
    cat "$HERE/console-unpatch.yaml"
  else
    grep -vE 'GENARYX_WEB_(RP_ID|ORIGIN)' "$HERE/console-unpatch.yaml"
  fi | kubectl -n "$SRC_NS" patch deployment genaryx-console --type strategic --patch-file /dev/stdin \
    || die "the console still points at the tunnel (tunnel/console-unpatch.yaml was refused). Nothing was removed."
fi

say "removing the tunnel from $TUN_NS"
kubectl delete namespace "$TUN_NS" --ignore-not-found --wait=true 2>&1 | sed 's/^/  /' \
  || die "the namespace $TUN_NS was not removed. Run this again."

say "the console's own policies and the two names, which live in $SRC_NS"
kubectl -n "$SRC_NS" delete networkpolicy/console-egress-tunnel networkpolicy/console-ingress-tunnel configmap/stack-tunnel \
  --ignore-not-found 2>&1 | sed 's/^/  /' \
  || die "the tunnel's objects in $SRC_NS were not all removed. Run this again."

cat <<'TXT'

  Left behind on purpose: the DNS records and the Cloudflare token, which are
  yours and cost nothing.

  Gone with the namespace: every device issued through this tunnel. Deleting it
  deleted the claim holding peers.conf, so those configs stay valid-looking and
  will never complete a handshake again. That is the intended meaning of taking
  the road down.

  On a stack cloud/gcp/deploy-gcp.sh made, run that script again before you use
  its SSH tunnel: it writes the console's origin (http://localhost:17420).
TXT
