#!/usr/bin/env bash
# CLAUDE.md invariant 38: the countries whose personal numbers are looked for are one file, off until an operator gives
# it, and every gateway door and the MCP broker read the same one.
#
# WHAT IT HOLDS
#
#   A. every Deployment under manifests/ that sets a PII mode is a door lib/pii-config.sh knows, with its container and the
#      variable that door reads, and runs tokenfuse v1.42.0 or later: an older one passes over the file without a word.
#      No manifest names the file, so a cluster that was given none renders as before.
#   B. lib/pii-config.sh, run with a stand-in for kubectl. With no flag, no door that names a file and no ConfigMap left it
#      changes nothing. A file goes on stdin into an immutable ConfigMap named by what it holds, and each door that is there
#      gets the same read-only mount of it, its variable and the file's sha256 on its pod template, so a changed file rolls
#      the pods and a pod that restarts reads the file it started with. The ConfigMap is built from the bytes that were
#      judged, whatever happens to the file later in the run.
#      A run without the flag goes by the doors, never by a ConfigMap: the file of the gateway door is kept and given to a
#      door that has none; with none on any door nothing is kept, so an `off` that was cut short stays off; a door that
#      names a file the gateway door does not stops the run. A name or a sha256 this deploy did not write stops it too.
#      A door that refuses the file ends the run, with every door put back on what it had and both ConfigMaps in place.
#      Only when every door came up do the ConfigMaps no door names go, and never one of another name.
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
    *"get configmap"*) printf '%s\n' ${MAPS:-} ;;
    *"get deployment "*) local n; n="$(sed 's/.*get deployment \([^ ]*\).*/\1/' <<<"$*")"
      case " $THERE " in *" $n "*) printf '%s|%s' "$n" "$(sed -n "s/^$n=//p" <<<"${HAVE:-}")"; case "${HAVE:-}" in *"$n="*) ;; *) printf '|' ;; esac ;; esac ;;
    *"-f -"*|*/dev/stdin*) { printf '%s\n' "=== $*"; cat; printf '\n'; } >>"$W/stdin" ;;
    *"rollout status"*) return "${ROLL:-0}" ;;
    *" logs "*) printf '%s\n' "${LOGS:-}"; return "${LOGRC:-0}" ;;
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
    try:
        sent = [(head, json.loads(text)) for head, text in re.findall(r"=== (.*)\n(.*)\n", stdin)]
    except ValueError:
        bad.append("what is sent to the cluster is no JSON")
        sent = []
    return r.returncode, out, calls, sent


def put(name, text):
    p = os.path.join(work, name)
    open(p, "w").write(text)
    return p


good = put("good.json", '{"version":1,"packs":{"de":"mask"},"allow":[{"kind":"pii_email","values":["%s"]}]}\n' % SECRET)
sha = hashlib.sha256(open(good, "rb").read()).hexdigest()


def named(sha):
    return "tokenfuse-pii-config-" + sha[:12]


OLD, OTHER = hashlib.sha256(b"the file before").hexdigest(), hashlib.sha256(b"another").hexdigest()
FOREIGN = ["configmap/tokenfuse-pii-config-notes", "configmap/kube-root-ca.crt", "configmap/x-" + named(OLD)]


def have(**by):   # what each door names: one sha256 for all, or door=sha256
    return "\n".join(f"{d}={named(v)}|{v}" for d, v in by.items() if v)


def every(sha):
    return {d: sha for d in doors}


def maps(*shas):
    return " ".join(FOREIGN + ["configmap/" + named(s) for s in shas])


def deleted(calls):
    return sorted(re.findall(r"delete configmap (\S+)", calls))


def judged(sent, want, when):   # by the last patch of each door
    got, last = {}, {}
    for head, p in sent:
        if "patch deployment" in head:
            last[head] = p
    for head, p in last.items():
        m = re.search(r"patch deployment ([\w-]+) ", head)
        if m:
            t = p["spec"]["template"]
            c = t["spec"]["containers"][0]
            got[m.group(1)] = (c["name"], c["env"][0]["name"])
            on = (t["metadata"]["annotations"] == {"taipanbox.dev/pii-config-sha256": want}
                  and c["env"][0].get("value") == "/etc/tokenfuse/pii/pii.json"
                  and c["volumeMounts"] == [{"name": "pii-config", "mountPath": "/etc/tokenfuse/pii", "readOnly": True}]
                  and t["spec"]["volumes"] == [{"name": "pii-config", "configMap": {"name": named(want or "")}}])
            gone = (t["metadata"]["annotations"] == {"taipanbox.dev/pii-config-sha256": None}
                    and all(x[0].get("$patch") == "delete" for x in (c["env"], c["volumeMounts"], t["spec"]["volumes"])))
            if not (on if want else gone):
                bad.append(f"{when}: {m.group(1)} is not {'given the file, read only, with its sha256 on the pod template' if want else 'freed of it'}")
    for d, v in sorted(doors.items()):
        if got.get(d) != v:
            bad.append(f"{when}: {d} (container {v[0]}) is not given {v[1]}")


def configmap(sent, text, when):
    cm = [p for h, p in sent if "apply --server-side" in h]
    if len(cm) != 1 or cm[0]["metadata"]["name"] != named(hashlib.sha256(text.encode()).hexdigest()) or cm[0].get("immutable") is not True or cm[0]["data"] != {"pii.json": text} \
            or cm[0]["metadata"]["annotations"] != {"taipanbox.dev/pii-config-sha256": hashlib.sha256(text.encode()).hexdigest()}:
        bad.append(f"{when}: the ConfigMap is not the bytes that were judged, immutable and named by their sha256")


both = "pii_config_check; pii_config_settle"
rc, out, calls, sent = run(both, MAPS=maps())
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

# the same file again, a file in place of another, and that after a run cut short between the ConfigMap and the doors
for before, left, when in ((sha, [sha], "the same file again"), (OLD, [OLD, sha], "a run cut short after the ConfigMap"), (OLD, [OLD], "a file in place of another")):
    rc, out, calls, sent = run(both, good, HAVE=have(**every(before)), MAPS=maps(*left))
    judged(sent, sha, when)
    if rc or deleted(calls) != ([] if before == sha else [named(OLD)]) or before != sha and calls.find("delete ") < calls.rfind("rollout status"):
        bad.append("the ConfigMap of the file before does not go once every door came up, or another one goes: " + str(deleted(calls)))
if "on tokenfuse-gateway tokenfuse-gateway-bedrock tokenfuse-mcp-broker" not in out or "--pii-mode is off" in out:
    bad.append("the run does not say which doors were given the file: " + out.strip()[:200])
rc, out, calls, sent = run(both, good, there=["tokenfuse-gateway"], PII_MODE="off")
if "--pii-mode is off" not in out or "broker" in out:
    bad.append("the run says that countries are looked for where the PII mode is off, or names a door that is not there: " + out.strip()[:200])

# without the flag the doors say what is kept, and a door made since, or one a cut run did not reach, is given it
for when, on in (("a run without the flag", every(OLD)), ("a door made since", {"tokenfuse-gateway": OLD})):
    rc, out, calls, sent = run(both, HAVE=have(**on), MAPS=maps(OLD, OTHER))
    if rc or "apply" in calls or deleted(calls) != [named(OTHER)] or "kept" not in out:
        bad.append(when + ": the file is not kept, or the run does not say so: " + out.strip()[:200])
    judged(sent, OLD, when)

# a run that was cut short: `off` after the doors, a first file before the doors
rc, out, calls, sent = run(both, MAPS=maps(OLD))
if rc or sent or deleted(calls) != [named(OLD)]:
    bad.append("no door names a file, and one that a cut run left is given back or stays: " + out.strip()[:200])
# doors that disagree: `off` or another file reached the gateway door and not the rest
for when, on in (("off was cut short between two doors", {"tokenfuse-mcp-broker": OLD}),
                 ("a new file was cut short between two doors", {**every(OLD), "tokenfuse-gateway": OTHER})):
    rc, out, calls, sent = run(both, HAVE=have(**on), MAPS=maps(OLD, OTHER))
    if rc == 0 or sent or deleted(calls) or "once more" not in out:
        bad.append(when + ", and a run without the flag guesses: " + out.strip()[:200])
    for conf in (good, "off"):
        rc, out, calls, sent = run(both, conf, HAVE=have(**on), MAPS=maps(OLD, OTHER))
        judged(sent, sha if conf == good else None, when + ", then the flag is given again")
        if rc or deleted(calls) != sorted([named(OLD), named(OTHER)]):
            bad.append(when + ", and the flag given again does not end it: " + out.strip()[:200])

# what is read from the cluster goes into a patch
for what, state in (("sha256", named(OLD) + '|x"},"labels":{"plane":"injected'), ("name", 'x"}},{"name":"y|' + OLD), ("pair", named(OTHER) + "|" + OLD)):
    rc, out, calls, sent = run(both, HAVE="tokenfuse-gateway=" + state)
    if rc == 0 or sent or "did not write" not in out:
        bad.append(f"a {what} this deploy did not write is taken from the cluster into a patch: " + out.strip()[:200])
    rc, out, calls, sent = run(both, "off", HAVE="tokenfuse-gateway=" + state)
    judged(sent, None, f"off, with a {what} this deploy did not write")
    if rc:
        bad.append(f"off does not end a file with a {what} this deploy did not write: " + out.strip()[:200])

rc, out, calls, sent = run(both, "off", HAVE=have(**every(OLD)), MAPS=maps(OLD))
judged(sent, None, "off")
if rc or deleted(calls) != [named(OLD)] or not 0 <= calls.rfind("patch deployment") < calls.rfind("rollout status") < calls.find("delete configmap"):
    bad.append("off does not free the doors and then delete the ConfigMap: " + out.strip()[:200])

rc, out, calls, sent = run(both, good, there=["tokenfuse-gateway"])
if rc or [h for h, _ in sent if "patch" in h and "deployment tokenfuse-gateway " not in h]:
    bad.append("a door this cluster does not run stops the run or is patched: " + out.strip()[:200])

why = "tokenfuse: refusing to start: TOKENFUSE_PII_CONFIG /etc/tokenfuse/pii/pii.json: packs: there is no pack `xx`"
for before in (None, OLD):
    rc, out, calls, sent = run(both, good, ROLL="1", LOGS=why, LOGRC="1", HAVE=have(**every(before)), MAPS=maps(*[OLD] if before else []))
    if rc == 0 or "refuses the file of countries" not in out:
        bad.append("a door that refuses the file does not end the run with the reason")
    if deleted(calls):
        bad.append("a door refuses the file, and a file an old pod mounts is deleted")
    judged(sent, before, "a refused file, and a pod that starts now would read it")
# the refused file is all there is to go back to
rc, out, calls, sent = run(both, HAVE=have(**every(OLD)), ROLL="1", LOGS=why)
if rc == 0 or "Put back" in out or "Still on the refused file: tokenfuse-gateway tokenfuse-gateway-bedrock tokenfuse-mcp-broker" not in out:
    bad.append("the kept file is refused and the run does not say that the doors are still on it: " + out.strip()[:200])
for conf in (good, "off"):
    rc, out, calls, sent = run(both, conf, ROLL="1", LOGS=why if conf == "off" else "", HAVE=have(**every(OLD)), MAPS=maps(OLD))
    if rc or deleted(calls):
        bad.append("a slow start ends the run, or the file an old pod still mounts is deleted: " + out.strip()[:200])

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
print(f"OK: {', '.join(sorted(doors))} read one file of countries, off until --pii-config names it; kept without the flag, ended by off, put back when a door refuses it, "
      f"a changed one rolls the pods; {paths} deploy path(s) check it before their first apply.")
PY
