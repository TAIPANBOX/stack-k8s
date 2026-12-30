#!/usr/bin/env bash
# Put the gateway's trace directory, and the console's view of it, back on an emptyDir (reverses traces/up.sh). The claim and what it holds are kept
# unless --delete-claim is given: deleting it destroys the trail and stops its billing on a cloud.
#
#   ./traces/down.sh [--delete-claim]
set -euo pipefail
NS="${NS:-agent-stack}"
DEL=0
while [ $# -gt 0 ]; do
  case "$1" in
    --delete-claim) DEL=1; shift ;;
    -h|--help) sed -n '2,6p' "$0" | sed -E 's/^# ?//'; exit 0 ;;
    *) echo "unknown flag: $1" >&2; exit 1 ;;
  esac
done
command -v kubectl >/dev/null || { echo "kubectl not found" >&2; exit 1; }
k() { kubectl -n "$NS" "$@"; }
# The console first: a claim is deleted only when no pod holds it.
if k get deployment genaryx-console >/dev/null 2>&1; then
  k patch deployment genaryx-console --type strategic \
    -p '{"spec":{"template":{"spec":{"containers":[{"name":"console","env":[{"name":"TOKENFUSE_DATA_DIR","value":""}]}],"volumes":[{"name":"traces","persistentVolumeClaim":null,"emptyDir":{}}]}}}}' >/dev/null
  k rollout status deployment/genaryx-console --timeout=300s >/dev/null || true
fi
if k get deployment tokenfuse-gateway >/dev/null 2>&1; then
  k patch deployment tokenfuse-gateway --type strategic \
    -p '{"spec":{"template":{"spec":{"volumes":[{"name":"traces","persistentVolumeClaim":null,"emptyDir":{}}]}}}}' >/dev/null
  k rollout status deployment/tokenfuse-gateway --timeout=300s >/dev/null || true
fi
if [ "$DEL" = 1 ]; then
  k delete pvc gateway-traces --ignore-not-found=true >/dev/null
  echo "claim gateway-traces deleted"
else
  echo "claim gateway-traces kept (--delete-claim removes it, and its billing on a cloud)"
fi
