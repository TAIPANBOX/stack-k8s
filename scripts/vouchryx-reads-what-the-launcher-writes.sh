#!/usr/bin/env bash
# CLAUDE.md invariant 99: the launcher never accepts a peer setting the pinned vouchryx refuses.
#
# WHY
#
# lib/vouchryx-federation.sh judges the peer settings (VOUCHRYX_ISSUER, VOUCHRYX_PEER_ISSUER, its key set and
# VOUCHRYX_PEER_AGENTS) before anything is installed, and vouchryx judges what the launcher wrote again when it
# starts. When the two disagree the launcher wins the argument and loses the cluster: vouchryx refuses its WHOLE
# registry on one line it cannot read (`vouchryx: refusing to start`, exit 2), the Deployment is Recreate, and the
# site's own agents lose their tokens with the peer's. The first such disagreement was an upper-case letter in a
# peer agent's local id, which the launcher took and vouchryx's agent id grammar does not (GOTCHAS 171). A rule
# copied by hand drifts; this gate asks vouchryx itself.
#
# WHAT THIS CHECKS
#
# For every case of a corpus of well-formed and hostile peer settings it runs the launcher's own check and settle
# (lib/vouchryx-federation.sh, against a stand-in kubectl), and, where the launcher accepts, starts the vouchryx
# image manifests/54-delegation.yaml pins, with no network, on exactly what the settle wrote, composed the way
# manifests/54-delegation.yaml composes it (scripts/vouchryx-issuer-is-the-doors.sh holds that composition):
#
#   - the launcher accepts and vouchryx refuses to start: FAIL, the drift this gate exists for;
#   - a case marked good: both must accept, and vouchryx's start line must count the agents and workload issuers
#     written, so a launcher that refused everything, or wrote nothing, cannot pass;
#   - a case marked refused: vouchryx must refuse what the launcher would have written (so the case is a real
#     hostile input, not one only this repository dislikes), and the launcher must refuse it first;
#   - any other case: the launcher may be narrower than vouchryx (an upper-case peer subject can never match a
#     peer token's sub, a private key member is refused on purpose), never wider.
#
# It says it measured NOTHING with no Docker, no pinned image, no library, or no good case that reached vouchryx.
set -uo pipefail

cd "$(dirname "$0")/.."

python3 - <<'PY'
import base64
import json
import os
import pathlib
import re
import shutil
import subprocess
import sys
import tempfile
import time

fails = []


def fail(msg):
    fails.append(msg)


def nothing(why):
    print(f"FAIL: {why}: what vouchryx reads of the launcher's peer settings is measured NOTHING")
    sys.exit(1)


LIB = pathlib.Path("lib/vouchryx-federation.sh")
MAN = pathlib.Path("manifests/54-delegation.yaml")
if not LIB.exists():
    nothing("lib/vouchryx-federation.sh is absent")
if not MAN.exists():
    nothing("manifests/54-delegation.yaml is absent")
m = re.search(r"(?m)^\s*image:\s*(ghcr\.io/taipanbox/vouchryx:v[0-9.]+@sha256:[0-9a-f]{64})\s*$", MAN.read_text())
if not m:
    nothing("manifests/54-delegation.yaml pins no vouchryx image by tag and digest")
IMAGE = m.group(1)
man = MAN.read_text()
for want in ('{ name: VOUCHRYX_AGENTS_FILE, value: "/etc/vouchryx/agents/agents" }',
             '{ name: VOUCHRYX_WORKLOAD_ISSUERS, value: "$(FEDERATION_LOCAL_WORKLOAD_ISSUERS)\\n$(FEDERATION_PEER_WORKLOAD_ISSUER)" }',
             '{ name: VOUCHRYX_ALLOWED_AUDIENCES, value: "https://vouchryx.agent-stack.invalid$(FEDERATION_PEER_AUDIENCE_ENTRY)" }',
             'key: peer_revocations } }'):
    if want not in man:
        fail(f"manifests/54-delegation.yaml no longer composes {want.split(',')[0][8:]} as this gate starts vouchryx; "
             "change both together, or this gate tests a composition the cluster does not run")
if shutil.which("docker") is None or subprocess.run(["docker", "info"], capture_output=True).returncode != 0:
    nothing("no Docker daemon")
if subprocess.run(["docker", "image", "inspect", IMAGE], capture_output=True).returncode != 0 and \
        subprocess.run(["bash", "-c", '. lib/try-again.sh && docker_pull "$1"', "_", IMAGE], capture_output=True).returncode != 0:
    nothing(f"the pinned image {IMAGE} could not be pulled")

tmp = pathlib.Path(tempfile.mkdtemp())
os.chmod(tmp, 0o755)
TD = "acme.example"
AUD = "https://vouchryx.agent-stack.invalid"
ENROLLED = f"agent://{TD}/agents/operator|agents|stack|sha256:" + "a" * 64
LOCAL_ISS = "https://kubernetes.default.svc.cluster.local"

# A real P-256 key: vouchryx's signing key, and the public half as every key set below, so a refusal is about
# the set's shape and never about a point off the curve.
key = tmp / "key.pem"
subprocess.run(["openssl", "ecparam", "-name", "prime256v1", "-genkey", "-noout", "-out", str(key)], check=True,
               capture_output=True)
der = subprocess.run(["openssl", "ec", "-in", str(key), "-pubout", "-outform", "DER"], check=True,
                     capture_output=True).stdout
pt = der[-65:]
b64 = lambda b: base64.urlsafe_b64encode(b).rstrip(b"=").decode()
X, Y = b64(pt[1:33]), b64(pt[33:])
JWK = {"kty": "EC", "crv": "P-256", "x": X, "y": Y}
(tmp / "local.jwks").write_text(json.dumps({"keys": [dict(JWK, kid="local1")]}))
for f in tmp.iterdir():
    os.chmod(f, 0o644)


def ks(*keys):
    return json.dumps({"keys": list(keys)})


def jwk(**kw):
    return dict(JWK, **kw)


GOOD_SET = ks(jwk(kid="k1"))
PEER = {"own": "https://cloud.acme.example", "peer": "https://forge.home.example", "jwks": GOOD_SET,
        "agents": f"agent://peer.{TD}/edge=agent://forge.home.example/agents/operator, "
                  f"agent://peer.{TD}/edge2=agent://forge.home.example/agents/scout"}

# (label, mark, settings). mark: good (both accept), refused (vouchryx refuses it, so the launcher must), any.
CASES = [
    ("a peer site with two agents", "good", PEER),
    ("a peer site with no agents", "good", dict(PEER, agents="")),
    ("issuers with a port and a path", "good", dict(PEER, own="https://cloud.acme.example:8443/vx",
                                                    peer="http://forge.home.example:4310")),
    ("a local id with dots, an underscore and a hyphen", "good",
     dict(PEER, agents=f"agent://peer.{TD}/edge_1.a-b=agent://forge.home.example/agents/x.y_z-1")),
    ("a key set with extra members and two keys", "good",
     dict(PEER, jwks=ks(jwk(kid="k1", use="sig", alg="ES256"), jwk(kid="k2")))),
    ("an upper-case local id", "refused", dict(PEER, agents=f"agent://peer.{TD}/Forge-Bot=agent://forge.home.example/agents/operator")),
    ("an upper-case local id, one of two", "refused",
     dict(PEER, agents=f"agent://peer.{TD}/edge=agent://forge.home.example/agents/a,agent://peer.{TD}/EDGE2=agent://forge.home.example/agents/b")),
    ("a key with no kid", "refused", dict(PEER, jwks=ks(dict(JWK)))),
    ("a key with an empty kid", "refused", dict(PEER, jwks=ks(jwk(kid="")))),
    ("a key whose kid is a number", "refused", dict(PEER, jwks=ks(jwk(kid=7)))),
    ("a second key with no kty", "refused", dict(PEER, jwks=ks(jwk(kid="k1"), {"crv": "P-256", "x": X, "y": Y, "kid": "k2"}))),
    ("a key set that is not JSON", "refused", dict(PEER, jwks='not json: "keys": [ "kty" ]')),
    ("a key that is not an object", "refused", dict(PEER, jwks='{"keys":["kty"]}')),
    ("an empty key set", "refused", dict(PEER, jwks='{"keys":[]}')),
    ("a kid emptied by a member in another case", "any",
     dict(PEER, jwks='{"keys":[{"kty":"EC","crv":"P-256","x":"%s","y":"%s","kid":"k1","KID":""}]}' % (X, Y))),
    ("a kid named twice, the last empty", "any",
     dict(PEER, jwks='{"keys":[{"kty":"EC","crv":"P-256","x":"%s","y":"%s","kid":"k1","kid":""}]}' % (X, Y))),
    ("a peer issuer equal to the own issuer", "refused", dict(PEER, peer=PEER["own"])),
    ("x as a number", "refused", dict(PEER, jwks=ks(jwk(kid="k1", x=5)))),
    ("e as a number", "refused", dict(PEER, jwks=ks(jwk(kid="k1", e=65537)))),
    ("use as a list", "refused", dict(PEER, jwks=ks(jwk(kid="k1", use=["sig"])))),
    ("alg as an object", "refused", dict(PEER, jwks=ks(jwk(kid="k1", alg={})))),
    ("X as a number, a member in another case", "refused", dict(PEER, jwks='{"keys":[{"kty":"EC","crv":"P-256","x":"%s","y":"%s","kid":"k1","X":5}]}' % (X, Y))),
    ("NaN in a key", "refused", dict(PEER, jwks='{"keys":[{"kty":"EC","crv":"P-256","x":"%s","y":"%s","kid":"k1","foo":NaN}]}' % (X, Y))),
    ("a null use member", "good", dict(PEER, jwks=ks(dict(jwk(kid="k1"), use=None)))),
    ("an upper-case peer subject", "any", dict(PEER, agents=f"agent://peer.{TD}/edge=agent://forge.home.example/agents/Operator")),
    ("a key set with a private member", "any", dict(PEER, jwks=ks(jwk(kid="k1", d="AAAA")))),
    ("an issuer with %41 in its path", "any", dict(PEER, own="https://cloud.acme.example/a%41")),
    ("an issuer with a trailing slash", "any", dict(PEER, own="https://cloud.acme.example/")),
    ("an upper-case issuer host", "any", dict(PEER, own="https://Cloud.acme.example")),
]

STUB = r"""
set -euo pipefail
ST="$1"; shift
k_() {
  case "$1" in
    *"get configmap vouchryx-federation -o name"*) return 1 ;;
    *"get configmap vouchryx-workload -o name"*) echo configmap/vouchryx-workload ;;
    *"get configmap stack-wiring -o jsonpath="*) printf '%s' "$TD" ;;
    *"get configmap vouchryx-agents -o jsonpath="*) printf '%s\n' "$ENROLLED" ;;
    *"get deployment "*) return 1 ;;
    *" apply -f -"*|*" create -f -"*) cat >> "$ST/created" ;;
    *) : ;;
  esac
}
. "$LIB"
vouchryx_federation_check ""
vouchryx_federation_settle
"""


def launcher(case):
    """The launcher's verdict on one case: (accepted, rendered values or the refusal)."""
    st = pathlib.Path(tempfile.mkdtemp(dir=tmp))
    jw = st / "peer.jwks.json"
    jw.write_text(case["jwks"] + "\n")
    env = {k: v for k, v in os.environ.items() if not k.startswith("VOUCHRYX_")}
    env.update({"LIB": str(LIB.resolve()), "TD": TD, "TRUST_DOMAIN": TD, "ENROLLED": ENROLLED,
                "VOUCHRYX_ISSUER": case["own"], "VOUCHRYX_PEER_ISSUER": case["peer"],
                "VOUCHRYX_PEER_JWKS_FILE": str(jw)})
    if case["agents"]:
        env["VOUCHRYX_PEER_AGENTS"] = case["agents"]
    p = subprocess.run(["bash", "-c", STUB, "x", str(st)], capture_output=True, text=True, env=env,
                       stdin=subprocess.DEVNULL)
    if p.returncode != 0:
        return False, p.stderr.strip()
    created = (st / "created").read_text()
    fed = created.split("name: vouchryx-federation")[-1]
    out = {k: (re.search(r'(?m)^  ' + k + r': "([^"]*)"', fed) or [None, ""])[1]
           for k in ("issuer", "peer_workload", "peer_audience_entry", "peer_revocations")}
    pa = re.search(r"(?m)^  peer_agents: \|-\n((?:    .*\n?)+)", fed)
    out["peer_agents"] = "\n".join(l[4:] for l in pa.group(1).splitlines()) if pa else ""
    jdoc = created.split("name: vouchryx-peer-jwks")[-1].split("jwks.json: |\n", 1)[-1]
    jl = []
    for l in jdoc.splitlines():
        if not l.startswith("    "):
            break
        jl.append(l[4:])
    out["jwks"] = "\n".join(jl)
    return True, out


def composed(case):
    """What the launcher would write, composed from the raw settings, for a case it refuses."""
    peer_agents = []
    for raw in [r.strip() for r in case["agents"].split(",") if r.strip()]:
        if raw.count("=") != 1:
            return None
        loc, sub = [x.strip() for x in raw.split("=")]
        peer_agents.append(f"{loc}|peer|stack|workload:{case['peer']}#{sub}")
    return {"issuer": case["own"], "peer_workload": f"{case['peer']}|{case['own']}|/etc/vouchryx/peer/jwks.json|peer",
            "peer_audience_entry": "," + case["peer"], "peer_revocations": case["peer"] + "|unread", "peer_agents": "\n".join(peer_agents), "jwks": case["jwks"]}


def vouchryx(vals):
    """Start the pinned vouchryx on vals, composed as manifests/54-delegation.yaml composes them.
    Returns ("up", start line), ("refused", its words) or ("broken", what happened)."""
    d = pathlib.Path(tempfile.mkdtemp(dir=tmp))
    os.chmod(d, 0o755)
    (d / "agents").write_text(ENROLLED + "\n" + vals["peer_agents"] + "\n")
    os.chmod(d / "agents", 0o644)
    (d / "jwks.json").write_text(vals["jwks"] + "\n")
    os.chmod(d / "jwks.json", 0o644)
    env = dict(os.environ)
    env.update({
        "VOUCHRYX_ADDR": "127.0.0.1:4310",
        "VOUCHRYX_ISSUER": vals["issuer"],
        "VOUCHRYX_SIGNING_KEY": "/k/key.pem",
        "VOUCHRYX_AGENTS_FILE": "/etc/vouchryx/agents/agents",
        "VOUCHRYX_WORKLOAD_ISSUERS": f"{LOCAL_ISS}|{vals['issuer']}|/k/local.jwks\n" + vals["peer_workload"],
        "VOUCHRYX_ALLOWED_AUDIENCES": AUD + vals["peer_audience_entry"],
        "VOUCHRYX_PEER_REVOCATIONS": vals["peer_revocations"],
    })
    names = ("VOUCHRYX_ADDR", "VOUCHRYX_ISSUER", "VOUCHRYX_SIGNING_KEY", "VOUCHRYX_AGENTS_FILE",
             "VOUCHRYX_WORKLOAD_ISSUERS", "VOUCHRYX_ALLOWED_AUDIENCES", "VOUCHRYX_PEER_REVOCATIONS")
    cmd = ["docker", "run", "-d", "--network", "none", "--read-only", "--cap-drop", "ALL",
           "--security-opt", "no-new-privileges", "-v", f"{tmp}:/k:ro", "-v", f"{d}:/etc/vouchryx/peer:ro", "-v", f"{d}:/etc/vouchryx/agents:ro",
           "--entrypoint", "/usr/local/bin/vouchryx"]
    for n in names:
        cmd += ["-e", n]
    p = subprocess.run(cmd + [IMAGE], capture_output=True, text=True, env=env)
    if p.returncode != 0:
        return "broken", "docker run: " + p.stderr.strip()[:300]
    cid = p.stdout.strip()
    try:
        deadline = time.time() + 20
        while time.time() < deadline:
            logs = subprocess.run(["docker", "logs", cid], capture_output=True, text=True)
            text = logs.stdout + logs.stderr
            st = subprocess.run(["docker", "inspect", "-f", "{{.State.Running}} {{.State.ExitCode}}", cid],
                                capture_output=True, text=True).stdout.split()
            if "listening on" in text:
                line = [l for l in text.splitlines() if "client_credentials grant is open" in l]
                return "up", (line[-1] if line else "")
            if st and st[0] == "false":
                r = [l for l in text.splitlines() if "refusing to start" in l]
                if st[1] == "2" and r:
                    return "refused", r[0][r[0].find("refusing"):][:400]
                return "broken", f"exit {st[1] if len(st) > 1 else '?'}: {text.strip()[:300]}"
            time.sleep(0.3)
        return "broken", "neither listening nor refused after 20 s"
    finally:
        subprocess.run(["docker", "rm", "-f", cid], capture_output=True)


good_reached = 0
for label, mark, case in CASES:
    acc, got = launcher(case)
    if acc:
        verdict, said = vouchryx(got)
        if verdict == "refused":
            fail(f"{label}: the launcher accepts what vouchryx refuses to start on ({said})")
        elif verdict == "broken":
            fail(f"{label}: vouchryx neither started nor refused on what the launcher wrote: {said}")
        elif mark == "refused":
            fail(f"{label}: marked refused, and vouchryx started on it: the corpus is wrong, or vouchryx changed")
        else:
            want_a = 1 + len([l for l in got["peer_agents"].split("\n") if l.strip()])
            want_w = 1 + (1 if got["peer_workload"] else 0)
            m = re.search(r"open: (\d+) agent\(s\) enrolled, (\d+) workload issuer\(s\)", said)
            if not m or (int(m.group(1)), int(m.group(2))) != (want_a, want_w):
                fail(f"{label}: vouchryx started, and its start line ({said!r}) does not count the {want_a} agent(s) "
                     f"and {want_w} workload issuer(s) the launcher wrote")
            elif mark == "good":
                good_reached += 1
        if mark == "refused":
            fail(f"{label}: the launcher accepts a setting vouchryx refuses")
    else:
        if mark == "good":
            fail(f"{label}: the launcher refuses a well-formed peer setting: {got[:300]}")
        if mark == "refused":
            vals = composed(case)
            if vals is None:
                fail(f"{label}: marked refused, and it cannot be composed into what the launcher writes")
                continue
            verdict, said = vouchryx(vals)
            if verdict != "refused":
                fail(f"{label}: marked refused, and vouchryx {verdict} on it ({said[:200]}): the corpus is wrong, "
                     "or vouchryx changed and the launcher is now narrower than it needs to be")

if good_reached == 0 and not fails:
    nothing("no good case reached a vouchryx that started")
if fails:
    for f in fails:
        print("FAIL " + f)
    print(f"{len(fails)} problem(s). See CLAUDE.md invariant 99.")
    sys.exit(1)
print(f"OK: {len(CASES)} peer settings, {good_reached} well-formed: every one the launcher accepts, the pinned "
      f"{IMAGE.split('@')[0]} starts on and counts as written; every one it refuses to start on, the launcher refused first.")
PY
