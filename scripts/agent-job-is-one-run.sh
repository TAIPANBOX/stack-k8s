#!/usr/bin/env bash
#
# Enforces CLAUDE.md invariant 101: an agent run as a Kubernetes Job is one run, calls a model only through a
# door inside the cluster, holds no provider key, and carries the baseline.
#
# The subject is agent-tokens/agent-job.yaml, a template no launcher applies:
#   1. Nothing applies it: no kustomization lists it and no launcher names it.
#   2. One run id: the Job has backoffLimit 0 and restartPolicy Never (one pod), and exactly one environment
#      entry, FUSE_RUN_ID, holds the run id, as the placeholder put in at creation; the placeholder appears
#      nowhere else in live text, and nothing else names a run id. The template, rendered with a run id the
#      way its header says, carries that id once and the placeholder no more.
#   3. No `temperature` in live text: the model is Claude Haiku 5.5, which takes its own default.
#   4. FUSE_GATEWAY_URL is one of the in-cluster doors (the Anthropic gateway or the Bedrock door), and no
#      live text names a provider's host.
#   5. No provider key: no secretKeyRef, no Secret volume, no environment name for a provider key or token.
#   6. The credential is the agent token: the agent-token label, no service-account token mounted, the
#      projected token for vouchryx and the one audience vouchryx allows.
#   7. The baseline: non-root, RuntimeDefault seccomp, no privilege escalation, read-only root, every
#      capability dropped, a memory limit.
#
# It refuses to report OK when the template is gone or holds no Job.

set -uo pipefail
cd "$(dirname "$0")/.."

python3 - <<'PY'
import os, re, subprocess, sys
sys.path.insert(0, "scripts/lib")
import miniyaml

T = "agent-tokens/agent-job.yaml"
PLACEHOLDER = "REPLACE-WITH-A-RUN-ID"
DOORS = {"http://tokenfuse-gateway:4100", "http://tokenfuse-gateway-bedrock:4100"}
bad = []

if not os.path.exists(T):
    print(f"FAIL {T} is absent, so the agent Job is measured NOTHING")
    sys.exit(1)
text = open(T).read()
live = "\n".join(l for l in text.splitlines() if not l.lstrip().startswith("#"))
docs = []
for part in re.split(r"(?m)^---[ \t]*$", text):
    if re.search(r"(?m)^kind:", part):
        docs.extend(d for d in miniyaml.load_all(part) if d)
job = next((d for d in docs if d.get("kind") == "Job"), None)
if job is None:
    print(f"FAIL {T} holds no Job, so the agent Job is measured NOTHING")
    sys.exit(1)

# 1
for f in ["manifests/kustomization.yaml", "deploy.sh", "cloud/aws/deploy-aws.sh", "cloud/gcp/deploy-gcp.sh"]:
    body = "\n".join(l for l in open(f).read().splitlines() if not l.lstrip().startswith("#"))
    if "agent-job.yaml" in body:
        bad.append(f"{f} names agent-job.yaml: the template is applied by nothing, one Job per run is created by hand")

spec = job.get("spec") or {}
pod = (spec.get("template") or {}).get("spec") or {}
labels = ((spec.get("template") or {}).get("metadata") or {}).get("labels") or {}
cs = pod.get("containers") or []

# 2
if str(spec.get("backoffLimit")) != "0":
    bad.append("the Job's backoffLimit is not 0, so a retry is a second pod under the same run id")
if pod.get("restartPolicy") != "Never":
    bad.append("the Job's restartPolicy is not Never, so a restarted container reuses the run id")
ids = [(c.get("name"), e) for c in cs for e in c.get("env") or [] if e.get("name") == "FUSE_RUN_ID"]
if len(ids) != 1:
    bad.append(f"{len(ids)} FUSE_RUN_ID entries, not one: the run id is set once, at creation")
elif ids[0][1].get("value") != PLACEHOLDER:
    bad.append(f"FUSE_RUN_ID is not the placeholder {PLACEHOLDER}, so every Job made from the template shares one run id")
if live.count(PLACEHOLDER) != 1:
    bad.append(f"the placeholder {PLACEHOLDER} appears {live.count(PLACEHOLDER)} time(s) in live text, not once")
if re.search(r"(?i)x-fuse-run-id", live):
    bad.append("live text names x-fuse-run-id: the run id travels only through FUSE_RUN_ID")
for c in cs:
    for e in c.get("env") or []:
        if e.get("name") != "FUSE_RUN_ID" and re.search(r"RUN_?ID", e.get("name") or ""):
            bad.append(f"{e.get('name')} is a second run id")
m = re.search(r'sed "s/' + re.escape(PLACEHOLDER) + r'/', text)
if m is None:
    bad.append("the header no longer shows the run id put in at creation")
else:
    rendered = text.replace(PLACEHOLDER, "run-20261209T000000Z-0a1b2c3d")
    rlive = "\n".join(l for l in rendered.splitlines() if not l.lstrip().startswith("#"))
    if rlive.count("run-20261209T000000Z-0a1b2c3d") != 1 or PLACEHOLDER in rlive:
        bad.append("rendered with a run id, the Job does not carry it exactly once")

# 3
if re.search(r"(?i)temperature", live):
    bad.append("live text names temperature: the model is Claude Haiku 5.5, which takes its own default")
models = [e.get("value") for c in cs for e in c.get("env") or [] if e.get("name") == "FUSE_MODEL"]
if models != ["claude-haiku-5-5"]:
    bad.append(f"FUSE_MODEL is {models}, not claude-haiku-5-5")

# 4
urls = [e.get("value") for c in cs for e in c.get("env") or [] if e.get("name") == "FUSE_GATEWAY_URL"]
if len(urls) != 1 or urls[0] not in DOORS:
    bad.append(f"FUSE_GATEWAY_URL is {urls}, not one of the in-cluster doors {sorted(DOORS)}")
if re.search(r"(?i)anthropic\.com|openai\.com|amazonaws\.com|googleapis\.com|openrouter", live):
    bad.append("live text names a provider's host: model calls go only through a door inside the cluster")

# 5
if "secretKeyRef" in live or any("secret" in v for v in pod.get("volumes") or []):
    bad.append("the Job reads a Secret: an agent holds no key of its own")
for c in cs:
    for e in c.get("env") or []:
        n = e.get("name") or ""
        if re.search(r"(ANTHROPIC|OPENAI|BEDROCK|AWS|PROVIDER|FUSE)_?.*(KEY|TOKEN|SECRET)", n):
            bad.append(f"{n} looks like a provider key in the Job")

# 6
if labels.get("taipanbox.dev/agent-token") not in ("true", True):
    bad.append("the pod is not labelled taipanbox.dev/agent-token=true, so its network reaches no door")
if pod.get("automountServiceAccountToken") not in (False, "false"):
    bad.append("the pod mounts a service-account token for the Kubernetes API")
proj = [s.get("serviceAccountToken") for v in pod.get("volumes") or []
        for s in ((v.get("projected") or {}).get("sources") or []) if s.get("serviceAccountToken")]
if not proj or proj[0].get("audience") != "http://vouchryx:4310":
    bad.append("no projected workload token for vouchryx, so the agent has no way to its agent token")
res = [e.get("value") for c in cs for e in c.get("env") or [] if e.get("name") == "VOUCHRYX_AGENT_RESOURCE"]
if res != ["https://vouchryx.agent-stack.invalid"]:
    bad.append("VOUCHRYX_AGENT_RESOURCE is not the one audience vouchryx allows for an agent token")

# 7
sc = pod.get("securityContext") or {}
if sc.get("runAsNonRoot") not in (True, "true") or (sc.get("seccompProfile") or {}).get("type") != "RuntimeDefault":
    bad.append("the pod is not non-root under RuntimeDefault seccomp")
for c in cs:
    csc = c.get("securityContext") or {}
    if csc.get("allowPrivilegeEscalation") not in (False, "false") or csc.get("readOnlyRootFilesystem") not in (True, "true") \
            or (csc.get("capabilities") or {}).get("drop") != ["ALL"]:
        bad.append(f"container {c.get('name')} does not carry the baseline security context")
    if not ((c.get("resources") or {}).get("limits") or {}).get("memory"):
        bad.append(f"container {c.get('name')} has no memory limit")

if bad:
    for b in bad:
        print("FAIL " + b)
    print(f"{len(bad)} problem(s). See CLAUDE.md invariant 101.")
    sys.exit(1)
print("OK: the agent Job template is one run under one FUSE_RUN_ID put in at creation, calls only an in-cluster door "
      "with Claude Haiku 5.5 and no temperature, holds no provider key, gets its credential as an agent token, and carries the baseline.")
PY
