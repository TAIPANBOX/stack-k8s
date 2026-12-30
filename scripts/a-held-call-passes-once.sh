#!/usr/bin/env bash
# CLAUDE.md invariant 114: a held tool call is approved by a person who saw it and then passes once, and CI walks that
# path on a real cluster: held, a bare key refused, an unread call refused, a call too long to show refused, granted,
# other arguments held, the repeat passed, a second repeat held.
#
# WHY
#
# Each part of that path is another repository's: wardryx keeps the grant, tokenfuse tells the agent to repeat, the
# console signs. Whether they meet on a cluster is this repository's to show, and it changes with every pin. The walk is
# evidence/held-call-k3s/held-call.py. A walk that stopped looking at one of its steps would stay green, so this gate runs it against
# a stand-in for the broker and wardryx, first a true one and then with one fault at a time.
#
# WHAT IT HOLDS
#
#   A. against a true stand-in the walk ends OK, and prints neither the broker key nor a statement;
#   B. against each faulty one it stops, and for that fault: nothing is held; a bare key approves; a statement that says
#      the arguments were not shown approves; a call too long to be shown is approved; the grant opens other
#      arguments; the repeat is held again; the grant opens the call twice. The stand-in checks the statement itself
#      (form, thumbprint, signature, the call and its preview), so a walk that signs wrongly fails A;
#   C. the workflow per-agent-keys runs evidence/held-call-k3s/run.sh on k3s when what it measures changes; that run checks the
#      floor of a new cluster, runs the walk and names no provider; and docs/running.md tells the same path.
#
# Scenarios: features/a-held-call-passes-once.feature.
# Teeth: scripts/gates-have-teeth.sh, cases named "a-held-call-passes-once".
set -euo pipefail
cd "$(dirname "$0")/.."

WALK=evidence/held-call-k3s/held-call.py
RUN=evidence/held-call-k3s/run.sh
WF=.github/workflows/per-agent-keys.yml
for f in "$WALK" "$RUN" "$WF" docs/running.md; do
	[ -f "$f" ] || { echo "FAIL: no $f, so this measured NOTHING"; exit 1; }
done
command -v openssl >/dev/null 2>&1 || { echo "FAIL: openssl is needed to sign and check a statement, so this measured NOTHING"; exit 1; }
scratch="$(mktemp -d "${TMPDIR:-/tmp}/held-call.XXXXXX")"
pid=""
trap '[ -z "$pid" ] || kill "$pid" 2>/dev/null || true; rm -rf "$scratch"' EXIT
failures=0
fail() { printf 'FAIL: %s\n' "$*"; failures=$((failures + 1)); }

box="$scratch/box"
mkdir -p "$box/drills" "$box/approver" "$box/approver-public"
printf 'broker-key-of-this-test\n' >"$box/drills/broker.key"
openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -out "$box/approver/approver.pem" 2>/dev/null
openssl pkey -in "$box/approver/approver.pem" -pubout -out "$scratch/pub.pem" 2>/dev/null
openssl pkey -in "$box/approver/approver.pem" -pubout -outform DER 2>/dev/null | python3 -c '
import base64, json, sys
p = sys.stdin.buffer.read()[-64:]
e = lambda b: base64.urlsafe_b64encode(b).rstrip(b"=").decode()
print(json.dumps({"keys": [{"kty": "EC", "crv": "P-256", "x": e(p[:32]), "y": e(p[32:]), "use": "sig", "alg": "ES256"}]}))
' >"$box/approver-public/approver-jwks.json"

cat >"$scratch/standin.py" <<'PY'
# The broker's /mcp and wardryx's approvals, as wardryx 2.11.0 and tokenfuse 1.38.0 answer them. FAULT bends one rule.
import base64, hashlib, json, os, subprocess, sys, tempfile, time
from http.server import BaseHTTPRequestHandler, HTTPServer
box, pub, fault = sys.argv[1], sys.argv[2], sys.argv[3]
key = open(box + "/drills/broker.key").read().strip()
jwk = json.load(open(box + "/approver-public/approver-jwks.json"))["keys"][0]
unb = lambda s: base64.urlsafe_b64decode(s + "=" * (-len(s) % 4))
sha = lambda s: hashlib.sha256(s.encode()).hexdigest()
kid = base64.urlsafe_b64encode(hashlib.sha256(json.dumps({n: jwk[n] for n in ("crv", "kty", "x", "y")}, sort_keys=True,
                                                         separators=(",", ":")).encode()).digest()).rstrip(b"=").decode()
holds, grants = {}, {}


def integer(b):
    b = b.lstrip(b"\0") or b"\0"
    b = b"\0" + b if b[0] & 128 else b
    return b"\x02" + bytes([len(b)]) + b


def claims_of(token):
    h, c, s = token.split(".")
    head, sig = json.loads(unb(h)), unb(s)
    assert head == {"alg": "ES256", "typ": "approver-statement+jwt", "kid": kid} and len(sig) == 64
    der = integer(sig[:32]) + integer(sig[32:])
    with tempfile.NamedTemporaryFile() as f:
        f.write(b"\x30" + bytes([len(der)]) + der)
        f.flush()
        ok = subprocess.run(["openssl", "dgst", "-sha256", "-verify", pub, "-signature", f.name],
                            input=(h + "." + c).encode(), capture_output=True)
    assert ok.returncode == 0
    c = json.loads(unb(c))
    assert c["v"] == 2 and c["dec"] == "grant" and c["sub"] and c["cred"] and c["jti"]
    assert c["iat"] <= time.time() + 60 and 0 < c["exp"] - c["iat"] <= 300
    return c


class H(BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def out(self, status, body):
        raw = json.dumps(body).encode()
        self.send_response(status)
        self.send_header("Content-Length", str(len(raw)))
        self.end_headers()
        self.wfile.write(raw)

    def do_GET(self):
        h = holds[self.path.split("/")[3]]
        self.out(200, {"state": h["state"], "tool_call_digest": h["tcd"], **({"pvd": h["pvd"]} if h["state"] == "sealed" else {})})

    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        if self.path == "/mcp":
            return self.broker(body)
        h, stmt = holds[self.path.split("/")[3]], body.get("approver_statement")
        if not stmt:
            if fault != "key-approves":
                return self.out(403, {"error": "approver_statement_required"})
        else:
            try:
                c = claims_of(stmt)
            except (AssertionError, KeyError, ValueError):
                return self.out(403, {"error": "approver_statement_invalid"})
            if c["aid"] != h["id"] or c["tcd"] != h["tcd"]:
                return self.out(403, {"error": "approver_statement_mismatch"})
            if h["state"] == "sealed" and c["pvd"] != h["pvd"] and fault != "unread-approved":
                return self.out(403, {"error": "approver_statement_mismatch"})
            if h["state"] == "truncated" and fault != "long-approved":
                return self.out(403, {"error": "preview_required"})
        grants[h["tcd"]] = 1
        self.out(200, {"decision": "grant", "approval_id": h["id"], "approval_token": "SECRET-TOKEN", "grant": {"uses": 1}})

    def broker(self, body):
        if self.headers["x-fuse-key"] != key or not self.headers["x-fuse-agent-id"].startswith("agent://ungranted.invalid/"):
            return self.out(403, {"error": {"code": -32004, "message": "agent_id"}})
        args = json.dumps(body["params"]["arguments"], sort_keys=True)
        tcd = sha(args)
        won = tcd if grants.get(tcd) else next(iter(grants), None) if fault == "opens-others" else None
        if fault == "never-held" or (won and fault != "repeat-held"):
            if won and fault != "opens-twice":
                del grants[won]
            return self.out(200, {"jsonrpc": "2.0", "id": 1, "result": {"isError": False, "content": []}})
        h = {"id": "ap-%d" % len(holds), "tcd": tcd, "pvd": sha("preview" + args), "state": "sealed" if len(args) <= 12288 else "truncated"}
        holds[h["id"]] = h
        error = {"code": -32004, "message": "blocked: tool requires approval (approval %s) (no policy grants it)" % h["id"]}
        if h["state"] == "sealed":  # no approval opens a call nobody can be shown, so the broker asks for no repeat of it
            error["data"] = {"kind": "approval_required", "approval_id": h["id"], "retry": "same_call", "retry_after_s": 5}
        self.out(200, {"jsonrpc": "2.0", "id": 1, "error": error})


s = HTTPServer(("127.0.0.1", 0), H)
print(s.server_port, flush=True)
s.serve_forever()
PY

walk() { # FAULT: the walk against the stand-in; its output on stdout, its exit in $rc
	local port=""
	: >"$scratch/port"
	python3 "$scratch/standin.py" "$box" "$scratch/pub.pem" "$1" >"$scratch/port" 2>"$scratch/standin.log" &
	pid=$!
	for _ in $(seq 1 100); do port="$(cat "$scratch/port")"; [ -z "$port" ] || break; sleep 0.1; done
	[ -n "$port" ] || { echo "FAIL: the stand-in did not start, so this measured NOTHING"; exit 1; }
	rc=0
	BROKER_URL="http://127.0.0.1:$port/mcp" WARDRYX_URL="http://127.0.0.1:$port" RELAY=env WARDRYX_ADMIN_KEY=x \
		python3 "$WALK" "$box" >"$scratch/out" 2>&1 || rc=$?
	kill "$pid" 2>/dev/null || true
	wait "$pid" 2>/dev/null || true
	pid=""
}

walk none
if [ "$rc" != 0 ] || ! grep -q '^OK: ' "$scratch/out"; then
	fail "A. the walk does not end OK against a stand-in with no fault: $(tail -3 "$scratch/out" | tr '\n' ' ')"
fi
if grep -qE 'broker-key-of-this-test|SECRET-TOKEN|eyJ' "$scratch/out"; then fail "A. the walk prints a key, a token or a statement"; fi
while IFS='|' read -r fault want; do
	walk "$fault"
	if [ "$rc" = 0 ]; then
		fail "B. $fault: the walk ends OK where it must stop"
	elif ! grep -qF "$want" "$scratch/out"; then
		fail "B. $fault: the walk stops for another reason: $(tail -1 "$scratch/out")"
	fi
done <<'CASES'
never-held|a tool call nothing grants was not held
key-approves|an admin key alone decided a held call
unread-approved|a person who was not shown the arguments approved the call
long-approved|a call whose arguments are too long to be shown was approved
opens-others|the grant opened a call with other arguments
repeat-held|the approved call was held again when it was repeated
opens-twice|one approval opened the call twice
CASES

grep -qE '^ +\./evidence/held-call-k3s/run\.sh( |$)' "$WF" || fail "C. $WF does not run $RUN"
for watched in 'evidence/held-call-k3s/\*\*' lib/tool-hold.sh lib/approver-mint.sh lib/preview-mint.sh manifests/20-console.yaml manifests/10-planes.yaml manifests/52-tokenfuse-mcp-broker.yaml 'traces/\*\*'; do
	[ "$(grep -cE "^      - $watched\$" "$WF")" = 2 ] || fail "C. $WF does not run on a change of $watched, on a pull request and on main"
done
grep -qE '^ +python3 evidence/held-call-k3s/held-call\.py ' "$RUN" || fail "C. $RUN does not run the walk"
grep -q 'stop "the floor of a new cluster does not ask for the argument preview"' "$RUN" || fail "C. $RUN walks without the floor that asks for the arguments"
grep -q 'typed/mode.sh render --with-typed |' "$RUN" || fail "C. $RUN does not keep typryx on its stub backend"
grep -q 'stop "an object of this run names a provider"' "$RUN" || fail "C. $RUN does not look for a provider in its objects"
doc="$(tr '\n' ' ' <docs/running.md)"
for says in 'the same call, with the same arguments' 'passes once' 'opens the arguments' 'held again'; do
	grep -qF "$says" <<<"$doc" || fail "C. docs/running.md does not say: $says"
done

if [ "$failures" -gt 0 ]; then
	echo "$failures problem(s). See CLAUDE.md invariant 114."
	exit 1
fi
echo "OK: a-held-call-passes-once (invariant 114): the walk ends OK on a true path and stops, by name, at each of 7 faults"
