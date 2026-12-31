#!/usr/bin/env bash
# CLAUDE.md invariant 115: the MCP broker's calls at once, times the most one of them can hold, fit its memory limit.
#
# One call can hold its request and its upstream's answer at the same time. An array of the shortest values takes 16 times its
# size once parsed (tokenfuse invariant 190). A call holds the most at one of three moments, and never at two:
#
#   - An answer is read again after something was masked in it. The broker holds each of the two parsed twice at most: the
#     arguments are cloned for the tool-call check, and the answer is parsed anew. As text each is there three times: as it came,
#     as it is scanned and as it goes out. That is 2 x 16 + 3 = 35 times the size of both.
#   - A scanner reads an answer (from tokenfuse 1.41.1 it reads the values of the document). The second parsed copies are not
#     there: the clone of the arguments is gone before the call is sent, and the answer is parsed anew only when the scanner is
#     done. What is there: the request parsed (16), the answer parsed and twice as text (18), the scanner itself, at most 3.25
#     times the document and 13 MiB with every country's pack on (asserted in tokenfuse's crates/core/tests/dlp_memory.rs), and
#     what was found: at most 131,072 findings of 40 bytes (from 1.42.0) in a document, 5 MiB, once for secrets and twice for
#     personal data, which is sorted into what acts and what is only recorded. With 2 MiB for the memory of the patterns that is
#     16 times the request, 22 times the answer and 30 MiB. While the arguments are scanned there is no answer yet, and it is 22
#     times the request and 30 MiB.
#   - In shadow, a document no scan could read to its end is read once more as plain text, and there the findings have no number
#     they may not pass: one in 4 bytes, 10 times the text, and twice. The scan before it is over, so that is 16 times the
#     request, 38 times the answer and 7 MiB. It also keeps every match of every rule of the operator's own, 32 bytes each: the
#     sum holds for a file with up to two rules that can match the same text, and each further one adds 8 times the answer (three
#     are over the limit). This gate cannot see that file. Its compiled rules can take all of the 64 MiB for the process, so they
#     come out of what the sum leaves.
#
#   A. The three numbers are set in manifests/52-tokenfuse-mcp-broker.yaml, not left to tokenfuse's defaults (128 calls, 64 MiB an
#      answer, 16 MiB a request), and calls x the largest of the three moments + 64 MiB for the process is within the limit.
#   B. The request is no smaller than the 1 MiB typryx and scopyx take, so nothing they accept is refused on the way.
#   C. scopyx cuts a page at half the answer or less, so a long page arrives cut and marked, and not as an error. Half,
#      because JSON writes some characters longer than the page does.
#   D. The broker is tokenfuse v1.41.0 or later: before it, a request was read before its caller was known, and those requests
#      were in no sum here.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 2
python3 - <<'PY'
import os, re, sys
sys.path.insert(0, "scripts/lib")
import miniyaml
MIB = 1 << 20
B = "manifests/52-tokenfuse-mcp-broker.yaml"
problems = []


def container(path, deployment, name):
    if not os.path.isfile(path):
        print(f"FAIL: {path} is not there, so this measured NOTHING"); sys.exit(1)
    for d in miniyaml.load_all(open(path).read()):
        if isinstance(d, dict) and d.get("kind") == "Deployment" and d["metadata"]["name"] == deployment:
            for c in d["spec"]["template"]["spec"]["containers"]:
                if c["name"] == name:
                    return c
    print(f"FAIL: {path} has no container {name} in {deployment}, so this measured NOTHING"); sys.exit(1)


def number(c, path, name):
    v = next((str(e.get("value", "")) for e in c["env"] if e["name"] == name), None)
    if v is None or not re.fullmatch(r"[1-9][0-9]*", v):
        problems.append(f"{path} does not set {name} to a whole number, so the image's own default stands")
        return None
    return int(v)


def quantity(q):
    m = re.fullmatch(r"([0-9]+)(Mi|Gi)", str(q))
    return int(m[1]) * (MIB if m[2] == "Mi" else 1 << 30) if m else 0


broker = container(B, "tokenfuse-mcp-broker", "broker")
image = str(broker.get("image") or "")
rel = re.search(r":v(\d+)\.(\d+)\.(\d+)@sha256:", image)
if not rel:
    problems.append(B + ": the broker's image names no release by tag and digest, so what the broker reads before it knows the caller measured NOTHING")
elif tuple(int(x) for x in rel.groups()) < (1, 41, 0):
    problems.append(B + ": the broker's image is tokenfuse v%s.%s.%s: below v1.41.0 the broker reads a request before it knows the caller, so requests waiting at the door are outside this sum" % rel.groups())
calls = number(broker, B, "TOKENFUSE_MCP_MAX_CONCURRENT_CALLS")
answer = number(broker, B, "TOKENFUSE_MCP_UPSTREAM_MAX_BODY_BYTES")
request = number(broker, B, "TOKENFUSE_MAX_BODY_BYTES")
limit = quantity(broker["resources"]["limits"].get("memory"))
if calls and answer and request:
    parsed_again = 35 * (answer + request)
    scanned = max(max(16 * request + 22 * answer, 22 * request) + 30 * MIB, max(16 * request + 38 * answer, 38 * request) + 7 * MIB)
    worst = calls * max(parsed_again, scanned) + 64 * MIB
    most = "most of it while a scanner reads" if scanned > parsed_again else "most of it as parsed JSON"
    if worst > limit:
        problems.append(f"{B}: {calls} calls of {answer / MIB:g} MiB answers and {request / MIB:g} MiB requests can take {worst // MIB} MiB, {most}, over the broker's limit of {limit // MIB} MiB")
    if request < MIB:
        problems.append(f"{B}: the broker refuses a request of 1 MiB, which typryx and scopyx take")
for path in ("manifests/47-scopyx.yaml", "manifests/48-scopyx-browser.yaml"):
    page = number(container(path, "scopyx", "scopyx"), path, "SCOPYX_MAX_BYTES")
    if page and answer and page * 2 > answer:
        problems.append(f"{path}: a page of {page / MIB:g} MiB can be over the broker's answer of {answer / MIB:g} MiB, and then the agent gets an error")
if problems:
    for p in problems:
        print("FAIL:", p)
    sys.exit(1)
print(f"OK: broker-fits-its-memory (invariant 115): {calls} calls at once can take {worst // MIB} MiB of the broker's {limit // MIB} MiB, and a scopyx page fits an answer")
PY
