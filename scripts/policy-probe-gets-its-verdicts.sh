#!/usr/bin/env bash
#
# Enforces CLAUDE.md invariant 112: check 11b of security-tests.sh asks the gateway with the drills' key, so it reads
# a real ALLOW and a real DENY, and no answer it can get lets a call through to a provider.
#
# WHY. The gateway requires a client key (invariant 50), and until 1.29.0 the check sent none. Both probes were
# refused 401 before any policy was asked, and the check printed "inconclusive" twice in every recorded run
# (evidence/, 2026-11-27), as a note, which fails nothing. A key makes the calls real, so the second probe
# also stopped declaring a budget of five dollars: on a cluster whose operator took the deny rule out, it would
# have been answered by the provider, on the bill.
#
# HOW. The block between `head_ "11b.` and `head_ "11d.` is run as it stands, with a stand-in kubectl that runs what is
# exec'd here, and a stand-in gateway with tokenfuse's order: the key, the policy, the budget, the provider.
#
# No block, or a stand-in nothing asked: it fails, having measured nothing.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1

fail=0
bad() { printf 'FAIL policy-probe-gets-its-verdicts: %s\n' "$*"; fail=1; }
work="$(mktemp -d)" || exit 1
gw=""
trap 'if [ -n "$gw" ]; then kill "$gw"; wait "$gw"; fi 2>/dev/null; rm -rf "$work"' EXIT
sed -n '/^head_ "11b\./,/^head_ "11d\./p' security-tests.sh | sed '$d' >"$work/block.raw"
grep -q 'DENYPROBE' "$work/block.raw" || { bad "security-tests.sh has no check 11b: measured NOTHING"; exit 1; }

KEY="drillskey0123456789abcdef"
cat >"$work/gateway.py" <<'PY'
import http.server, os, sys
KEY, WORK = sys.argv[1], sys.argv[2]
class H(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    def log_message(self, *a): pass
    def answer(self, code, **h):
        self.send_response(code)
        for k, v in h.items(): self.send_header(k.replace("_", "-"), v)
        self.send_header("content-length", "0"); self.send_header("connection", "close"); self.close_connection = True; self.end_headers()
    def do_POST(self):
        body = self.rfile.read(int(self.headers["content-length"]))
        mode = open(WORK + "/mode").read().strip()
        agent = self.headers.get("x-fuse-agent-id", "")
        if self.headers.get("x-fuse-key") != KEY: return self.answer(401)
        open(WORK + "/asked", "a").write(self.headers.get("x-fuse-run-id", "") + "\n")
        open(WORK + "/agents", "a").write(agent + "\n")
        if not agent.startswith("agent://mockryx.local/"): return self.answer(403, x_fuse_identity="blocked=mismatch")
        if mode == "dead": return self.answer(403, x_fuse="blocked", x_fuse_wardryx="deny")
        if mode == "held": return self.answer(403, x_fuse="blocked", x_fuse_wardryx="hold")
        if b"shell_exec" in body and mode != "no-deny": return self.answer(403, x_fuse="blocked", x_fuse_wardryx="deny")
        if mode != "no-budget" and round(float(self.headers.get("x-fuse-budget-usd", "5")) * 1e6) < 40: return self.answer(402)
        open(WORK + "/provider", "a").write("x\n")
        self.answer(200, x_fuse_wardryx="allow")
s = http.server.ThreadingHTTPServer(("127.0.0.1", 0), H)
open(WORK + "/port.new", "w").write(str(s.server_port)); os.rename(WORK + "/port.new", WORK + "/port")
s.serve_forever()
PY
echo ok >"$work/mode"
python3 "$work/gateway.py" "$KEY" "$work" &
gw=$!
for _ in $(seq 50); do [ -s "$work/port" ] && break; sleep 0.1; done
[ -s "$work/port" ] || { bad "the stand-in gateway did not start: measured NOTHING"; exit 1; }
sed "s#/dev/tcp/127\.0\.0\.1/4100#/dev/tcp/127.0.0.1/$(cat "$work/port")#" "$work/block.raw" >"$work/block"
grep -q "127.0.0.1/$(cat "$work/port")" "$work/block" || { bad "check 11b does not open the gateway's port 4100: measured NOTHING"; exit 1; }

mkdir "$work/bin"
printf '#!/bin/sh\nshift\nexec "$@"\n' >"$work/bin/timeout"
cat >"$work/bin/kubectl" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$WORK/argv"
case "$*" in
  *"get secret drills-client-key -o go-template="*'index .data "client_key" | base64decode'*) cat "$WORK/key" ;;
  *"exec -i deploy/tokenfuse-gateway -- bash -s"*) exec bash -s ;;
  *) echo "stub kubectl: unexpected $*" >&2; exit 1 ;;
esac
STUB
chmod +x "$work/bin/"*

run() { # MODE KEY: sets OUT
	printf '%s' "$1" >"$work/mode"
	printf '%s' "$2" >"$work/key"
	: >"$work/asked"
	OUT="$(TOKENFUSE_MODE="${GWMODE-enforce}" WORK="$work" PATH="$work/bin:$PATH" TMPDIR="$work" bash -c '
set -uo pipefail
NS=agent-stack
kc() { kubectl -n "$NS" "$@"; }
head_() { :; }
ok() { printf "ok %s\n" "$*"; }
bad() { printf "BAD %s\n" "$*"; }
note() { printf "note %s\n" "$*"; }
. "$WORK/block"' 2>&1)"
}
want() { # TEXT WHAT
	grep -qF -- "$1" <<<"$OUT" || bad "$2: $(tr '\n' '|' <<<"$OUT")"
}

run ok "$KEY"
want "ok the PDP returned a real ALLOW" "with the drills' key and a policy plane that answers, there is no real ALLOW"
want "ok the PDP returned a real DENY" "with the drills' key and a policy plane that answers, there is no real DENY"
[ "$(sort -u "$work/asked" | grep -c .)" = 2 ] || bad "the two probes share a run id, so the first one's budget is the second one's"
run no-deny "$KEY"
want "ok the PDP returned a real ALLOW" "without the deny rule the allow probe changed its answer"
want "BAD a tool the policy forbids was ALLOWED" "a policy that lets the forbidden tool through is not reported"
run dead "$KEY"
want "BAD every managed call is DENIED" "a gateway that gets no verdict is not reported"
grep -q "real DENY" <<<"$OUT" && bad "a denial nobody decided is read as a real DENY"
run held "$KEY"
want "note the PDP holds the probe" "a held probe is not read as a verdict of its own"
run ok "wrongkey"
want "BAD the gateway refuses the drills' key" "a refused key is not reported, and it is every drill's"
run ok ""
want "note no drills' key" "a cluster on the operator's own keys is not told why the check was not made"
[ ! -s "$work/asked" ] || bad "with no key the probes are sent all the same"
run ok "x'; touch $work/ran; '"
[ ! -e "$work/ran" ] || bad "a key that is not one word is run as text in the gateway's pod"

for GWMODE in warn shadow ""; do
	run no-budget "$KEY"
	want "note the gateway is not known to enforce" "a gateway in mode '$GWMODE' is not reported as one that was not asked"
	[ "$(grep -c . <<<"$OUT")" = 1 ] || bad "a gateway in mode '$GWMODE' is reported in more than one line: $(tr '\n' '|' <<<"$OUT")"
	[ ! -s "$work/asked" ] || bad "a gateway in mode '$GWMODE' is asked all the same"
done
unset GWMODE
: >"$work/agents"
run ok "$KEY"; run ok "$KEY"
[ "$(sort -u "$work/agents" | grep -c .)" = 4 ] || bad "every run asks as the same agent, so its refusals spend one agent's error budget"
grep -q '^IDM_DRILLS_KEY=client_key$' lib/identity-mint.sh || bad "the drills' Secret no longer carries client_key, so the check reads a field that is not there"

[ ! -e "$work/provider" ] || bad "a probe reached the provider, which spends"
grep -qF "$KEY" "$work/argv" && bad "the key is on kubectl's command line"
grep -rqF "$KEY" "$work"/sec-pdp.* 2>/dev/null && bad "the key is left in a temporary file"
[ "$(grep -c 'exec -i' "$work/argv")" -ge 5 ] || bad "the probes were not sent through the gateway's pod: measured NOTHING"

[ "$fail" = 0 ] || exit 1
echo "OK: policy-probe-gets-its-verdicts (invariant 112): check 11b reads a real ALLOW and a real DENY with the drills' key, reports a refused key, a missing verdict and a missing rule, and no probe reaches a provider"
