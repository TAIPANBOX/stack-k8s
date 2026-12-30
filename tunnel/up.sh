#!/usr/bin/env bash
# Bring up the operator's tunnel.
#
#   ./tunnel/up.sh
#
# Much shorter than it used to be, and the difference is the point. The earlier
# shape put the console in a privileged namespace beside the daemon, so this
# script had to copy the plane admin credentials across, discover the shared
# event log's NFS address, and diff a duplicated Deployment against its
# original to catch drift. The console now reaches the daemon over an
# authenticated network channel and stays where it was, so all of that is gone.
#
# What is left: one Secret the tunnel needs on its own side, an apply of the
# tunnel's own objects, a patch of the console, and a check that the thing
# actually carries traffic rather than merely exists. The stack itself is not
# applied here (CLAUDE.md invariant 107): it has to be there already.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
SRC_NS="${SRC_NS:-agent-stack}"
TUN_NS="${TUN_NS:-agent-tunnel}"

say() { printf '\n\033[1m== %s\033[0m\n' "$*"; }
die() { printf '\n!! %s\n' "$*" >&2; exit 1; }

command -v kubectl >/dev/null || die "kubectl not found"
kubectl version -o json >/dev/null 2>&1 || die "no cluster: set KUBECONFIG"

# The console is patched, not created, so without one there is nothing to put a tunnel in front of.
FOUND="$(kubectl -n "$SRC_NS" get deployment genaryx-console --ignore-not-found -o name)" \
  || die "could not read the cluster. Nothing was applied."
[ -n "$FOUND" ] \
  || die "no genaryx-console in $SRC_NS, so there is no stack here to bring a tunnel to. Nothing was applied.
   Deploy the stack first: ./deploy.sh, or kubectl apply -k manifests/"

# ---- the two names, checked BEFORE anything is created ---------------------
# This block exists because the alternative is a silent wrong answer.
#
# site.yaml carries the two names that are the operator's own. Get them wrong
# and there is no error. There is a console
# certificate request for a domain they do not own, which is loud, and a
# WireGuard config that tells their phone to dial SOMEBODY ELSE'S server, which
# is not: WireGuard answers nothing at all to an unknown key, by design, so the
# device shows "no handshake" forever and nothing anywhere names the endpoint as
# the reason.
#
# Checked here, from the file on disk, before a single object is applied. A
# refusal at this point costs nothing; the same refusal after the apply has
# already spent one of five Let's Encrypt attempts for the week (item 54).
# Written by configure.sh and not tracked, so a `git pull` cannot replace an
# operator's names with the ones this was developed on. Missing means nobody has
# been asked yet, and asking is the first thing to do rather than the last.
if [ ! -s "$HERE/site.yaml" ]; then
  say "this tunnel has no names yet"
  "$HERE/configure.sh" || die "no names, so there is nothing to create.
   ./tunnel/configure.sh --console-domain box.you.com --endpoint-host gw.you.com"
fi
CONSOLE_DOMAIN="$(awk -F'"' '/^  console_domain:/ {print $2; exit}' "$HERE/site.yaml")"
ENDPOINT_HOST="$(awk -F'"' '/^  endpoint_host:/ {print $2; exit}' "$HERE/site.yaml")"
[ -n "$CONSOLE_DOMAIN" ] && [ -n "$ENDPOINT_HOST" ] \
  || die "tunnel/site.yaml has no console_domain or endpoint_host.
   Rewrite it: ./tunnel/configure.sh --force"
TUNNEL_IP="10.9.0.1"

say "the two names this tunnel answers to"
printf '   %-16s %s\n' "console_domain" "$CONSOLE_DOMAIN"
printf '   %-16s %s\n' "endpoint_host" "$ENDPOINT_HOST"
echo "   (tunnel/site.yaml, written by configure.sh: the only two values in"
echo "    this directory that belong to YOU rather than to the repository)"

# python3, not `getent`: macOS ships no getent at all, and this script runs on
# the operator's own machine. Every other script here already needs python3.
resolves_to() {
  python3 - "$1" <<'PY' 2>/dev/null || true
import socket, sys
try:
    print(" ".join(sorted({i[4][0] for i in socket.getaddrinfo(sys.argv[1], None, socket.AF_INET)})))
except Exception:
    pass
PY
}

# The console name must point at the tunnel address. Provider-independent, and
# the same on every deployment there will ever be, so a mismatch is never a
# local variation: it is a record that was not created.
got="$(resolves_to "$CONSOLE_DOMAIN")"
case " $got " in
  *" $TUNNEL_IP "*) echo "   $CONSOLE_DOMAIN -> $TUNNEL_IP, correct" ;;
  *) die "$CONSOLE_DOMAIN resolves to '${got:-nothing}', and it has to be $TUNNEL_IP.

   That is the address INSIDE the tunnel, and it is deliberately a private one:
   the console is reachable only to a device that has completed a handshake.
   Publishing it is safe and every major resolver returns it.

   Create an A record:   $CONSOLE_DOMAIN  ->  $TUNNEL_IP
   (Cloudflare: proxying OFF, or the name resolves to Cloudflare instead.)

   If the name itself is wrong: ./tunnel/configure.sh --force
   WebAuthn binds every passkey to that exact name, so changing it later
   invalidates the ones already enrolled." ;;
esac

# The endpoint is what a device dials from OUTSIDE, so pointing it at a machine
# that is not yours is the failure worth spending a check on.
API_HOST="$(kubectl config view --minify -o jsonpath='{.clusters[0].cluster.server}' 2>/dev/null \
            | sed -E 's#^https?://##; s#:[0-9]+$##')"
NODE_IPS="$(kubectl get nodes -o jsonpath='{range .items[*]}{.status.addresses[?(@.type=="ExternalIP")].address}{"\n"}{end}' 2>/dev/null | grep -c . >/dev/null && \
            kubectl get nodes -o jsonpath='{range .items[*]}{.status.addresses[?(@.type=="ExternalIP")].address}{" "}{end}' 2>/dev/null || true)"
# TUNNEL_NODE_ADDRS is the escape hatch for a cluster whose nodes carry no
# ExternalIP and whose gateway is deliberately a node the kubeconfig does not
# name. Stating the addresses is a different act from switching the check off.
KNOWN="$API_HOST $NODE_IPS ${TUNNEL_NODE_ADDRS:-}"
got="$(resolves_to "$ENDPOINT_HOST")"
ok=0
for a in $got; do case " $KNOWN " in *" $a "*) ok=1 ;; esac; done
if [ "$ok" = 1 ]; then
  echo "   $ENDPOINT_HOST -> $got, an address this cluster answers on"
else
  die "$ENDPOINT_HOST resolves to '${got:-nothing}', which is not an address this
   cluster answers on. Known: ${KNOWN// / }

   Every config this console issues would carry
       Endpoint = $ENDPOINT_HOST:31820
   so every device would dial that host and get silence, because WireGuard
   replies to nothing it has no key for. There would be no error to read.

   Create an A record:   $ENDPOINT_HOST  ->  a public address of one of your nodes
   or ./tunnel/configure.sh --force to give a name you do control.

   If the address IS yours and this cluster simply cannot see it (no ExternalIP
   on the nodes, and a gateway the kubeconfig does not name), say so:
       TUNNEL_NODE_ADDRS='1.2.3.4 5.6.7.8' ./tunnel/up.sh"
fi

say "namespace"
kubectl apply -f "$HERE/namespace.yaml"

# ---- the proxy's own credentials -------------------------------------------
# install.sh generates these into agent-stack with every other per-cluster
# secret, and this repo never sees them. The tunnel needs the certificate, its
# key and the bearer; the console needs the CA and the bearer, and already has
# them where it is.
#
# The honest residual of the split: this one Secret exists in two namespaces.
# One secret, and the tunnel's own, rather than the plane admin keys the
# earlier shape had to duplicate.
say "the proxy's credentials"
kubectl -n "$SRC_NS" get secret stack-tunnel-proxy -o json 2>/dev/null \
  | python3 -c "
import json,sys
d=json.load(sys.stdin)
d['metadata']={'name':d['metadata']['name'],'namespace':'$TUN_NS'}
json.dump(d,sys.stdout)" \
  | kubectl apply -f - >/dev/null \
  || die "no stack-tunnel-proxy in $SRC_NS. install.sh generates it; re-run it, or
   check that openssl was available on the machine that ran it."
echo "   copied into $TUN_NS"

# The DNS-01 credential, from a file so it never reaches a command line or the
# shell history. Optional: without it Caddy falls back to its internal CA,
# which works only on a device told to trust it. Fine for iterating, useless
# for a demonstration, and the difference is silent, so it is reported.
CF_TOKEN_FILE="${CF_TOKEN_FILE:-$HOME/.config/stack-k8s/cloudflare-token}"
if [ -s "$CF_TOKEN_FILE" ]; then
  kubectl -n "$TUN_NS" create secret generic stack-tunnel-dns \
    --from-file=cloudflare_api_token="$CF_TOKEN_FILE" \
    --dry-run=client -o yaml | kubectl apply -f - >/dev/null
  echo "   stack-tunnel-dns (real certificate)"
  CERT_KIND="a real Let's Encrypt certificate"
else
  CERT_KIND="Caddy's INTERNAL CA, which no browser trusts until told to"
  echo "   no $CF_TOKEN_FILE: Caddy will use its INTERNAL CA, so the passkey"
  echo "   ceremony will fail on any device that has not been told to trust it"
fi

# Its own objects and nothing of the stack's, and the console by a patch: an apply of manifests/ from here
# would put every declared value back over the ones a launcher set after its own (GOTCHAS 173).
say "applying the tunnel's own objects"
APPLIED="$(kubectl apply -k "$HERE" 2>&1)" \
  || die "the tunnel's objects were not all applied:
$APPLIED"
printf '%s\n' "$APPLIED" | grep -vE 'unchanged$' || true

say "telling the console where the daemon is"
kubectl -n "$SRC_NS" patch deployment genaryx-console --type strategic --patch-file "$HERE/console-patch.yaml" \
  || die "the console was not patched, so it cannot reach the daemon"

say "waiting for the tunnel"
kubectl -n "$TUN_NS" rollout status deploy/genaryx-tunnel --timeout=300s || {
  kubectl -n "$TUN_NS" describe rs -l app=genaryx-tunnel 2>/dev/null | grep -A4 'Events:' | tail -5
  die "the tunnel did not come up. If the message mentions PodSecurity the
   namespace labels did not apply; if it mentions a volume, check the
   stack-tunnel-proxy Secret has tls.crt, tls.key and token."
}
say "waiting for the console"
kubectl -n "$SRC_NS" rollout status deploy/genaryx-console --timeout=300s || \
  die "the console did not come back up after the patch"

# A rollout proves pods started. It proves nothing about whether the console
# can reach the daemon, which is the entire point of this change, so ask.
say "can the console actually reach the daemon?"
POD="$(kubectl -n "$SRC_NS" get pod -l app=genaryx-console -o jsonpath='{.items[0].metadata.name}')"
if kubectl -n "$SRC_NS" exec "$POD" -c console -- python3 -c "
import socket, ssl, sys
ctx = ssl.create_default_context(cafile='/etc/wg-uapi/ca.crt')
with socket.create_connection(('wg-uapi.agent-tunnel', 9090), timeout=8) as raw:
    with ctx.wrap_socket(raw, server_hostname='wg-uapi.agent-tunnel') as s:
        pass
" 2>/dev/null; then
  echo "   TLS to wg-uapi.agent-tunnel:9090 completes and the pinned CA verifies"
else
  # Say what is actually wrong before blaming the network. The first version of
  # this message sent the reader to the NetworkPolicies while the real cause was
  # a tunnel container that had already exited, and the policies were fine.
  RESTARTS="$(kubectl -n "$TUN_NS" get pod -l app=genaryx-tunnel \
    -o jsonpath='{.items[0].status.containerStatuses[?(@.name=="wg")].restartCount}' 2>/dev/null || true)"
  if [ "${RESTARTS:-0}" != "0" ]; then
    printf '\n   the tunnel container has restarted %s time(s). Its own last words:\n\n' "$RESTARTS"
    kubectl -n "$TUN_NS" logs deploy/genaryx-tunnel -c wg --previous --tail=15 2>/dev/null | sed 's/^/     /'
    die "the daemon is not staying up, so no client could reach it. Fix that first."
  fi
  die "the console cannot complete TLS to the daemon, and the daemon is up, so
   this is the path between them. Check, in this order: the
   console-egress-tunnel and tunnel-ingress NetworkPolicies, then that the
   Service is still called wg-uapi in $TUN_NS (install.sh puts that exact name
   in the certificate's SAN, so a rename fails as a TLS error)."
fi

# ---- the first device -------------------------------------------------------
# This block replaces an instruction that could not be followed. It used to read
# "issue yourself a device from the console, dial <endpoint>, then open
# https://<console>", and an operator at that moment has no tunnel, so the
# console is unreachable, so there is nothing to issue the device FROM. The
# console is behind the tunnel and the tunnel needs a config the console issues.
#
# Somebody has to hand out the first one from outside the browser, and the only
# channel that exists before a tunnel does is the one used to install this. So
# the script that creates the tunnel also issues the device that reaches it.
#
# Skipped with FIRST_DEVICE=0 on a re-run: a second `up.sh` should not mint a
# peer nobody asked for. Existing devices are never touched either way; issuing
# is additive, and the peers already on the interface keep working.
CONSOLE_DOMAIN="$(kubectl -n "$TUN_NS" get configmap stack-tunnel -o jsonpath='{.data.console_domain}')"
CONF_OUT="${CONF_OUT:-$PWD/${CONSOLE_DOMAIN}.conf}"

if [ "${FIRST_DEVICE:-1}" = "1" ]; then
  say "your first device"
  # stdout is the config and stderr is the QR plus the notes, so the redirect
  # saves the file. The QR is the device's private key: it reaches a terminal,
  # never a journal, a CI log or a remote command's record (SHOW_QR=1 shows it anyway).
  SHOW=0
  if [ -t 2 ] || [ "${SHOW_QR:-0}" = 1 ]; then SHOW=1; fi
  # Whether the QR gets colour is decided HERE, because only here can it be
  # known. `kubectl exec` without a TTY hands the pod a pipe, so the process
  # printing the QR sees "not a terminal" no matter what the operator is
  # looking at, and a QR without colour on a dark background is inverted and
  # may not scan (GOTCHAS 55). This shell's own stderr is the honest signal.
  QR_COLOR=--no-color
  [ -t 2 ] && QR_COLOR=--color

  # umask in a subshell, not chmod afterwards. This file carries the device's
  # private key from the moment the first byte lands, and a chmod after the
  # redirect leaves it world-readable for however long the write takes.
  ISSUE_LOG="$(mktemp "${TMPDIR:-/tmp}/issue-device.XXXXXX")" || die "could not make a temporary file"
  # The QR in it is the device's private key, so it goes on every way out.
  trap 'rm -f "$ISSUE_LOG"' EXIT
  if ( umask 077
       kubectl -n "$SRC_NS" exec "$POD" -c console -- \
         genaryx-web issue-device "$QR_COLOR" > "$CONF_OUT.tmp" 2>"$ISSUE_LOG" ); then
    mv "$CONF_OUT.tmp" "$CONF_OUT"
    if [ "$SHOW" = 1 ]; then
      cat "$ISSUE_LOG" >&2
      echo "   saved to $CONF_OUT (mode 0600)"
    else
      echo "   saved to $CONF_OUT (mode 0600). It holds the device's private key, and this is not a terminal,"
      echo "   so neither it nor its QR code is printed. On a terminal: cat $CONF_OUT"
      echo "   and for a QR code, with qrencode installed: qrencode -t ansiutf8 -r $CONF_OUT"
    fi
    rm -f "$ISSUE_LOG"
  else
    rm -f "$CONF_OUT.tmp"
    if [ "$SHOW" = 1 ]; then
      sed 's/^/   /' "$ISSUE_LOG" >&2
    else
      # The reason, without the lines a key or its QR code would be on.
      { grep -vE '█|▀|▄|PrivateKey' "$ISSUE_LOG" || true; } | sed 's/^/   /' >&2
    fi
    rm -f "$ISSUE_LOG"
    die "could not issue the first device. The tunnel is up and the console can
   reach it, so this is the issuance itself: check the console's log."
  fi
fi

cat <<EOF

$(printf '\033[1m')Up.$(printf '\033[0m') The tunnel is in $TUN_NS; the console stayed in $SRC_NS
under enforced PodSecurity restricted.

$(printf '\033[1m')What you have$(printf '\033[0m')

  config      $CONF_OUT
  dial        $ENDPOINT_HOST:31820      (UDP, from anywhere)
  console     https://$CONSOLE_DOMAIN/  (only through the tunnel)
  served with $CERT_KIND

$(printf '\033[1m')What to do$(printf '\033[0m')

  1. Import that file into WireGuard, or, if this ran on a terminal, scan the QR above with a phone.
  2. Connect. It routes ONLY $CONSOLE_DOMAIN, not your other traffic, so
     nothing else on this machine changes.
  3. Open https://$CONSOLE_DOMAIN/ and sign in with the operator account.
     No account yet? genaryx-web set-password inside the console pod, then
     restart it: the console reads whether one exists once, at startup
     (GOTCHAS 50).
  4. Enrol a passkey THERE and not earlier. WebAuthn binds it to
     $CONSOLE_DOMAIN exactly, so one enrolled at any other address, including
     an ssh -L to localhost, is useless here (GOTCHAS 38). A passkey is now
     REQUIRED, not optional: kill, budget, approval and device commands all
     refuse on a session cookie alone until one is enrolled. That is exactly
     why this script issued your first device itself, back in "your first
     device" above, rather than sending you to the console for it: the
     browser has no passkey yet and cannot get one until a device exists to
     reach the console with in the first place.

$(printf '\033[1m')If step 2 never handshakes$(printf '\033[0m')

  WireGuard answers NOTHING to a key it does not know, so a wrong endpoint
  and a blocked port look identical: silence. In order:

    the config says $ENDPOINT_HOST:31820, and that name has to be yours
    UDP 31820 has to be open inbound to the node (a cloud firewall counts)
    kubectl -n $TUN_NS logs deploy/genaryx-tunnel -c wg

$(printf '\033[1m')Afterwards$(printf '\033[0m')

  More devices, and revoking them, are in the console under Remote. A
  passkey is required for that ceremony, the same as for a kill, a budget
  change or an approval decision, and each issue lands in the audit as
  console.issue_wg_peer with the credential that confirmed it. Your first
  device did not go through that gate: it came from this script, outside
  the browser, for the reason step 4 above explains.

  Re-running this script is safe. FIRST_DEVICE=0 skips the issuance so it
  does not mint a peer nobody asked for.

  Going back: ./tunnel/down.sh
  That deletes the volume holding the issued peers, so every device ever
  issued here stops working. tunnel/README.md says why that is deliberate.
EOF
