#!/usr/bin/env bash
# Enforces CLAUDE.md invariant 104: vouchryx runs as ONE pod, replaced and never doubled.
#
# WHY
#
# From 1.0, vouchryx holds an exclusive lock on its revocation store: a second process on the same
# store refuses to start. One instance per issuer is a property of the product, not a default, and
# high availability is a restart, not a replica. The state claim is ReadWriteOnce, so a rolling
# update would also wait forever for a second pod that cannot attach the disk. A Deployment with
# two replicas, a rolling strategy or an autoscaler would turn that into a crash loop, or into two
# writers on one store on a volume class that lets them both mount it.
#
# WHAT THIS CHECKS (manifests/54-delegation.yaml and every other manifest)
#
#   1. the Deployment `vouchryx` sets `replicas: 1` literally.
#   2. its strategy is `type: Recreate`.
#   3. no HorizontalPodAutoscaler or VerticalPodAutoscaler names vouchryx.
#   4. VOUCHRYX_AUDIT_PATH is a literal path on the vouchryx-state claim, and VOUCHRYX_PEER_REVOCATIONS
#      is read from vouchryx-federation (a |peer line without one refuses to start).
#
# A subject that is gone fails: it measured nothing, and this gate says so.
set -uo pipefail

cd "$(dirname "$0")/.."

python3 - <<'PY'
import glob
import re
import sys

VX = "manifests/54-delegation.yaml"
problems = []
try:
    text = open(VX).read()
except OSError:
    print(f"vouchryx-is-single-instance: measured NOTHING: {VX} cannot be read")
    sys.exit(2)

live = "\n".join(l for l in text.splitlines() if not l.lstrip().startswith("#"))
docs = re.split(r"(?m)^---\s*$", live)
dep = [d for d in docs if re.search(r"(?m)^kind:\s*Deployment\s*$", d) and re.search(r"(?m)^  name:\s*vouchryx\s*$", d)]
if len(dep) != 1:
    print(f"vouchryx-is-single-instance: measured NOTHING: {VX} holds {len(dep)} Deployments named vouchryx, not one")
    sys.exit(2)
d = dep[0]
if not re.search(r"(?m)^  replicas:\s*1\s*$", d):
    problems.append(f"{VX}: the vouchryx Deployment does not set `replicas: 1` (one instance per issuer, enforced by the store lock)")
if not re.search(r"(?m)^  strategy:\s*\{\s*type:\s*Recreate\s*\}\s*$", d):
    problems.append(f"{VX}: the vouchryx Deployment's strategy is not `type: Recreate` (a rolling update would run two pods on one store)")

# 1.0's other launcher-side property: the audit journal sits on the same private claim as the revocation store,
# so it survives a restart. Unset, those actions keep only a log line.
if not re.search(r'name: VOUCHRYX_AUDIT_PATH, value: "/var/lib/stack/delegation/audit/[^"/]+"', d):
    problems.append(f"{VX}: VOUCHRYX_AUDIT_PATH is not a literal path under /var/lib/stack/delegation/audit (a directory of its own on the vouchryx-state claim, which vouchryx 1.0 requires not to be world-writable), so operator actions leave no durable record")
if not re.search(r"name: VOUCHRYX_PEER_REVOCATIONS\n\s*valueFrom: \{ configMapKeyRef: \{ name: vouchryx-federation, key: peer_revocations \} \}", d):
    problems.append(f"{VX}: VOUCHRYX_PEER_REVOCATIONS is not read from vouchryx-federation, so a site with a peer refuses to start on 1.0")

for path in sorted(glob.glob("manifests/*.yaml")) + sorted(glob.glob("*/*.yaml")):
    try:
        t = "\n".join(l for l in open(path).read().splitlines() if not l.lstrip().startswith("#"))
    except OSError:
        continue
    for doc in re.split(r"(?m)^---\s*$", t):
        if re.search(r"(?m)^kind:\s*(HorizontalPodAutoscaler|VerticalPodAutoscaler)\s*$", doc) and re.search(r"name:\s*vouchryx\b", doc):
            problems.append(f"{path}: an autoscaler names vouchryx, which must stay one instance")

if problems:
    for p in problems:
        print("vouchryx-is-single-instance: " + p)
    sys.exit(1)
print("vouchryx-is-single-instance: OK (replicas 1, Recreate, no autoscaler)")
PY
