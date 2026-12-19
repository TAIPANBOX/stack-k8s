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
#   A. In manifests/*.yaml and the agent templates every VOUCHRYX_ISSUER, TOKENFUSE_DELEGATION_ISSUER and
#      WARDRYX_AGENT_TOKEN_ISSUER is the one reference `configMapKeyRef: { name: vouchryx-federation,
#      key: issuer }`, once per workload, never a literal; vouchryx, the gateway, the broker, the Bedrock
#      door, wardryx and the three agent templates (which build their DPoP htu from the issuer, not from
#      the address they call) are each found, or this measured NOTHING.
#   B. vouchryx takes the peer half from that ConfigMap: VOUCHRYX_WORKLOAD_ISSUERS is the cluster's own
#      line and the peer line, VOUCHRYX_AGENTS_FILE the enrolled agents and the peer's, the allowed audiences
#      the agent audience and the peer audience entry, and the peer key set is mounted read only at
#      /etc/vouchryx/peer from ConfigMap vouchryx-peer-jwks. The cluster's own workload ConfigMap is not
#      optional, because an unresolved $(VAR) stays in the value as written.
#   C. lib/vouchryx-federation.sh, run against a stand-in kubectl: nothing set writes the default
#      issuer and no peer; a peer site of another trust domain writes `<peer>|<own>|/etc/vouchryx/peer/jwks.json|peer`,
#      one registry line `<local id>|peer|stack|workload:<peer>#<peer subject>` per pair and `,<peer>`;
#      a later deploy that names nothing keeps the issuer and the peer and restarts nothing; a new key set
#      or a changed issuer restarts every consumer, a run cut short in its restarts is restarted by the
#      next one (applied_sha256 moves only after them), and `VOUCHRYX_PEER_ISSUER=none` takes the peer
#      away; and it refuses, before anything is written, a peer without the site's own issuer, a peer
#      equal to the own issuer or to the shared default, a malformed issuer (no scheme, userinfo, a
#      query, a fragment, a `|`, an upper-case host, a trailing dot or slash, a port with a leading zero
#      or above 65535), VOUCHRYX_PEER_AUDIENCE, a peer key set with no key or with a private member, a
#      pair that is not one, a local id outside agent://peer.<trust domain>/, a peer subject that is not
#      an agent id or is bound twice, a local id already enrolled, and a door that names an issuer of
#      its own or names it twice. A refusal never echoes the userinfo or the private key it refused.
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


def job_name(doc):
    if not re.search(r"(?m)^kind:\s*Job\s*$", doc):
        return None
    m = re.search(r"(?m)^  (?:generateName|name):\s*([\w.-]+)", doc)
    return m.group(1) if m else None


def deployment_name(doc):
    if not re.search(r"(?m)^kind:\s*Deployment\s*$", doc):
        return None
    m = re.search(r"(?m)^  name:\s*([\w.-]+)", doc)
    return m.group(1) if m else None


# ---- A. every door's and every agent template's issuer is the one reference, once ----
mans = sorted(pathlib.Path("manifests").glob("*.yaml"))
if not mans:
    print("FAIL: no manifests/*.yaml: the doors' issuer is measured NOTHING")
    sys.exit(1)
TEMPLATES = sorted(pathlib.Path("agent-tokens").glob("*.yaml")) + sorted(pathlib.Path("agent-tokens").glob("*/*.yaml"))
seen = {}
for p in mans + TEMPLATES:
    for d in docs(p.read_text()):
        name = deployment_name(d) or job_name(d)
        lines = live_lines(d)
        counts = {}
        for i, l in enumerate(lines):
            for door in DOORS:
                if re.search(r"\bname:\s*" + door + r"\b", l):
                    counts[door] = counts.get(door, 0) + 1
                    nxt = lines[i + 1].strip() if i + 1 < len(lines) else ""
                    if "value:" in l or nxt != REF:
                        fail(f"{p}: {name or '?'} sets {door} to something other than the one reference "
                             f"`{REF}`: a door with an issuer of its own refuses every token the site's vouchryx mints")
                    seen.setdefault(door, set()).add(name)
        for door, n in counts.items():
            if n > 1:
                fail(f"{p}: {name or '?'} sets {door} {n} times; the later entry wins without a word")
need = {"VOUCHRYX_ISSUER": {"vouchryx", "agent-example", "agent-run-", "agent-confined"},
        "TOKENFUSE_DELEGATION_ISSUER": {"tokenfuse-gateway", "tokenfuse-mcp-broker", "tokenfuse-gateway-bedrock"},
        "WARDRYX_AGENT_TOKEN_ISSUER": {"wardryx"}}
for door, names in need.items():
    missing = names - seen.get(door, set())
    if missing:
        fail(f"{door} is not set on {sorted(missing)}: that door's or agent's issuer is measured NOTHING "
             "(an agent builds its DPoP htu from the issuer, not from the address it calls)")
for p in TEMPLATES:
    t = "\n".join(live_lines(p.read_text()))
    if re.search(r"(?m)^kind:\s*(Deployment|Job)\s*$", t) and "VOUCHRYX_ISSUER" not in t:
        fail(f"{p}: an agent template that does not read VOUCHRYX_ISSUER from vouchryx-federation, so on a site "
             "whose issuer is not the in-cluster address its every DPoP proof is refused")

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
    has(r"name: FEDERATION_LOCAL_WORKLOAD_ISSUERS\n\s*valueFrom: \{ configMapKeyRef: \{ name: vouchryx-workload, key: issuers \} \}",
        "does not read the cluster's own workload line, not optional, from vouchryx-workload")
    has(r"name: FEDERATION_PEER_WORKLOAD_ISSUER\n\s*valueFrom: \{ configMapKeyRef: \{ name: vouchryx-federation, key: peer_workload \} \}",
        "does not read the peer line from vouchryx-federation")
    has(r"name: VOUCHRYX_PEER_REVOCATIONS\n\s*valueFrom: \{ configMapKeyRef: \{ name: vouchryx-federation, key: peer_revocations \} \}",
        "does not read VOUCHRYX_PEER_REVOCATIONS, not optional, from vouchryx-federation")
    has(r'\{ name: VOUCHRYX_WORKLOAD_ISSUERS, value: "\$\(FEDERATION_LOCAL_WORKLOAD_ISSUERS\)\\n\$\(FEDERATION_PEER_WORKLOAD_ISSUER\)" \}',
        "does not compose VOUCHRYX_WORKLOAD_ISSUERS from the cluster's line and the peer line")
    has(r"name: agents-enrolled\n\s*configMap: \{ name: vouchryx-agents, defaultMode: 0444, items: \[\{ key: agents, path: agents \}\] \}",
        "does not read the enrolled agents from vouchryx-agents as a directory mount (a subPath never updates)")
    has(r"name: agents-peer\n\s*configMap: \{ name: vouchryx-federation, defaultMode: 0444, items: \[\{ key: peer_agents, path: peer_agents \}\] \}",
        "does not read the peer's agents from vouchryx-federation as a directory mount")
    has(r'\{ name: VOUCHRYX_AGENTS_FILE, value: "/etc/vouchryx/agents/agents" \}',
        "does not feed the registry through VOUCHRYX_AGENTS_FILE (a removal then waits for a pod roll)")
    has(r'\{ name: VOUCHRYX_AGENTS_RELOAD_SECONDS, value: "5" \}', "does not write the agents reread interval out")
    has(r"name: agents-compose\n(?:.*\n){1,6}?\s*command: \[\"sh\", \"-c\", \"compose\(\) \{ \{ cat /in/enrolled/agents && echo && cat /in/peer/peer_agents; \}",
        "has no agents-compose container joining the enrolled agents and the peer's")
    has(r"name: agents-compose-once\n",
        "has no init container that composes the agents file before vouchryx starts")
    if re.search(r"name: VOUCHRYX_AGENTS\b(?!_)", vx_doc):
        fail("manifests/54-delegation.yaml: vouchryx reads VOUCHRYX_AGENTS again; a removal then waits for a pod roll")
    has(r"name: FEDERATION_PEER_AUDIENCE_ENTRY\n\s*valueFrom: \{ configMapKeyRef: \{ name: vouchryx-federation, key: peer_audience_entry \} \}",
        "does not read the peer audience entry from vouchryx-federation")
    has(r'\{ name: VOUCHRYX_ALLOWED_AUDIENCES, value: "https://vouchryx\.agent-stack\.invalid\$\(FEDERATION_PEER_AUDIENCE_ENTRY\)" \}',
        "does not add the peer audience entry to the one agent audience")
    has(r"\{ name: peer-jwks, mountPath: /etc/vouchryx/peer, readOnly: true \}",
        "does not mount the peer key set read only at /etc/vouchryx/peer")
    has(r"name: peer-jwks\n\s*configMap: \{ name: vouchryx-peer-jwks, defaultMode: 0444, items: \[\{ key: jwks\.json, path: jwks\.json \}\] \}",
        "does not take the peer key set from ConfigMap vouchryx-peer-jwks")
    for v in ("VOUCHRYX_WORKLOAD_ISSUERS", "VOUCHRYX_AGENTS_FILE", "VOUCHRYX_ALLOWED_AUDIENCES"):
        n = len(re.findall(r"\bname: " + v + r"\b", vx_doc))
        if n != 1:
            fail(f"manifests/54-delegation.yaml: vouchryx sets {v} {n} times; a second entry would override the composed one")

# ---- C. the lib, against a stand-in kubectl ----
LIB = pathlib.Path("lib/vouchryx-federation.sh")
peer_created = ""
if not LIB.exists():
    fail("lib/vouchryx-federation.sh is absent: the issuer's checks are measured NOTHING")
else:
    tmp = pathlib.Path(tempfile.mkdtemp())
    GOOD_JWKS = '{"keys":[{"kty":"EC","crv":"P-256","x":"AAAA","y":"BBBB","kid":"k1"}]}'
    NEW_JWKS = '{"keys":[{"kty":"EC","crv":"P-256","x":"CCCC","y":"DDDD","kid":"k2"}]}'
    good_jwks = tmp / "peer.jwks.json"
    good_jwks.write_text(GOOD_JWKS + "\n")
    new_jwks = tmp / "peer2.jwks.json"
    new_jwks.write_text(NEW_JWKS + "\n")
    (tmp / "notjwks.json").write_text("hello\n")
    (tmp / "empty.jwks.json").write_text('{"keys": [ ]}\n')
    (tmp / "private.jwks.json").write_text('{"keys":[{"kty":"EC","crv":"P-256","x":"AAAA","y":"BBBB","d":"SECRET"}]}\n')
    # Each of these passes a text scan for "keys" and "kty", and vouchryx's own reading (internal/config
    # parseKeySet, a JSON decode, then a kty and a kid on every key) refuses it: so must the launcher.
    (tmp / "nokid.jwks.json").write_text('{"keys":[{"kty":"EC","crv":"P-256","x":"AAAA","y":"BBBB"}]}\n')
    (tmp / "emptykid.jwks.json").write_text('{"keys":[{"kty":"EC","crv":"P-256","x":"AAAA","y":"BBBB","kid":""}]}\n')
    (tmp / "numkid.jwks.json").write_text('{"keys":[{"kty":"EC","crv":"P-256","x":"AAAA","y":"BBBB","kid":7}]}\n')
    (tmp / "secondnokty.jwks.json").write_text('{"keys":[{"kty":"EC","crv":"P-256","x":"AAAA","y":"BBBB","kid":"k1"},{"crv":"P-256","x":"C","y":"D","kid":"k2"}]}\n')
    (tmp / "notjson.jwks.json").write_text('not json at all: "keys": [ "kty" ]\n')
    (tmp / "keynotobject.jwks.json").write_text('{"keys":["kty",{"kty":"EC","kid":"k1"}]}\n')
    (tmp / "foldedkid.jwks.json").write_text('{"keys":[{"kty":"EC","crv":"P-256","x":"AAAA","y":"BBBB","kid":"k1","KID":""}]}\n')
    (tmp / "dupkid.jwks.json").write_text('{"keys":[{"kty":"EC","crv":"P-256","x":"AAAA","y":"BBBB","kid":"k1","kid":""}]}\n')
    (tmp / "foldedprivate.jwks.json").write_text('{"keys":[{"kty":"EC","crv":"P-256","x":"AAAA","y":"BBBB","kid":"k1","D":"SECRET"}]}\n')
    # vouchryx decodes kty crv x y n e kid use alg into Go strings (agent-stack-go delegation/jose.go), folding the
    # name's case, so a member of another JSON type refuses the whole set; and NaN or Infinity is not JSON to Go.
    for f, member in (("xnum", '"x":5'), ("enum", '"e":65537'), ("uselist", '"use":["sig"]'), ("algobj", '"alg":{}'),
                      ("upperxnum", '"X":5'), ("crvbool", '"crv":true'), ("nan", '"foo":NaN'), ("inf", '"foo":-Infinity')):
        (tmp / f"{f}.jwks.json").write_text('{"keys":[{"kty":"EC","kid":"k1","y":"BBBB",%s}]}\n' % member)
    (tmp / "nullmembers.jwks.json").write_text('{"keys":[{"kty":"EC","crv":null,"x":"AAAA","y":"BBBB","kid":"k1","use":null}]}\n')
    # The stand-in cluster's memory of vouchryx-federation: what this run applied last, else the state it began
    # with; and vouchryx's start line as it would log it on what the ConfigMaps hold (a pod not restarted in this
    # run logged what it started on, the state's kept values).
    helper = tmp / "cluster.py"
    helper.write_text(r'''
import pathlib, re, sys
verb, st = sys.argv[1], pathlib.Path(sys.argv[2])
def lines(t): return [l for l in t.split("\n") if l.strip()]
def applied():
    created = (st / "created").read_text() if (st / "created").exists() else ""
    if "name: vouchryx-federation" not in created:
        return None
    doc = created.split("name: vouchryx-federation")[-1]
    out = {}
    for m in re.finditer(r'(?m)^  ([a-z_0-9]+): "([^"]*)"', doc):
        out[m.group(1)] = m.group(2)
    m = re.search(r"(?m)^  peer_agents: \|-\n((?:    .*\n?)+)", doc)
    out["peer_agents"] = "\n".join(l[4:] for l in m.group(1).splitlines()) if m else ""
    for m in re.finditer(r'"applied_sha256":"([0-9a-f]*)"', (st / "calls").read_text() if (st / "calls").exists() else ""):
        out["applied_sha256"] = m.group(1)
    return out
def kept(key):
    f = st / ("fed-" + key)
    return f.read_text() if f.exists() else ""
if verb == "get":
    a = applied()
    if a is None:
        if not (st / "fed-issuer").exists():
            sys.exit(1)
        sys.stdout.write(kept(sys.argv[3]))
    else:
        sys.stdout.write(a.get(sys.argv[3], ""))
elif verb == "log":
    a = applied() if (st / "vx-restarted").exists() or not (st / "fed-issuer").exists() else None
    pa = a.get("peer_agents", "") if a is not None else kept("peer_agents")
    pw = a.get("peer_workload", "") if a is not None else kept("peer_workload")
    n = lambda f: len(lines((st / f).read_text())) if (st / f).exists() else 0
    print("2026/12/10 10:00:00 vouchryx: the client_credentials grant is open: %d agent(s) enrolled, %d workload issuer(s)"
          % (n("agents") + len(lines(pa)), n("workload") + (1 if pw.strip() else 0)))
''')
    mroot = tmp / "root"
    shutil.copytree("manifests", mroot / "manifests")
    shutil.copytree("agent-tokens", mroot / "agent-tokens")

    def run(env, verb, state=None, fail_restart=None, vx_down=False):
        """Source the lib with a stand-in k_ and run one function; returns (rc, out, err, calls, created)."""
        st = tmp / "state"
        if st.exists():
            shutil.rmtree(st)
        st.mkdir()
        for k, v in (state or {}).items():
            (st / k).write_text(v)
        script = r"""
set -euo pipefail
ST="$1"; shift
k_() {
  printf '%s\n' "$1" >> "$ST/calls"
  case "$1" in
    *"get configmap vouchryx-peer-jwks -o jsonpath="*) [ -f "$ST/peerjwks" ] || return 1; cat "$ST/peerjwks" ;;
    *"get configmap vouchryx-federation -o jsonpath="*)
      python3 "$HELPER" get "$ST" "$(printf '%s' "$1" | sed -E 's/.*data\.([a-z_0-9]+).*/\1/')" ;;
    *"get configmap vouchryx-federation -o name"*) [ -f "$ST/fed-issuer" ] || return 1; echo configmap/vouchryx-federation ;;
    *"get configmap vouchryx-workload -o name"*) [ -f "$ST/workload" ] || return 1; echo configmap/vouchryx-workload ;;
    *"get configmap vouchryx-workload -o jsonpath="*) [ -f "$ST/workload" ] || return 1; cat "$ST/workload" ;;
    *"get configmap vouchryx-agents -o jsonpath="*) cat "$ST/agents" ;;
    *"get configmap stack-wiring -o jsonpath="*) printf 'acme.example' ;;
    *"get deployment "*) case "$1" in *bedrock*) return 1 ;; esac; echo deployment ;;
    *" apply -f -"*|*" create -f -"*) cat >> "$ST/created" ;;
    *"rollout restart deployment/"*) [ -n "${FAIL_RESTART:-}" ] && case "$1" in *"$FAIL_RESTART"*) return 1 ;; esac
      case "$1" in *deployment/vouchryx*) : > "$ST/vx-restarted" ;; esac; : ;;
    *"rollout status deployment/vouchryx"*) [ -z "${VX_DOWN:-}" ] ;;
    *"logs deployment/vouchryx"*"--previous"*) [ -f "$ST/vxprev" ] && cat "$ST/vxprev"; return 0 ;;
    *"logs deployment/vouchryx"*)
      if [ -f "$ST/vxlog" ]; then cat "$ST/vxlog"; return 0; fi
      if [ -f "$ST/vxlog-before" ] && [ ! -f "$ST/vx-restarted" ]; then cat "$ST/vxlog-before"; return 0; fi
      [ -n "${VX_DOWN:-}" ] && return 1
      # vouchryx as it would start on what was written: its start line counts the agents and workload
      # issuers of the ConfigMaps (enrolled + peer). Before any restart a kept pod logged the kept counts.
      python3 "$HELPER" log "$ST"
      ;;
    *) : ;;
  esac
}
. "$LIB"
"$@"
"""
        e = {k: v for k, v in os.environ.items() if not k.startswith("VOUCHRYX_")}
        e.update(env)
        e["LIB"] = str(LIB.resolve())
        e["HELPER"] = str(helper)
        if fail_restart:
            e["FAIL_RESTART"] = fail_restart
        if vx_down:
            e["VX_DOWN"] = "1"
        e["VXF_ROLLOUT_TIMEOUT"] = "5"
        e["VXF_LOG_RETRY_SLEEP"] = "0"
        p = subprocess.run(["bash", "-c", script, "x", str(st)] + verb.split(), capture_output=True, text=True,
                           env=e, stdin=subprocess.DEVNULL)
        calls = (st / "calls").read_text() if (st / "calls").exists() else ""
        created = (st / "created").read_text() if (st / "created").exists() else ""
        return p.returncode, p.stdout, p.stderr, calls, created

    def refused(label, env, needle, verb=None, state=None):
        rc, out, err, calls, created = run(env, verb or f"vouchryx_federation_check {mroot}", state=state)
        if rc == 0:
            fail(f"{label}: accepted")
        elif needle not in err:
            fail(f"{label}: refused, but without naming {needle!r}: {err.strip()[:200]}")
        if created:
            fail(f"{label}: wrote to the cluster before refusing")
        return err

    ENROLLED = {"agents": "agent://acme.example/agents/operator|agents|stack|sha256:" + "a" * 64 + "\n"
                          "agent://peer.acme.example/edge9|peer|stack|sha256:" + "b" * 64 + "\n",
                "workload": "x"}
    PEER = {"VOUCHRYX_ISSUER": "https://cloud.acme.example",
            "VOUCHRYX_PEER_ISSUER": "https://forge.home.example",
            "VOUCHRYX_PEER_JWKS_FILE": str(good_jwks),
            "VOUCHRYX_PEER_AGENTS": "agent://peer.acme.example/edge=agent://forge.home.example/agents/operator, "
                                    "agent://peer.acme.example/edge2=agent://forge.home.example/agents/scout"}

    def kept_from(created):
        """The vouchryx-federation data the lib last wrote, as stand-in state for a later run."""
        st = dict(ENROLLED)
        doc = created.split("name: vouchryx-federation")[-1]
        for k in ("issuer", "peer_issuer", "peer_agents_spec", "peer_workload", "peer_audience_entry",
                  "peer_jwks_sha256", "applied_sha256"):
            m = re.search(r"(?m)^  " + k + r': "([^"]*)"', doc)
            st["fed-" + k] = m.group(1) if m else ""
        m = re.search(r"(?m)^  peer_agents: \|-\n((?:    .*\n?)+)", doc)
        st["fed-peer_agents"] = "\n".join(l[4:] for l in m.group(1).splitlines()) if m else ""
        jw = created.split("name: vouchryx-peer-jwks")[-1].split("jwks.json: |\n", 1)[-1].split("\n")[0].strip()
        st["peerjwks"] = jw
        return st

    # nothing set: check passes, settle writes the default and no peer, a fresh cluster restarts nothing
    rc, out, err, calls, created = run({}, f"vouchryx_federation_check {mroot}")
    if rc != 0:
        fail(f"vouchryx_federation_check with nothing set refused (exit {rc}): {err.strip()[:200]}")
    rc, out, err, calls, created = run({}, "vouchryx_federation_settle", state=ENROLLED)
    if rc != 0:
        fail(f"vouchryx_federation_settle with nothing set failed (exit {rc}): {err.strip()[:200]}")
    else:
        if f'issuer: "{DEFAULT}"' not in created:
            fail(f"settle with nothing set does not write issuer {DEFAULT!r} into vouchryx-federation")
        if 'peer_workload: ""' not in created or 'peer_agents: ""' not in created or 'peer_audience_entry: ""' not in created \
                or 'peer_revocations: ""' not in created:
            fail("settle with nothing set writes a peer field that is not empty")
        if "rollout restart" in calls:
            fail("settle with nothing set on a fresh cluster restarts a consumer it has no reason to")

    # a peer site whose agents carry another trust domain's subject
    rc, out, err, calls, created = run(PEER, f"vouchryx_federation_check {mroot}")
    if rc != 0:
        fail(f"vouchryx_federation_check refused a well-formed peer site (exit {rc}): {err.strip()[:200]}")
    rc, out, err, calls, peer_created = run(PEER, "vouchryx_federation_settle", state=ENROLLED)
    if rc != 0:
        fail(f"vouchryx_federation_settle failed on a well-formed peer site (exit {rc}): {err.strip()[:200]}")
    else:
        want_line = f"https://forge.home.example|https://cloud.acme.example|{PEER_PATH}|peer"
        if 'peer_revocations: "https://forge.home.example|unread"' not in peer_created:
            fail("a peer is trusted and vouchryx's revocation line for it is not `<peer>|unread` (vouchryx 1.0 refuses to start on a |peer line with none)")
        if f'peer_workload: "{want_line}"' not in peer_created:
            fail(f"the peer workload line is not {want_line!r} (the peer's aud must be this site's own issuer, and it is marked |peer)")
        for loc, sub in (("agent://peer.acme.example/edge", "agent://forge.home.example/agents/operator"),
                         ("agent://peer.acme.example/edge2", "agent://forge.home.example/agents/scout")):
            if f"{loc}|peer|stack|workload:https://forge.home.example#{sub}" not in peer_created:
                fail(f"the peer agent {loc} is not a registry line in unit peer bound workload:<peer>#<the peer token's sub> {sub}")
        if 'peer_audience_entry: ",https://forge.home.example"' not in peer_created:
            fail("the peer's issuer is not added to the allowed audiences as ',<peer issuer>'")
        if 'issuer: "https://cloud.acme.example"' not in peer_created:
            fail("settle does not write the site's own VOUCHRYX_ISSUER")
        if "vouchryx-peer-jwks" not in peer_created or '"keys"' not in peer_created:
            fail("settle does not write the peer key set into ConfigMap vouchryx-peer-jwks")

    if rc == 0:
        kept = kept_from(peer_created)
        # a later deploy that names nothing keeps the issuer and the peer, and restarts nothing
        rc, out, err, calls, created = run({}, "vouchryx_federation_settle", state=kept)
        if rc != 0:
            fail(f"a deploy that names nothing, on a cluster with a peer, failed (exit {rc}): {err.strip()[:200]}")
        elif 'issuer: "https://cloud.acme.example"' not in created or f'peer_workload: "{want_line}"' not in created \
                or "workload:https://forge.home.example#agent://forge.home.example/agents/operator" not in created:
            fail("a deploy that names nothing put the issuer back to the default or dropped the peer it had kept")
        elif "rollout restart" in calls:
            fail("a deploy that names nothing, with every setting kept, restarts a consumer")
        # the same peer with a new key set restarts vouchryx onto the new trust anchor
        rc, out, err, calls, created = run(dict(PEER, VOUCHRYX_PEER_JWKS_FILE=str(new_jwks)), "vouchryx_federation_settle", state=kept)
        if "peer_jwks_sha256:" not in created:
            fail("settle does not record the peer key set's sha256 in vouchryx-federation, so a new key set cannot be told from the old")
        if not re.search(r"rollout restart deployment/vouchryx\b", calls):
            fail("a new peer key set with every other setting unchanged does not restart vouchryx, which keeps the old trust anchor")
        # a run cut short in its restarts is restarted again by the next run
        rc, out, err, calls, cut = run(dict(PEER, VOUCHRYX_PEER_JWKS_FILE=str(new_jwks)), "vouchryx_federation_settle",
                                       state=kept, fail_restart="wardryx")
        if rc == 0:
            fail("a restart that failed did not stop the settle")
        if re.search(r"patch configmap vouchryx-federation .*applied_sha256", calls):
            fail("settle records the settings as applied though a restart failed, so the next deploy leaves a door on the old trust anchor")
        st2 = kept_from(cut)
        rc, out, err, calls, created = run(dict(PEER, VOUCHRYX_PEER_JWKS_FILE=str(new_jwks)), "vouchryx_federation_settle", state=st2)
        if not re.search(r"rollout restart deployment/wardryx\b", calls):
            fail("after a run whose restarts were cut short, the next deploy with the same settings does not restart the consumers again")
        if not re.search(r"patch configmap vouchryx-federation .*applied_sha256", calls):
            fail("after its restarts went through, settle does not record the settings as applied")
        # VOUCHRYX_PEER_ISSUER=none takes the kept peer away
        rc, out, err, calls, created = run({"VOUCHRYX_PEER_ISSUER": "none"}, "vouchryx_federation_settle", state=kept)
        if rc != 0 or 'peer_workload: ""' not in created or 'issuer: "https://cloud.acme.example"' not in created:
            fail("VOUCHRYX_PEER_ISSUER=none does not take the kept peer away while keeping the issuer")
        refused("the issuer put back to the default while a peer is kept", {"VOUCHRYX_ISSUER": DEFAULT},
                "Take the peer away first", verb="vouchryx_federation_settle", state=kept)
    # a changed issuer restarts every consumer
    rc, out, err, calls, created = run(PEER, "vouchryx_federation_settle",
                                       state=dict(ENROLLED, **{"fed-issuer": DEFAULT, "fed-applied_sha256": "0" * 64}))
    for dep in ("vouchryx", "tokenfuse-gateway", "wardryx"):
        if not re.search(r"rollout restart deployment/" + dep + r"\b", calls):
            fail(f"a changed issuer does not restart {dep}, which reads the issuer at start")

    for bad in ("cloud.acme.example", "ftp://cloud.acme.example", "https://", "https://cloud.acme.example/?x=1",
                "https://cloud.acme.example/#f", "https://cloud.acme.example|x", "https://Cloud.acme.example",
                "https://cloud.acme.example.", "https://cloud.acme.example/", "https://cloud.acme.example:0443",
                "https://cloud.acme.example:70000"):
        refused(f"a malformed issuer {bad!r}", {"VOUCHRYX_ISSUER": bad}, "VOUCHRYX_ISSUER")
    err = refused("an issuer with userinfo", {"VOUCHRYX_ISSUER": "https://op:s3cr3tpw@cloud.acme.example"}, "VOUCHRYX_ISSUER")
    if "s3cr3tpw" in err:
        fail("the refusal of an issuer with userinfo echoes the password it refused")
    peer_only = {k: v for k, v in PEER.items() if k != "VOUCHRYX_ISSUER"}
    refused("a peer with no VOUCHRYX_ISSUER", peer_only, "VOUCHRYX_ISSUER given with it")
    refused("a peer with VOUCHRYX_ISSUER the default", dict(peer_only, VOUCHRYX_ISSUER=DEFAULT), "VOUCHRYX_ISSUER given with it")
    refused("a peer issuer equal to the own issuer", dict(PEER, VOUCHRYX_PEER_ISSUER=PEER["VOUCHRYX_ISSUER"]), "VOUCHRYX_PEER_ISSUER")
    refused("a peer issuer that is the shared default", dict(PEER, VOUCHRYX_PEER_ISSUER=DEFAULT), "VOUCHRYX_PEER_ISSUER")
    refused("VOUCHRYX_PEER_AUDIENCE, merged into the peer issuer", dict(PEER, VOUCHRYX_PEER_AUDIENCE="https://forge.home.example"),
            "VOUCHRYX_PEER_AUDIENCE is gone")
    refused("a peer agent with no peer subject", dict(PEER, VOUCHRYX_PEER_AGENTS="agent://peer.acme.example/edge"), "pair")
    refused("a peer agent outside the peer namespace", dict(PEER, VOUCHRYX_PEER_AGENTS="agent://acme.example/agents/edge=agent://forge.home.example/agents/operator"),
            "peer namespace")
    refused("a peer agent of another trust domain here", dict(PEER, VOUCHRYX_PEER_AGENTS="agent://peer.forge.example/edge=agent://forge.home.example/agents/operator"),
            "peer namespace", verb="vouchryx_federation_settle", state=ENROLLED)
    refused("a peer subject that is not an agent id", dict(PEER, VOUCHRYX_PEER_AGENTS="agent://peer.acme.example/edge=operator"),
            "peer subject")
    refused("one peer subject bound twice", dict(PEER, VOUCHRYX_PEER_AGENTS="agent://peer.acme.example/a=agent://forge.home.example/agents/x,agent://peer.acme.example/b=agent://forge.home.example/agents/x"),
            "twice")
    refused("a peer agent already enrolled here", dict(PEER, VOUCHRYX_PEER_AGENTS="agent://peer.acme.example/edge9=agent://forge.home.example/agents/edge9"),
            "already enrolled", verb="vouchryx_federation_settle", state=ENROLLED)
    refused("a peer key set that is not a key set", dict(PEER, VOUCHRYX_PEER_JWKS_FILE=str(tmp / "notjwks.json")), "VOUCHRYX_PEER_JWKS_FILE")
    refused("a peer key set with no key", dict(PEER, VOUCHRYX_PEER_JWKS_FILE=str(tmp / "empty.jwks.json")), "holds no key")
    err = refused("a peer key set carrying a private key", dict(PEER, VOUCHRYX_PEER_JWKS_FILE=str(tmp / "private.jwks.json")), "private")
    if "SECRET" in err:
        fail("the refusal of a key set with a private member echoes it")
    refused("a peer issuer with no key set", {k: v for k, v in PEER.items() if k != "VOUCHRYX_PEER_JWKS_FILE"}, "VOUCHRYX_PEER_JWKS_FILE")
    # vouchryx's grammar, mirrored (CLAUDE.md invariant 99, @decided 2026-12-10): an agent id is
    # ^agent://[a-z0-9.-]+/[a-z0-9._/-]+$ (vouchryx internal/agents agentEntry), and one line it refuses
    # refuses the WHOLE registry, so the site's own agents lose their tokens with it.
    for loc in ("agent://peer.acme.example/Forge-Bot", "agent://peer.acme.example/EDGE", "agent://peer.acme.example/edgE"):
        refused(f"an upper-case local id {loc!r}", dict(PEER, VOUCHRYX_PEER_AGENTS=f"{loc}=agent://forge.home.example/agents/operator"),
                "lower-case")
        refused(f"an upper-case local id {loc!r} at settle", dict(PEER, VOUCHRYX_PEER_AGENTS=f"{loc}=agent://forge.home.example/agents/operator"),
                "lower-case", verb="vouchryx_federation_settle", state=ENROLLED)
    for sub in ("agent://forge.home.example/agents/Operator", "agent://Forge.home.example/agents/operator"):
        refused(f"an upper-case peer subject {sub!r}", dict(PEER, VOUCHRYX_PEER_AGENTS=f"agent://peer.acme.example/edge={sub}"),
                "lower-case")
    for sub in ("agent://forge.home.example/agents/op#x", "agent://forge.home.example/agents/op%41"):
        refused(f"a peer subject with {sub[-2:]!r}", dict(PEER, VOUCHRYX_PEER_AGENTS=f"agent://peer.acme.example/edge={sub}"),
                "peer subject")
    # an issuer vouchryx's url.Parse would take, or read differently, that no htu can be built from
    for bad in ("https://cloud.acme.example/a%41", "https://cloud.acme.example/%zz", "https://cloud.acme.example//x",
                "https://cloud.acme.example/x/"):
        refused(f"an issuer {bad!r}", dict(PEER, VOUCHRYX_ISSUER=bad), "VOUCHRYX_ISSUER")
        refused(f"a peer issuer {bad!r}", dict(PEER, VOUCHRYX_PEER_ISSUER=bad.replace("cloud.acme", "forge.home")), "VOUCHRYX_PEER_ISSUER")
    # a key set vouchryx reads as no key set, or as a key with no kid or no kty
    for f, label, needle in (("nokid", "a key with no kid", "kid"), ("emptykid", "a key with an empty kid", "kid"),
                             ("numkid", "a key whose kid is not a string", "kid"),
                             ("secondnokty", "a second key with no kty", "kty"),
                             ("notjson", "text that is not JSON", "not a JSON key set"),
                             ("keynotobject", "a key that is not an object", "not a JSON key set"),
                             ("foldedkid", "a kid that a case-folded KID member empties", "letter case"),
                             ("dupkid", "a member named twice", "twice"),
                             ("foldedprivate", "a private member spelled in upper case", "private"),
                             ("xnum", "x as a number", "type"), ("enum", "e as a number", "type"),
                             ("uselist", "use as a list", "type"), ("algobj", "alg as an object", "type"),
                             ("upperxnum", "X as a number", "type"), ("crvbool", "crv as a boolean", "type"),
                             ("nan", "NaN", "not a JSON key set"), ("inf", "-Infinity", "not a JSON key set")):
        err = refused(f"a peer key set with {label}", dict(PEER, VOUCHRYX_PEER_JWKS_FILE=str(tmp / f"{f}.jwks.json")), needle)
        if "SECRET" in err:
            fail(f"the refusal of a peer key set with {label} echoes a key member")
    rc, out, err, calls, created = run(dict(PEER, VOUCHRYX_PEER_JWKS_FILE=str(tmp / "nullmembers.jwks.json")), f"vouchryx_federation_check {mroot}")
    if rc != 0:
        fail(f"a peer key set with null crv and use, which vouchryx reads as empty strings, is refused: {err.strip()[:200]}")
    # a line break inside VOUCHRYX_PEER_AGENTS would be saved folded into a space, and every later deploy refuses it
    for sep in ("\n", "\r\n", ",\n"):
        refused(f"VOUCHRYX_PEER_AGENTS with {sep!r} between its pairs",
                dict(PEER, VOUCHRYX_PEER_AGENTS="agent://peer.acme.example/a=agent://forge.home.example/agents/a" + sep
                     + "agent://peer.acme.example/b=agent://forge.home.example/agents/b"), "line break")
    # a kept key set is judged by the same reading at settle
    st_bad = dict(ENROLLED, **{"fed-issuer": "https://cloud.acme.example", "fed-peer_issuer": "https://forge.home.example",
                               "fed-peer_agents_spec": "", "fed-applied_sha256": "0" * 64,
                               "peerjwks": (tmp / "nokid.jwks.json").read_text().strip()})
    refused("a kept peer key set with a key with no kid", {}, "kid", verb="vouchryx_federation_settle", state=st_bad)

    # after the settings change, vouchryx must come up on them, and its start line must count what was written
    rc, out, err, calls, created = run(PEER, "vouchryx_federation_settle", state=dict(ENROLLED, **{"fed-issuer": DEFAULT,
                                       "fed-applied_sha256": "0" * 64}))
    if rc != 0:
        fail(f"a settle whose vouchryx came up on the new settings failed (exit {rc}): {err.strip()[:300]}")
    if not re.search(r"rollout status deployment/vouchryx\b", calls):
        fail("settle restarts vouchryx and never waits for it to come up on the new settings")
    if not re.search(r"logs deployment/vouchryx\b", calls):
        fail("settle never reads vouchryx's start line, so it cannot tell the registry was loaded")
    if rc == 0 and calls.find("rollout status deployment/vouchryx") > calls.find("rollout restart deployment/tokenfuse-gateway"):
        fail("settle restarts the doors before vouchryx came up on the new settings")
    down = dict(ENROLLED, **{"fed-issuer": DEFAULT, "fed-applied_sha256": "0" * 64,
                             "vxprev": "vouchryx: refusing to start: VOUCHRYX_AGENTS: VOUCHRYX_AGENTS entry names "
                                       "\"agent://peer.acme.example/Forge-Bot\", which is not an agent:// identity\n"})
    rc, out, err, calls, created = run(PEER, "vouchryx_federation_settle", state=down, vx_down=True)
    if rc == 0:
        fail("vouchryx refused to start on the new settings and the settle reported success")
    else:
        if "refusing to start" not in err:
            fail(f"vouchryx refused to start and the settle does not say what vouchryx said: {err.strip()[:300]}")
    if re.search(r"patch configmap vouchryx-federation .*applied_sha256", calls):
        fail("settle records the settings as applied though vouchryx did not come up on them")
    stale = dict(ENROLLED, **{"fed-issuer": DEFAULT, "fed-applied_sha256": "0" * 64,
                              "vxlog": "vouchryx: the client_credentials grant is open: 2 agent(s) enrolled, 1 workload issuer(s)\n"})
    rc, out, err, calls, created = run(PEER, "vouchryx_federation_settle", state=stale)
    if rc == 0:
        fail("vouchryx's start line counts the old registry (2 agents, no peer) and the settle reported success")
    elif "agent(s)" not in err and "registry" not in err:
        fail(f"a vouchryx on the old registry is refused without saying so: {err.strip()[:300]}")
    nolog = dict(ENROLLED, **{"fed-issuer": DEFAULT, "fed-applied_sha256": "0" * 64, "vxlog": "vouchryx: version v0.10.0\n"})
    rc, out, err, calls, created = run(PEER, "vouchryx_federation_settle", state=nolog)
    if rc == 0:
        fail("after a restart vouchryx logged no registry at all and the settle reported success")
    # with nothing changed and nothing restarted, a vouchryx that is down still stops the deploy
    if peer_created:
        # peer_created is a fresh cluster's first settle, so its applied_sha256 is already the settings' own
        rc, out, err, calls, created = run({}, "vouchryx_federation_settle",
                                           state=dict(kept_from(peer_created), vxprev="vouchryx: refusing to start: x\n"),
                                           vx_down=True)
        if not re.search(r"rollout restart deployment/vouchryx\b", calls) or re.search(r"rollout restart deployment/(?!vouchryx\b)", calls):
            fail("with nothing changed and vouchryx refusing, the settle does not restart vouchryx alone once, so a pod "
                 "in CrashLoopBackOff waits for its backoff before it reads the settings")
        if rc == 0:
            fail("with nothing changed, a vouchryx that is not up did not stop the deploy")
        # still starting, with no refusal in its log: a note, not a failure (the deploy's own rollout wait asks again)
        rc, out, err, calls, created = run({}, "vouchryx_federation_settle", state=kept_from(peer_created), vx_down=True)
        if rc != 0:
            fail(f"with nothing changed, a vouchryx still starting (no refusal in its log) stops the deploy: {err.strip()[:200]}")
        elif "rollout restart" in calls:
            fail("with nothing changed, a vouchryx still starting is restarted, which only starts it over")
        # on an older registry with nothing changed here: one restart brings it onto the one written
        rc, out, err, calls, created = run({}, "vouchryx_federation_settle", state=dict(kept_from(peer_created),
                                           **{"vxlog-before": "vouchryx: the client_credentials grant is open: 2 agent(s) enrolled, 1 workload issuer(s)\n"}))
        if rc != 0 or "after one restart" not in out:
            fail(f"a vouchryx on an older registry, with nothing changed, is not restarted onto the one written: {(out + err).strip()[:200]}")
        # S2: settings B taken by vouchryx, a door's restart cut short, then a deploy back to A must restart again
        kept_a = kept_from(peer_created)
        b = dict(PEER, VOUCHRYX_PEER_AGENTS="agent://peer.acme.example/intruder=agent://forge.home.example/agents/operator, "
                                            "agent://peer.acme.example/edge2=agent://forge.home.example/agents/scout")
        rc, out, err, calls, cut_b = run(b, "vouchryx_federation_settle", state=kept_a, fail_restart="tokenfuse-gateway")
        if rc == 0:
            fail("the cut-short run for the rollback case did not stop")
        rc, out, err, calls, created = run(PEER, "vouchryx_federation_settle", state=kept_from(cut_b))
        if not re.search(r"rollout restart deployment/vouchryx\b", calls):
            fail("a deploy back to the settings in force before a run cut short restarts nothing, so vouchryx keeps the "
                 "settings that run wrote while the deploy reports it on the registry written")
    # a door that names an issuer of its own, or names it twice
    gw = mroot / "manifests" / "10-planes.yaml"
    t = gw.read_text()
    lit = t.replace("            - name: TOKENFUSE_DELEGATION_ISSUER\n              " + REF,
                    '            - { name: TOKENFUSE_DELEGATION_ISSUER, value: "http://vouchryx:4310" }', 1)
    dup = t.replace("            - name: TOKENFUSE_DELEGATION_ISSUER\n              " + REF,
                    "            - name: TOKENFUSE_DELEGATION_ISSUER\n              " + REF + "\n"
                    "            - name: TOKENFUSE_DELEGATION_ISSUER\n              " + REF, 1)
    if lit == t or dup == t:
        fail("could not plant a literal or a doubled door issuer in a copy of manifests/10-planes.yaml: the door check is measured NOTHING")
    else:
        gw.write_text(lit)
        refused("a door with an issuer of its own", {}, "issuer of its own")
        gw.write_text(dup)
        refused("a door that names the issuer twice", {}, "names it twice")
        gw.write_text(t)

# ---- E. verify.sh asks vouchryx the same question: up, and on the registry written ----
vt = pathlib.Path("verify.sh").read_text() if pathlib.Path("verify.sh").exists() else ""
m = re.search(r"(?ms)^# vouchryx-loaded: begin\n(.*?)^# vouchryx-loaded: end\n", vt)
if not m:
    fail("verify.sh has no vouchryx-loaded block: whether vouchryx runs on the registry written is measured NOTHING at status")
elif LIB.exists() and peer_created:
    (mroot / "lib").mkdir(exist_ok=True)
    shutil.copy(LIB, mroot / "lib" / LIB.name)
    frag = mroot / "verify-frag.sh"
    frag.write_text('NS=agent-stack\nKUBECTL=false\n'
                    'ok() { echo "OK $*"; }\nbad() { echo "BAD $*"; }\nnote() { echo "NOTE $*"; }\n'
                    'kc() { case "$*" in *"get deploy vouchryx -o name"*) echo deployment.apps/vouchryx ;; esac; }\n'
                    + m.group(1))
    kept3 = kept_from(peer_created)
    for label, state, down, want in (
            ("on the registry written", kept3, False, "OK vouchryx is up on the registry written"),
            ("refusing to start", dict(kept3, vxprev="vouchryx: refusing to start: VOUCHRYX_AGENTS: bad\n"), True, "BAD vouchryx is not up"),
            ("on an older registry", dict(kept3, vxlog="vouchryx: the client_credentials grant is open: 2 agent(s) enrolled, 1 workload issuer(s)\n"),
             False, "BAD vouchryx runs on another registry"),
            ("with no start line", dict(kept3, vxlog="vouchryx: version v0.10.0\n"), False, "NOTE ")):
        rc, out, err, calls, created = run({}, f". {frag}", state=state, vx_down=down)
        if want not in out:
            fail(f"verify.sh with vouchryx {label} does not report {want!r}: {(out + err).strip()[:300]}")
    (mroot / "lib" / LIB.name).rename(mroot / "lib" / "moved-away.sh")
    rc, out, err, calls, created = run({}, f". {frag}", state=kept3)
    if "BAD " not in out or "measured NOTHING" not in out:
        fail(f"verify.sh with no lib/vouchryx-federation.sh beside it does not say it measured nothing: {(out + err).strip()[:300]}")
    (mroot / "lib" / "moved-away.sh").rename(mroot / "lib" / LIB.name)
    if "vouchryx_federation_loaded" not in m.group(1):
        fail("verify.sh's vouchryx-loaded block does not ask lib/vouchryx-federation.sh's vouchryx_federation_loaded")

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
    ships = [l for n, l in lines if re.search(r"tar -cz .*\bverify\.sh\b", l)]
    if not ships:
        fail(f"{path}: copies no verify.sh to the first node, so its own vouchryx check is measured NOTHING")
    elif not all("lib/vouchryx-federation.sh" in l for l in ships):
        fail(f"{path}: copies verify.sh to the first node without lib/vouchryx-federation.sh, so the node's verify.sh cannot ask whether vouchryx runs on the registry written")
    if not settle:
        fail(f"{path}: never runs vouchryx_federation_settle, so vouchryx and every door wait for a ConfigMap nobody writes")
    elif mint and min(settle) < min(mint):
        fail(f"{path}: settles the issuer before vouchryx's mint, so a peer agent cannot be checked against the enrolled ones")

if fails:
    for f in fails:
        print("FAIL " + f)
    print(f"{len(fails)} problem(s). See CLAUDE.md invariant 99.")
    sys.exit(1)
print("OK: every door's and agent template's issuer is the one VOUCHRYX_ISSUER in ConfigMap vouchryx-federation; "
      "vouchryx composes the peer line, the peer's agents (unit peer, bound to the peer token's sub) and audience from it; "
      "the lib keeps every setting across deploys, restarts every consumer until a change is applied, and refuses, before "
      "anything is written, a peer on the default issuer, a malformed issuer, a key set with no key or a private one, and "
      "a peer agent outside agent://peer.<trust domain>/ or already enrolled; each launcher checks before it installs.")
PY
