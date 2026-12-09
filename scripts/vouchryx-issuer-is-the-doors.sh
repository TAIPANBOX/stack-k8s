#!/usr/bin/env bash
# CLAUDE.md invariant 99: VOUCHRYX_ISSUER is unique per site and is the doors' issuer.
#
# WHY
#
# vouchryx puts VOUCHRYX_ISSUER on every token it mints and checks every DPoP `htu` against it. The
# doors (the gateway, the MCP broker, the Bedrock door when it runs, and wardryx's agent-token check)
# accept a token only from the issuer they were given. Written as four literals, a site that changes
# one and not the others refuses every agent token at the door it forgot, and a federation (a peer
# site's vouchryx trusted as `|peer`, vouchryx invariant 34) needs every site to carry an issuer no
# other site carries: two sites on the shared default `http://vouchryx:4310` cannot tell their tokens
# apart, and vouchryx refuses a peer line naming its own issuer only at start, after the deploy.
#
# WHAT THIS CHECKS
#
#   A. In manifests/*.yaml every VOUCHRYX_ISSUER, TOKENFUSE_DELEGATION_ISSUER and
#      WARDRYX_AGENT_TOKEN_ISSUER is the one reference `configMapKeyRef: { name: vouchryx-federation,
#      key: issuer }`, not optional, never a literal; vouchryx, the gateway, the broker and wardryx are
#      each found, or this measured NOTHING.
#   B. vouchryx takes the peer half from that ConfigMap: VOUCHRYX_WORKLOAD_ISSUERS is the cluster's own
#      line and the peer line, VOUCHRYX_AGENTS the enrolled agents and the peer's, the allowed audiences
#      the agent audience and the peer audience entry, and the peer key set is mounted read only at
#      /etc/vouchryx/peer from ConfigMap vouchryx-peer-jwks. The cluster's own workload ConfigMap is not
#      optional, because an unresolved $(VAR) stays in the value as written.
#   C. lib/vouchryx-federation.sh, run against a stand-in kubectl: nothing set writes the default
#      issuer and no peer; a peer site writes `<peer>|<own>|/etc/vouchryx/peer/jwks.json|peer`, one
#      registry line `<id>|agents|stack|workload:<peer>#<id>` per agent and `,<audience>`; a changed
#      issuer restarts every consumer; and it refuses, before anything is written, a peer setting while
#      the issuer is still the default, a peer issuer or audience equal to the own issuer, a malformed
#      issuer (no scheme, no host, userinfo, a query, a fragment, a `|`), a peer agent outside this
#      site's agents namespace or already enrolled, and a manifest whose door names an issuer of its
#      own. A refusal never echoes the userinfo it refused.
#   D. Each launcher runs the check before it installs anything and the settle after vouchryx's mint.
#
# A subject that is absent is "measured NOTHING", never a pass.
set -uo pipefail

cd "$(dirname "$0")/.."

python3 - <<'PY'
import os
import pathlib
import re
import shutil
import subprocess
import sys
import tempfile

fails = []


def fail(msg):
    fails.append(msg)


REF = "valueFrom: { configMapKeyRef: { name: vouchryx-federation, key: issuer } }"
DOORS = ("VOUCHRYX_ISSUER", "TOKENFUSE_DELEGATION_ISSUER", "WARDRYX_AGENT_TOKEN_ISSUER")
DEFAULT = "http://vouchryx:4310"
PEER_PATH = "/etc/vouchryx/peer/jwks.json"


def live_lines(text):
    return [l for l in text.split("\n") if not l.lstrip().startswith("#")]


def docs(text):
    return re.split(r"(?m)^---\s*$", text)


def deployment_name(doc):
    if not re.search(r"(?m)^kind:\s*Deployment\s*$", doc):
        return None
    m = re.search(r"(?m)^  name:\s*([\w.-]+)", doc)
    return m.group(1) if m else None


# ---- A. every door's issuer is the one reference ----
mans = sorted(pathlib.Path("manifests").glob("*.yaml"))
if not mans:
    print("FAIL: no manifests/*.yaml: the doors' issuer is measured NOTHING")
    sys.exit(1)
seen = {}
for p in mans:
    for d in docs(p.read_text()):
        name = deployment_name(d)
        lines = live_lines(d)
        for i, l in enumerate(lines):
            for door in DOORS:
                if re.search(r"\bname:\s*" + door + r"\b", l):
                    nxt = lines[i + 1].strip() if i + 1 < len(lines) else ""
                    if "value:" in l or nxt != REF:
                        fail(f"{p}: {name or '?'} sets {door} to something other than the one reference "
                             f"`{REF}`: a door with an issuer of its own refuses every token the site's vouchryx mints")
                    seen.setdefault(door, set()).add(name)
need = {"VOUCHRYX_ISSUER": {"vouchryx"},
        "TOKENFUSE_DELEGATION_ISSUER": {"tokenfuse-gateway", "tokenfuse-mcp-broker"},
        "WARDRYX_AGENT_TOKEN_ISSUER": {"wardryx"}}
for door, names in need.items():
    missing = names - seen.get(door, set())
    if missing:
        fail(f"{door} is not set on {sorted(missing)}: that door's issuer is measured NOTHING")

# ---- B. vouchryx composes the peer half ----
vx_doc = None
for d in docs(pathlib.Path("manifests/54-delegation.yaml").read_text() if pathlib.Path("manifests/54-delegation.yaml").exists() else ""):
    if deployment_name(d) == "vouchryx":
        vx_doc = "\n".join(live_lines(d))
if vx_doc is None:
    fail("manifests/54-delegation.yaml has no vouchryx Deployment: the peer half is measured NOTHING")
else:
    def has(pat, why):
        if not re.search(pat, vx_doc):
            fail(f"manifests/54-delegation.yaml: vouchryx {why}")
    has(r"name: VOUCHRYX_LOCAL_WORKLOAD_ISSUERS\n\s*valueFrom: \{ configMapKeyRef: \{ name: vouchryx-workload, key: issuers \} \}",
        "does not read the cluster's own workload line, not optional, from vouchryx-workload")
    has(r"name: VOUCHRYX_PEER_WORKLOAD_ISSUER\n\s*valueFrom: \{ configMapKeyRef: \{ name: vouchryx-federation, key: peer_workload \} \}",
        "does not read the peer line from vouchryx-federation")
    has(r'\{ name: VOUCHRYX_WORKLOAD_ISSUERS, value: "\$\(VOUCHRYX_LOCAL_WORKLOAD_ISSUERS\)\\n\$\(VOUCHRYX_PEER_WORKLOAD_ISSUER\)" \}',
        "does not compose VOUCHRYX_WORKLOAD_ISSUERS from the cluster's line and the peer line")
    has(r"name: VOUCHRYX_ENROLLED_AGENTS\n\s*valueFrom: \{ configMapKeyRef: \{ name: vouchryx-agents, key: agents \} \}",
        "does not read the enrolled agents from vouchryx-agents")
    has(r"name: VOUCHRYX_PEER_AGENTS\n\s*valueFrom: \{ configMapKeyRef: \{ name: vouchryx-federation, key: peer_agents \} \}",
        "does not read the peer's agents from vouchryx-federation")
    has(r'\{ name: VOUCHRYX_AGENTS, value: "\$\(VOUCHRYX_ENROLLED_AGENTS\)\\n\$\(VOUCHRYX_PEER_AGENTS\)" \}',
        "does not compose VOUCHRYX_AGENTS from the enrolled agents and the peer's")
    has(r"name: VOUCHRYX_PEER_AUDIENCE_ENTRY\n\s*valueFrom: \{ configMapKeyRef: \{ name: vouchryx-federation, key: peer_audience_entry \} \}",
        "does not read the peer audience entry from vouchryx-federation")
    has(r'\{ name: VOUCHRYX_ALLOWED_AUDIENCES, value: "https://vouchryx\.agent-stack\.invalid\$\(VOUCHRYX_PEER_AUDIENCE_ENTRY\)" \}',
        "does not add the peer audience entry to the one agent audience")
    has(r"\{ name: peer-jwks, mountPath: /etc/vouchryx/peer, readOnly: true \}",
        "does not mount the peer key set read only at /etc/vouchryx/peer")
    has(r"name: peer-jwks\n\s*configMap: \{ name: vouchryx-peer-jwks, defaultMode: 0444, items: \[\{ key: jwks\.json, path: jwks\.json \}\] \}",
        "does not take the peer key set from ConfigMap vouchryx-peer-jwks")
    for v in ("VOUCHRYX_WORKLOAD_ISSUERS", "VOUCHRYX_AGENTS", "VOUCHRYX_ALLOWED_AUDIENCES"):
        n = len(re.findall(r"\bname: " + v + r"\b", vx_doc))
        if n != 1:
            fail(f"manifests/54-delegation.yaml: vouchryx sets {v} {n} times; a second entry would override the composed one")

# ---- C. the lib, against a stand-in kubectl ----
LIB = pathlib.Path("lib/vouchryx-federation.sh")
if not LIB.exists():
    fail("lib/vouchryx-federation.sh is absent: the issuer's checks are measured NOTHING")
else:
    tmp = pathlib.Path(tempfile.mkdtemp())
    good_jwks = tmp / "peer.jwks.json"
    good_jwks.write_text('{"keys":[{"kty":"EC","crv":"P-256","x":"AAAA","y":"BBBB","kid":"k1"}]}\n')
    (tmp / "notjwks.json").write_text("hello\n")
    mroot = tmp / "root"
    shutil.copytree("manifests", mroot / "manifests")

    def run(env, verb, root=None, state=None):
        """Source the lib with a stand-in k_ and run one function; returns (rc, out, err, calls, created)."""
        st = tmp / "state"
        if st.exists():
            shutil.rmtree(st)
        st.mkdir()
        for k, v in (state or {}).items():
            (st / k).write_text(v)
        script = r'''
set -euo pipefail
ST="$1"; shift
k_() {
  printf '%s\n' "$1" >> "$ST/calls"
  case "$1" in
    *"get configmap vouchryx-federation -o jsonpath="*)
      [ -f "$ST/fed-$(printf '%s' "$1" | sed -E 's/.*data\.([a-z_]+).*/\1/')" ] || return 1
      cat "$ST/fed-$(printf '%s' "$1" | sed -E 's/.*data\.([a-z_]+).*/\1/')" ;;
    *"get configmap vouchryx-federation -o name"*) [ -f "$ST/fed-issuer" ] || return 1; echo configmap/vouchryx-federation ;;
    *"get configmap vouchryx-workload -o name"*) [ -f "$ST/workload" ] || return 1; echo configmap/vouchryx-workload ;;
    *"get configmap vouchryx-agents -o jsonpath="*) cat "$ST/agents" ;;
    *"get configmap stack-wiring -o jsonpath="*) printf 'acme.example' ;;
    *"get deployment "*) case "$1" in *bedrock*) return 1 ;; esac; echo deployment ;;
    *" apply -f -"*|*" create -f -"*) cat >> "$ST/created" ;;
    *"rollout restart"*) : ;;
    *) : ;;
  esac
}
. "$LIB"
"$@"
'''
        e = {k: v for k, v in os.environ.items() if not k.startswith("VOUCHRYX_")}
        e.update(env)
        e["LIB"] = str(LIB.resolve())
        args = ["bash", "-c", script, "x", str(st)] + verb.split()
        if root is not None:
            args = args[:-len(verb.split())] + verb.replace("ROOT", str(root)).split()
        p = subprocess.run(args, capture_output=True, text=True, env=e, stdin=subprocess.DEVNULL)
        calls = (st / "calls").read_text() if (st / "calls").exists() else ""
        created = (st / "created").read_text() if (st / "created").exists() else ""
        return p.returncode, p.stdout, p.stderr, calls, created

    ENROLLED = {"agents": "agent://acme.example/agents/operator|agents|stack|sha256:" + "a" * 64 + "\n"
                          "agent://acme.example/agents/edge9|agents|stack|sha256:" + "b" * 64 + "\n",
                "workload": "x"}
    PEER = {"VOUCHRYX_ISSUER": "https://cloud.acme.example",
            "VOUCHRYX_PEER_ISSUER": "https://forge.acme.example",
            "VOUCHRYX_PEER_JWKS_FILE": str(good_jwks),
            "VOUCHRYX_PEER_AGENTS": "agent://acme.example/agents/edge, agent://acme.example/agents/edge2",
            "VOUCHRYX_PEER_AUDIENCE": "https://forge.acme.example"}

    # nothing set: check passes, settle writes the default and no peer
    rc, out, err, calls, created = run({}, f"vouchryx_federation_check {mroot}")
    if rc != 0:
        fail(f"vouchryx_federation_check with nothing set refused (exit {rc}): {err.strip()[:200]}")
    rc, out, err, calls, created = run({}, "vouchryx_federation_settle", state=ENROLLED)
    if rc != 0:
        fail(f"vouchryx_federation_settle with nothing set failed (exit {rc}): {err.strip()[:200]}")
    else:
        if f'issuer: "{DEFAULT}"' not in created:
            fail(f"settle with nothing set does not write issuer {DEFAULT!r} into vouchryx-federation")
        if 'peer_workload: ""' not in created or 'peer_agents: ""' not in created or 'peer_audience_entry: ""' not in created:
            fail("settle with nothing set writes a peer field that is not empty")
        if "rollout restart" in calls:
            fail("settle with nothing set on a fresh cluster restarts a consumer it has no reason to")

    # a peer site
    rc, out, err, calls, created = run(PEER, f"vouchryx_federation_check {mroot}")
    if rc != 0:
        fail(f"vouchryx_federation_check refused a well-formed peer site (exit {rc}): {err.strip()[:200]}")
    rc, out, err, calls, created = run(PEER, "vouchryx_federation_settle", state=ENROLLED)
    if rc != 0:
        fail(f"vouchryx_federation_settle failed on a well-formed peer site (exit {rc}): {err.strip()[:200]}")
    else:
        want_line = f"https://forge.acme.example|https://cloud.acme.example|{PEER_PATH}|peer"
        if f'peer_workload: "{want_line}"' not in created:
            fail(f"the peer workload line is not {want_line!r} (the peer's aud must be this site's own issuer, and it is marked |peer)")
        for aid in ("agent://acme.example/agents/edge", "agent://acme.example/agents/edge2"):
            if f"{aid}|agents|stack|workload:https://forge.acme.example#{aid}" not in created:
                fail(f"the peer agent {aid} is not a registry line bound workload:<peer>#<id> in unit agents")
        if 'peer_audience_entry: ",https://forge.acme.example"' not in created:
            fail("the peer audience is not added to the allowed audiences as ',<audience>'")
        if 'issuer: "https://cloud.acme.example"' not in created:
            fail("settle does not write the site's own VOUCHRYX_ISSUER")
        if "vouchryx-peer-jwks" not in created or '"keys"' not in created:
            fail("settle does not write the peer key set into ConfigMap vouchryx-peer-jwks")
    # the same site with an existing default issuer: a change restarts every consumer
    rc, out, err, calls, created = run(PEER, "vouchryx_federation_settle",
                                       state=dict(ENROLLED, **{"fed-issuer": DEFAULT, "fed-peer_workload": "",
                                                               "fed-peer_agents": "", "fed-peer_audience_entry": ""}))
    for dep in ("vouchryx", "tokenfuse-gateway", "wardryx"):
        if not re.search(r"rollout restart deployment/" + dep + r"\b", calls):
            fail(f"a changed issuer does not restart {dep}, which reads the issuer at start")
    # the same peer with a new key set: the trust anchor changed, so vouchryx restarts onto it
    same_peer = {"fed-issuer": "https://cloud.acme.example",
                 "fed-peer_workload": f"https://forge.acme.example|https://cloud.acme.example|{PEER_PATH}|peer",
                 "fed-peer_agents": "agent://acme.example/agents/edge|agents|stack|workload:https://forge.acme.example#agent://acme.example/agents/edge\n"
                                    "agent://acme.example/agents/edge2|agents|stack|workload:https://forge.acme.example#agent://acme.example/agents/edge2",
                 "fed-peer_audience_entry": ",https://forge.acme.example",
                 "fed-peer_jwks_sha256": "0" * 64}
    rc, out, err, calls, created = run(PEER, "vouchryx_federation_settle", state=dict(ENROLLED, **same_peer))
    if "peer_jwks_sha256:" not in created:
        fail("settle does not record the peer key set's sha256 in vouchryx-federation, so a new key set cannot be told from the old")
    if not re.search(r"rollout restart deployment/vouchryx\b", calls):
        fail("a new peer key set with every other setting unchanged does not restart vouchryx, which keeps the old trust anchor")
    # nothing changed: nothing restarts
    rc, out, err, calls, created = run({}, "vouchryx_federation_settle",
                                       state=dict(ENROLLED, **{"fed-issuer": DEFAULT, "fed-peer_workload": "",
                                                               "fed-peer_agents": "", "fed-peer_audience_entry": ""}))
    if "rollout restart" in calls:
        fail("settle restarts a consumer when nothing about the issuer changed")

    # refusals, each before anything is written
    def refused(label, env, needle, verb=None, state=None, root=None):
        rc, out, err, calls, created = run(env, verb or f"vouchryx_federation_check {mroot}", state=state)
        if rc == 0:
            fail(f"{label}: accepted")
        elif needle not in err:
            fail(f"{label}: refused, but without naming {needle!r}: {err.strip()[:200]}")
        if created:
            fail(f"{label}: wrote to the cluster before refusing")
        return err

    peer_only = {k: v for k, v in PEER.items() if k != "VOUCHRYX_ISSUER"}
    refused("a peer setting with no VOUCHRYX_ISSUER", peer_only, "still the default")
    refused("a peer setting with VOUCHRYX_ISSUER the default", dict(peer_only, VOUCHRYX_ISSUER=DEFAULT), "still the default")
    refused("a peer issuer equal to the own issuer", dict(PEER, VOUCHRYX_PEER_ISSUER=PEER["VOUCHRYX_ISSUER"]), "VOUCHRYX_PEER_ISSUER")
    refused("a peer audience equal to the own issuer", dict(PEER, VOUCHRYX_PEER_AUDIENCE=PEER["VOUCHRYX_ISSUER"]), "VOUCHRYX_PEER_AUDIENCE")
    for bad in ("cloud.acme.example", "ftp://cloud.acme.example", "https://", "https://cloud.acme.example/?x=1",
                "https://cloud.acme.example/#f", "https://cloud.acme.example|x"):
        refused(f"a malformed issuer {bad!r}", {"VOUCHRYX_ISSUER": bad}, "VOUCHRYX_ISSUER")
    err = refused("an issuer with userinfo", {"VOUCHRYX_ISSUER": "https://op:s3cr3tpw@cloud.acme.example"}, "VOUCHRYX_ISSUER")
    if "s3cr3tpw" in err:
        fail("the refusal of an issuer with userinfo echoes the password it refused")
    refused("a peer agent outside the agents namespace", dict(PEER, VOUCHRYX_PEER_AGENTS="agent://acme.example/other/edge"),
            "agents namespace")
    refused("a peer agent of another trust domain", dict(PEER, VOUCHRYX_PEER_AGENTS="agent://forge.example/agents/edge"),
            "agents namespace", verb="vouchryx_federation_settle", state=ENROLLED)
    refused("a peer agent already enrolled here", dict(PEER, VOUCHRYX_PEER_AGENTS="agent://acme.example/agents/edge9"),
            "already enrolled", verb="vouchryx_federation_settle", state=ENROLLED)
    refused("the operator's own agent named as a peer's", dict(PEER, VOUCHRYX_PEER_AGENTS="agent://acme.example/agents/operator"),
            "operator's own agent")
    refused("a peer key set that is not a key set", dict(PEER, VOUCHRYX_PEER_JWKS_FILE=str(tmp / "notjwks.json")),
            "VOUCHRYX_PEER_JWKS_FILE")
    refused("a peer issuer with no key set", {k: v for k, v in PEER.items() if k != "VOUCHRYX_PEER_JWKS_FILE"},
            "VOUCHRYX_PEER_JWKS_FILE")
    # a door that names an issuer of its own
    gw = mroot / "manifests" / "10-planes.yaml"
    t = gw.read_text()
    lit = t.replace("            - name: TOKENFUSE_DELEGATION_ISSUER\n              " + REF,
                    '            - { name: TOKENFUSE_DELEGATION_ISSUER, value: "http://vouchryx:4310" }', 1)
    if lit == t:
        fail("could not plant a literal door issuer in a copy of manifests/10-planes.yaml: the door check is measured NOTHING")
    else:
        gw.write_text(lit)
        refused("a door with an issuer of its own", {}, "issuer of its own")
        gw.write_text(t)

# ---- D. each launcher checks before it installs and settles after the mint ----
for path in ("deploy.sh", "cloud/gcp/deploy-gcp.sh", "cloud/aws/deploy-aws.sh"):
    try:
        lines = [(i + 1, l) for i, l in enumerate(open(path).read().split("\n")) if not l.lstrip().startswith("#")]
    except OSError:
        fail(f"{path} is absent: its issuer step is measured NOTHING")
        continue
    chk = [n for n, l in lines if re.search(r"\bvouchryx_federation_check\b", l)]
    inst = [n for n, l in lines if re.match(r'\s*bash\s+.*install(-gcp|-aws)?\.sh"', l)]
    mint = [n for n, l in lines if re.match(r"\s*vouchryx_mint_settle\s*$", l)]
    settle = [n for n, l in lines if re.match(r"\s*vouchryx_federation_settle\s*$", l)]
    if not chk:
        fail(f"{path}: never runs vouchryx_federation_check")
    elif inst and min(chk) > min(inst):
        fail(f"{path}: runs vouchryx_federation_check at line {min(chk)}, after its install at line {min(inst)}")
    if not settle:
        fail(f"{path}: never runs vouchryx_federation_settle, so vouchryx and every door wait for a ConfigMap nobody writes")
    elif mint and min(settle) < min(mint):
        fail(f"{path}: settles the issuer before vouchryx's mint, so a peer agent cannot be checked against the enrolled ones")

if fails:
    for f in fails:
        print("FAIL " + f)
    print(f"{len(fails)} problem(s). See CLAUDE.md invariant 99.")
    sys.exit(1)
print("OK: every door's issuer is the one VOUCHRYX_ISSUER in ConfigMap vouchryx-federation; vouchryx composes the peer "
      "line, the peer's agents and audience from it; the lib writes them and refuses, before anything is written, a peer "
      "on the default issuer, a peer issuer or audience equal to its own, a malformed issuer, a peer agent outside this "
      "site's namespace or already enrolled, and a door with an issuer of its own; each launcher checks before it installs.")
PY
