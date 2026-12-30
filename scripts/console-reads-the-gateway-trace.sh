#!/usr/bin/env bash
# Enforces CLAUDE.md invariant 113: the console reads the gateway's call trace read only, and is told where it is only
# when it can reach it.
#
# WHY. The console's Cost panel and its budget proof run tokenfuse over the gateway's trace directory. By default that
# directory is an emptyDir of the gateway's pod (invariant 105), which no other pod can mount. A console that names a
# directory it cannot fill answers "this run is not in the trace"; one that names none answers that the trace is not
# configured, which is the truth. A ReadWriteOnce claim is one node's: two pods on it could keep the gateway from
# coming back on another node, so only a claim many nodes can mount is given to the console.
#
# WHAT THIS CHECKS
#  A. manifests/20-console.yaml: the volume `traces` is an emptyDir, mounted read only where the gateway mounts its own;
#     TOKENFUSE_DATA_DIR is there and empty; TOKENFUSE_PRICE_BOOK is what the gateway has, empty while it has none.
#     Declared, so that a later apply puts both pods back together.
#  B. traces/up.sh, run on a stub kubectl: a new claim on a cluster with stack-rwx is ReadWriteMany and both pods get it, the
#     console with the gateway's own directory; with no such class, with a class the operator named, and with an old
#     ReadWriteOnce claim, the gateway alone gets it and the script says why.
#  C. traces/down.sh on the same stub: the console is put back before the gateway, and the claim goes last.
# Not here: a cluster. evidence/held-call-k3s/run.sh reads the gateway's trace from the console's own pod.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
fail=0
bad() { printf 'FAIL console-reads-the-gateway-trace: %s\n' "$*"; fail=1; }
for f in manifests/10-planes.yaml manifests/20-console.yaml traces/up.sh traces/down.sh; do
  [ -f "$f" ] || { echo "MEASURED NOTHING: $f is absent"; exit 1; }
done

python3 - <<'PY' || fail=1
import sys
sys.path.insert(0, "scripts/lib")
import miniyaml
bad = []


def pod(path, name, box):
    for d in miniyaml.load_all(open(path).read()):
        if isinstance(d, dict) and d.get("kind") == "Deployment" and d["metadata"]["name"] == name:
            p = d["spec"]["template"]["spec"]
            c = next((c for c in p["containers"] if c["name"] == box), None)
            if c:
                return p, c, {e["name"]: e.get("value") for e in c.get("env") or []}
    print(f"MEASURED NOTHING: {path} has no {name}/{box}")
    sys.exit(1)


gp, gc, ge = pod("manifests/10-planes.yaml", "tokenfuse-gateway", "gateway")
cp, cc, ce = pod("manifests/20-console.yaml", "genaryx-console", "console")
mount = lambda c: next((m for m in c.get("volumeMounts") or [] if m["name"] == "traces"), None)
g, m = mount(gc), mount(cc)
vol = next((v for v in cp.get("volumes") or [] if v["name"] == "traces"), None)
if not vol or "emptyDir" not in vol:
    bad.append("A. the console's volume traces is not an emptyDir by default")
if not m or m.get("readOnly") is not True:
    bad.append("A. the console does not mount traces read only")
elif m["mountPath"] != g["mountPath"]:
    bad.append(f"A. the console mounts traces at {m['mountPath']} and the gateway at {g['mountPath']}")
if not (ge.get("TOKENFUSE_DATA_DIR") or "").startswith(g["mountPath"] + "/"):
    bad.append("A. the gateway's TOKENFUSE_DATA_DIR is not below its traces mount")
if ce.get("TOKENFUSE_DATA_DIR", "unset") != "":
    bad.append("A. the console's TOKENFUSE_DATA_DIR is not declared empty, so it names a directory nothing fills")
if ce.get("TOKENFUSE_PRICE_BOOK", "unset") != (ge.get("TOKENFUSE_PRICE_BOOK") or ""):
    bad.append("A. the console's TOKENFUSE_PRICE_BOOK is not the gateway's")
for b in bad:
    print("FAIL console-reads-the-gateway-trace: " + b)
sys.exit(1 if bad else 0)
PY

t="$(mktemp -d "${TMPDIR:-/tmp}/trace-gate.XXXXXX")" || exit 1
trap 'rm -rf "$t"' EXIT
mkdir "$t/bin"
# A kubectl that knows one claim (its access mode in $STUB/claim), one class (in $STUB/class), and writes down what it is told.
cat >"$t/bin/kubectl" <<'STUB'
#!/usr/bin/env bash
a="$*"
case "$a" in
  *"get storageclass stack-rwx"*) [ -f "$STUB/class" ] ;;
  *"get pvc gateway-traces -o"*) cat "$STUB/claim" ;;
  *"get pvc gateway-traces"*) [ -f "$STUB/claim" ] ;;
  *"get deployment genaryx-console"*) [ -f "$STUB/console" ] ;;
  *"get deployment tokenfuse-gateway -o"*) printf /var/lib/stack/traces/gateway ;;
  *"create -f -"*) cat >"$STUB/doc"; sed -n 's/.*accessModes: \[\(.*\)\].*/\1/p' "$STUB/doc" >"$STUB/claim"; echo create >>"$STUB/log" ;;
  *" patch deployment "*|*"delete pvc"*) printf '%s\n' "$a" >>"$STUB/log" ;;
esac
STUB
chmod +x "$t/bin/kubectl"
run() { # SCRIPT [ARG ...]: on the stub as $t/s stands; its output in $t/out
  : >"$t/s/log"
  STUB="$t/s" PATH="$t/bin:$PATH" bash "$@" >"$t/out" 2>&1 || { bad "$1 ends with $?: $(tail -1 "$t/out")"; }
}
fresh() { rm -rf "$t/s"; mkdir "$t/s"; : >"$t/s/console"; }
console_line() { grep 'patch deployment genaryx-console' "$t/s/log"; }
gateway_only() { # WHAT
  grep -q 'patch deployment tokenfuse-gateway' "$t/s/log" || bad "B. $1: the gateway is not moved onto the claim"
  if console_line >/dev/null; then bad "B. $1: the console is put on a claim that is one node's"; fi
  grep -q 'the console does not read it' "$t/out" || bad "B. $1: nothing says that the console does not read the trace"
}

fresh; : >"$t/s/class"; run traces/up.sh
[ "$(cat "$t/s/claim" 2>/dev/null)" = ReadWriteMany ] || bad "B. a new claim on a cluster with stack-rwx is not ReadWriteMany"
grep -q 'storageClassName: stack-rwx' "$t/s/doc" 2>/dev/null || bad "B. a new claim does not name stack-rwx"
line="$(console_line)"
grep -q '"emptyDir":null,"persistentVolumeClaim":{"claimName":"gateway-traces"}' <<<"$line" || bad "B. the console is not given the claim"
grep -q '"name":"TOKENFUSE_DATA_DIR","value":"/var/lib/stack/traces/gateway"' <<<"$line" || bad "B. the console is not told the gateway's own directory"
fresh; run traces/up.sh; gateway_only "a cluster with no stack-rwx"
fresh; : >"$t/s/class"; run traces/up.sh --storage-class fast; gateway_only "a class the operator named"
fresh; : >"$t/s/class"; echo ReadWriteOnce >"$t/s/claim"; run traces/up.sh; gateway_only "a claim from an earlier release"
fresh; : >"$t/s/class"; rm "$t/s/console"; run traces/up.sh
if console_line >/dev/null; then bad "B. a cluster with no console: the console is patched"; fi

fresh; echo ReadWriteMany >"$t/s/claim"; run traces/down.sh --delete-claim
order="$(sed -E 's/.*(genaryx-console|tokenfuse-gateway|delete pvc).*/\1/' "$t/s/log" | tr '\n' ' ')"
[ "$order" = "genaryx-console tokenfuse-gateway delete pvc " ] || bad "C. traces/down.sh does not put back the console, then the gateway, then delete the claim: $order"
grep -q '"name":"TOKENFUSE_DATA_DIR","value":""' "$t/s/log" || bad "C. traces/down.sh leaves the console naming a directory nothing fills"

[ "$fail" = 0 ] || { echo "See CLAUDE.md invariant 113."; exit 1; }
echo "OK: console-reads-the-gateway-trace (invariant 113): read only, on a claim many nodes can mount, and named only when it is there"
