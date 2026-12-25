#!/usr/bin/env bash
# Enforces CLAUDE.md invariant 108: an update of wardryx never runs two of its pods at once.
#
# WHY
#
# Every wardryx pod writes one policy database, where approvals are granted and used. A rolling update of
# one replica starts the new pod while the old one still serves, so two builds act on the same approvals.
# Between wardryx 2.10.0 and 2.10.1 that window let one grant be used twice.
#
# WHAT THIS CHECKS
#
#   1. manifests/10-planes.yaml: the Deployment `wardryx` sets `replicas: 1` literally.
#   2. its strategy is `type: Recreate`.
#   3. no HorizontalPodAutoscaler or VerticalPodAutoscaler names wardryx.
#   4. no patch file of the Deployment `wardryx` (the Keyryx pair) sets `strategy` or `replicas`.
#
# A subject that is gone fails: it measured nothing, and this gate says so.
set -uo pipefail

cd "$(dirname "$0")/.."

python3 - <<'PY'
import glob
import re
import sys

PLANES = "manifests/10-planes.yaml"
problems = []


def live(path):
    return "\n".join(l for l in open(path).read().splitlines() if not l.lstrip().startswith("#"))


def is_wardryx_deployment(doc):
    return (re.search(r"(?m)^kind:\s*Deployment\s*$", doc) is not None
            and re.search(r"(?m)^  name:\s*wardryx\s*$|^metadata:\s*\{[^}\n]*\bname:\s*wardryx\s*[,}]", doc) is not None)


try:
    docs = re.split(r"(?m)^---\s*$", live(PLANES))
except OSError:
    print(f"wardryx-is-never-doubled: measured NOTHING: {PLANES} cannot be read")
    sys.exit(2)
dep = [d for d in docs if is_wardryx_deployment(d)]
if len(dep) != 1:
    print(f"wardryx-is-never-doubled: measured NOTHING: {PLANES} holds {len(dep)} Deployments named wardryx, not one")
    sys.exit(2)
if not re.search(r"(?m)^  replicas:\s*1\s*$", dep[0]):
    problems.append(f"{PLANES}: the wardryx Deployment does not set `replicas: 1`")
if not re.search(r"(?m)^  strategy:\s*\{\s*type:\s*Recreate\s*\}\s*$", dep[0]):
    problems.append(f"{PLANES}: the wardryx Deployment's strategy is not `type: Recreate` (a rolling update runs two builds on one policy database)")

for path in sorted(glob.glob("manifests/*.yaml") + glob.glob("*/*.yaml")):
    try:
        text = live(path)
    except OSError:
        continue
    for doc in re.split(r"(?m)^---\s*$", text):
        if re.search(r"(?m)^kind:\s*(HorizontalPodAutoscaler|VerticalPodAutoscaler)\s*$", doc) and re.search(r"name:\s*wardryx\b", doc):
            problems.append(f"{path}: an autoscaler names wardryx, which must stay one pod")
        if path != PLANES and is_wardryx_deployment(doc) and re.search(r"(?m)^  (strategy|replicas):", doc):
            problems.append(f"{path}: a patch of the wardryx Deployment sets `strategy` or `replicas`, which only {PLANES} may declare")

if problems:
    for p in problems:
        print("wardryx-is-never-doubled: " + p)
    sys.exit(1)
print("wardryx-is-never-doubled: OK (replicas 1, Recreate, no autoscaler, no patch moves either)")
PY
