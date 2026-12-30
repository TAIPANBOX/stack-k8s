#!/usr/bin/env bash
# Enforces invariant 106 of CLAUDE.md: a deploy leaves an operator's own policy file in the cluster,
# and replaces only a file this repository shipped.
#
# WHAT IS CHECKED
#
# A. The wiring. Every script that applies manifests/ (a launcher; the tunnel does not, invariant 107)
#    sources lib/policy-kept.sh, asks before it applies (before tool_hold_guard, whose question is about the
#    file kept here), makes its tree with the library,
#    and restarts wardryx after the apply when the file changed. After the question nothing else in it
#    ships or applies manifests/ whole, and nothing outside the library sets what the library found.
# B. The list: every starter this repository has shipped is on it, by the sums written out below, and so is
#    this tree's, read from what kubectl renders and not by the library's own reader.
# C. The answers, on a stub kubectl that knows one spelling of each question: whose the file is, for each
#    kind of file, in a tree that carries the starter and in one that carries a policy of the operator's.
#    When the file is kept, the tree shipped is this tree without that one document, byte for byte.
#
# WHAT THIS DOES NOT SHOW
#
# A real API server. That `kubectl apply -k` leaves alone an object it is not given is kubectl's own
# contract (no --prune here); `kubectl apply -k manifests/` by hand puts the starter back.
#
# No library, no starter, no launcher or no kubectl is reported as measuring nothing.
# (teeth cases: scripts/gates-have-teeth.sh, "operator-policy-is-kept: ...";
#  scenarios: features/an-operators-policy-survives-a-deploy.feature)
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"
status=0
fail() {
  printf 'FAIL: %s\n' "$*"
  status=1
}
nothing() {
  printf 'FAIL: %s, so this measured NOTHING.\n' "$*"
  exit 1
}
LIB=lib/policy-kept.sh
for f in policy_kept_guard policy_tree_make policy_tree_tar policy_kept_settle; do
  grep -q "^$f() {" "$LIB" 2>/dev/null || nothing "$LIB does not define $f"
done
command -v kubectl >/dev/null 2>&1 || nothing "no kubectl to render manifests/ with"

# ---- A. the wiring
python3 - <<'PY' || status=1
import re, subprocess, sys
bad = []
found = 0
files = subprocess.run(["git", "ls-files", "*.sh"], capture_output=True, text=True, check=True).stdout.split()
RUN = r'^\s*(?:\(\s*)?(?:k_|su_|sh_|kubectl|\$KUBECTL|"\$KUBECTL")\b.*'
for path in files:
    if path.startswith(("scripts/", "evidence/")):
        continue
    lines = [re.sub(r"(^|\s)#.*", "", l) for l in open(path).read().split("\n")]
    applies = [i for i, l in enumerate(lines) if re.search(RUN + r"apply -k .*manifests", l)]
    if path != "lib/policy-kept.sh" and any(re.search(r"\bPOLICY_(?:KEPT|FILE|RESTART)=", l) for l in lines):
        bad.append(f"{path} sets what lib/policy-kept.sh found")
    if not applies:
        continue
    found += 1
    def at(pattern):
        return next((i for i, l in enumerate(lines) if re.search(pattern, l)), None)
    order = [at(r'^\. "\$ROOT/lib/policy-kept\.sh"'), at(r"^policy_kept_guard\s*$")]
    order += [at(r"^tool_hold_guard\s*$"), at(r"^policy_tree_tar \| ")]
    order += [applies[0], at(r"^policy_kept_settle\s*$")]
    if None in order or order != sorted(order):
        bad.append(f"{path} does not source, ask, make the tree with the library, apply and settle, in that order")
        continue
    if len(applies) != 1:
        bad.append(f"{path} applies manifests/ in another place too")
    for i, l in enumerate(lines[order[1]:], order[1]):
        if re.search(r"\btar\b.*\s-?c\w*\b.*\bmanifests\b", l) or re.search(r"\bapply\b.*(?:00-base|-f \S*manifests/?[\"'\s]*$)", l):
            bad.append(f"{path}:{i + 1} ships or applies the starter past the library")
if not re.search(r"^  policy_in_force\n  if tool_hold_ask", open("tool-hold/agents.sh").read(), re.M):
    bad.append("tool-hold/agents.sh agent-list asks what the hold would stop without the file in force")
if not found:
    print("FAIL: no script applies manifests/, so this measured NOTHING.")
    sys.exit(1)
for b in bad:
    print("FAIL: A:", b)
sys.exit(1 if bad else 0)
PY

# ---- B and C. the library, with a stub for the cluster
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
KUBECONFIG=/dev/null kubectl kustomize manifests -o "$scratch/all.yaml" >/dev/null 2>&1 || nothing "kubectl could not render manifests/"
cat >"$scratch/run.sh" <<'SH'
set -euo pipefail
die() { printf 'die: %s\n' "$*" >&2; exit 1; }
note() { printf 'note: %s\n' "$*"; }
k_() {
  case "$*" in
    "-n agent-stack get configmap wardryx-policy --ignore-not-found -o json")
      [ "$LIVE" != unreachable ] || return 1
      [ "$LIVE" = absent ] || cat "$LIVE" ;;
    "-n agent-stack get deployment wardryx --ignore-not-found -o name")
      [ -n "${NEW:-}" ] || echo deployment.apps/wardryx ;;
    "-n agent-stack rollout restart deployment/wardryx") printf 'restarted\n' >&2 ;;
    *) printf 'a question nobody asked for: %s\n' "$*" >&2; return 1 ;;
  esac
}
. "$LIBS/policy-kept.sh"
. "$LIBS/tool-hold.sh"
SH
lib() { # LIVE SCRIPT [TREE]
  local tree="${3:-$ROOT}"
  LIBS="$PWD/lib" ROOT="$tree" LIVE="$1" OUT="$scratch/out" bash -c ". '$scratch/run.sh'; $2" 2>&1 || printf 'stopped\n'
}
python3 - "$scratch" <<'PY' || exit 1
import hashlib, json, re, sys
out = sys.argv[1]
SHIPPED = {
    "97142775fd9c770cd3482beab60f25863eeb4e115c72b40c8f9f97337a91fb27": "v1.8.5 on",
    "69d8f07b2b97f4c44c15100ed75858bc4e45191efc467acc0be8350e2f7346b3": "v1.1.43 to v1.8.4",
    "c21b6ea7c73d84694f07c34cd36994dc227f552f7783a1b39d0d23935ca2c981": "v0.1.0 to v1.1.42",
    "f5fa9952cab350a676232a5334383ae917e48288478a6547245db4cc4ae24e0b": "before v0.1.0",
}
sums = lambda t: hashlib.sha256(t.encode()).hexdigest()
listed = re.search(r'^POLICY_STARTERS="\n(.*?)^"', open("lib/policy-kept.sh").read(), re.M | re.S)
listed = listed.group(1).split() if listed else []
bad = [f"the starter of {when} is not in POLICY_STARTERS, so a cluster that has it is never updated"
       for s, when in SHIPPED.items() if s not in listed]
# What kubectl renders, read by the shape kubectl writes: a literal block under data.
docs = open(f"{out}/all.yaml").read().split("\n---\n")
mine = [d for d in docs if re.search(r"^kind: ConfigMap$", d, re.M) and re.search(r"^  name: wardryx-policy$", d, re.M)]
block = re.search(r"^  policy\.yaml: \|\n((?:    .*\n|\n)+)", (mine or [""])[0] + "\n", re.M)
if len(mine) != 1 or not block or "- name: slo-burn-hold" not in block.group(1):
    print("FAIL: kubectl renders no starter policy this could read, so this measured NOTHING."); sys.exit(1)
starter = re.sub(r"^    ", "", block.group(1), flags=re.M).rstrip("\n") + "\n"
if sums(starter) not in listed:
    bad.append(f"the starter this tree ships ({sums(starter)}) is not in POLICY_STARTERS, so the next release would take it for the operator's and never update it")
for b in bad:
    print("FAIL: B:", b)
open(f"{out}/starter", "w").write(starter)
if bad:
    sys.exit(1)

older = re.sub(r"# An agent whose error budget.*?(?=# The allow-list rehearsal)", "", starter, flags=re.S)
if sums(older) != "69d8f07b2b97f4c44c15100ed75858bc4e45191efc467acc0be8350e2f7346b3":
    print("FAIL: the starter without slo-burn-hold is not the older starter any more, so this measured NOTHING."); sys.exit(1)
edited = starter.replace('target: "*"', 'target: "agent://acme.example/support/*"', 1)
gone = re.sub(r"^- name: mockryx-allow-list.*\n", "", edited, flags=re.M)
if edited == starter or gone == edited:
    print("FAIL: the edits the operator makes in this test changed no line, so this measured NOTHING."); sys.exit(1)

def cm(name, live, applied, extra=None, applied_extra=None):
    d = {"kind": "ConfigMap", "metadata": {"name": "wardryx-policy", "annotations": {}}, "data": dict(extra or {})}
    if live is not None:
        d["data"]["policy.yaml"] = live
    if applied is not None:
        d["metadata"]["annotations"]["kubectl.kubernetes.io/last-applied-configuration"] = json.dumps(
            {"kind": "ConfigMap", "data": {"policy.yaml": applied, **(applied_extra or {})}})
    json.dump(d, open(f"{out}/{name}.json", "w"))
own = {"acme.yaml": "- name: a\n"}
cm("ours", starter, starter)
cm("ours-blank-line-added", starter + "\n", starter)
cm("older", older, older)
cm("rule-deleted", older, starter)
cm("edited", gone, starter)
old = starter.replace('- name: slo-burn-hold\n  target: "*"\n', '- name: slo-burn-hold\n  target: "agent://*"\n') + "- target: agent://* # all of them\n  name: 'mine'\n  deny_tool: [x]\n"
assert len(re.findall(r"^[- ]+target: \"?agent://\*", old, re.M)) == 2, "the starter's slo-burn-hold was not found"
cm("schemeless", old, starter)
cm("edited-and-applied", gone, gone)
cm("no-annotation", older, None)
cm("emptied", "", starter)
cm("no-key", None, starter)
cm("own-key-applied", older, older, own, own)
cm("own-key-edited-in", older, older, own)
open(f"{out}/garbage.json", "w").write("{")
open(f"{out}/own-policy", "w").write(gone)
PY

ship='policy_kept_guard; mkdir -p "$OUT"; policy_tree_tar | tar -xz -C "$OUT"; policy_kept_settle; echo shipped'
judge() { # WHAT WANT [TREE]: replaced, replaced quietly (no restart), kept or stopped
  local live="$scratch/$1.json" out tree="${3:-$ROOT}" got
  case "$1" in absent | unreachable) live="$1" ;; esac
  rm -rf "$scratch/out"
  out="$(lib "$live" "$ship" "$tree")"
  got=replaced
  grep -qx restarted <<<"$out" || got=same
  if grep -q 'of your own, so this run leaves it' <<<"$out"; then got=kept; fi
  if grep -qx stopped <<<"$out"; then got=stopped; fi
  [ "$got" = "$2" ] || fail "C: a cluster with $1 is $got and should be $2: $out"
  case "$got" in
    stopped) [ ! -e "$scratch/out" ] || fail "C: a run that stopped over $1 shipped a tree" ;;
    kept) kept_tree "$tree" ;;
    *) diff -r "$tree/manifests" "$scratch/out/manifests" >/dev/null || fail "C: with nothing to keep ($1), the tree shipped is not this tree" ;;
  esac
}
kept_tree() {
  python3 - "$1/manifests/00-base.yaml" "$scratch/out/manifests/00-base.yaml" <<'PY' || status=1
import sys
before, after = (("\n" + open(p).read()).split("\n---\n") for p in sys.argv[1:])
mine = [d for d in before if "\n  name: wardryx-policy\n" in d]
if len(mine) != 1:
    print("FAIL: manifests/00-base.yaml does not hold one ConfigMap wardryx-policy, so this measured NOTHING."); sys.exit(1)
if any("\n  name: wardryx-policy\n" in d for d in after):
    print("FAIL: C: the starter is still in the tree applied over an operator's file"); sys.exit(1)
if [d.strip() for d in before if d is not mine[0]] != [d.strip() for d in after]:
    print("FAIL: C: leaving the policy out changed something else in 00-base.yaml"); sys.exit(1)
PY
  diff -r -x 00-base.yaml "$1/manifests" "$scratch/out/manifests" >/dev/null || fail "C: leaving the policy out changed another manifest"
  diff -r "$1/policy" "$scratch/out/policy" >/dev/null || fail "C: policy/ is not shipped whole"
}
judge absent replaced
NEW=1 judge absent same
judge ours same
judge ours-blank-line-added same
judge older replaced
judge own-key-edited-in replaced
judge rule-deleted kept
judge edited kept
judge edited-and-applied kept
judge no-annotation kept
judge emptied kept
judge no-key kept
judge own-key-applied kept
judge unreachable stopped
judge garbage stopped

# The words of a run that keeps the file, and the tool hold's question.
out="$(lib "$scratch/edited.json" policy_kept_guard)"
grep -q "no line '- name:' for mockryx-allow-list," <<<"$out" || fail "C: the run does not say which rule of the starter the operator's file lacks: $out"
grep -q 'security-tests.sh asks for' <<<"$out" || fail "C: the run does not say which check is red without the starter's rules"
grep -q 'target agent://\*' <<<"$out" && fail "C: a kept file with no rule on agent://* is told that it has one: $out"
out="$(lib "$scratch/schemeless.json" policy_kept_guard)"
[ "$(grep -c 'slo-burn-hold, mine target agent://\*, which an agent id with no agent:// scheme passes by' <<<"$out")" = 1 ] || fail "C: a kept file whose rules pass by an id with no scheme does not get one line that names them: $out"
for how in 'policy_kept_guard >/dev/null' policy_in_force; do
  asked="$(LIBQ="$how" lib "$scratch/edited.json" 'k_() { case "$*" in *jsonpath=*) python3 -c "import json, sys; sys.stdout.write(json.load(open(sys.argv[1]))[\"data\"][\"policy.yaml\"])" "$LIVE" ;; *) cat "$LIVE" ;; esac; }; eval "$LIBQ"; tool_hold_starter')"
  grep -q 'support/\*' <<<"$asked" || fail "C: the tool hold asks about the starter, and the operator's file is what will be in force ($how)"
done

# A policy of the operator's own in the manifest: it is their word, unless the cluster was edited too.
mkdir "$scratch/tree"
cp -R manifests policy "$scratch/tree/"
python3 - "$scratch" <<'PY'
import re, sys
out = sys.argv[1]
p = f"{out}/tree/manifests/00-base.yaml"
s = open(p).read()
t = s.replace('target: "*"', 'target: "agent://acme.example/other/*"', 1)
assert t != s
open(p, "w").write(t)
PY
for case in "ours replaced" "older replaced" "edited-and-applied replaced" "edited stopped" "rule-deleted stopped" "absent replaced"; do
  judge "${case% *}" "${case#* }" "$scratch/tree"
done

if [ "$status" = 0 ]; then
  echo 'OK: the launchers leave an operator policy file out of the apply, replace only a file this repository shipped and last applied, and stop when they cannot tell (invariant 106).'
fi
exit "$status"
