#!/usr/bin/env bash
# CLAUDE.md invariant 38: the countries whose personal numbers are looked for are one file, off until an operator gives
# it, and every gateway door and the MCP broker read the same one.
#
# WHAT IT HOLDS
#
#   A. every Deployment under manifests/ that sets a PII mode is a door lib/pii-config.sh knows, with its container and the
#      variable that door reads, and runs tokenfuse v1.42.0 or later: an older one passes over the file without a word.
#      No manifest names the file, so a cluster that was given none renders as before.
#   B. lib/pii-config.sh, run with a stand-in for kubectl: with no flag and no file kept it changes nothing; a file goes
#      into ConfigMap tokenfuse-pii-config on stdin, and each door that is there gets the same read-only mount, its
#      variable and the file's sha256 on its pod template, so a changed file rolls the pods; a run without the flag keeps
#      the file; `off` takes it from the doors before the ConfigMap goes; a door that refuses the file ends the run.
#      The ConfigMap is built from the bytes that were judged, whatever happens to the file later in the run. The sha256
#      is given to every door on every run, so a run cut short after the ConfigMap is finished by the next one.
#   C. the check: a file that is missing, empty, over 256 KiB or no JSON object is refused. Nothing prints what a file holds.
#   D. every deploy path takes --pii-config, checks it before its first apply and settles it after the Bedrock door.
#
# It refuses to report OK when it measured nothing: no door, no library, no deploy path.
#
# Scenarios: features/an-operator-turns-countries-on.feature. Teeth: scripts/gates-have-teeth.sh, "pii-config: ...".
set -euo pipefail
cd "$(dirname "$0")/.."
exec python3 - <<'PY'
import hashlib, json, os, pathlib, re, shutil, subprocess, sys, tempfile, atexit

LIB = "lib/pii-config.sh"
VAR = {"TOKENFUSE_DLP_PII": "TOKENFUSE_PII_CONFIG", "TOKENFUSE_MCP_DLP_PII": "TOKENFUSE_MCP_PII_CONFIG"}
bad = []
if not os.path.exists(LIB):
    print(f"FAIL: there is no {LIB}, so this measured NOTHING. See CLAUDE.md invariant 38.")
    sys.exit(1)

# --- A
doors = {}
for path in sorted(pathlib.Path("manifests").glob("*.yaml")):
    for doc in re.split(r"(?m)^---\s*$", path.read_text()):
        doc = "\n".join(l for l in doc.split("\n") if not l.lstrip().startswith("#"))
        if "PII_CONFIG" in doc:
            bad.append(f"{path} names the file of countries, so a cluster that was given none is changed")
        kind, name = re.search(r"(?m)^kind:\s*(\S+)", doc), re.search(r"(?m)^metadata:\s*\{?\s*(?:\n\s+)?name:\s*([\w-]+)", doc)
        for mode, var in VAR.items():
            at = re.search(r"name:\s*" + mode + r"\b", doc)
            if not at:
                continue
            what = f"{path}: {kind and kind.group(1)} {name and name.group(1)}"
            if not kind or kind.group(1) != "Deployment" or not name:
                bad.append(what + " sets a PII mode and is no Deployment this gate can read")
                continue
            starts = [m for m in re.finditer(r"(?m)^ {8}- (?:\{ *)?name:\s*([\w-]+)", doc) if m.start() < at.start()]
            image = [m for m in re.finditer(r"image:\s*\S*/tokenfuse:v(\d+)\.(\d+)\.(\d+)@", doc) if m.start() < at.start()]
            doors[name.group(1)] = (starts[-1].group(1) if starts else "?", var)
            if not image or tuple(map(int, image[-1].groups())) < (1, 42, 0):
                bad.append(what + " runs a tokenfuse before v1.42.0, which passes over the file without a word")
if set(v for _, v in doors.values()) != set(VAR.values()):
    print("FAIL: no gateway or no MCP broker sets a PII mode under manifests/, so this measured NOTHING. See CLAUDE.md invariant 38.")
    sys.exit(1)

# --- B and C
work = tempfile.mkdtemp(prefix="pii-config-")
atexit.register(shutil.rmtree, work, True)
SECRET = "allowed-value-of-somebody"
STUB = r'''
say() { printf 'say: %s\n' "$*"; }; note() { printf 'note: %s\n' "$*"; }; die() { printf 'die: %s\n' "$*"; exit 1; }
k_() {
  printf '%s\n' "$*" >>"$W/calls"
  case "$*" in
    *"get configmap tokenfuse-pii-config"*) printf '%s' "${KEPT:-}" ;;
    *"get deployment "*) case " $THERE " in *" $(sed 's/.*get deployment \([^ ]*\).*/\1/' <<<"$*") "*) echo deployment.apps/x ;; esac ;;
    *"-f -"*|*/dev/stdin*) { printf '%s\n' "=== $*"; cat; printf '\n'; } >>"$W/stdin" ;;
    *"rollout status"*) return "${ROLL:-0}" ;;
    *" logs "*) printf '%s\n' "${LOGS:-}" ;;
  esac
}
'''


def run(body, conf="", there=None, **env):
    for f in ("calls", "stdin"):
        open(os.path.join(work, f), "w").close()
    e = {"PATH": os.environ["PATH"], "W": work, "THERE": " ".join(sorted(doors) if there is None else there), "PII_CONFIG": conf, **env}
    r = subprocess.run(["bash", "-c", "set -euo pipefail\n" + STUB + f". {LIB}\n" + body], env=e, capture_output=True, text=True)
    out, calls, stdin = r.stdout + r.stderr, open(os.path.join(work, "calls")).read(), open(os.path.join(work, "stdin")).read()
    if SECRET in out or SECRET in calls:
        bad.append("what the file holds is printed, or stands in an argument")
    sent = [(head, json.loads(text)) for head, text in re.findall(r"=== (.*)\n(.*)\n", stdin)]
    return r.returncode, out, calls, sent


def put(name, text):
    p = os.path.join(work, name)
    open(p, "w").write(text)
    return p


good = put("good.json", '{"version":1,"packs":{"de":"mask"},"allow":[{"kind":"pii_email","values":["%s"]}]}\n' % SECRET)
sha = hashlib.sha256(open(good, "rb").read()).hexdigest()


def judged(sent, want, when):
    got = {}
    for head, p in sent:
        m = re.search(r"patch deployment ([\w-]+) ", head)
        if m:
            t = p["spec"]["template"]
            c = t["spec"]["containers"][0]
            got[m.group(1)] = (c["name"], c["env"][0]["name"])
            on = (t["metadata"]["annotations"] == {"taipanbox.dev/pii-config-sha256": want}
                  and c["env"][0].get("value") == "/etc/tokenfuse/pii/pii.json"
                  and c["volumeMounts"] == [{"name": "pii-config", "mountPath": "/etc/tokenfuse/pii", "readOnly": True}]
                  and t["spec"]["volumes"] == [{"name": "pii-config", "configMap": {"name": "tokenfuse-pii-config"}}])
            gone = (t["metadata"]["annotations"] == {"taipanbox.dev/pii-config-sha256": None}
                    and all(x[0].get("$patch") == "delete" for x in (c["env"], c["volumeMounts"], t["spec"]["volumes"])))
            if not (on if want else gone):
                bad.append(f"{when}: {m.group(1)} is not {'given the file, read only, with its sha256 on the pod template' if want else 'freed of it'}")
    for d, v in sorted(doors.items()):
        if got.get(d) != v:
            bad.append(f"{when}: {d} (container {v[0]}) is not given {v[1]}")


def configmap(sent, text, when):
    cm = [p for h, p in sent if "apply --server-side" in h]
    if len(cm) != 1 or cm[0]["metadata"]["name"] != "tokenfuse-pii-config" or cm[0]["data"] != {"pii.json": text} \
            or cm[0]["metadata"]["annotations"] != {"taipanbox.dev/pii-config-sha256": hashlib.sha256(text.encode()).hexdigest()}:
        bad.append(f"{when}: ConfigMap tokenfuse-pii-config is not the bytes that were judged, with their sha256")


both = "pii_config_check; pii_config_settle"
rc, out, calls, sent = run(both)
if rc or sent or re.search(r"apply|patch|delete|rollout", calls):
    bad.append("no flag and no file kept, and the cluster was changed: " + out.strip()[:200])

text = open(good).read()
rc, out, calls, sent = run(both, good)
if rc:
    bad.append("a usable file is not taken: " + out.strip()[:200])
configmap(sent, text, "a file given")
judged(sent, sha, "a file given")

# the file changes after it was judged, to one that is JSON too
moving = put("moving.json", text)
rc, out, calls, sent = run(f"pii_config_check; echo '{{\"version\":2}}' > '{moving}'; pii_config_settle", moving)
if rc:
    bad.append("a file that changed after it was judged ends the run: " + out.strip()[:200])
configmap(sent, text, "the file changed after it was judged")
judged(sent, sha, "the file changed after it was judged")

# the run before was cut short after the ConfigMap was written: the cluster holds the new sha256, the doors do not
for conf in ("", good):
    rc, out, calls, sent = run(both, conf, KEPT=sha)
    when = "a run cut short after the ConfigMap, then one " + ("with the flag" if conf else "without it")
    if rc or "delete" in calls or (not conf and "apply" in calls):
        bad.append(when + ": the file is not kept: " + out.strip()[:200])
    judged(sent, sha, when)
    if not conf and "kept" not in out:
        bad.append("a run without the flag does not say that it kept the file")

rc, out, calls, sent = run(both, "off", KEPT=sha)
judged(sent, None, "off")
if rc or not 0 <= calls.rfind("patch deployment") < calls.find("delete configmap tokenfuse-pii-config"):
    bad.append("off does not free the doors and then delete the ConfigMap: " + out.strip()[:200])

rc, out, calls, sent = run(both, good, there=["tokenfuse-gateway"])
if rc or [h for h, _ in sent if "patch" in h and "deployment tokenfuse-gateway " not in h]:
    bad.append("a door this cluster does not run stops the run or is patched: " + out.strip()[:200])

why = "tokenfuse: refusing to start: TOKENFUSE_PII_CONFIG /etc/tokenfuse/pii/pii.json: packs: there is no pack `xx`"
for kept in ("", sha):
    rc, out, calls, sent = run(both, good, ROLL="1", LOGS=why, KEPT=kept)
    if rc == 0 or "refuses the file of countries" not in out:
        bad.append("a door that refuses the file does not end the run with the reason")
rc, out, calls, sent = run(both, good, ROLL="1")
if rc:
    bad.append("a slow start with no refusal in the log ends the run")

for what, conf in (("a file that is not there", os.path.join(work, "nowhere.json")), ("a directory", work), ("an empty file", put("e", "")),
                   ("a file that is no JSON", put("cut", '{"allow":"%s"' % SECRET)), ("a JSON list", put("list", '["%s"]' % SECRET)),
                   ("NaN", put("nan", '{"version":NaN}')), ("a file over 256 KiB", put("long", '{"version":1}' + " " * 262144))):
    rc, out, calls, sent = run("pii_config_check", conf)
    if rc == 0:
        bad.append(f"{what} is taken")
    elif "die: --pii-config " not in out or "nothing has been installed" not in out:
        bad.append(f"{what} is refused in other words: {out.strip()[:200]}")

# --- D
paths = 0
for path in sorted(pathlib.Path(".").rglob("*.sh")):
    if ".git" in path.parts or "scripts" in path.parts:
        continue
    s = "\n".join(l for l in path.read_text().split("\n") if not l.lstrip().startswith("#"))
    first = re.search(r'k_ "apply -k[^"]*manifests"', s)
    if not first:
        continue
    paths += 1
    if not re.search(r'(?m)^\s*--pii-config\) PII_CONFIG="\$2"; shift 2 ;;', s):
        bad.append(f"{path} does not take --pii-config")
    if '. "$ROOT/lib/pii-config.sh"' not in s:
        bad.append(f"{path} does not source {LIB}")
    chk, door, stl = (re.search(r"(?m)^" + w, s) for w in ("pii_config_check$", "bedrock_door_settle ", "pii_config_settle$"))
    if not chk or chk.start() > first.start():
        bad.append(f"{path} does not check the file before its first apply")
    if not stl or not door or not first.start() < door.start() < stl.start():
        bad.append(f"{path} does not settle the file after the Bedrock door, so a door made by this run has none")
if not paths:
    bad.append("no deploy path applies the manifests, so this measured NOTHING about --pii-config")

bad = list(dict.fromkeys(bad))
for b in bad:
    print("FAIL: " + b)
if bad:
    print(f"{len(bad)} problem(s). See CLAUDE.md invariant 38.")
    sys.exit(1)
print(f"OK: {', '.join(sorted(doors))} read one file of countries, off until --pii-config names it; kept without the flag, ended by off, "
      f"a changed one rolls the pods; {paths} deploy path(s) check it before their first apply.")
PY
