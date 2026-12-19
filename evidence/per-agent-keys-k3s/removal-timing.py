# stack-k8s#287 on a real cluster: an agent taken out of the registry ConfigMap loses its tokens through vouchryx's own
# reread of VOUCHRYX_AGENTS_FILE, with no pod roll. Two agents are enrolled. The first holds a token (and a second one it
# fetched earlier); the registry is then replaced by one with only the second agent, and two times are read from the
# moment `kubectl apply` of that ConfigMap returned:
#   (a) the first moment vouchryx refuses the removed agent a NEW token;
#   (b) the first moment the gateway refuses the token the removed agent already HELD.
# The kept agent is asked all the while: it must still get tokens (the control). Every time is printed twice, as seconds
# from the edit and as a UTC wall-clock time. Usage: removal-timing.py WORKDIR REGISTRY_WITHOUT_FILE
# Needs port-forwards 127.0.0.1:24310 -> vouchryx 4310 and 127.0.0.1:14100 -> the gateway 4100.
import base64, datetime, hashlib, json, os, subprocess, sys, time, urllib.error, urllib.parse, urllib.request
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "agent-tokens-kind"))
import dpop  # noqa: E402

W, WITHOUT = sys.argv[1], sys.argv[2]
VX, GW = "http://127.0.0.1:24310", "http://127.0.0.1:14100"
ISS = "http://vouchryx:4310"
AUD = "https://vouchryx.agent-stack.invalid"
GW_HTU = "http://tokenfuse-gateway:4100/v1/messages"
TD = os.environ.get("TD", "site-a.example")
GONE, KEPT = f"agent://{TD}/agents/probe-gone", f"agent://{TD}/agents/probe-kept"
BODY = json.dumps({"model": "claude-haiku-5-5", "max_tokens": 16, "messages": [{"role": "user", "content": "probe"}]}).encode()
fails = 0


def utc(t):
    return datetime.datetime.fromtimestamp(t, datetime.timezone.utc).strftime("%H:%M:%S.%f")[:-3] + "Z"


def sha(s):
    return dpop.b64u(hashlib.sha256(s.encode()).digest())


def send(url, body=None, headers=None, timeout=15):
    req = urllib.request.Request(url, data=body, method="POST", headers=headers or {})
    try:
        with urllib.request.urlopen(req, timeout=timeout) as r:
            return r.status, r.read().decode()
    except urllib.error.HTTPError as e:
        return e.code, e.read().decode()
    except Exception as e:
        return 0, type(e).__name__ + ": " + str(e)


def token(key, agent):
    secret = open(os.path.join(W, agent.rsplit("/", 1)[1] + ".secret")).read().strip()
    basic = "Basic " + base64.b64encode((urllib.parse.quote(agent, safe="") + ":" + urllib.parse.quote(secret, safe="")).encode()).decode()
    return send(VX + "/v1/token", urllib.parse.urlencode({"grant_type": "client_credentials", "resource": AUD}).encode(),
                {"content-type": "application/x-www-form-urlencoded", "DPoP": dpop.proof(key, "POST", ISS + "/v1/token"), "Authorization": basic})


def gw(key, tok):
    return send(GW + "/v1/messages", BODY, {"content-type": "application/json", "anthropic-version": "2023-06-01",
                "x-fuse-run-id": "run-" + os.urandom(6).hex(), "Authorization": "DPoP " + tok,
                "DPoP": dpop.proof(key, "POST", GW_HTU, ath=sha(tok))})


def check(label, cond, detail=""):
    global fails
    print(("ok   " if cond else "FAIL ") + label + (("  " + detail) if detail else ""))
    if not cond:
        fails += 1


gone_key, kept_key = dpop.Key(os.path.join(W, "dpop-gone.pem")), dpop.Key(os.path.join(W, "dpop-kept.pem"))
st, body = token(gone_key, GONE)
check("before the edit, the agent that will be removed gets a token", st == 200, f"HTTP {st}")
held = json.loads(body)["access_token"] if st == 200 else ""
st, _ = gw(gone_key, held)
check("before the edit, the gateway admits the token it holds", st == 200, f"HTTP {st} {_[:200]}")
st, body = token(kept_key, KEPT)
check("before the edit, the agent that stays gets a token", st == 200, f"HTTP {st}")
if fails:
    sys.exit(1)

t0 = time.time()
r = subprocess.run(["kubectl", "-n", "agent-stack", "apply", "-f", "-"], input=subprocess.run(
    ["kubectl", "-n", "agent-stack", "create", "configmap", "vouchryx-agents", f"--from-file=agents={WITHOUT}", "--dry-run=client", "-o", "yaml"],
    capture_output=True, text=True).stdout, capture_output=True, text=True)
t1 = time.time()
check("the registry ConfigMap without the removed agent is applied", r.returncode == 0, r.stderr.strip()[:200])
print(f"edit applied at {utc(t1)} (the kubectl apply took {t1 - t0:.2f} s); times below are seconds from that moment")

t_new = t_gw = None
kept_ok = kept_n = 0
seen = {}
deadline = t1 + 240
while time.time() < deadline and (t_new is None or t_gw is None):
    now = time.time()
    if t_new is None:
        st, txt = token(gone_key, GONE)
        if st != 200:
            t_new = time.time()
            seen["new"] = (st, txt[:90].replace("\n", " "))
    if t_gw is None:
        st, txt = gw(gone_key, held)
        if st == 401:
            t_gw = time.time()
            seen["gw"] = (st, txt[:90].replace("\n", " "))
        elif st not in (200, 429):
            seen.setdefault("gw-other", (st, txt[:90]))
    st, _ = token(kept_key, KEPT)
    kept_n += 1
    kept_ok += 1 if st == 200 else 0
    time.sleep(max(0.0, 1.5 - (time.time() - now)))

if t_new is not None:
    print(f"(a) a NEW token for the removed agent first refused at {utc(t_new)}: {t_new - t1:.1f} s after the edit  {seen['new']}")
if t_gw is not None:
    print(f"(b) the HELD token first refused 401 at the gateway at {utc(t_gw)}: {t_gw - t1:.1f} s after the edit  {seen['gw']}")
check("(a) vouchryx stopped giving the removed agent new tokens", t_new is not None, "" if t_new else "never within 240 s")
check("(b) the gateway stopped admitting the removed agent's held token", t_gw is not None, "" if t_gw else f"never within 240 s {seen.get('gw-other', '')}")
check("the agent that stays kept getting tokens all the while", kept_n > 0 and kept_ok == kept_n, f"{kept_ok} of {kept_n} asks answered 200")
print("MEASURED removal_new_token_refused_s=%s held_token_refused_s=%s" % (
    "%.1f" % (t_new - t1) if t_new else "none", "%.1f" % (t_gw - t1) if t_gw else "none"))
sys.exit(1 if fails else 0)
