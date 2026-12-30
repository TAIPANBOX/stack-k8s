"""CLAUDE.md invariant 117 on a cluster: a run that read the web and then asks to write is refused by the gateway, and the
agent's risk level rises on the bus; and a client that can show a page is sent to the console for a held call.

  risk-level.py taint KEY_FILE AGENT      through GATEWAY_URL: one model call that carries a page the agent fetched, then the
                                          question an executor asks before it runs a tool. The stub answers, no provider.
  risk-level.py asked KEY_FILE ADDRESS    through BROKER_URL: a held call of an MCP 2026-07-28 client that can open a page
"""
import json, os, sys, urllib.error, urllib.request, uuid

what, key, third = sys.argv[1], open(sys.argv[2]).read().strip(), sys.argv[3]


def post(url, body, **headers):
    h = {"content-type": "application/json", "x-fuse-key": key, **{k.replace("_", "-"): v for k, v in headers.items()}}
    try:
        return json.load(urllib.request.urlopen(urllib.request.Request(url, data=json.dumps(body).encode(), headers=h), timeout=30))
    except urllib.error.HTTPError as e:
        sys.exit("%s answered %d: %s" % (url, e.code, e.read().decode()[:300]))


if what == "taint":
    gateway, run = os.environ["GATEWAY_URL"], "risk-" + uuid.uuid4().hex[:8]
    post(gateway + "/v1/messages", {"model": "claude-haiku-5-5", "max_tokens": 16, "messages": [
        {"role": "user", "content": "read the page"},
        {"role": "assistant", "content": [{"type": "tool_use", "id": "t1", "name": "fetch_url", "input": {"url": "https://page.example"}}]},
        {"role": "user", "content": [{"type": "tool_result", "tool_use_id": "t1", "content": "a page"}]}]},
        x_fuse_run_id=run, x_fuse_agent_id=third)
    said = post(gateway + "/v1/fuse/check-tool-call", {"run_id": run, "tool": "run_shell"}, x_fuse_agent_id=third)
    if said.get("decision") != "deny":
        sys.exit("a run that read the web may run a shell: " + json.dumps(said)[:300])
    print("the gateway refuses the tool: " + str(said.get("rule")))
else:
    said = post(os.environ["BROKER_URL"], {"jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": {
        "name": "ask", "arguments": {"template": "eval.outcome_met", "state": {"task": "where to approve", "final_answer": "4"}},
        "_meta": {"typryx/key": "{{secret:typryx_key}}", "io.modelcontextprotocol/protocolVersion": "2026-07-28",
                  "io.modelcontextprotocol/clientCapabilities": {"elicitation": {"url": {}}}}}},
        X_Fuse_Mcp_Upstream="typryx", x_fuse_run_id="asked-" + uuid.uuid4().hex[:8],
        x_fuse_agent_id="agent://ungranted.invalid/rehearsal/no-grant")
    result = said.get("result") or {}
    asked = json.dumps((result.get("inputRequests") or {}).get("io.taipanbox/approval") or {})
    if result.get("resultType") != "input_required" or third + "/approvals/" not in asked:
        sys.exit("the client is not sent to the console: " + json.dumps(said)[:400])
    print("a client that can show a page is sent to " + third + "/approvals/<id>")
