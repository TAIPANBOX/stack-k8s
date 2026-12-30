#!/usr/bin/env bash
# CLAUDE.md invariant 117: idryx gives every agent one risk level on the evidence this stack feeds it, writes each change to
# the bus as its one writer, and says which planes it did not look at.
#
# WHY
#
# `idryx serve` waits for six planes of evidence. A plane that counts and is never fed leaves every agent `unknown`; a plane
# declared out while it is fed hides what it says. With a journal named and no trust domain, or with sources read once,
# serve does not start. And a rise nobody's notifier can read is a rise nobody hears of.
#
#   A. The manifests: IDRYX_RISK_PLANES names the planes whose sources serve loads, no more and no fewer; each quiet journal
#      is loaded and the gateway's own is not among them; no --db and no --refresh 0; the journal and the domain come from
#      ConfigMap stack-site, both optional; the broker takes the console's address from there; the pinned idryx (1.6.0),
#      genaryx (0.4.0), heraldyx (0.11.0) and tokenfuse (1.39.0, the broker) know what they are given, and heraldyx reads the whole bus directory.
#      The record seal is trailryx-node 1.10.0 or later, which records a level, and imports the journal in a run of its own.
#   B. lib/site-facts.sh on a stand-in kubectl: the domain and the journal are written together or not at all, the
#      placeholder is no domain, a value is kept by a run that is not told it, an address a person could not open or trust
#      is not used, the planes restart once per change, and a run cut short restarts them the next time,
#      and a value planted in the ConfigMap is neither kept nor run.
#   C. The three launchers call it after the trust domain is patched, docs/running.md names every plane declared out, and
#      the job held-call reads a level off the bus of a real cluster.
#
# Who may write the file is scripts/bus-writers-are-separate.sh's. Scenarios: features/one-risk-level-per-agent.feature.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 2
fail=0
bad() { printf 'FAIL: %s\n' "$*"; fail=1; }

python3 - <<'PY' || fail=1
import os, re, subprocess, sys, tempfile
sys.path.insert(0, "scripts/lib")
import miniyaml
bad = []
load = lambda p: [d for d in miniyaml.load_all(open(p).read()) if isinstance(d, dict)]
def container(p, dep, name):
    d = next((d for d in load(p) if d.get("kind") == "Deployment" and d["metadata"]["name"] == dep), None)
    c = next((c for c in d["spec"]["template"]["spec"]["containers"] if c["name"] == name), None) if d else None
    if c is None:
        print(f"FAIL: A. {p} has no container {name} in Deployment {dep}: measured NOTHING"); sys.exit(1)
    return c
def newer(c, repo, least):
    m = re.search(rf"/{repo}:v(\d+)\.(\d+)\.(\d+)@sha256:[0-9a-f]{{64}}$", c["image"])
    if not m or tuple(map(int, m.groups())) < least:
        bad.append(f"A. {c['image'].split('@')[0]} is not {repo} {'.'.join(map(str, least))} or later, the first that knows its part of a risk level")
def ref(env, name, key):
    r = ((env.get(name) or {}).get("valueFrom") or {}).get("configMapKeyRef") or {}
    if (r.get("name"), r.get("key"), r.get("optional")) != ("stack-site", key, True):
        bad.append(f"A. {name} is not the optional key {key} of ConfigMap stack-site")

PLANE = {"tokenfuse": "spend_firewall", "agents": "registry", "aws_iam": "permissions", "gcp_iam": "permissions",
         "azure": "permissions", "egress": "egress", "mcp": "mcp", "skills": "skills"}
ALL = ["registry", "permissions", "spend_firewall", "egress", "mcp", "skills"]
i = container("manifests/10-planes.yaml", "idryx", "idryx")
args = [str(a) for a in i.get("args") or []]
env = {e["name"]: e for e in i.get("env") or []}
loads = [args[n + 1].split(":", 1) for n, a in enumerate(args[:-1]) if a == "--load"]
fed = {PLANE.get(s) for s, _ in loads} - {None}
if "--passports" in args: fed.add("registry")
named = {p.strip() for p in str(env.get("IDRYX_RISK_PLANES", {}).get("value", "")).split(",") if p.strip()}
if not named: bad.append("A. IDRYX_RISK_PLANES is not set, so all six planes count and no agent is ever `baseline`")
for p in sorted(named - fed): bad.append(f"A. the plane {p} counts and nothing loads it, so no agent is ever `baseline`")
for p in sorted(fed - named) if named else []: bad.append(f"A. the plane {p} is loaded and declared out, so what it says is not waited for")
files = {f.rsplit("/", 1)[-1] for _, f in loads}
quiet = {q.strip() for q in str(env.get("IDRYX_RISK_QUIET", {}).get("value", "")).split(",") if q.strip()}
for q in sorted(quiet - files): bad.append(f"A. the quiet journal {q} is not loaded")
if "tokenfuse.ndjson" in quiet: bad.append("A. the gateway's own journal is declared quiet, so a gateway that stopped writing leaves every agent as it was")
for f in sorted(f for f in files - quiet - {"tokenfuse.ndjson"} if f.endswith(".ndjson")):
    bad.append(f"A. {f} is loaded, is empty on many clusters and is not declared quiet, so its plane is not read there")
if any(a == "--db" or a.startswith("--db=") for a in args) or re.search(r"--refresh[= ]0", " ".join(args)):
    bad.append("A. serve reads its sources once (--db or --refresh 0), and does not start with a journal")
ref(env, "IDRYX_RISK_EVENTS", "risk_events"); ref(env, "IDRYX_TRUST_DOMAIN", "trust_domain")
newer(i, "idryx", (1, 6, 0))
newer(container("manifests/20-console.yaml", "genaryx-console", "console"), "genaryx", (0, 4, 0))
h = container("manifests/45-heraldyx.yaml", "heraldyx", "heraldyx")
newer(h, "heraldyx", (0, 11, 0))
if {e["name"]: e.get("value") for e in h["env"]}.get("HERALDYX_EVENTS") != "/var/lib/stack/events":
    bad.append("A. heraldyx does not read the whole bus directory, so idryx-risk.ndjson is not among what it reads")
seal = next((d for d in load("manifests/40-routines-and-secrets.yaml") if d.get("kind") == "CronJob" and d["metadata"]["name"] == "record-seal"), None)
if seal is None: print("FAIL: A. there is no CronJob record-seal: measured NOTHING"); sys.exit(1)
seal = seal["spec"]["jobTemplate"]["spec"]["template"]["spec"]["containers"][0]
newer(seal, "trailryx-node", (1, 10, 0))
# The job's own script over three files, with stand-ins that write down what they are asked.
with tempfile.TemporaryDirectory() as t:
    for n in ("tokenfuse", "idryx", "idryx-risk"): os.makedirs(t + "/bus", exist_ok=True); open(f"{t}/bus/{n}.ndjson", "w").close()
    os.mkdir(t + "/bin")
    for n in ("trailryx-node", "trailryx-verify"):
        open(f"{t}/bin/{n}", "w").write('#!/bin/sh\necho "$*" >>"$ASKED"\n'); os.chmod(f"{t}/bin/{n}", 0o755)
    subprocess.run(["sh", "-c", seal["args"][0]], capture_output=True, timeout=30,
                   env={"PATH": t + "/bin:/usr/bin:/bin", "ASKED": t + "/asked", "EVENTS_DIR": t + "/bus", "TRAILRYX_TRUST_DOMAIN": "acme.example"})
    runs = [re.findall(r"--file (\S+)", l) for l in (open(t + "/asked") if os.path.exists(t + "/asked") else []) if l.startswith("events ")]
    if any(len(r) != 1 for r in runs): bad.append("A. one run of the seal takes one file, and the job gives it another number")
    if sum(f"{t}/bus/idryx-risk.ndjson" in r for r in runs) != 1: bad.append("A. the seal does not import idryx-risk.ndjson once, so no level is in the record")
b = container("manifests/52-tokenfuse-mcp-broker.yaml", "tokenfuse-mcp-broker", "broker")
newer(b, "tokenfuse", (1, 39, 0))
ref({e["name"]: e for e in b["env"]}, "TOKENFUSE_APPROVAL_URL_BASE", "console_url")

for f in ("deploy.sh", "cloud/aws/deploy-aws.sh", "cloud/gcp/deploy-gcp.sh"):
    live = "\n".join(l for l in open(f).read().split("\n") if not l.lstrip().startswith("#"))
    patch, call = live.find('\\"TRAILRYX_TRUST_DOMAIN\\"'), re.search(r"^site_facts_settle ", live, re.M)
    if not call: bad.append(f"C. {f} never calls site_facts_settle, so no level reaches the bus")
    elif patch < 0 or call.start() < patch: bad.append(f"C. {f} calls site_facts_settle before it patches the trust domain")
    if '. "$ROOT/lib/site-facts.sh"' not in live: bad.append(f"C. {f} does not source lib/site-facts.sh")
doc = re.search(r"^## One risk level per agent\n(.*?)(?=^## )", open("docs/running.md").read(), re.M | re.S)
if not doc: bad.append("C. docs/running.md has no section 'One risk level per agent'")
for p in ALL if doc else []:
    if f"`{p}`" not in doc.group(1): bad.append(f"C. docs/running.md does not name the plane {p}")
said = open("lib/site-facts.sh").read()
for p in sorted(set(ALL) - named):
    if not re.search(rf"declared out:.*\b{p}\b", said): bad.append(f"C. the deploy does not tell the operator that {p} is declared out")
run = open("evidence/held-call-k3s/run.sh").read()
if "idryx-risk.ndjson" not in run or "risk-level.py taint" not in run or "risk-level.py asked" not in run: bad.append("C. the job held-call reads no level off the bus")
for x in bad: print("FAIL: " + x)
sys.exit(bool(bad))
PY

[ -f lib/site-facts.sh ] || { bad "B. there is no lib/site-facts.sh: measured NOTHING"; exit 1; }
W="$(mktemp -d)" || exit 2
trap 'rm -rf "$W"' EXIT
export W
# A stand-in for the cluster: stack-site is a file per key, a restart is a line, and the pods that exist are named in $HAVE.
cat >"$W/cluster.sh" <<'SH'
set -euo pipefail
die() { echo "!! $*" >&2; exit 1; }
note() { echo "   $*"; }
# As a launcher's k_: the one string is a command line for a shell.
k_() { eval "kubectl $1"; }
kubectl() {
  local all="$*" k d
  case "$all" in
    *"get configmap stack-wiring"*) printf '%s' "$WIRING" ;;
    *"get configmap stack-site"*) k="${all##*.data.}"; k="${k%%\}*}"; cat "$W/site/$k" 2>/dev/null || true ;;
    *"apply -f -") W="$W" python3 -c '
import os, re, sys
d = os.environ["W"] + "/site"; os.makedirs(d, exist_ok=True)
for f in os.listdir(d): os.remove(d + "/" + f)
for k, v in re.findall(r"^  (trust_domain|risk_events|console_url|applied): \"(.*)\"$", sys.stdin.read(), re.M): open(d + "/" + k, "w").write(v)' ;;
    *"get deployment "*) d="${all##*deployment }"; d="${d%% *}"; case " $HAVE " in *" $d "*) echo "deployment.apps/$d" ;; esac ;;
    *"rollout restart"*) [ "${CUT:-}" != 1 ] || return 1; echo "${all##*/}" >>"$W/restarts" ;;
    *) echo "unexpected: $*" >&2; return 1 ;;
  esac
}
. lib/site-facts.sh
site_facts_settle "$ADDRESS"
SH
settle() { # [NAME=VALUE...]: what was said is in $out, how it ended in $rc
  : >"$W/restarts"
  out="$(env TRUST_DOMAIN= WIRING=set-me.invalid HAVE="idryx tokenfuse-mcp-broker" ADDRESS= "$@" bash "$W/cluster.sh" 2>&1)"; rc=$?
}
has() { [ -f "$W/site/$1" ] && cat "$W/site/$1"; return 0; }
is() { # WHAT WANTED GOT
  [ "$2" = "$3" ] || bad "B. $1: '$3', not '$2'. It said: $out"
}
restarts() { tr '\n' ' ' <"$W/restarts"; }
BUS=/var/lib/stack/events/idryx-risk.ndjson

settle; is "a first deploy with no domain ends" 0 "$rc"
is "the placeholder names no journal" "" "$(has risk_events)$(has trust_domain)"
grep -q 'not on the bus' <<<"$out" || bad "B. a deploy with no domain does not say that the levels are not on the bus"
settle TRUST_DOMAIN=acme.example ADDRESS=https://console.acme.example/
is "the domain" acme.example "$(has trust_domain)"; is "the journal beside it" "$BUS" "$(has risk_events)"
is "the address, without its last slash" https://console.acme.example "$(has console_url)"
is "each plane restarts once" "idryx tokenfuse-mcp-broker " "$(restarts)"
settle; is "a run that is not told keeps the domain" acme.example "$(has trust_domain)"
is "and the address" https://console.acme.example "$(has console_url)"; is "and restarts nothing" "" "$(restarts)"
settle WIRING=site.example HAVE=idryx; is "a domain patched into stack-wiring by hand" site.example "$(has trust_domain)"
is "a cluster with no broker" "idryx " "$(restarts)"
settle TRUST_DOMAIN=cut.example CUT=1; [ "$rc" != 0 ] || bad "B. a restart that failed ends the deploy green"
settle TRUST_DOMAIN=cut.example; is "the run after a cut one restarts them" "idryx tokenfuse-mcp-broker " "$(restarts)"
settle TRUST_DOMAIN=Acme.Example; is "a domain idryx refuses writes no journal" "" "$(has risk_events)$(has trust_domain)"
is "and the deploy goes on" 0 "$rc"
for a in http://console.acme.example http://localhost:17420 https://console.acme.example/genaryx https://u:p@console.acme.example 'https://c.example?x=1'; do
  settle TRUST_DOMAIN=acme.example ADDRESS="$a"; is "the address $a is not used" "" "$(has console_url)"
done
# What somebody else put in the ConfigMap is judged as what the operator gave, and no value is a part of a command line.
planted="https://c.example'; touch $W/ran; echo '"
for k in console_url trust_domain applied; do
  settle TRUST_DOMAIN=acme.example ADDRESS=https://console.acme.example; printf '%s' "$planted" >"$W/site/$k"
  settle; [ ! -e "$W/ran" ] || bad "B. a planted $k is run as a command"
  rm -f "$W/ran"
  grep -rqF "$planted" "$W/site" && bad "B. a planted $k is kept"
done
settle TRUST_DOMAIN=acme.example ADDRESS=https://console.acme.example:8443; is "a port is" https://console.acme.example:8443 "$(has console_url)"

[ "$fail" = 0 ] || exit 1
echo "OK: the-risk-level-reaches-the-bus (invariant 117): idryx counts the planes it is fed, writes levels under a known domain only, the broker sends people to a known https console, and the deploy says what was not looked at"
