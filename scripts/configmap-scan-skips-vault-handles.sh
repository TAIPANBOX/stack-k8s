#!/usr/bin/env bash
#
# Enforces CLAUDE.md invariant 103: security-tests.sh check 8 ("no credential is hiding in a ConfigMap") does
# not call a `{{secret:<name>}}` vault handle a credential, and still reports a real key.
#
# The cluster's own tool-hold drill (manifests/52-tokenfuse-mcp-broker.yaml) carries the handle
# `typryx/key: "{{secret:typryx_key}}"` on purpose, and the rule's own word "secret:" matched inside it, so
# check 8 was red on every cluster with the typed door (issue #294). A rule that skips too much is worse than
# one that cries wolf, so this reads the rule's code out of security-tests.sh (between its two
# `# configmap-scan:` markers, the one place it lives) and runs it on fixtures:
#   1. Every ConfigMap this tree ships, and the handle exactly as the drill carries it, report nothing.
#   2. A real-looking key reports, with no handle in sight (the control), and when it sits in the same value
#      as a handle, in another key of the same ConfigMap, or glued to the handle.
#   3. A REPLACE_ME placeholder is skipped, as before.
#
# It refuses to report OK when the rule, the markers or the shipped ConfigMaps cannot be found.

set -uo pipefail
cd "$(dirname "$0")/.." || exit 1

python3 - <<'PY'
import json, re, subprocess, sys
sys.path.insert(0, "scripts/lib")
import miniyaml

T = "security-tests.sh"
bad = []

try:
    text = open(T).read()
except OSError:
    print(f"FAIL {T} is absent, so check 8 is measured NOTHING")
    sys.exit(1)

m = re.search(r"# configmap-scan: begin\n(.*?)# configmap-scan: end\n", text, re.S)
if not m:
    print(f"FAIL {T} has no `# configmap-scan: begin` ... `# configmap-scan: end` block, so check 8 is measured NOTHING")
    sys.exit(1)
code = re.search(r"python3 -c '\n(.*?)\n'\)\"", m.group(1), re.S)
if not code:
    print(f"FAIL the check 8 block of {T} holds no `python3 -c '...'` rule, so it is measured NOTHING")
    sys.exit(1)
rule = code.group(1)


def scan(cms):
    """Run the rule exactly as check 8 does: kubectl's ConfigMap list as JSON on stdin."""
    doc = {"items": [{"metadata": {"name": n}, "data": d} for n, d in cms]}
    r = subprocess.run([sys.executable, "-c", rule], input=json.dumps(doc), capture_output=True, text=True)
    if r.returncode != 0:
        bad.append("the rule did not run: " + r.stderr.strip().splitlines()[-1] if r.stderr.strip() else "the rule did not run")
        return None
    return r.stdout.split()


fixtures = 0


def expect(label, cms, want):
    global fixtures
    fixtures += 1
    got = scan(cms)
    if got is not None and got != want:
        bad.append(f"{label}: the rule reported {got}, want {want}")


HANDLE = '{{secret:typryx_key}}'
DRILL = f'''steps:
  - name: x
    mcp:
      params:
        _meta:
          typryx/key: "{HANDLE}"
'''
REAL = "sk-ant-api03-AbCdEfGh1234567890"

# 1. what the tree ships, and the drill's own line
docs = []
import glob
for f in sorted(glob.glob("manifests/*.yaml")):
    for part in re.split(r"(?m)^---[ \t]*$", open(f).read()):
        if re.search(r"(?m)^kind: ConfigMap\s*$", part):
            docs.extend(d for d in miniyaml.load_all(part) if d and d.get("kind") == "ConfigMap")
shipped = [(d["metadata"]["name"], d.get("data") or {}) for d in docs]
if not any(HANDLE in str(d) for _, d in shipped):
    bad.append("no shipped ConfigMap carries the vault handle `{{secret:typryx_key}}`, so the drill's own line is measured NOTHING")
if not shipped:
    print("FAIL no manifest ships a ConfigMap, so the shipped ConfigMaps are measured NOTHING")
    sys.exit(1)
# a data value of a shipped ConfigMap with an unquoted value that is not text is not a string: check 8 skips it too
expect("the ConfigMaps the manifests ship", [(n, {k: v for k, v in d.items() if isinstance(v, str)}) for n, d in shipped], [])
expect("the handle as the drill carries it", [("drills-broker-scenarios", {"mcp-ungranted-tool-held.yaml": DRILL})], [])
expect("a handle that is the whole value", [("c", {"k": "typryx/key: {{secret:a.b-c_1}}"})], [])

# 2. a real key is still found
expect("a real key, no handle (the control)", [("c", {"k": f"api_key: {REAL}"})], ["c/k"])
expect("a real key in the same value as a handle", [("c", {"k": DRILL + f"api_key: {REAL}\n"})], ["c/k"])
expect("a real key in another key of the same ConfigMap", [("c", {"a": DRILL, "b": f"token={REAL}"})], ["c/b"])
expect("a real key glued to a handle", [("c", {"k": f"password: {HANDLE}hunter2hunter2"})], ["c/k"])
expect("a real key after a handle on one line", [("c", {"k": f'typryx/key: "{HANDLE}" bearer: {REAL}'})], ["c/k"])
expect("a real key between two handles", [("c", {"k": f"a: {HANDLE} bearer: {REAL} b: {HANDLE}"})], ["c/k"])
expect("a key written as `secret:` with the real value", [("c", {"k": f"secret: {REAL}"})], ["c/k"])

# 3. a placeholder
expect("a REPLACE_ME placeholder", [("c", {"k": "api_key: REPLACE_ME_with_a_real_key"})], [])

if bad:
    print("FAIL check 8 of security-tests.sh:")
    for b in bad:
        print("  - " + b)
    print(f"{len(bad)} problem(s). See CLAUDE.md invariant 103.")
    sys.exit(1)
print(f"OK: check 8 skips a vault handle and reports a real key ({len(shipped)} shipped ConfigMaps read, handle present, {fixtures} fixtures).")
PY
