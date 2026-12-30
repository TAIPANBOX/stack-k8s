#!/usr/bin/env bash
# k3s on this machine, the version install.sh pins, from the install script checked against the hash
# lib/verified-fetch.sh pins for it (CLAUDE.md invariant 87). Used by .github/workflows/per-agent-keys.yml on a
# GitHub-hosted runner; it installs a cluster, so it is run nowhere else.
set -euo pipefail
cd "$(dirname "$0")/../.."
v="$(sed -n 's/^K3S_VERSION="${K3S_VERSION:-\(v[^}]*\)}".*/\1/p' install.sh)"
[ -n "$v" ] || { echo "install.sh pins no k3s version"; exit 1; }
die() { echo "!! $*" >&2; exit 1; }
. lib/verified-fetch.sh
. lib/host-runtime.sh
# As the installers do on every node, and before k3s (CLAUDE.md invariant 98): on this kernel containerd's own profile denies a
# container's processes a signal to each other, and Postgres never leaves recovery (GOTCHAS 169).
host_runtime_script | sudo sh -s || die "the kernel 7.0 host settings failed on this runner: read the line above"
vf_init
f="$(vf_file K3S_INSTALL_SHA256 "the k3s install script" "$v" "https://raw.githubusercontent.com/k3s-io/k3s/${v//+/%2B}/install.sh")"
t="$(mktemp)"
cp "$f" "$t"
vf_cleanup
INSTALL_K3S_VERSION="$v" INSTALL_K3S_EXEC="server --disable=traefik --disable=servicelb --disable=metrics-server --write-kubeconfig-mode=0644" sh "$t"
rm -f "$t"
for _ in $(seq 60); do
  if kubectl get nodes >/dev/null 2>&1; then break; fi
  sleep 2
done
kubectl wait --for=condition=Ready node --all --timeout=180s
# k3s applies its add-ons after the node is Ready, so each Deployment is waited for to exist first.
for d in local-path-provisioner coredns; do
  for _ in $(seq 90); do
    if kubectl -n kube-system get deploy "$d" >/dev/null 2>&1; then break; fi
    sleep 2
  done
  kubectl -n kube-system rollout status "deploy/$d" --timeout=180s
done
kubectl get nodes -o wide
