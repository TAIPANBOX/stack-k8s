#!/usr/bin/env bash
#
# Enforces CLAUDE.md invariant 100: the Bedrock door is opt-in, a gateway like the first in every hardened
# setting, on keys and a map of its own, with its own traces, stream and FOCUS folder, which the FinOps
# console reads, and its provider key only ever a file.
#
#   A. manifests/61-tokenfuse-gateway-bedrock.yaml is not in the kustomization, so a default deploy renders
#      nothing of it. Its gateway runs the first gateway's image by tag and digest and carries every hardened
#      setting at the first gateway's value; it serves the OpenAI wire in front of Bedrock's endpoint in
#      eu-central-1; it reads its provider key as a file from the Secret gateway-bedrock-upstream-key and its
#      client keys and map from objects of its own; it admits no static key; it writes traces/gateway-bedrock
#      and tokenfuse-openai.ndjson; its issuer is the site's one (invariant 99); it runs as 20011 with no
#      service-account token, the first gateway's security context and a memory limit; its focus-export
#      writes focus/gateway-bedrock; a NetworkPolicy draws its egress.
#   B. The bus owner makes tokenfuse-openai.ndjson for 20011 and focus/gateway-bedrock, 20011 2775.
#   C. The costcrew console reads that folder through COSTCREW_FOCUS_DIR_BEDROCK, never the flag
#      -focus-dir-bedrock (v0.11.0 stops on an unknown flag), and waits for the folder.
#   D. lib/bedrock-door.sh, run against a stub kubectl: off removes a door left behind and touches nothing
#      else; on with no key and no Secret stops before anything is written; on with a key file makes the
#      Secret on stdin, mints the door's client key, writes its map, applies the manifest and moves the
#      run's ceiling, firewall and PII mode onto it; a re-run keeps both Secrets; the key is never printed
#      or an argument; a key file without the flag is refused.
#   E. Each launcher parses both flags, sources the library, checks before it installs and settles after
#      the kustomization; docs/gateway.md names the three models.
#
# It refuses to report OK when the manifest, the library or the first gateway is gone.

set -uo pipefail
cd "$(dirname "$0")/.."

python3 - <<'PY'
import os, re, subprocess, sys, tempfile
sys.path.insert(0, "scripts/lib")
import miniyaml

M61 = "manifests/61-tokenfuse-gateway-bedrock.yaml"
LIB = "lib/bedrock-door.sh"
bad = []

def fail(msg):
    bad.append(msg)

for need in (M61, LIB, "manifests/10-planes.yaml"):
    if not os.path.exists(need):
        print(f"FAIL {need} is absent, so the Bedrock door is measured NOTHING")
        sys.exit(1)

def docs(path):
    out = []
    for part in re.split(r"(?m)^---[ \t]*$", open(path).read()):
        if re.search(r"(?m)^kind:", part):
            out.extend(d for d in miniyaml.load_all(part) if d)
    return out

def deployment(path, name):
    for d in docs(path):
        if d.get("kind") == "Deployment" and (d.get("metadata") or {}).get("name") == name:
            return d
    return None

def container(dep, name):
    for c in dep["spec"]["template"]["spec"].get("containers") or []:
        if c.get("name") == name:
            return c
    return None

def env(c):
    out = {}
    for e in c.get("env") or []:
        out[e["name"]] = e
    return out

def val(e):
    return None if e is None else e.get("value")

# --- A ---------------------------------------------------------------------------------------------
kust = open("manifests/kustomization.yaml").read()
if "61-tokenfuse-gateway-bedrock" in "\n".join(l for l in kust.splitlines() if not l.lstrip().startswith("#")):
    fail("manifests/kustomization.yaml lists the Bedrock door, so every default deploy runs it: it is opt-in")

main = deployment("manifests/10-planes.yaml", "tokenfuse-gateway")
door = deployment(M61, "tokenfuse-gateway-bedrock")
if main is None or door is None:
    print("FAIL the first gateway or the Bedrock door Deployment is gone, so the door is measured NOTHING")
    sys.exit(1)
mg, dg = container(main, "gateway"), container(door, "gateway")
if mg is None or dg is None:
    print("FAIL a gateway container is gone, so the door is measured NOTHING")
    sys.exit(1)
me, de = env(mg), env(dg)

if dg.get("image") != mg.get("image"):
    fail(f"the door runs {dg.get('image')}, not the first gateway's {mg.get('image')}")
if dg.get("command") != mg.get("command") or dg.get("args"):
    fail("the door's gateway container does not start the gateway binary the way the first does")

HARDENED = ["TOKENFUSE_FIREWALL", "TOKENFUSE_DLP_PII", "TOKENFUSE_MAX_RUN_BUDGET_USD", "TOKENFUSE_DLP",
            "TOKENFUSE_REQUIRE_RUN_ID", "TOKENFUSE_MODE", "TOKENFUSE_CACHE", "TOKENFUSE_IDENTITY_STRICT",
            "TOKENFUSE_PROFILE", "TOKENFUSE_AGENT_TOKENS", "TOKENFUSE_WARDRYX_MODE", "TOKENFUSE_WARDRYX_URL",
            "TOKENFUSE_WARDRYX_FAILMODE", "TOKENFUSE_WARDRYX_TIMEOUT_MS", "TOKENFUSE_WARDRYX_CACHE_TTL_MS",
            "TOKENFUSE_DELEGATION_AUDIENCE", "TOKENFUSE_DELEGATION_JWKS", "TOKENFUSE_DELEGATION_REVOCATIONS",
            "TOKENFUSE_DELEGATION_REVOCATIONS_FAILMODE", "TOKENFUSE_DELEGATION_REVOCATIONS_MAX_AGE_SECS",
            "TOKENFUSE_DELEGATION_REVOCATIONS_INTERVAL_MS"]
for n in HARDENED:
    if n not in me:
        fail(f"the first gateway no longer sets {n}, so the door's {n} is measured NOTHING")
    elif de.get(n) != me[n]:
        fail(f"the door's {n} is {val(de.get(n))!r}, not the first gateway's {val(me[n])!r}")
for n in ("TOKENFUSE_ADMIN_KEYS", "TOKENFUSE_DECLASSIFY_KEY", "TOKENFUSE_WARDRYX_KEY", "TOKENFUSE_CLOUD_KEY",
          "TOKENFUSE_DELEGATION_ISSUER"):
    if de.get(n) != me.get(n):
        fail(f"the door's {n} is not read from where the first gateway reads it")

if val(de.get("TOKENFUSE_WIRE")) != "openai":
    fail("the door does not declare TOKENFUSE_WIRE=openai")
if val(de.get("TOKENFUSE_UPSTREAM")) != "https://bedrock-runtime.eu-central-1.amazonaws.com/openai/v1/chat/completions":
    fail(f"the door's upstream is {val(de.get('TOKENFUSE_UPSTREAM'))!r}, not Bedrock's OpenAI endpoint in eu-central-1")
if "TOKENFUSE_AGENT_TOKENS_STATIC_KEYS" in de:
    fail("the door names static keys: it admits an agent's token alone")
if val(de.get("TOKENFUSE_DATA_DIR")) != "/var/lib/stack/traces/gateway-bedrock":
    fail("the door's traces are not traces/gateway-bedrock")
if val(de.get("TOKENFUSE_EVENTS_PATH")) != "/var/lib/stack/events/tokenfuse-openai.ndjson":
    fail("the door does not write tokenfuse-openai.ndjson, the stem heraldyx takes from a second gateway")
ck = (de.get("TOKENFUSE_CLIENT_KEYS") or {}).get("valueFrom", {}).get("secretKeyRef", {})
if ck.get("name") != "gateway-bedrock-client-keys" or ck.get("optional") in (True, "true"):
    fail("the door does not read required client keys from gateway-bedrock-client-keys")
im = (de.get("TOKENFUSE_IDENTITY_MAP") or {}).get("valueFrom", {}).get("configMapKeyRef", {})
if im.get("name") != "gateway-bedrock-identity-map":
    fail("the door does not read its map path from gateway-bedrock-identity-map")
if (de.get("TOKENFUSE_DELEGATION_ISSUER") or {}).get("valueFrom", {}).get("configMapKeyRef", {}).get("name") != "vouchryx-federation":
    fail("the door's issuer is not the site's one in vouchryx-federation (invariant 99)")

# the key: a file under a mount of its own Secret, never a value
kf = val(de.get("TOKENFUSE_UPSTREAM_KEY_FILE")) or ""
pod = door["spec"]["template"]["spec"]
vols = {v["name"]: v for v in pod.get("volumes") or []}
mounts = {m["mountPath"]: m for m in dg.get("volumeMounts") or []}
kdir = kf.rsplit("/", 1)[0]
km = mounts.get(kdir)
kv = vols.get((km or {}).get("name"), {})
if not kf or km is None or (kv.get("secret") or {}).get("secretName") != "gateway-bedrock-upstream-key" \
        or (kv.get("secret") or {}).get("optional") in (True, "true") or km.get("readOnly") not in (True, "true"):
    fail("the door's TOKENFUSE_UPSTREAM_KEY_FILE is not read only under a required mount of Secret gateway-bedrock-upstream-key")
for n, e in de.items():
    if re.search(r"(KEY|TOKEN|SECRET)$", n) and "value" in e and n != "TOKENFUSE_UPSTREAM_KEY_FILE":
        fail(f"the door sets {n} as a literal value")

sc = pod.get("securityContext") or {}
if str(sc.get("runAsUser")) != "20011" or str(sc.get("runAsGroup")) != "20011" or sc.get("runAsNonRoot") not in (True, "true"):
    fail("the door does not run as its own uid and group, 20011, non-root")
if pod.get("automountServiceAccountToken") not in (False, "false"):
    fail("the door mounts a service-account token")
if dg.get("securityContext") != mg.get("securityContext"):
    fail("the door's container security context is not the first gateway's")
for c in pod.get("containers") or []:
    if not ((c.get("resources") or {}).get("limits") or {}).get("memory"):
        fail(f"the door's {c.get('name')} container has no memory limit")
fe = container(door, "focus-export")
if fe is None:
    fail("the door has no focus-export, so its spend never reaches the console")
else:
    script = "\n".join(fe.get("args") or [])
    if "traces=/var/lib/stack/traces/gateway-bedrock" not in script or "out=/var/lib/stack/focus/gateway-bedrock" not in script:
        fail("the door's focus-export does not read its traces and write its own folder")
    if not any(m.get("subPath") == "focus/gateway-bedrock" and m.get("mountPath") == "/var/lib/stack/focus/gateway-bedrock"
               for m in fe.get("volumeMounts") or []):
        fail("the door's focus-export does not mount focus/gateway-bedrock")
nps = [d for d in docs(M61) if d.get("kind") == "NetworkPolicy"
       and (((d.get("spec") or {}).get("podSelector") or {}).get("matchLabels") or {}).get("app") == "tokenfuse-gateway-bedrock"
       and "Egress" in ((d.get("spec") or {}).get("policyTypes") or [])]
if not nps:
    fail("no NetworkPolicy draws the door's egress")

# --- B ---------------------------------------------------------------------------------------------
bus = open("manifests/11-bus.yaml").read()
if not re.search(r"^\s*tokenfuse-openai\.ndjson:20011 \\$", bus, re.M):
    fail("the bus owner does not make tokenfuse-openai.ndjson for the door's uid 20011")
if not re.search(r'^\s*own_dir "\$B/focus/gateway-bedrock" 20011 2775\s*$', bus, re.M):
    fail("the bus owner does not make focus/gateway-bedrock, 20011 2775")

# --- C ---------------------------------------------------------------------------------------------
cc = deployment("manifests/49-costcrew.yaml", "costcrew")
if cc is None:
    fail("the costcrew Deployment is gone, so the console's read of the door is measured NOTHING")
else:
    c = container(cc, "costcrew")
    if any(a == "-focus-dir-bedrock" or a.startswith("-focus-dir-bedrock=") for a in c.get("args") or []):
        fail("costcrew is given -focus-dir-bedrock, a flag the pinned v0.11.0 does not know and stops on")
    if val(env(c).get("COSTCREW_FOCUS_DIR_BEDROCK")) != "/var/lib/stack/focus/gateway-bedrock":
        fail("costcrew does not read the door's folder through COSTCREW_FOCUS_DIR_BEDROCK")
    br = next((i for i in cc["spec"]["template"]["spec"].get("initContainers") or [] if i.get("name") == "bus-ready"), None)
    if br is None or "/bus/focus/gateway-bedrock" not in " ".join(br.get("command") or []):
        fail("costcrew's bus-ready does not wait for focus/gateway-bedrock, so the console can start before the folder exists")

# --- D ---------------------------------------------------------------------------------------------
KEY = "BedrockKeyFixture0123456789abcdefZZ"
import base64, hashlib, json
KEYDATA = base64.b64encode(KEY.encode()).decode()
KEYSHA = hashlib.sha256(KEYDATA.encode()).hexdigest()
NEWDATA = base64.b64encode(b"BedrockKeyFixtureReplaced0123456789ZZ").decode()
NEWSHA = hashlib.sha256(NEWDATA.encode()).hexdigest()
SETSHA = hashlib.sha256(b"2 10 8").hexdigest()
def run(verb, envs, state):
    with tempfile.TemporaryDirectory() as t:
        keyf = os.path.join(t, "bedrock.key")
        open(keyf, "w").write(KEY + "\n")
        log = os.path.join(t, "calls")
        stdin_log = os.path.join(t, "stdin")
        script = f'''
set -u
die() {{ echo "DIE: $*" >&2; exit 1; }}
say() {{ echo "SAY: $*"; }}
k_() {{
  printf '%s\\n' "$*" >> {log!r}
  case "$*" in
    *" create -f -"*|*" apply -f -"*|"apply -f -"|*"delete --ignore-not-found -f -"*) {{ echo "--- $*"; cat; }} >> {stdin_log!r} ;;
  esac
  case "$*" in
    *"get secret gateway-bedrock-upstream-key -o jsonpath="*) printf '%s' "${{KEYDATA:-{KEYDATA}}}" ;;
    *"get deployment tokenfuse-gateway-bedrock -o jsonpath="*"identity-settings-sha256"*) printf '%s' "${{OLD_SET_SHA:-}}" ;;
    *"get deployment tokenfuse-gateway-bedrock -o jsonpath="*) printf '%s' "${{OLD_KEY_SHA:-}}" ;;
    *"get configmap gateway-identity-settings"*"unit_budgets"*) printf '%s' "${{BUDGETS:-}}" ;;
    *"get configmap gateway-identity-settings"*"key_rps"*) printf '%s' "${{LIMITS:-2 10 8}}" ;;
    *"get secret gateway-bedrock-upstream-key"*) [ "${{HAVE_KEY:-0}}" = 1 ] && echo secret/gateway-bedrock-upstream-key ;;
    *"get secret/gateway-bedrock-client-keys"*)
      [ "${{HAVE_CLIENT:-0}}" = 1 ] && echo secret/gateway-bedrock-client-keys
      [ "${{HAVE_MAP:-0}}" = 1 ] && echo configmap/gateway-bedrock-identity-map ;;
    *"get configmap stack-wiring"*) printf '%s' "${{TD:-acme.example}}" ;;
    *"get configmap gateway-bedrock-identity-map"*) printf '%s' "${{OLD_MAP:-}}" ;;
    *"get deployment tokenfuse-gateway-bedrock"*) [ "${{HAVE_DOOR:-0}}" = 1 ] && echo deployment.apps/tokenfuse-gateway-bedrock ;;
  esac
  return 0
}}
. ./{LIB}
{verb}
'''
        e = dict(os.environ)
        for k in ("WITH_BEDROCK", "BEDROCK_KEY_FILE", "RUN_BUDGET_CEILING", "FIREWALL_MODE", "PII_MODE"):
            e.pop(k, None)
        e.update({k: (v.replace("@KEYFILE", keyf)) for k, v in envs.items()})
        e.update(state)
        p = subprocess.run(["bash", "-c", script], capture_output=True, text=True, env=e)
        calls = open(log).read() if os.path.exists(log) else ""
        stdin = open(stdin_log).read() if os.path.exists(stdin_log) else ""
        return p.returncode, p.stdout + p.stderr, calls, stdin

def leaked(out, calls, label):
    if KEY in out or KEY in calls or KEYDATA in out or KEYDATA in calls or NEWDATA in calls:
        fail(f"{label}: the Bedrock key was printed or passed as an argument")

rc, out, calls, stdin = run("bedrock_door_settle \"$PWD\"", {}, {})
if rc != 0 or calls.strip() != "-n agent-stack get deployment tokenfuse-gateway-bedrock --ignore-not-found -o name":
    fail(f"off on a cluster with no door, the settle did more than ask whether a door is there: {calls.strip()!r}")
rc, out, calls, stdin = run("bedrock_door_settle \"$PWD\"", {}, {"HAVE_DOOR": "1"})
if rc != 0 or "delete --ignore-not-found -f -" not in calls or "kind: Deployment" not in stdin:
    fail("off on a cluster with a door left behind, the settle does not remove it")
if "secret" in re.sub(r"get deployment.*", "", calls):
    fail("off, the settle touches the door's Secrets, which are kept")
rc, out, calls, stdin = run("bedrock_door_settle \"$PWD\"", {"WITH_BEDROCK": "1"}, {})
if rc == 0 or " create -f -" in calls or "apply -f -" in calls:
    fail("on with no key file and no Secret, the settle did not stop before writing anything")
rc, out, calls, stdin = run("bedrock_door_settle \"$PWD\"",
                            {"WITH_BEDROCK": "1", "BEDROCK_KEY_FILE": "@KEYFILE", "RUN_BUDGET_CEILING": "2.50",
                             "FIREWALL_MODE": "shadow", "PII_MODE": "mask"}, {})
leaked(out, calls, "on with a key file")
if rc != 0:
    fail(f"on with a key file, the settle failed: {out.strip()[-200:]}")
if f'"bedrock_key":"{KEY}"' not in stdin:
    fail("on with a key file, Secret gateway-bedrock-upstream-key was not made from it on stdin")
if not re.search(r'"client_keys":"[A-Za-z0-9]{40}:agents"', stdin):
    fail("on a cluster with no door keys, the settle does not mint the door's client key `agents`")
if '{\\"match\\":\\"agent://acme.example/agents/*\\",\\"unit\\":\\"agents\\"}' not in stdin:
    fail("the door's map does not bind agent://<trust domain>/agents/* in unit agents")
if '\\"budget_usd_month\\":100' not in stdin:
    fail("the door's map does not carry the bedrock unit's default monthly budget, 100 (CLAUDE.md invariant 102)")
if "name: tokenfuse-gateway-bedrock" not in stdin:
    fail("on, the settle does not apply the door's manifest")
# peer agents (unit peer, agent://peer.<td>/..., invariant 99) are kept out of the door: tokenfuse refuses an
# agent token whose unit is not one the map names for its subject (agenttoken.rs, contradiction)
m = subprocess.run(["bash", "-c", f". ./{LIB}; bedrock_door_map acme.example 100"], capture_output=True, text=True).stdout
try:
    mp = json.loads(m)
except Exception:
    mp = {}
    fail("the door's map is not JSON")
def matches(pat, aid):
    return aid.startswith(pat[:-1]) if pat.endswith("*") else aid == pat
def units_naming(aid):
    u = [k.get("unit") for k in mp.get("keys", []) if any(matches(p, aid) for p in k.get("agents", []))]
    u += [p.get("unit") for p in mp.get("prefixes", []) if matches(p.get("match", ""), aid)]
    return u
declared = {u.get("id") for u in mp.get("units", [])}
peer_units = units_naming("agent://peer.acme.example/edge")
if not peer_units or "peer" in peer_units:
    fail("the door's map does not name the peer namespace agent://peer.<trust domain>/* in a unit other than peer, "
         "so a peer site's agent token is admitted to the Bedrock door")
if any(matches(p, "agent://peer.acme.example/edge") for k in mp.get("keys", []) for p in k.get("agents", [])):
    fail("a key of the door's map may speak as a peer agent")
if "agents" not in units_naming("agent://acme.example/agents/operator"):
    fail("the door's map no longer names the operator's agent in unit agents")
for k in mp.get("keys", []):
    if k.get("shared") or len(k.get("agents") or []) != 1 or "*" in (k.get("agents") or ["*"])[0]:
        fail(f"the door's key {k.get('key_id')!r} speaks for {k.get('agents')}, not one literal agent (tokenfuse invariant 159)")
for u in [k.get("unit") for k in mp.get("keys", [])] + [p.get("unit") for p in mp.get("prefixes", [])]:
    if u not in declared:
        fail(f"the door's map names unit {u!r}, which it does not declare")
for want in ("TOKENFUSE_MAX_RUN_BUDGET_USD=2.50", "TOKENFUSE_FIREWALL=shadow", "TOKENFUSE_DLP_PII=mask"):
    if not re.search(r"set env deploy/tokenfuse-gateway-bedrock -c gateway " + re.escape(want), calls):
        fail(f"the run's {want.split('=')[0]} is not moved onto the door, so `apply` leaves it at the manifest's value")
rc, out, calls, stdin = run("bedrock_door_settle \"$PWD\"", {"WITH_BEDROCK": "1", "BEDROCK_KEY_FILE": "@KEYFILE"},
                            {"HAVE_KEY": "1", "HAVE_CLIENT": "1", "HAVE_MAP": "1", "OLD_KEY_SHA": KEYSHA,
                             "OLD_SET_SHA": SETSHA, "OLD_MAP": m})
leaked(out, calls, "a re-run")
if rc != 0 or " create -f -" in calls:
    fail("a re-run with both Secrets does not keep them")
if "rollout restart" in calls or "patch deployment" in calls:
    fail("a re-run with the same map and the same key restarts the door")
# a replaced key: the door reads its key file once, at start, so a new key restarts it, by an annotation
rc, out, calls, stdin = run("bedrock_door_settle \"$PWD\"", {"WITH_BEDROCK": "1"},
                            {"HAVE_KEY": "1", "HAVE_CLIENT": "1", "HAVE_MAP": "1", "OLD_KEY_SHA": KEYSHA, "KEYDATA": NEWDATA,
                             "OLD_SET_SHA": SETSHA, "OLD_MAP": m})
leaked(out, calls, "a replaced key")
if not re.search(r"patch deployment tokenfuse-gateway-bedrock .*taipanbox\.dev/bedrock-key-sha256.*" + NEWSHA, calls):
    fail("a replaced Bedrock key does not move the door's taipanbox.dev/bedrock-key-sha256 annotation, so the door keeps the old key")
rc, out, calls, stdin = run("bedrock_door_settle \"$PWD\"", {"WITH_BEDROCK": "1"},
                            {"HAVE_KEY": "1", "HAVE_CLIENT": "1", "HAVE_MAP": "1", "OLD_KEY_SHA": "", "OLD_MAP": "{}"})
if not re.search(r"patch deployment tokenfuse-gateway-bedrock .*" + KEYSHA, calls):
    fail("a door with no key annotation yet is not given one")
if calls.count("rollout restart deployment/tokenfuse-gateway-bedrock") + calls.count("patch deployment tokenfuse-gateway-bedrock") != 1:
    fail("a new map and a new key annotation in one run restart the door more than once")
rc, out, calls, stdin = run("bedrock_door_settle \"$PWD\"", {"WITH_BEDROCK": "1"},
                            {"HAVE_KEY": "1", "HAVE_CLIENT": "1", "HAVE_MAP": "1", "OLD_MAP": "{}", "TD": "other.example",
                             "OLD_KEY_SHA": KEYSHA, "OLD_SET_SHA": SETSHA})
if "rollout restart deployment/tokenfuse-gateway-bedrock" not in calls:
    fail("a new map (the trust domain moved) does not restart the door, which reads its map once")
# changed per-key limits: the door reads them at start, so they restart it, by an annotation (invariant 102)
rc, out, calls, stdin = run("bedrock_door_settle \"$PWD\"", {"WITH_BEDROCK": "1"},
                            {"HAVE_KEY": "1", "HAVE_CLIENT": "1", "HAVE_MAP": "1", "OLD_KEY_SHA": KEYSHA, "OLD_SET_SHA": SETSHA,
                             "LIMITS": "5 10 8", "OLD_MAP": m})
if not re.search(r"patch deployment tokenfuse-gateway-bedrock .*taipanbox\.dev/identity-settings-sha256.*" + hashlib.sha256(b"5 10 8").hexdigest(), calls):
    fail("changed per-key limits do not move the door's taipanbox.dev/identity-settings-sha256 annotation, so the door keeps the old limits")
# a budget set for bedrock reaches the door's map
rc, out, calls, stdin = run("bedrock_door_settle \"$PWD\"", {"WITH_BEDROCK": "1"},
                            {"HAVE_KEY": "1", "HAVE_CLIENT": "1", "HAVE_MAP": "1", "OLD_KEY_SHA": KEYSHA, "OLD_SET_SHA": SETSHA,
                             "BUDGETS": "console=50,agents=100,peer=50,drills=10,broker=25,costcrew=50,bedrock=7", "OLD_MAP": m})
if '\\"budget_usd_month\\":7' not in stdin or "rollout restart deployment/tokenfuse-gateway-bedrock" not in calls:
    fail("the bedrock budget kept in gateway-identity-settings does not reach the door's map, or the door is not restarted onto it")
rc, out, calls, stdin = run("bedrock_door_check", {"BEDROCK_KEY_FILE": "@KEYFILE"}, {})
leaked(out, calls, "the check")
if rc == 0:
    fail("--bedrock-key-file without --with-bedrock is accepted")

# --- E ---------------------------------------------------------------------------------------------
for f in ("deploy.sh", "cloud/aws/deploy-aws.sh", "cloud/gcp/deploy-gcp.sh"):
    s = "\n".join(l for l in open(f).read().splitlines() if not l.lstrip().startswith("#"))
    for pat, what in ((r"--with-bedrock\) WITH_BEDROCK=1; shift ;;", "parse --with-bedrock"),
                      (r'--bedrock-key-file\) BEDROCK_KEY_FILE="\$2"; shift 2 ;;', "parse --bedrock-key-file"),
                      (r'\. "\$ROOT/lib/bedrock-door\.sh"', "source lib/bedrock-door.sh")):
        if not re.search(pat, s):
            fail(f"{f} does not {what}")
    chk, apk, stl = s.find("bedrock_door_check"), s.find("apply -k"), s.find('bedrock_door_settle "$ROOT"')
    if chk < 0 or stl < 0 or apk < 0 or not (chk < apk < stl):
        fail(f"{f} does not check the door's flags before its `apply -k` and settle the door after it")
readme = open("docs/gateway.md").read()
for model in ("openai.gpt-oss-20b-1:0", "openai.gpt-oss-120b-1:0", "amazon.nova-2-lite-v1:0"):
    if model not in readme:
        fail(f"docs/gateway.md does not name the Bedrock model {model}")

if bad:
    for b in bad:
        print("FAIL " + b)
    print(f"{len(bad)} problem(s). See CLAUDE.md invariant 100.")
    sys.exit(1)
print("OK: the Bedrock door is opt-in, the first gateway's image and hardened settings on the OpenAI wire to Bedrock, "
      "its key a file from its own Secret, its own keys, map, traces, stream and FOCUS folder, which costcrew reads by "
      "its environment twin; the library keeps, mints, applies and removes as it says, and never prints the key.")
PY
