#!/usr/bin/env python3
"""One held tool call on a real cluster, from the hold to its one pass (CLAUDE.md invariant 114).

An agent nothing grants calls a tool through this cluster's MCP broker. The call is held; a person's statement approves it;
the same call then passes once. In between, what must not open it is tried: a bare admin key, a statement by a person who
was not shown the arguments, arguments too long to be shown, and the same tool with other arguments. A second repeat is
held again, under an approval of its own.

The person is this script: it signs what the console signs, with the console's own approver key. run.sh lays that key, its
public half and the drills' broker key out of the cluster's Secrets in the folder this is given. It prints no key and no
statement. wardryx is asked from inside the console's pod, where its admin key already is. The same walk, step for step, runs
on a single box in stack-single (its invariant 105).

  RELAY="kubectl -n agent-stack exec -i deploy/genaryx-console -c console --" python3 held-call.py FOLDER

scripts/a-held-call-passes-once.sh runs it against a stand-in with one fault at a time (BROKER_URL, WARDRYX_URL, RELAY).
Python's standard library and openssl, nothing to install.
"""
import base64
import hashlib
import json
import os
import re
import subprocess
import sys
import time
import urllib.error
import urllib.request
import uuid

BOX = sys.argv[1]
BROKER = os.environ.get("BROKER_URL", "http://127.0.0.1:4200/mcp")
WARDRYX = os.environ.get("WARDRYX_URL", "http://wardryx:8090")
RELAY = os.environ["RELAY"].split()
AGENT = "agent://ungranted.invalid/rehearsal/no-grant"
RUN = "ci-held-" + uuid.uuid4().hex[:12]

# Runs inside the console's container: one request to wardryx, read from stdin, with the key the console holds.
ASK = """
import json, os, sys, urllib.error, urllib.request
q = json.load(sys.stdin)
data = json.dumps(q["body"]).encode() if q["body"] is not None else None
r = urllib.request.Request(q["url"], data=data, method=q["method"], headers={
    "Authorization": "Bearer " + os.environ["WARDRYX_ADMIN_KEY"], "Content-Type": "application/json"})
try:
    a = urllib.request.urlopen(r, timeout=20)
    print(json.dumps([a.status, a.read().decode()]))
except urllib.error.HTTPError as e:
    print(json.dumps([e.code, e.read().decode()]))
"""


def stop(why):
    print("::error::" + why)
    sys.exit(1)


def read(*path):
    with open(os.path.join(BOX, *path)) as f:
        return f.read()


def wardryx(method, path, body=None):
    q = json.dumps({"url": WARDRYX + path, "method": method, "body": body})
    r = subprocess.run(RELAY + ["python3", "-c", ASK], input=q, capture_output=True, text=True, cwd=BOX, timeout=60)
    if r.returncode != 0:
        stop("wardryx could not be asked from the console's pod: " + r.stderr.strip()[-300:])
    status, text = json.loads(r.stdout)
    try:
        return status, json.loads(text)
    except ValueError:
        return status, {"error": text}


def call(task, shown=True):
    """The agent's tool call; returns ("passed", None), ("held", approval id) or stops. A hold says in `data` that the
    same call can be sent again. One whose arguments are too long to be shown (shown=False) has no `data`: no approval
    opens it, so there is nothing to repeat, and only the message names the hold."""
    body = {"jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": {
        "name": "ask", "arguments": {"template": "eval.outcome_met", "state": {"task": task, "final_answer": "4"}},
        "_meta": {"typryx/key": "{{secret:typryx_key}}"}}}
    r = urllib.request.Request(BROKER, data=json.dumps(body).encode(), headers={
        "Content-Type": "application/json", "X-Fuse-Mcp-Upstream": "typryx", "x-fuse-key": KEY, "x-fuse-run-id": RUN,
        "x-fuse-agent-id": AGENT})
    try:
        text = urllib.request.urlopen(r, timeout=60).read().decode()
    except urllib.error.HTTPError as e:
        text = e.read().decode()
    try:
        answer = json.loads(text)
    except ValueError:
        stop("the broker's answer is not JSON: " + text[:300])
    if (answer.get("result") or {}).get("isError") is False:
        return "passed", None
    error = answer.get("error") or {}
    data = error.get("data") or {}
    if error.get("code") == -32004 and shown and data.get("kind") == "approval_required" and data.get("retry") == "same_call":
        return "held", data["approval_id"]
    named = re.search(r"\(approval ([A-Za-z0-9_-]+)\)", error.get("message") or "")
    if error.get("code") == -32004 and not shown and not data and named:
        return "held", named.group(1)
    stop("the broker neither passed the call nor held it for a person: " + text[:400])


def held(task, why, shown=True):
    state, approval = call(task, shown)
    if state != "held":
        stop(why)
    return approval


def b64(raw):
    return base64.urlsafe_b64encode(raw).rstrip(b"=").decode()


def approver_kid():
    """The RFC 7638 thumbprint of the cluster's one approver key, which is how a statement names it."""
    keys = json.loads(read("approver-public", "approver-jwks.json"))["keys"]
    if len(keys) != 1:
        stop("the cluster has %d approver keys, and this knows how to sign with one" % len(keys))
    k = keys[0]
    return b64(hashlib.sha256(json.dumps({n: k[n] for n in ("crv", "kty", "x", "y")}, sort_keys=True,
                                         separators=(",", ":")).encode()).digest())


def statement(approval, tcd, pvd):
    """A person's word on one approval: which call, and what of it they were shown. Signed as the console signs it."""
    now = int(time.time())
    header = {"alg": "ES256", "typ": "approver-statement+jwt", "kid": approver_kid()}
    claims = {"v": 2, "sub": "ci-person", "cred": "ci-passkey", "aid": approval, "dec": "grant", "jti": uuid.uuid4().hex,
              "iat": now, "exp": now + 120, "tcd": tcd, "pvd": pvd}
    signed = ".".join(b64(json.dumps(p, separators=(",", ":")).encode()) for p in (header, claims))
    der = subprocess.run(["openssl", "dgst", "-sha256", "-sign", os.path.join(BOX, "approver", "approver.pem")],
                         input=signed.encode(), capture_output=True, check=True).stdout
    # DER: SEQUENCE { INTEGER r, INTEGER s }, both short for P-256; JWS wants the two as 32 bytes each.
    r_len = der[3]
    r, s = der[4:4 + r_len], der[6 + r_len:]
    return signed + "." + b64(b"".join(int.from_bytes(n, "big").to_bytes(32, "big") for n in (r, s)))


def decide(approval, stmt=None):
    body = {"decision": "grant"}
    if stmt:
        body["approver_statement"] = stmt
    return wardryx("POST", "/v1/approvals/%s/decide" % approval, body)


def refused(answer, code, why):
    status, body = answer
    if status != 403 or code not in json.dumps(body):
        stop("%s: wardryx answered %s %s, want 403 %s" % (why, status, json.dumps(body)[:200], code))


def preview(approval):
    status, body = wardryx("GET", "/v1/approvals/%s/preview" % approval)
    if status != 200:
        stop("wardryx answered %s for the preview of a pending call: %s" % (status, json.dumps(body)[:200]))
    return body


KEY = read("drills", "broker.key").strip()

first = held("2+2", "a tool call nothing grants was not held")
print("1. held for a person: the broker names the approval and says to send the same call again")

refused(decide(first), "approver_statement_required", "an admin key alone decided a held call")
print("2. an admin key alone does not approve it")

seen = preview(first)
if seen.get("state") != "sealed" or not seen.get("pvd"):
    stop("the held call has no sealed preview (state %s), so nobody can be shown its arguments" % seen.get("state"))
refused(decide(first, statement(first, seen["tool_call_digest"], "none")), "approver_statement_mismatch",
        "a person who was not shown the arguments approved the call")
print("3. nor does a person who did not open its arguments")

long_call = held("x" * 13000, "a tool call with long arguments was not held", shown=False)
unseen = preview(long_call)
if unseen.get("state") != "truncated":
    stop("arguments of 13 kB have the preview state %s, want truncated" % unseen.get("state"))
refused(decide(long_call, statement(long_call, unseen["tool_call_digest"], "none")), "preview_required",
        "a call whose arguments are too long to be shown was approved")
print("4. a call too long to be shown cannot be approved at all")

status, answer = decide(first, statement(first, seen["tool_call_digest"], seen["pvd"]))
if status != 200 or not answer.get("grant"):
    stop("a person who opened the arguments could not approve the call: %s %s" % (status, sorted(answer) if status == 200 else answer))
print("5. a person who opened them approves it, and wardryx keeps the grant for the repeat")

if held("3+1", "the grant opened a call with other arguments") == first:
    stop("a call with other arguments was put under the approval of the first one")
print("6. other arguments are held as a call of their own")

if call("2+2")[0] != "passed":
    stop("the approved call was held again when it was repeated")
print("7. the same call passes, with nothing copied to the agent")

if held("2+2", "one approval opened the call twice") == first:
    stop("the second repeat was put under the approval already used")
print("8. a second repeat is held under a new approval")
print("OK: held, approved by a person who saw it, passed once")
