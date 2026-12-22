#!/usr/bin/env bash
# Take the tunnel away and leave the stack as it was.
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
  kubectl -n "$SRC_NS" patch deployment genaryx-console --type strategic --patch-file "$HERE/console-unpatch.yaml" \
    || die "the console still points at the tunnel (tunnel/console-unpatch.yaml was refused). Nothing was removed."
fi

say "removing the tunnel from $TUN_NS"
kubectl delete namespace "$TUN_NS" --wait=true 2>&1 | sed 's/^/  /' || true

say "the console's own policies, which live in agent-stack"
kubectl -n "$SRC_NS" delete networkpolicy console-egress-tunnel console-ingress-tunnel \
  --ignore-not-found 2>&1 | sed 's/^/  /' || true

cat <<'TXT'

  Left behind on purpose: the DNS records and the Cloudflare token, which are
  yours and cost nothing.

  Gone with the namespace: every device issued through this tunnel. Deleting it
  deleted the claim holding peers.conf, so those configs stay valid-looking and
  will never complete a handshake again. That is the intended meaning of taking
  the road down.

  On a stack cloud/gcp/deploy-gcp.sh made, run that script again before you use
  its SSH tunnel on a port other than 7420: it writes the console's origin.
TXT
