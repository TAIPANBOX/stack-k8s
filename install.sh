#!/usr/bin/env bash
# Bring up the cluster this repo's manifests target, from bare Hetzner servers
# to a platform ready for `./build.sh` and `kubectl apply -k manifests/`.
#
#   ./install.sh --servers 1.2.3.4,1.2.3.5,1.2.3.6 --agents 1.2.3.7,1.2.3.8
#
# Every decision below was paid for once already: each one is either a fix for
# something in GOTCHAS.md or the reason a gotcha never happens here. The point
# of this file existing is that a new operator runs a script instead of
# reconstructing those decisions from a chat log.
#
# What it does NOT do: create servers (they are yours, and hourly billed), open
# a public entry point (see manifests/50-loadbalancer.yaml, deliberately not in
# the kustomization), or install the stack's own images (that is ./build.sh).
#
# Requirements on the operator's machine: bash, ssh, curl. kubectl is optional
# (the script drives `k3s kubectl` over ssh) but useful afterwards.
#
# Requirements on the nodes: a fresh Ubuntu 24.04+ Hetzner CLOUD server (the
# metadata service at 169.254.169.254 is read for the private address and the
# server id, so this script is Hetzner-specific by design), root ssh, and every
# node attached to ONE Hetzner private network. A private network is free and
# not optional here: see GOTCHAS.md item 5.
set -euo pipefail

# ---- knobs -----------------------------------------------------------------
SERVERS=""                                  # comma-separated public IPs, etcd members
AGENTS=""                                   # comma-separated public IPs, workers
SSH_KEY="${SSH_KEY:-}"                      # ssh identity, if not the default
K3S_VERSION="${K3S_VERSION:-v1.36.2+k3s1}"  # pinned: an unpinned install is not reproducible
CALICO_VERSION="${CALICO_VERSION:-v3.29.1}"
LONGHORN_VERSION="${LONGHORN_VERSION:-v1.7.2}"
CCM_VERSION="${CCM_VERSION:-v1.21.0}"
POD_CIDR="${POD_CIDR:-10.42.0.0/16}"        # k3s's own default, kept so nothing has to be told twice
HCLOUD_TOKEN="${HCLOUD_TOKEN:-}"            # read-write project token, for the LB controller
KUBECONFIG_OUT="${KUBECONFIG_OUT:-./kubeconfig.yaml}"

usage() {
  sed -n '2,20p' "$0" | sed -E 's/^# ?//'
  exit "${1:-0}"
}

while [ $# -gt 0 ]; do
  case "$1" in
    --servers) SERVERS="$2"; shift 2 ;;
    --agents)  AGENTS="$2";  shift 2 ;;
    --ssh-key) SSH_KEY="$2"; shift 2 ;;
    --token)   HCLOUD_TOKEN="$2"; shift 2 ;;
    -h|--help) usage 0 ;;
    *) echo "unknown flag: $1" >&2; usage 1 ;;
  esac
done
[ -n "$SERVERS" ] || { echo "--servers is required" >&2; usage 1; }

IFS=',' read -r -a SERVER_LIST <<< "$SERVERS"
AGENT_LIST=()
[ -n "$AGENTS" ] && IFS=',' read -r -a AGENT_LIST <<< "$AGENTS"
ALL_NODES=("${SERVER_LIST[@]}" ${AGENT_LIST[@]+"${AGENT_LIST[@]}"})
FIRST="${SERVER_LIST[0]}"

case "${#SERVER_LIST[@]}" in
  1) echo "note: one server means one etcd member. Fine for a demo, not HA." ;;
  3|5) ;;
  *) echo "warning: ${#SERVER_LIST[@]} servers. etcd wants an ODD number (1, 3 or 5) or it cannot hold quorum." ;;
esac

. "$(dirname "${BASH_SOURCE[0]:-$0}")/lib/secret-doc.sh"
. "$(dirname "${BASH_SOURCE[0]:-$0}")/lib/browser-seccomp.sh"
. "$(dirname "${BASH_SOURCE[0]:-$0}")/lib/verified-fetch.sh"
. "$(dirname "${BASH_SOURCE[0]:-$0}")/lib/host-runtime.sh"
# CLAUDE.md invariant 61. SSH_KNOWN_HOSTS=<file> pins the operator's own host
# keys: every connection is then strict, and a node whose key is not in that file
# is refused. Without it the first connection to each node is accepted (accept-new,
# as before), and the keys accepted are printed with the way to pin them below.
if [ -n "${SSH_KNOWN_HOSTS:-}" ]; then
  [ -s "$SSH_KNOWN_HOSTS" ] || { echo "SSH_KNOWN_HOSTS=$SSH_KNOWN_HOSTS is not a readable, non-empty file of host keys" >&2; exit 1; }
  SSH_OPTS=(-o StrictHostKeyChecking=yes -o "UserKnownHostsFile=$SSH_KNOWN_HOSTS" -o ConnectTimeout=20 -o BatchMode=yes)
else
  SSH_OPTS=(-o StrictHostKeyChecking=accept-new -o ConnectTimeout=20 -o BatchMode=yes)
  ACCEPT_FIRST_USE=1
fi
[ -n "$SSH_KEY" ] && SSH_OPTS+=(-i "$SSH_KEY")
sh_() { ssh "${SSH_OPTS[@]}" "root@$1" "${@:2}"; }
k_()  { sh_ "$FIRST" "/usr/local/bin/k3s kubectl $*"; }
say() { printf '\n\033[1m== %s\033[0m\n' "$*"; }
die() { EXPLAINED=1; printf '\n!! %s\n' "$*" >&2; exit 1; }
EXPLAINED=0

# First use: say which keys were accepted, so the operator can pin them. A node
# that does not answer yet is said so, not fatal here: the steps below own that.
if [ "${ACCEPT_FIRST_USE:-0}" = 1 ]; then
  say "host keys: accepted on first use (set SSH_KNOWN_HOSTS to pin them)"
  for n in "${ALL_NODES[@]}"; do
    if sh_ "$n" true >/dev/null 2>&1; then
      echo "   $n accepted:"
      ssh-keygen -F "$n" -l 2>/dev/null | grep -v '^#' | sed 's/^/     /'
    else
      echo "   $n did not answer ssh yet; its key is printed when it does"
    fi
  done
  echo "   To pin these keys: ssh-keyscan -t ed25519,ecdsa,rsa <node> > pinned_hosts (one line per node,"
  echo "   and run this script with SSH_KNOWN_HOSTS=pinned_hosts). From then on a changed key is refused."
fi

# A cluster install that ends mid-sentence looks like one that finished. Under
# `set -e` that is the default behaviour, so name the line and the code every
# time. 141 is SIGPIPE, the failure mode `set -e` hides best.
trap 'rc=$?; vf_cleanup; { [ $rc -eq 0 ] || [ "${EXPLAINED:-0}" = 1 ]; } && exit $rc
      printf "\n!! install.sh stopped at line %s (exit %s)\n" "$LINENO" "$rc" >&2
      [ $rc -eq 141 ] && printf "   exit 141 is SIGPIPE: a pipeline ended early. This is a bug in the script, please report it.\n" >&2
      printf "   Re-running is safe: every step here is idempotent.\n" >&2
      exit $rc' EXIT

# CLAUDE.md invariant 87: every file somebody else publishes is downloaded once, here, on the
# operator's machine, and checked against a sha256 pinned in lib/verified-fetch.sh before
# anything uses it, and before any node is touched. A mismatch, or a version with no pinned
# hash, stops the run with the file, the expected hash and the received one.
vf_init || die "could not make the scratch directory for the verified downloads"
K3S_INSTALL_FILE="$(vf_file K3S_INSTALL_SHA256 "the k3s install script" "$K3S_VERSION" "https://raw.githubusercontent.com/k3s-io/k3s/${K3S_VERSION//+/%2B}/install.sh")" \
  || die "a download was refused (the lines above say which and why); nothing was installed"
vf_file CALICO_SHA256 "Calico's tigera-operator.yaml" "$CALICO_VERSION" "https://raw.githubusercontent.com/projectcalico/calico/$CALICO_VERSION/manifests/tigera-operator.yaml" >/dev/null \
  || die "a download was refused (the lines above say which and why); nothing was installed"
vf_file LONGHORN_SHA256 "Longhorn's longhorn.yaml" "$LONGHORN_VERSION" "https://raw.githubusercontent.com/longhorn/longhorn/$LONGHORN_VERSION/deploy/longhorn.yaml" >/dev/null \
  || die "a download was refused (the lines above say which and why); nothing was installed"
if [ -n "$HCLOUD_TOKEN" ]; then
  vf_file HCLOUD_CCM_SHA256 "hcloud-cloud-controller-manager's ccm-networks.yaml" "$CCM_VERSION" "https://github.com/hetznercloud/hcloud-cloud-controller-manager/releases/download/$CCM_VERSION/ccm-networks.yaml" >/dev/null \
    || die "a download was refused (the lines above say which and why); nothing was installed"
fi

# Hetzner's metadata service is the single source of truth for both facts this
# install needs per node, so neither is typed by hand and neither can drift:
#   - the PRIVATE address, for --node-ip (GOTCHAS item 5)
#   - the SERVER ID, for the kubelet's provider-id (GOTCHAS item 10)
priv_ip_of() {
  sh_ "$1" "curl -sf --max-time 5 http://169.254.169.254/hetzner/v1/metadata/private-networks" \
    | awk '/^- ip:/ {print $3; exit}'
}
server_id_of() {
  sh_ "$1" "curl -sf --max-time 5 http://169.254.169.254/hetzner/v1/metadata/instance-id"
}

# ---- 0. preflight ----------------------------------------------------------
# Everything that can be wrong about the inputs is checked BEFORE anything is
# installed, because a half-installed cluster is harder to reason about than
# one that refused to start.
say "preflight on ${#ALL_NODES[@]} node(s)"

# Two facts per node, kept in parallel INDEXED arrays rather than one
# associative array. `declare -A` needs bash 4, and macOS still ships bash
# 3.2.57 as /bin/bash, so an operator driving this from a stock Mac gets
# "declare: -A: invalid option" on the first line of the preflight, with
# servers already created and already billing (GOTCHAS.md item 41).
NODE_PRIV=(); NODE_SID=()
node_index() {
  local i=0 x
  for x in "${ALL_NODES[@]}"; do
    [ "$x" = "$1" ] && { printf '%s' "$i"; return 0; }
    i=$((i + 1))
  done
  return 1
}
priv_of() { printf '%s' "${NODE_PRIV[$(node_index "$1")]}"; }
sid_of() { printf '%s' "${NODE_SID[$(node_index "$1")]}"; }
for n in "${ALL_NODES[@]}"; do
  sh_ "$n" true 2>/dev/null || die "cannot ssh to root@$n"
  p="$(priv_ip_of "$n" || true)"
  [ -n "$p" ] || die "$n has no Hetzner private network attached (or no metadata service): attach every node to one private network first"
  s="$(server_id_of "$n" || true)"
  [ -n "$s" ] || die "$n did not return an instance-id from the metadata service"
  ni="$(node_index "$n")"
  NODE_PRIV[$ni]="$p"; NODE_SID[$ni]="$s"
  printf '   %-16s private %-12s server-id %s\n' "$n" "$p" "$s"
  sh_ "$n" "test ! -x /usr/local/bin/k3s" || echo "     (k3s already present on $n: this script is idempotent, it will re-run the installer)"
done
FIRST_PRIV="$(priv_of "$FIRST")"

if [ -z "$HCLOUD_TOKEN" ]; then
  echo "   no --token given: the cloud-controller-manager will be SKIPPED."
  echo "   Everything else works; a type=LoadBalancer Service will stay <pending>."
fi

# ---- 0b. close the doors before opening any ---------------------------------
# Done FIRST, before k3s exists, because the window between "kubelet is
# listening" and "firewall is up" is a window.
#
# What this closes, measured on the first live cluster: the kubelet API (:10250)
# was reachable from the whole internet on every node, and the Kubernetes API
# (:6443) on every server. Both answer 401 to an anonymous request, so neither
# is an open door - but a kubelet reachable from anywhere is one authorization
# bug away from remote code execution on every node, and neither belongs on the
# public internet. See GOTCHAS.md item 19.
#
# A Hetzner cloud firewall costs nothing, is enforced OUTSIDE the host (so a
# compromised node cannot switch it off), and is attached to the servers rather
# than baked into them.
if [ -n "$HCLOUD_TOKEN" ]; then
  say "cloud firewall: ssh and the API from your address only"
  OPERATOR_IP="${OPERATOR_IP:-$(sh_ "$FIRST" 'echo $SSH_CLIENT' | awk '{print $1}')}"
  if [ -z "$OPERATOR_IP" ]; then
    echo "   could not detect your public address; set OPERATOR_IP=x.x.x.x and re-run"
  else
    echo "   your address, as the node sees it: $OPERATOR_IP"
    # The program and the token are one stdin (CLAUDE.md invariant 111): the first line is the token, which `read`
    # takes a byte at a time, and python3 reads the rest as its program. Nothing is written on the node.
    fw_program() { cat <<'PY'
import json, os, sys, urllib.request
T = os.environ["HCLOUD_TOKEN"]; MY = sys.argv[1] + "/32"
def api(path, payload=None, method="GET"):
    data = json.dumps(payload).encode() if payload is not None else None
    r = urllib.request.Request("https://api.hetzner.cloud/v1/"+path, data=data, method=method,
        headers={"Authorization": "Bearer "+T, "Content-Type": "application/json"})
    body = urllib.request.urlopen(r, timeout=30).read()
    return json.loads(body) if body else {}
rules = [
    {"direction": "in", "protocol": "tcp", "port": "22",   "source_ips": [MY], "description": "ssh, operator only"},
    {"direction": "in", "protocol": "tcp", "port": "6443", "source_ips": [MY], "description": "kube api, operator only"},
    {"direction": "in", "protocol": "icmp",                "source_ips": [MY], "description": "ping, operator only"},
]
name = "agent-stack-operator-only"
found = [f for f in api("firewalls")["firewalls"] if f["name"] == name]
if found:
    fw = found[0]; api(f"firewalls/{fw['id']}/actions/set_rules", {"rules": rules}, "POST")
else:
    fw = api("firewalls", {"name": name, "rules": rules}, "POST")["firewall"]
# THIS cluster's nodes, matched by public address, and not one server more.
# This used to take every server the token could see and apply the firewall to
# all of them. A Hetzner token is project-wide, so a project holding anything
# else got that machine locked to one operator's address by a script it was
# never named in. The nodes are an argument to this installer; there is no
# reason to ask the API which servers exist.
wanted = set(sys.argv[2:])
servers = [s for s in api("servers?per_page=50")["servers"]
           if (s["public_net"]["ipv4"] or {}).get("ip") in wanted]
missing = wanted - {(s["public_net"]["ipv4"] or {}).get("ip") for s in servers}
if missing:
    sys.exit(f"   these --servers/--agents are not in this Hetzner project: {sorted(missing)}\n"
             f"   (a firewall applied to the wrong project is worse than none)")

# Already applied is not an error. `apply_to_resources` answers 422 for a
# resource the firewall already covers, so a plain re-run of an installer that
# advertises itself as idempotent died on its own previous success.
already = {a.get("server", {}).get("id") for a in fw.get("applied_to", [])
           if a.get("type") == "server"}
todo = [s["id"] for s in servers if s["id"] not in already]
if todo:
    api(f"firewalls/{fw['id']}/actions/apply_to_resources",
        {"apply_to": [{"type": "server", "server": {"id": i}} for i in todo]}, "POST")
    print(f"   firewall {fw['id']} applied to {len(todo)} node(s)")
else:
    print(f"   firewall {fw['id']} already covers all {len(servers)} node(s)")
print(f"   everything inbound dropped except 22, 6443 and icmp from {MY}")
PY
    }
    { printf '%s\n' "$HCLOUD_TOKEN"; fw_program; } | sh_ "$FIRST" "IFS= read -r HCLOUD_TOKEN; export HCLOUD_TOKEN; exec python3 - '$OPERATOR_IP' ${ALL_NODES[*]}"
    echo "   NOTE: if your address changes, re-run this script or widen the rule, or you will be locked out."
  fi
else
  echo "   no --token: SKIPPING the cloud firewall. The kubelet API will be reachable"
  echo "   from the internet on every node. Fix that before this cluster holds anything."
fi

# sshd: key-only, and no root password path at all. Free, and it removes the
# one service that is deliberately public from every password-guessing list.
say "sshd: keys only"
for n in "${ALL_NODES[@]}"; do
  sh_ "$n" 'F=/etc/ssh/sshd_config.d/99-stack-hardening.conf
    printf "PasswordAuthentication no\nKbdInteractiveAuthentication no\nPermitRootLogin prohibit-password\nX11Forwarding no\nMaxAuthTries 3\n" > $F
    chmod 644 $F
    sshd -t && (systemctl reload ssh 2>/dev/null || systemctl reload sshd 2>/dev/null)' \
    && echo "   $n hardened" || echo "   $n: sshd config rejected, left as it was"
done

# ---- 1. node prep ----------------------------------------------------------
# Longhorn is not self-contained: its engine attaches volumes over iSCSI, and
# an RWX volume is served to other nodes over NFS. Both live on the HOST, not
# in a container, so a node without them produces volumes that never attach
# and RWX claims that never bind - with an error that talks about the CSI
# driver rather than about the missing package.
say "node prep: iscsi + nfs client on every node"
for n in "${ALL_NODES[@]}"; do
  sh_ "$n" 'set -e
    export DEBIAN_FRONTEND=noninteractive
    apt-get update -qq
    apt-get install -y -qq open-iscsi nfs-common cryptsetup >/dev/null
    systemctl enable --now iscsid >/dev/null 2>&1 || true
    modprobe iscsi_tcp || true
    # dm_crypt is only needed if you later turn on Longhorn volume encryption,
    # but loading it now costs nothing and saves a puzzling failure later.
    modprobe dm_crypt || true

    # multipathd arrives WITH open-iscsi and breaks Longhorn on contact.
    # Longhorn presents every volume over iSCSI as IET/VIRTUAL-DISK, multipathd
    # claims each one as an mpath map, and mke2fs then refuses to format it:
    #
    #   /dev/longhorn/pvc-... is apparently in use by the system;
    #   will not make a filesystem here!
    #
    # Every PVC stays Pending and every pod waits on it. Nothing in the pod
    # event mentions multipath, and the package was never asked for: it came in
    # as a dependency of the line above.
    #
    # Blacklisted by VENDOR, not by devnode. The blacklist most often quoted for
    # this is a devnode match on ^sd[a-z0-9]+, which switches multipath off for
    # every SCSI disk on the host. This excludes only the Longhorn devices and
    # leaves a real multipath configuration, if there is one, working.
    if systemctl is-enabled multipathd >/dev/null 2>&1 || [ -e /etc/multipath.conf ]; then
      if ! grep -q "VIRTUAL-DISK" /etc/multipath.conf 2>/dev/null; then
        cat >> /etc/multipath.conf <<MP

# Longhorn volumes: see stack-k8s install.sh and GOTCHAS.md item 60.
blacklist {
    device {
        vendor "IET"
        product "VIRTUAL-DISK"
    }
}
MP
        systemctl restart multipathd 2>/dev/null || true
        # Drop maps already claimed, or volumes created before this stay
        # unformattable until the node reboots.
        sleep 2; multipath -F 2>/dev/null || true
      fi
    fi' &
done
wait
echo "   done"

# ---- 1b. the kernel 7.0 host settings --------------------------------------
# Ubuntu 26.04's kernel 7.0 images broke two things on a k3s node (CLAUDE.md
# invariant 98, GOTCHAS 169 and 170, the AWS run of 2026-11-27): AppArmor stacks
# `//&unconfined` onto the container profile, so a container's processes cannot
# signal each other under containerd's default profile, and the NFS client asks
# Longhorn v1.7.2's ganesha for directory delegations it answers with OP_ILLEGAL,
# so listing the RWX volume fails with EREMOTEIO. lib/host-runtime.sh loads
# containerd's own profile with the upstream fix (containerd#14487) before k3s
# starts, and turns the nfsv4 client's directory delegations off. Each node says
# what its kernel did with containerd's profile as shipped, and the install stops
# if a container process would still be denied.
say "host settings for the current kernel on every node"
for n in "${ALL_NODES[@]}"; do
  host_runtime_script | sh_ "$n" "sh -s" || die "the kernel 7.0 host settings failed on $n: read the line it printed above"
done

# ---- graceful node shutdown ------------------------------------------------
# A node that is rebooted or stopped (a VM stop, a maintenance reboot, a spot
# reclaim) shuts down with its pods still running: k3s's unit stops with
# KillMode=process, so the containers outlive the kubelet, and systemd brings the
# network down while a pod is still writing to the shared RWX (NFS) volume. On GCP
# on 2026-10-14 a reboot of server-3 hung for 7 minutes in systemd-shutdown,
# "Waiting for process (tokenfuse)", and took 8m19s instead of about one (CLAUDE.md
# invariant 46, GOTCHAS 130).
#
# Two settings make the kubelet stop the pods before the network goes. First the
# kubelet's own period, in a KubeletConfiguration drop-in in the directory k3s always
# passes to the kubelet as --config-dir (k3s source, pkg/daemons/agent,
# kubeletArgsAndConfig): 60 s in all, 45 s for our pods and the last 15 s for the
# critical pods (Calico, coredns). Second systemd-logind's InhibitDelayMaxSec, which
# is 5 s by default and caps how long systemd waits for the kubelet's inhibitor lock:
# raised to 180 s, and logind restarted so it reads the drop-in now. The cost: a node
# that is shut down waits up to 60 s longer, when its pods do not stop sooner.
GRACEFUL_DIR=/var/lib/rancher/k3s/agent/etc/kubelet.conf.d
graceful_shutdown_conf() {
  printf '%s\n' \
    'apiVersion: kubelet.config.k8s.io/v1beta1' \
    'kind: KubeletConfiguration' \
    'shutdownGracePeriod: 60s' \
    'shutdownGracePeriodCriticalPods: 15s'
}
logind_conf() {
  printf '%s\n' \
    '[Login]' \
    'InhibitDelayMaxSec=180'
}
put_graceful_shutdown() { # node
  graceful_shutdown_conf | sh_ "$1" "sh -c 'mkdir -p $GRACEFUL_DIR && cat > $GRACEFUL_DIR/99-stack-graceful-shutdown.conf'" \
    || die "could not write the kubelet's graceful-shutdown config on $1"
  logind_conf | sh_ "$1" "sh -c 'mkdir -p /etc/systemd/logind.conf.d && cat > /etc/systemd/logind.conf.d/99-stack-graceful-shutdown.conf && systemctl restart systemd-logind'" \
    || die "could not write systemd-logind's inhibit delay on $1"
}

# ---- 2. the first server ---------------------------------------------------
# The flag list is the interesting part of this file. Line by line:
#
#   --cluster-init            start an embedded-etcd cluster (not sqlite), so
#                             servers 2 and 3 can join it
#   --node-ip/--advertise-address on the PRIVATE address: without this every
#                             etcd peer, kubelet and overlay packet crosses the
#                             public internet (GOTCHAS 5)
#   --tls-san <public>        so an operator's kubectl still works from outside
#   --flannel-backend=none    k3s's default CNI does not implement
#   --disable-network-policy   NetworkPolicy; Calico replaces both (GOTCHAS 2)
#   --disable=servicelb       klipper would answer type=LoadBalancer itself and
#                             the hcloud controller would never see it
#   --disable=traefik         nothing here is exposed over an Ingress
#   --disable=local-storage   k3s's own local-path provisioner, and with it the
#                             SECOND default StorageClass. Patching that class
#                             to non-default is not durable: k3s rewrites its
#                             bundled manifests on every server restart and the
#                             annotation comes back. Measured here on 2026-07-25:
#                             a restart for --secrets-encryption silently
#                             restored it, and `verify.sh` caught two defaults
#                             again hours later (GOTCHAS 3)
#   --kubelet-arg=provider-id the kubelet registers as hcloud://<server-id>, so
#                             the cloud controller can map a Node to a Hetzner
#                             server. Set at INSTALL time on purpose: providerID
#                             is immutable, so retrofitting it means deleting
#                             the Node object, which on a server also removes
#                             its etcd member and detaches its volumes
#                             (GOTCHAS 10)
#   --secrets-encryption      Secrets are encrypted at rest. Without it every
#                             Secret sits in etcd as PLAINTEXT, so an etcd
#                             snapshot, a disk image or a backup IS the
#                             credential set - verified by reading a database
#                             password straight out of etcd on the first live
#                             cluster (GOTCHAS 18). Retrofitting this needs a
#                             hand-written encryption config, a rolling
#                             restart and a rewrite of every existing Secret;
#                             at install time it is one flag
#   --write-kubeconfig-mode 0600  the default 0644 leaves cluster-admin
#                             credentials world-readable on the node
#
# The cluster token goes in through the installer's ENVIRONMENT, never as
# `--token` on the command line: the installer writes it to
# /etc/systemd/system/k3s.service.env (0600), whereas a flag would put it in
# the unit file and in every `ps` listing for the life of the node.
# The name a node registers under is decided ONCE, here, and never re-decided by
# whatever `hostname` happens to return on some later boot. k3s defaults the node
# name to the host name, and that value is not reliably stable across a stop and
# start: on the 2026-08-27 GCP range a node that had registered under its fully
# qualified name came back from a stop/start under its short one, and the
# original object sat NotReady for the rest of the cluster's life still holding
# 17 pod records that nothing ever cleans up
# (cloud/gcp/evidence/range-2026-08-27/FINDINGS.md, F3). The measurement was on
# GCP; the exposure is the same wherever a host name can be re-derived at boot,
# so all three installers pin it.
#
# The value read here is the one k3s would have picked by itself, so pinning it
# changes nothing about an existing cluster's identity. It only stops that choice
# from being made a second time.
node_name_of() { sh_ "$1" hostname 2>/dev/null || printf '%s' "$1"; }
FIRST_NODE_NAME="$(node_name_of "$FIRST")"
[ -n "$FIRST_NODE_NAME" ] || die "could not read a host name from $FIRST to pin --node-name to"

say "k3s server on $FIRST ($FIRST_PRIV)"
# The token is REUSED when this cluster already has one, and that is what makes
# a second run of this script possible at all. k3s encrypts its bootstrap data
# with the token the cluster was created with, so handing it a fresh random one
# is fatal and says so in a way that names neither the token nor this script:
#
#   failed to reconcile with local datastore:
#   bootstrap data already found and encrypted with different token
#
# Read from the DATASTORE's own copy, not from
# /etc/systemd/system/k3s.service.env: the k3s installer rewrites that env file
# with whatever it was just given, so by the time a failed run is examined it
# holds the wrong token and the right one survives only here.
K3S_TOKEN_VALUE="${K3S_TOKEN_VALUE:-}"
if [ -z "$K3S_TOKEN_VALUE" ]; then
  # Absent and failed are two different answers. The old `2>/dev/null || true`
  # made them one empty string, and the line below then mints a fresh token,
  # which is the exact failure this block exists to prevent: one ssh or sudo
  # hiccup at this moment and run 2 kills the first server (GOTCHAS 102).
  K3S_TOKEN_VALUE="$(sh_ "$FIRST" "sh -c 'test -f /var/lib/rancher/k3s/server/token && cat /var/lib/rancher/k3s/server/token || echo __ABSENT__'")" \
    || die "could not read the cluster token from $FIRST (ssh or sudo failed): not minting a new one"
  [ -n "$K3S_TOKEN_VALUE" ] || die "reading the cluster token from $FIRST returned nothing: not minting a new one"
  [ "$K3S_TOKEN_VALUE" = __ABSENT__ ] && K3S_TOKEN_VALUE=""
  if [ -n "$K3S_TOKEN_VALUE" ]; then
    echo "   reusing the token this cluster was created with"
  else
    K3S_TOKEN_VALUE="$(head -c 18 /dev/urandom | od -An -tx1 | tr -d ' \n')"
  fi
fi
put_graceful_shutdown "$FIRST"
browser_seccomp_put sh_ "$FIRST" || die "could not write the browser's seccomp profile on $FIRST"
{ printf '%s\n' "$K3S_TOKEN_VALUE"; cat "$K3S_INSTALL_FILE"; } | sh_ "$FIRST" "sh -c \"IFS= read -r K3S_TOKEN; export K3S_TOKEN; INSTALL_K3S_VERSION='$K3S_VERSION' sh -s - server \
    --cluster-init \
    --node-name '$FIRST_NODE_NAME' \
    --node-ip '$FIRST_PRIV' --advertise-address '$FIRST_PRIV' \
    --tls-san '$FIRST_PRIV' --tls-san '$FIRST' \
    --flannel-backend=none --disable-network-policy \
    --disable=servicelb --disable=traefik \
    --disable=local-storage \
    --secrets-encryption \
    --kubelet-arg=provider-id=hcloud://$(sid_of "$FIRST") \
    --write-kubeconfig-mode 0600\""

say "waiting for the API server"
for i in $(seq 1 60); do
  if k_ "get --raw /readyz" >/dev/null 2>&1; then echo "   ready"; break; fi
  [ "$i" = 60 ] && die "API server did not become ready"
  sleep 5
done

# ---- 3. the other servers, then the agents ---------------------------------
# Servers join one at a time: each new etcd member has to be learned by the
# existing quorum before the next one arrives, and a parallel join is how a
# three-member cluster ends up with two half-joined members.
for n in "${SERVER_LIST[@]:1}"; do
  say "k3s server joining: $n ($(priv_of "$n"))"
  JOINED_NAME="$(node_name_of "$n")"
  [ -n "$JOINED_NAME" ] || die "could not read a host name from $n to pin --node-name to"
  put_graceful_shutdown "$n"
  browser_seccomp_put sh_ "$n" || die "could not write the browser's seccomp profile on $n"
  { printf '%s\n' "$K3S_TOKEN_VALUE"; cat "$K3S_INSTALL_FILE"; } | sh_ "$n" "sh -c \"IFS= read -r K3S_TOKEN; export K3S_TOKEN; INSTALL_K3S_VERSION='$K3S_VERSION' sh -s - server \
      --server 'https://$FIRST_PRIV:6443' \
      --node-name '$JOINED_NAME' \
      --node-ip '$(priv_of "$n")' --advertise-address '$(priv_of "$n")' \
      --tls-san '$(priv_of "$n")' --tls-san '$n' \
      --flannel-backend=none --disable-network-policy \
      --disable=servicelb --disable=traefik \
      --disable=local-storage \
      --secrets-encryption \
      --kubelet-arg=provider-id=hcloud://$(sid_of "$n") \
      --write-kubeconfig-mode 0600\""
  for i in $(seq 1 40); do
    k_ "get node $JOINED_NAME -o name" >/dev/null 2>&1 && break
    sleep 5
  done
done

for n in ${AGENT_LIST[@]+"${AGENT_LIST[@]}"}; do
  say "k3s agent: $n ($(priv_of "$n"))"
  # The name is read BEFORE the pipeline below, never inside its command string:
  # node_name_of runs its own ssh, and a command substitution in the string runs
  # while the token and the k3s script are on the pipeline's stdin, so that ssh
  # ate them and the agent install exited 0 having installed nothing (GOTCHAS 149,
  # measured on GCP 2026-10-19). scripts/stdin-is-read-once.sh holds it.
  AGENT_NAME="$(node_name_of "$n")"
  [ -n "$AGENT_NAME" ] || die "could not read a host name from $n to pin --node-name to"
  put_graceful_shutdown "$n"
  browser_seccomp_put sh_ "$n" || die "could not write the browser's seccomp profile on $n"
  { printf '%s\n' "$K3S_TOKEN_VALUE"; cat "$K3S_INSTALL_FILE"; } | sh_ "$n" "sh -c \"IFS= read -r K3S_TOKEN; export K3S_TOKEN; INSTALL_K3S_VERSION='$K3S_VERSION' K3S_URL='https://$FIRST_PRIV:6443' sh -s - agent \
      --node-name '$AGENT_NAME' \
      --node-ip '$(priv_of "$n")' \
      --kubelet-arg=provider-id=hcloud://$(sid_of "$n")\""
  # Wait for the node by the name it was given, and stop loudly if it never
  # registers: a silent agent that never joined left a two-node cluster that
  # waited on Longhorn until a person noticed (GOTCHAS 149).
  joined=0
  for i in $(seq 1 40); do
    if k_ "get node $AGENT_NAME -o name" >/dev/null 2>&1; then joined=1; break; fi
    sleep 5
  done
  [ "$joined" = 1 ] || die "k3s agent $n ($AGENT_NAME) did not register with the cluster after 200 s. Nothing on the node said why here; read its journal: journalctl -u k3s-agent"
done

say "nodes"
k_ "get nodes -o custom-columns=NAME:.metadata.name,STATUS:.status.conditions[-1].type,PROVIDER:.spec.providerID"

say "graceful node shutdown: each kubelet holds its inhibitor"
for n in "${ALL_NODES[@]}"; do
  if sh_ "$n" "systemd-inhibit --list --no-legend 2>/dev/null | grep -qi kubelet"; then
    echo "   $n: the kubelet stops its pods before the network goes"
  else
    echo "   $n: NO kubelet shutdown inhibitor (is systemd-logind running, and D-Bus?):"
    echo "   a reboot of this node can hang on a pod writing to the shared volume (GOTCHAS 130)"
  fi
done

# ---- 4. Calico -------------------------------------------------------------
# The operator, then the Installation CR. The CR has to name this cluster's pod
# CIDR: the upstream example ships 192.168.0.0/16, and a Calico that hands out
# addresses from a range k3s did not plan for produces pods that are up and
# unreachable.
say "Calico $CALICO_VERSION"
vf_cat CALICO_SHA256 "Calico's tigera-operator.yaml" "$CALICO_VERSION" "https://raw.githubusercontent.com/projectcalico/calico/$CALICO_VERSION/manifests/tigera-operator.yaml" | k_ "create -f -" 2>/dev/null \
  || vf_cat CALICO_SHA256 "Calico's tigera-operator.yaml" "$CALICO_VERSION" "https://raw.githubusercontent.com/projectcalico/calico/$CALICO_VERSION/manifests/tigera-operator.yaml" | k_ "replace -f -"
calico_installation() { cat <<YAML
apiVersion: operator.tigera.io/v1
kind: Installation
metadata:
  name: default
spec:
  calicoNetwork:
    ipPools:
      - name: default-ipv4-ippool
        cidr: $POD_CIDR
        encapsulation: VXLANCrossSubnet
        natOutgoing: Enabled
        nodeSelector: all()
---
apiVersion: operator.tigera.io/v1
kind: APIServer
metadata:
  name: default
spec: {}
YAML
}
for i in $(seq 1 30); do
  calico_installation | k_ "apply -f -" >/dev/null 2>&1 && break
  sleep 5   # the operator's CRDs land a moment after the operator itself
done
say "waiting for Calico to make every node Ready"
for i in $(seq 1 60); do
  notready="$(k_ "get nodes --no-headers" | grep -cv ' Ready ' || true)"
  [ "$notready" = "0" ] && { echo "   all nodes Ready"; break; }
  [ "$i" = 60 ] && die "nodes did not become Ready: check 'kubectl -n calico-system get pods'"
  sleep 10
done

# Cluster DNS ships at ONE replica, and on 2026-08-27 that cost 298 seconds of
# name resolution for the whole cluster when a single node was stopped: the sole
# coredns pod went down with it and the replacement waited out the full 300 s
# not-ready toleration before it was rescheduled somewhere else
# (cloud/gcp/evidence/range-2026-08-27/FINDINGS.md, F2). Nothing was broken. The
# configuration says one dead node costs five minutes of DNS, and it charged
# exactly that.
#
# The deployment already carries a topology spread constraint over host names,
# so a second replica lands on a different node with no further configuration.
# There was simply never a second replica for it to place.
#
# k3s re-writes its packaged manifests on every start and says they should not be
# altered (k3s docs, packaged components). The manifest sets no replica count, so
# the scale is not overwritten by it. verify.sh checks the count: a revert should
# surface as a failed
# check rather than as the next outage.
#
# And a disruption budget, so a drain never takes both replicas: k3s ships none,
# and two nodes drained at once (an upgrade, a maintenance window) would
# otherwise leave the cluster with no DNS at all. It is an object of our own,
# which k3s's reconcile of its coredns manifest never touches; nothing here
# changes k3s's Deployment beyond the replica count that manifest does not set.
# What a budget does NOT do is keep DNS whole when a node dies: the dead
# replica's address stays in the kube-dns Service until the node is marked
# NotReady (the node-monitor grace), and a share of lookups fails or waits until
# then. Three replicas shortened that window from 53 s to 43 s in one local run and
# did not close it; a shorter grace is below
# the 45 s Kubernetes itself asks for (CLAUDE.md invariant 45, GOTCHAS 128).
say "cluster DNS: two replicas, three from five nodes, and a budget for drains"
DNS_WANT=2
[ "${#ALL_NODES[@]}" -ge 5 ] && DNS_WANT=3
[ "${#ALL_NODES[@]}" -lt 2 ] && DNS_WANT=1
k_ "-n kube-system scale deployment coredns --replicas=$DNS_WANT" >/dev/null \
  || echo "   could not scale coredns; verify.sh will report this"
echo "   coredns replicas=$DNS_WANT"
if [ "$DNS_WANT" -ge 2 ]; then
  printf '%s\n' \
    'apiVersion: policy/v1' \
    'kind: PodDisruptionBudget' \
    'metadata: { name: coredns, namespace: kube-system, labels: { app.kubernetes.io/managed-by: stack-k8s } }' \
    'spec:' \
    '  minAvailable: 1' \
    '  selector: { matchLabels: { k8s-app: kube-dns } }' \
    | k_ "apply -f -" >/dev/null \
    || echo "   could not apply the coredns disruption budget; verify.sh will report this"
  echo "   coredns disruption budget: one replica stays up through a drain"
fi

# ---- 5. Longhorn, and one honest default -----------------------------------
say "Longhorn $LONGHORN_VERSION"
vf_cat LONGHORN_SHA256 "Longhorn's longhorn.yaml" "$LONGHORN_VERSION" "https://raw.githubusercontent.com/longhorn/longhorn/$LONGHORN_VERSION/deploy/longhorn.yaml" | k_ "apply -f -"
say "waiting for Longhorn (this takes a few minutes on a fresh node)"
for i in $(seq 1 90); do
  ready="$(k_ "-n longhorn-system get ds longhorn-manager -o jsonpath='{.status.numberReady}'" 2>/dev/null || echo 0)"
  want="${#ALL_NODES[@]}"
  if [ "${ready:-0}" -ge "$want" ]; then echo "   longhorn-manager ready on $ready/$want nodes"; break; fi
  [ "$i" = 90 ] && die "Longhorn did not come up: check 'kubectl -n longhorn-system get pods'"
  sleep 10
done

# A pod on a node that dies holds its Longhorn volume until that node comes
# back, whatever the pod's toleration says: evicted, it sits Terminating on the
# dead node, and neither a StatefulSet nor a Recreate Deployment starts its
# replacement until the old one is confirmed gone, which a dead node never
# confirms. Longhorn's default here is `do-nothing`. With
# `delete-both-statefulset-and-deployment-pod` it force-deletes such a pod and
# releases the volume, so the replacement attaches it elsewhere. Measured on GCP
# 2026-09-26 with policy-db's VM stopped: as shipped, the policy store was down
# until the VM returned; with this setting and the manifests' 30 s tolerations,
# about 150 s. CLAUDE.md invariant 22, GOTCHAS 109.
say "Longhorn: release a dead node's volumes"
for i in $(seq 1 12); do
  if k_ "-n longhorn-system patch settings.longhorn.io node-down-pod-deletion-policy --type merge -p '{\"value\":\"delete-both-statefulset-and-deployment-pod\"}'" >/dev/null 2>&1; then
    echo "   node-down-pod-deletion-policy=delete-both-statefulset-and-deployment-pod"
    break
  fi
  [ "$i" = 12 ] && die "could not set Longhorn's node-down-pod-deletion-policy: a volume on a node that dies would stay held until the node returns"
  sleep 5
done

# The servers are installed with --disable=local-storage, so there should be
# exactly one default class already. This patch is the fallback for a cluster
# that was installed before that flag existed: it fixes the symptom, and it is
# NOT durable on its own, because k3s re-applies its bundled manifests on every
# server restart and the annotation returns (GOTCHAS 3).
say "one default StorageClass"
if k_ "get sc local-path" >/dev/null 2>&1; then
  echo "   local-path still exists (pre-existing cluster): patching it non-default"
  k_ "patch storageclass local-path -p '{\"metadata\":{\"annotations\":{\"storageclass.kubernetes.io/is-default-class\":\"false\"}}}'" >/dev/null
  echo "   NOTE: re-run this after any k3s server restart, or reinstall with --disable=local-storage"
fi
k_ "get sc"

# The RWX class the shared event log claims BY NAME (README "Fact 1"), so a
# cluster without RWX fails at apply time instead of quietly co-locating every
# pod on one node. Retain, because the event log is the evidence trail: a
# deleted claim should leave the data behind for an operator to look at.
say "stack-rwx StorageClass"
k_ "apply -f -" <<'YAML'
apiVersion: storage.k8s.io/v1
kind: StorageClass
metadata:
  name: stack-rwx
provisioner: driver.longhorn.io
allowVolumeExpansion: true
reclaimPolicy: Retain
volumeBindingMode: Immediate
parameters:
  numberOfReplicas: "3"
  staleReplicaTimeout: "30"
  fsType: "ext4"
YAML

# The policy store's class (CLAUDE.md invariant 43, GOTCHAS 129): one readable
# replica on the store's own node, revision counter on, a failed replica kept
# 48 h for salvage, Retain. Not the default class, which stays Longhorn's.
say "stack-policy StorageClass"
k_ "apply -f -" <<'YAML'
apiVersion: storage.k8s.io/v1
kind: StorageClass
metadata:
  name: stack-policy
provisioner: driver.longhorn.io
allowVolumeExpansion: true
reclaimPolicy: Retain
volumeBindingMode: Immediate
parameters:
  numberOfReplicas: "3"
  dataLocality: "best-effort"
  disableRevisionCounter: "false"
  staleReplicaTimeout: "2880"
  fsType: "ext4"
YAML

# ---- 6. the cloud controller, narrowed ------------------------------------
# Only if a token was given. The CCM here does ONE job: turn a
# type=LoadBalancer Service into a Hetzner load balancer. Node lifecycle stays
# with k3s and pod routing stays with Calico, so nothing overlaps and nothing
# fights over :10258 (GOTCHAS 4).
if [ -n "$HCLOUD_TOKEN" ]; then
  say "hcloud-cloud-controller-manager $CCM_VERSION (load balancers only)"
  NET_ID="$(sh_ "$FIRST" "curl -sf --max-time 5 http://169.254.169.254/hetzner/v1/metadata/private-networks" | awk '/network_id:/ {print $2; exit}')"
  secret_doc hcloud token="$HCLOUD_TOKEN" network="$NET_ID" \
    | sh_ "$FIRST" "/usr/local/bin/k3s kubectl -n kube-system apply -f -" >/dev/null
  vf_cat HCLOUD_CCM_SHA256 "hcloud-cloud-controller-manager's ccm-networks.yaml" "$CCM_VERSION" "https://github.com/hetznercloud/hcloud-cloud-controller-manager/releases/download/$CCM_VERSION/ccm-networks.yaml" | k_ "apply -f -"
  k_ "-n kube-system patch deployment hcloud-cloud-controller-manager --patch-file /dev/stdin" <<'YAML'
spec:
  # Recreate, and this is the whole reason the patch below can ever take
  # effect. The upstream manifest is applied first, so its pod starts with the
  # DEFAULT :10258, which k3s itself is already listening on, and crash-loops.
  # That pod is hostNetwork, so while it exists it holds the node's port budget
  # and the corrected pod cannot be scheduled at all: "0/1 nodes are available:
  # 1 node(s) didn't have free ports". Under RollingUpdate the two then wait
  # for each other forever, because the old pod is not removed until the new
  # one is Ready and the new one cannot start until the old is gone. The
  # rollout times out with "1 old replicas are pending termination" and nothing
  # in that message mentions a port.
  #
  # Recreate breaks it by stopping the old pod BEFORE starting the new one,
  # which is correct for a single-replica hostNetwork controller anyway: two of
  # these can never run side by side on one node whatever the strategy says.
  strategy:
    type: Recreate
    # Required: leaving the old block would be Recreate with RollingUpdate
    # settings, which the API server rejects.
    rollingUpdate: null
  template:
    spec:
      containers:
        - name: hcloud-cloud-controller-manager
          args:
            - "--cloud-provider=hcloud"
            - "--leader-elect=false"
            - "--allow-untagged-cloud"
            # k3s already serves :10258. Two processes, one port, and the
            # error is buried under a wall of usage text.
            - "--secure-port=10268"
            - "--webhook-secure-port=0"
            # No node or route controller: k3s owns node lifecycle, Calico owns
            # IPAM. Enabling them here is how you get a CCM that fights both.
            - "--controllers=service-lb-controller"
YAML
  k_ "-n kube-system rollout status deployment/hcloud-cloud-controller-manager --timeout=120s"
fi

# ---- 7. the policy plane's credentials ------------------------------------
# Generated here, on the operator's machine, straight into a Secret on their
# cluster: nothing to type, nothing to commit, and no placeholder anyone could
# ship by accident. Idempotent - an existing Secret is left alone, because
# rotating the database password out from under a running Postgres would break
# the very thing this protects.
#
# WARDRYX_APPROVAL_SECRET is the second half: without it wardryx accepts a
# `require_human_above_usd` policy but cannot ever GRANT a hold, and says so in
# one startup line most people will not read.
if ! k_ "-n agent-stack get secret stack-policy-db" >/dev/null 2>&1; then
  say "policy-store credentials (generated, never committed)"
  PW="$(head -c 24 /dev/urandom | od -An -tx1 | tr -d ' \n')"
  AS="$(head -c 32 /dev/urandom | od -An -tx1 | tr -d ' \n')"
  k_ "create namespace agent-stack --dry-run=client -o yaml" | sh_ "$FIRST" "/usr/local/bin/k3s kubectl apply -f -" >/dev/null
  secret_doc stack-policy-db password="$PW" \
      dsn="postgres://wardryx:$PW@policy-db:5432/wardryx?sslmode=disable" \
      approval_secret="$AS" \
    | k_ "-n agent-stack create -f -" >/dev/null
  echo "   created secret stack-policy-db"
else
  echo "   secret stack-policy-db already exists, left as is"
fi

# ---- 7b. the planes' bearer keys -------------------------------------------
# `stack-keys` is referenced by eight secretKeyRefs across 10-planes.yaml and
# 20-console.yaml, and until this block existed nothing created it: a fresh
# cluster applied the manifests and every plane sat in
# CreateContainerConfigError with no hint about what the missing values should
# even look like.
#
# Both planes take `key:org[:role]` on the SERVER side and the bare key on the
# CLIENT side, and conflating the two is worse than an outage: a value with no
# `:org` half parses to zero valid keys, so the plane starts cleanly,
# authenticates nobody, answers 401 to its own console, and says so in one log
# line. Three secrets, six values:
#
#   cloud_keys      the spec tokenfuse-cloud accepts
#   cloud_admin     the bare key the gateway and console present to it
#   wardryx_keys    the spec wardryx accepts, TWO principals
#   wardryx_admin   the console's key: it administers policy
#   wardryx_gateway the gateway's key, deliberately PEP: an enforcement point asks
#                   /v1/decide and /v1/filter-tools, and one that can rewrite the
#                   policy it enforces is not one. wardryx 2.0.0 refuses a viewer
#                   on those two routes.
#   gateway_admin   the gateway's OWN admin key: TOKENFUSE_ADMIN_KEYS on the
#                   gateway container in 10-planes.yaml, and the same bare
#                   value as TOKENFUSE_GATEWAY_ADMIN_KEY on the console in
#                   20-console.yaml, so the console can present it on the
#                   probe that used to need no credential at all. See
#                   GOTCHAS.md item 97.
# wardryx-role: begin
# wardryx 2.0.0 refuses a viewer key on POST /v1/decide and POST /v1/filter-tools.
# A stack-keys Secret minted before that release gives the gateway's entry as
# viewer, and an existing Secret is never rewritten by a re-run, so that entry is
# rewritten here, role only: its secret, its org, any agent list and every other
# entry stay as they were. Input and output travel on stdin and stdout, never as an
# argument, so no process table ever shows a key.
#   stdin:  line 1, the gateway's bare secret; line 2, the wardryx_keys spec
#   stdout: the spec, with the gateway's entry at pep (unchanged when it was not viewer)
wardryx_gateway_role_keys() {
  awk -F, '
    NR == 1 { gw = $0; next }
    NR == 2 {
      out = ""
      for (i = 1; i <= NF; i++) {
        e = $i
        n = split(e, p, ":")
        if (p[1] == gw && n >= 3 && p[3] == "viewer") p[3] = "pep"
        e = p[1]
        for (k = 2; k <= n; k++) e = e ":" p[k]
        out = (i == 1 ? e : out "," e)
      }
      printf "%s", out
    }'
}
b64dec() { base64 -d 2>/dev/null || base64 -D; }
# wardryx-role: end

if ! k_ "-n agent-stack get secret stack-keys" >/dev/null 2>&1; then
  say "plane credentials (generated, never committed)"
  CLOUD_SECRET="$(head -c 24 /dev/urandom | od -An -tx1 | tr -d ' \n')"
  WARDRYX_ADMIN_SECRET="$(head -c 24 /dev/urandom | od -An -tx1 | tr -d ' \n')"
  WARDRYX_GATEWAY_SECRET="$(head -c 24 /dev/urandom | od -An -tx1 | tr -d ' \n')"
  GATEWAY_ADMIN_SECRET="$(head -c 24 /dev/urandom | od -An -tx1 | tr -d ' \n')"
  # declassify_key is the credential for the gateway's POST /v1/fuse/declassify,
  # which lifts a run's taint label and is not behind gateway_admin: the gateway
  # takes its own key (TOKENFUSE_DECLASSIFY_KEY, read from the header
  # x-fuse-declassify-key), and with none set anything that reaches the gateway
  # port can clear a run, recorded only as `authenticated: false`. Nothing in
  # this stack calls the endpoint, so minting a key closes it and breaks
  # nothing. It is the one value here that does NOT ride the ssh command line:
  # an argument is readable in the process table of both ends, so it goes in on
  # stdin (`--from-file=declassify_key=/dev/stdin`) and `printf` is a builtin,
  # so it is on no argv at all. scripts/declassify-is-keyed.sh holds that.
  DECLASSIFY_SECRET="$(head -c 24 /dev/urandom | od -An -tx1 | tr -d ' \n')"
  secret_doc stack-keys \
      cloud_keys="$CLOUD_SECRET:default:admin" \
      cloud_admin="$CLOUD_SECRET" \
      wardryx_keys="$WARDRYX_ADMIN_SECRET:default:admin,$WARDRYX_GATEWAY_SECRET:default:pep" \
      wardryx_admin="$WARDRYX_ADMIN_SECRET" \
      wardryx_gateway="$WARDRYX_GATEWAY_SECRET" \
      gateway_admin="$GATEWAY_ADMIN_SECRET" \
      declassify_key="$DECLASSIFY_SECRET" \
    | k_ "-n agent-stack create -f -" >/dev/null
  echo "   created secret stack-keys"
  echo "   declassify_key in it is what clearing a run's taint label needs (POST /v1/fuse/declassify on the gateway,"
  echo "   sent as x-fuse-declassify-key). Nothing prints it; read it with:"
  echo "     kubectl -n agent-stack get secret stack-keys -o jsonpath='{.data.declassify_key}' | base64 -d"
else
  echo "   secret stack-keys already exists, left as is"
  # Every cluster installed before today has a stack-keys Secret with no
  # gateway_admin key, because this key did not exist when it was created.
  # "left as is" above is right for the five values that already have a
  # meaning an operator may have rotated: this one cannot have been rotated,
  # it has never existed, so an absent key here is not a value to leave
  # alone, it is a manifest that will never resolve. Read before writing:
  # only add what is actually missing, never touch a key that is present.
  # No `|| true` and no stderr swallowed: a read that FAILS must stop the
  # installer here, because the line after this one writes a fresh random
  # value wherever the read came back empty. With the two conflated, an ssh
  # hiccup rotates a live key under a running gateway and console. kubectl
  # prints nothing and exits 0 for a key that is simply absent.
  GATEWAY_ADMIN_B64="$(k_ "-n agent-stack get secret stack-keys -o jsonpath={.data.gateway_admin}")"
  if [ -z "$GATEWAY_ADMIN_B64" ]; then
    GATEWAY_ADMIN_SECRET="$(head -c 24 /dev/urandom | od -An -tx1 | tr -d ' \n')"
    printf '{"stringData":{"gateway_admin":"%s"}}' "$GATEWAY_ADMIN_SECRET" | k_ "-n agent-stack patch secret stack-keys --type merge --patch-file /dev/stdin" >/dev/null
    echo "   added gateway_admin to the existing stack-keys secret"
  fi

  # The same for declassify_key, which clusters installed before it existed do
  # not have: the gateway Deployment now reads it, so an absent key is a pod
  # that never starts, not a value to leave alone. Same discipline as above,
  # read before write with no `|| true` (a failed read must stop here, not
  # rotate a live key), and the new value goes in on STDIN, never as an
  # argument: `-p '{...}'` would put it on the ssh command line.
  DECLASSIFY_B64="$(k_ "-n agent-stack get secret stack-keys -o jsonpath={.data.declassify_key}")"
  if [ -z "$DECLASSIFY_B64" ]; then
    DECLASSIFY_SECRET="$(head -c 24 /dev/urandom | od -An -tx1 | tr -d ' \n')"
    printf '%s' "{\"stringData\":{\"declassify_key\":\"$DECLASSIFY_SECRET\"}}" | k_ "-n agent-stack patch secret stack-keys --type merge --patch-file /dev/stdin" >/dev/null
    echo "   added declassify_key to the existing stack-keys secret (read it: kubectl -n agent-stack get secret stack-keys -o jsonpath='{.data.declassify_key}' | base64 -d)"
  fi

  # wardryx 2.0.0 refuses a viewer key on /v1/decide (the block above). The
  # gateway's entry in wardryx_keys is rewritten to pep, read before write: a read
  # that fails stops the installer here, and the new spec goes in on STDIN, never
  # as an argument.
  WARDRYX_GW_B64="$(k_ "-n agent-stack get secret stack-keys -o jsonpath={.data.wardryx_gateway}")"
  WARDRYX_KEYS_B64="$(k_ "-n agent-stack get secret stack-keys -o jsonpath={.data.wardryx_keys}")"
  if [ -n "$WARDRYX_GW_B64" ] && [ -n "$WARDRYX_KEYS_B64" ]; then
    WARDRYX_GW_PLAIN="$(printf '%s' "$WARDRYX_GW_B64" | b64dec)"
    WARDRYX_KEYS_PLAIN="$(printf '%s' "$WARDRYX_KEYS_B64" | b64dec)"
    WARDRYX_KEYS_NEW="$(printf '%s\n%s\n' "$WARDRYX_GW_PLAIN" "$WARDRYX_KEYS_PLAIN" | wardryx_gateway_role_keys)"
    if [ "$WARDRYX_KEYS_NEW" != "$WARDRYX_KEYS_PLAIN" ]; then
      printf '%s' "{\"stringData\":{\"wardryx_keys\":\"$WARDRYX_KEYS_NEW\"}}" | k_ "-n agent-stack patch secret stack-keys --type merge --patch-file /dev/stdin" >/dev/null
      echo "   wardryx_keys: the gateway's entry moves from viewer to pep (its secret is unchanged)"
    fi
  fi
fi

# ---- 7c. the tunnel's network door ----------------------------------------
# Only needed when the console reaches the WireGuard daemon over a network
# rather than a shared volume, which is the Kubernetes shape (see
# tunnel/DESIGN-uapi-transport.md). Generated here anyway, because it costs
# nothing to have and the alternative is an operator minting a certificate by
# hand at the moment they least want to.
#
# A tiny CA that signs exactly one leaf, and whose key is DESTROYED the moment
# it has signed. That last part is what keeps this from being a certificate
# authority in the sense that costs: there is no key left to protect, nothing
# can mint a second identity, and rotating means running this block again.
#
# Why not one self-signed certificate handed to both ends, which is simpler and
# was the first attempt: rustls refuses it outright with
# `invalid peer certificate: CaUsedAsEndEntity`, because `openssl req -x509`
# marks a self-signed certificate CA:TRUE and webpki will not accept a CA as an
# end-entity certificate. Verified by a test rather than discovered on a
# cluster (crates/connectors/tests/uapi_tls_pinning.rs in genaryx).
#
# The SAN carries both the short and the fully qualified Service name, because
# which one a client uses depends on its namespace's search path and a mismatch
# fails as a certificate error rather than a naming one.
PROXY_DNS_SHORT="${WG_PROXY_DNS_SHORT:-wg-uapi.agent-tunnel}"
PROXY_DNS_FQDN="${WG_PROXY_DNS_FQDN:-wg-uapi.agent-tunnel.svc.cluster.local}"
if ! k_ "-n agent-stack get secret stack-tunnel-proxy" >/dev/null 2>&1; then
  if ! command -v openssl >/dev/null 2>&1; then
    echo "   no openssl on this machine: SKIPPING the tunnel proxy credentials."
    echo "   The unix relay is unaffected; only a console in another pod needs these."
  else
    say "tunnel proxy credentials (generated, never committed)"
    PROXY_TOKEN="$(head -c 32 /dev/urandom | od -An -tx1 | tr -d ' \n')"
    PROXY_TMP="$(mktemp -d)"
    # P-256 throughout: boring, and accepted by every TLS 1.3 stack without a
    # feature flag.
    openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes \
      -keyout "$PROXY_TMP/ca.key" -out "$PROXY_TMP/ca.crt" -days 3650 \
      -subj "/CN=stack-k8s tunnel proxy CA" \
      -addext "basicConstraints=critical,CA:TRUE,pathlen:0" \
      -addext "keyUsage=critical,keyCertSign" >/dev/null 2>&1 \
      || die "openssl could not generate the tunnel proxy CA"
    openssl req -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes \
      -keyout "$PROXY_TMP/tls.key" -out "$PROXY_TMP/tls.csr" \
      -subj "/CN=$PROXY_DNS_SHORT" >/dev/null 2>&1 \
      || die "openssl could not generate the tunnel proxy key"
    printf 'basicConstraints=critical,CA:FALSE\nkeyUsage=critical,digitalSignature\nextendedKeyUsage=serverAuth\nsubjectAltName=DNS:%s,DNS:%s\n' \
      "$PROXY_DNS_SHORT" "$PROXY_DNS_FQDN" > "$PROXY_TMP/leaf.ext"
    openssl x509 -req -in "$PROXY_TMP/tls.csr" -CA "$PROXY_TMP/ca.crt" -CAkey "$PROXY_TMP/ca.key" \
      -days 3650 -extfile "$PROXY_TMP/leaf.ext" -out "$PROXY_TMP/tls.crt" >/dev/null 2>&1 \
      || die "openssl could not sign the tunnel proxy certificate"
    # The authority stops existing here, before anything is stored. Nothing
    # after this point can issue a second certificate for this name.
    rm -f "$PROXY_TMP/ca.key"
    secret_doc stack-tunnel-proxy token="$PROXY_TOKEN" \
        ca.crt=@"$PROXY_TMP/ca.crt" \
        tls.crt=@"$PROXY_TMP/tls.crt" \
        tls.key=@"$PROXY_TMP/tls.key" \
      | k_ "-n agent-stack create -f -" >/dev/null
    rm -rf "$PROXY_TMP"
    echo "   created secret stack-tunnel-proxy for $PROXY_DNS_SHORT"
  fi
else
  echo "   secret stack-tunnel-proxy already exists, left as is"
fi

# ---- 8. the operator's kubeconfig -----------------------------------------
# Fetched with the PUBLIC address substituted for 127.0.0.1, so kubectl works
# from the machine that ran this script. It carries cluster-admin credentials:
# 0600, and never committed (see .gitignore).
say "kubeconfig -> $KUBECONFIG_OUT"
sh_ "$FIRST" "cat /etc/rancher/k3s/k3s.yaml" | sed "s#127.0.0.1#$FIRST#" > "$KUBECONFIG_OUT"
chmod 600 "$KUBECONFIG_OUT"

# ---- 9. what the platform looks like now ----------------------------------
say "verify"
k_ "get nodes -o custom-columns=NAME:.metadata.name,STATUS:.status.conditions[-1].type,PROVIDER:.spec.providerID,IP:.status.addresses[0].address"
echo
k_ "get sc"
echo
k_ "-n kube-system get deploy hcloud-cloud-controller-manager 2>/dev/null" || true

cat <<EOF

$(printf '\033[1m')Platform is up. Two commands left:$(printf '\033[0m')

  1. Build the stack's images and import them into every node:

       ./build.sh $(for n in "${ALL_NODES[@]}"; do printf 'root@%s ' "$n"; done)

  2. Apply the workload:

       KUBECONFIG=$KUBECONFIG_OUT kubectl apply -k manifests/

  Then reach the console over your own tunnel, which is the posture it is
  written for (manifests/20-console.yaml):

       ssh -L 17420:\$(KUBECONFIG=$KUBECONFIG_OUT kubectl -n agent-stack get svc genaryx-console -o jsonpath='{.spec.clusterIP}'):7420 root@<the node running the console pod>

  The tunnel has to land on the node running the console pod: cross-node
  traffic arrives with Calico's tunnel address as its source, which the
  default-deny policy does not admit (GOTCHAS.md item 13).

  A public entry point is a separate, metered decision:
  manifests/50-loadbalancer.yaml, and read its header first.
EOF
