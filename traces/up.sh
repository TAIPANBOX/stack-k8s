#!/usr/bin/env bash
# Give the gateway's trace directory a claim of its own, so the cost and audit trail survives a pod restart or a
# reschedule (stack-k8s#296). Off by default: the trace directory is an emptyDir, because a claim is a billed disk.
#
#   ./traces/up.sh [--size 2Gi] [--storage-class NAME]
#
# The console reads the same trace (its Cost panel and its budget proof, CLAUDE.md invariant 113), so on a cluster with the
# class stack-rwx, which the events bus already uses, the claim is ReadWriteMany and the console mounts it read only. A
# ReadWriteOnce claim is one node's: a console holding it could keep the gateway from coming back on another node, so
# with a class of your own, or with a claim made before stack-k8s 1.29.0, the gateway alone gets it.
#
# This is a SPENDING decision, which is why it is opt-in and never in `kubectl apply -k manifests/`: on k3s with
# local-path the claim costs nothing beyond the node's disk, but on AWS or GCP it creates a billed EBS or persistent disk
# (GOTCHAS 81) that exists, and bills, until `traces/down.sh --delete-claim` removes it. Nothing here prunes the
# directory: the claim keeps what the gateway writes until it is deleted or full, so the size is the operator's retention.
#
# The gateway Deployment is Recreate, so the old pod lets go before the new one mounts the claim. The
# `focus-export` and `verdryx-slo` containers share the same volume in the same pod and see the same files.
# Idempotent: a claim that exists is kept, the patch is the same on every run. A later `kubectl apply -k manifests/`
# puts the emptyDir back (the trap of GOTCHAS 90); run this again after one.
#
# KUBECONFIG comes from the environment, same as every other script here.
set -euo pipefail
NS="${NS:-agent-stack}"
SIZE="2Gi"
CLASS=""
die() { printf '!! %s\n' "$*" >&2; exit 1; }
while [ $# -gt 0 ]; do
  case "$1" in
    --size) [ $# -ge 2 ] || die "--size needs a quantity, such as 2Gi"; SIZE="$2"; shift 2 ;;
    --storage-class) [ $# -ge 2 ] || die "--storage-class needs a name"; CLASS="$2"; shift 2 ;;
    -h|--help) sed -n '2,22p' "$0" | sed -E 's/^# ?//'; exit 0 ;;
    *) die "unknown flag: $1" ;;
  esac
done
case "$SIZE" in [1-9]*Gi|[1-9]*Mi|[1-9]*Ti) : ;; *) die "--size is '$SIZE', not a quantity such as 2Gi. Nothing was applied." ;; esac
case "$CLASS" in *[!a-z0-9.-]*) die "--storage-class '$CLASS' is not a class name. Nothing was applied." ;; esac
command -v kubectl >/dev/null || die "kubectl not found"
kubectl version -o json >/dev/null 2>&1 || die "no cluster: set KUBECONFIG"
k() { kubectl -n "$NS" "$@"; }
kubectl get namespace "$NS" >/dev/null 2>&1 || die "namespace $NS does not exist: install the stack first. Nothing was applied."
k get deployment tokenfuse-gateway >/dev/null 2>&1 || die "no tokenfuse-gateway Deployment in $NS. Nothing was applied."
if k get pvc gateway-traces >/dev/null 2>&1; then
  echo "claim gateway-traces exists: kept as it is"
else
  MODE=ReadWriteOnce
  if [ -z "$CLASS" ] && kubectl get storageclass stack-rwx >/dev/null 2>&1; then CLASS=stack-rwx; fi
  [ "$CLASS" != stack-rwx ] || MODE=ReadWriteMany
  {
    printf 'apiVersion: v1\nkind: PersistentVolumeClaim\nmetadata:\n  name: gateway-traces\n  namespace: %s\n  labels: { app.kubernetes.io/part-of: agent-stack }\nspec:\n  accessModes: [%s]\n' "$NS" "$MODE"
    [ -z "$CLASS" ] || printf '  storageClassName: %s\n' "$CLASS"
    printf '  resources: { requests: { storage: %s } }\n' "$SIZE"
  } | kubectl create -f - >/dev/null
  echo "claim gateway-traces created ($SIZE): a billed disk on a cloud, until traces/down.sh --delete-claim"
fi
k patch deployment tokenfuse-gateway --type strategic \
  -p '{"spec":{"template":{"spec":{"volumes":[{"name":"traces","emptyDir":null,"persistentVolumeClaim":{"claimName":"gateway-traces"}}]}}}}' >/dev/null
k rollout status deployment/tokenfuse-gateway --timeout=300s >/dev/null || die "the gateway did not roll onto the claim: kubectl -n $NS describe deploy/tokenfuse-gateway"
echo "the gateway's trace directory is the claim gateway-traces"

k get deployment genaryx-console >/dev/null 2>&1 || exit 0
modes="$(k get pvc gateway-traces -o jsonpath='{.spec.accessModes[*]}')"
case " $modes " in
  *" ReadWriteMany "*) ;;
  *)
    echo "the console does not read it: the claim is $modes, one node's. For the console's Cost panel and budget proof the claim"
    echo "has to be ReadWriteMany: traces/down.sh --delete-claim, which deletes the trail in it, then this script with no --storage-class"
    exit 0 ;;
esac
dir="$(k get deployment tokenfuse-gateway -o jsonpath='{.spec.template.spec.containers[?(@.name=="gateway")].env[?(@.name=="TOKENFUSE_DATA_DIR")].value}')"
case "$dir" in /var/lib/stack/traces/*) : ;; *) die "the gateway writes its trace to '$dir', not below /var/lib/stack/traces, so the console was not pointed at it" ;; esac
k patch deployment genaryx-console --type strategic \
  -p '{"spec":{"template":{"spec":{"containers":[{"name":"console","env":[{"name":"TOKENFUSE_DATA_DIR","value":"'"$dir"'"}]}],"volumes":[{"name":"traces","emptyDir":null,"persistentVolumeClaim":{"claimName":"gateway-traces"}}]}}}}' >/dev/null
k rollout status deployment/genaryx-console --timeout=300s >/dev/null || die "the console did not roll onto the claim: kubectl -n $NS describe deploy/genaryx-console. traces/down.sh puts both back"
echo "the console reads it, read only"
