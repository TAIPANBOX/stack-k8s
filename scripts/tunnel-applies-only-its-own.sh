#!/usr/bin/env bash
# Enforces invariant 107 of CLAUDE.md: the tunnel applies its own objects and nothing the stack declares, and gives
# the console its settings by a patch that down.sh takes back exactly.
#
# WHY
#
# tunnel/kustomization.yaml listed ../manifests, so tunnel/up.sh, which deploy.sh runs last, applied the whole stack
# again after the launcher had set its values, and `kubectl apply` put the declared ones back: the run ceiling, the
# firewall, the trust domain (GOTCHAS 173).
#
# WHAT IT RUNS, with no cluster
#
# A. tunnel/up.sh and tunnel/down.sh as they stand, with a stand-in kubectl that records every call that writes and
#    renders what `apply -k` was given, at that moment. up.sh writes four things and no more: its namespace, its copy
#    of the proxy's Secret, its own objects, and the patch of the console. Not one of those objects is one manifests/
#    declares. A refused apply, a refused patch or a cluster with no console ends the run red, the last before it
#    writes anything. down.sh takes the console back before it deletes anything, applies nothing, leaves an origin a launcher wrote,
#    and ends red when a deletion fails.
# B. console-patch.yaml and console-unpatch.yaml through `kubectl patch --local`, on the console as manifests/ renders
#    it and on one whose origin a launcher wrote: the patch leaves no variable with both a value and a source, and the
#    unpatch gives back the console manifests/ renders.
#
# WHAT THIS DOES NOT SHOW: an API server. evidence/tunnel-keeps-values-k3s/ runs the same two scripts on k3s and
# compares every object in agent-stack. No kubectl, no render or no script is reported as measuring nothing.
# (teeth cases: scripts/gates-have-teeth.sh, "tunnel-own: ...";
#  scenarios: features/the-tunnel-leaves-the-launchers-values.feature)
set -euo pipefail
cd "$(dirname "$0")/.."
command -v kubectl >/dev/null 2>&1 || { echo "FAIL: no kubectl on PATH, so this measured NOTHING."; exit 1; }
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
python3 - "$work" <<'PY'
import json, os, re, shutil, subprocess, sys

work = sys.argv[1]
real, py = shutil.which("kubectl"), sys.executable
quiet = dict(os.environ, KUBECONFIG="/dev/null")
bad = []


def nothing(msg):
    print(f"FAIL: {msg}, so this measured NOTHING.")
    sys.exit(1)


def documents(text):
    return [d for d in re.split(r"^---\s*$", text, flags=re.M) if d.strip()]


def names(text):
    out = set()
    for d in documents(text):
        kind = re.search(r"^kind: *(\S+)", d, re.M)
        meta = re.search(r"^metadata:\n((?:  .*\n?)+)", d, re.M)
        if kind and meta:
            field = lambda k: (re.search(rf'^  {k}: *"?([^"\s]+)', meta.group(1), re.M) or [None, ""])[1]
            out.add(f"{kind[1]} {field('namespace')}/{field('name')}")
    return out


r = subprocess.run([real, "kustomize", "manifests"], capture_output=True, text=True, env=quiet)
stack = names(r.stdout)
console = next((d for d in documents(r.stdout) if re.search(r"^kind: Deployment$", d, re.M)
                and re.search(r"^  name: genaryx-console$", d, re.M)), None)
if r.returncode or len(stack) < 30 or not console:
    nothing("kubectl could not render manifests/ with the console in it")

# ---- A. the two scripts, with a stand-in for the cluster and for DNS
tree, bindir, log = f"{work}/tree", f"{work}/bin", f"{work}/log"
os.makedirs(tree), os.makedirs(bindir)
for d in ("tunnel", "manifests"):
    shutil.copytree(d, f"{tree}/{d}")
for f in ("up.sh", "down.sh", "site.example.yaml"):
    if not os.path.exists(f"tunnel/{f}"):
        nothing(f"there is no tunnel/{f}")
shutil.copy("tunnel/site.example.yaml", f"{tree}/tunnel/site.yaml")
open(f"{bindir}/kubectl", "w").write(f"""#!/bin/bash
a=" $* "
case "$a" in
  *" config view "*) echo https://192.0.2.7:6443; exit 0 ;;
  *" get deployment genaryx-console "*jsonpath*) echo "$ORIGIN_FROM"; exit 0 ;;
  *" get deployment genaryx-console "*) [ -z "$NO_CONSOLE" ] || exit 0; echo deployment.apps/genaryx-console; exit 0 ;;
  *" get secret stack-tunnel-proxy "*) echo '{{"metadata":{{"name":"stack-tunnel-proxy"}}}}'; exit 0 ;;
  *" get configmap stack-tunnel "*) echo box.example.com; exit 0 ;;
  *" get pod "*) echo pod; exit 0 ;;
  *" get "* | *" version "* | *" rollout status "* | *" exec "* | *" logs "* | *" describe "*) exit 0 ;;
esac
echo "$*" >>"{log}"
case "$a" in
  *" apply -f - "*) cat >/dev/null ;;
  *" apply -k "*)
    KUBECONFIG=/dev/null "{real}" kustomize "${{@: -1}}" >>"{log}.render" 2>&1 || exit 1
    [ -z "$REFUSE_APPLY" ] || {{ echo refused >&2; exit 1; }} ;;
  *" delete "*) [ -z "$REFUSE_DELETE" ] || {{ echo refused >&2; exit 1; }} ;;
  *" --patch-file /dev/stdin "*) cat >"{log}.stdin"; [ -z "$REFUSE_PATCH" ] || {{ echo refused >&2; exit 1; }} ;;
  *" patch "*) [ -z "$REFUSE_PATCH" ] || {{ echo refused >&2; exit 1; }} ;;
esac
exit 0
""")
open(f"{bindir}/python3", "w").write(f"""#!/bin/bash
case "$1 $2" in
  "- box.example.com") echo 10.9.0.1; exit 0 ;;
  "- gw.example.com") echo 192.0.2.7; exit 0 ;;
esac
exec "{py}" "$@"
""")
os.chmod(f"{bindir}/kubectl", 0o755), os.chmod(f"{bindir}/python3", 0o755)


def run(script, **env):
    for f in (log, log + ".render", log + ".stdin"):
        open(f, "w").close()
    e = dict(os.environ, PATH=f"{bindir}:{os.environ['PATH']}", FIRST_DEVICE="0", CF_TOKEN_FILE="/nonexistent",
             **dict(dict(NO_CONSOLE="", REFUSE_APPLY="", REFUSE_PATCH="", REFUSE_DELETE="", ORIGIN_FROM="stack-tunnel"), **env))
    p = subprocess.run(["bash", f"{tree}/tunnel/{script}"], capture_output=True, text=True, env=e, cwd=work,
                       stdin=subprocess.DEVNULL, timeout=60)
    calls = [c.replace(tree + "/", "") for c in open(log).read().splitlines()]
    return p.returncode, calls, open(log + ".render").read(), (p.stderr.strip().splitlines() or [""])[0]


PATCH = "-n agent-stack patch deployment genaryx-console --type strategic --patch-file tunnel/console-patch.yaml"
UNPATCH = PATCH.replace("tunnel/console-patch.yaml", "/dev/stdin")
WANT = ["apply -f tunnel/namespace.yaml", "apply -f -", "apply -k tunnel", PATCH]
rc, calls, rendered, err = run("up.sh")
own = names(rendered)
if rc:
    bad.append(f"A: tunnel/up.sh ends {rc} on a cluster that answers every question ({err})")
if calls != WANT:
    bad.append(f"A: tunnel/up.sh writes something other than its namespace, its Secret, its objects and the console's patch: {calls}")
if both := sorted(own & stack):
    bad.append(f"A: tunnel/up.sh applies {len(both)} object(s) manifests/ declares, so a launcher's values go back: {', '.join(both[:4])}")
if len(own) < 8:
    bad.append(f"A: tunnel/up.sh applies {len(own)} objects, and the tunnel has more than that")
for env, what in (("REFUSE_APPLY", "a refused apply"), ("REFUSE_PATCH", "a refused patch of the console")):
    if not run("up.sh", **{env: "1"})[0]:
        bad.append(f"A: tunnel/up.sh ends green over {what}")
rc, calls, _, _ = run("up.sh", NO_CONSOLE="1")
if not rc or calls:
    bad.append(f"A: with no console in the cluster tunnel/up.sh ends {rc} and writes {calls}")
rc, calls, _, err = run("down.sh")
if rc or calls[:1] != [UNPATCH] or any(" apply " in f" {c} " for c in calls) or not any(c.startswith("delete namespace") for c in calls):
    bad.append(f"A: tunnel/down.sh does not take the console back first, delete the tunnel and apply nothing: {calls} {err}")
if open(log + ".stdin").read() != open("tunnel/console-unpatch.yaml").read():
    bad.append("A: tunnel/down.sh hands the console something other than tunnel/console-unpatch.yaml")
run("down.sh", ORIGIN_FROM="")
left = open(log + ".stdin").read()
if "GENARYX_WEB_" in left or "GENARYX_WG_UAPI_SOCKET" not in left:
    bad.append("A: tunnel/down.sh takes away an origin a launcher wrote, or leaves the tunnel's own settings")
if not run("down.sh", REFUSE_DELETE="1")[0]:
    bad.append("A: tunnel/down.sh ends green when nothing was deleted")
rc, calls, _, _ = run("down.sh", REFUSE_PATCH="1")
if not rc or calls != [UNPATCH]:
    bad.append("A: tunnel/down.sh deletes the tunnel under a console that still points at it")

# ---- B. the pair of patches
def kubectl(args, text):
    f = f"{work}/object"
    open(f, "w").write(text)
    p = subprocess.run([real, *args, "--local", "-f", f, "-o", "json"], capture_output=True, text=True, env=quiet)
    return p.stdout if p.returncode == 0 else None


# An env entry with an empty value and one with no value are one object to the API server, and `set env` writes the second.
def pruned(o):
    if isinstance(o, dict):
        return {k: w for k, v in o.items() if (w := pruned(v)) not in (None, {}, [], "")}
    return [pruned(x) for x in o] if isinstance(o, list) else o


def patch(file, text):
    return kubectl(["patch", "--type", "strategic", "--patch-file", file], text)


origin = ["GENARYX_WEB_ORIGIN", "GENARYX_WEB_RP_ID"]
plain = kubectl(["annotate", "x=y"], console)
written = plain and kubectl(["set", "env", "-c", "console", f"{origin[0]}=http://localhost:17420", f"{origin[1]}=localhost"], plain)
if not plain or not written:
    nothing("kubectl could not read the console manifests/ renders")
for start, what in ((plain, "the console manifests/ renders"), (written, "a console whose origin a launcher wrote")):
    there = patch("tunnel/console-patch.yaml", start)
    if there is None:
        bad.append(f"B: tunnel/console-patch.yaml is refused on {what}")
        continue
    env = json.loads(there)["spec"]["template"]["spec"]["containers"][0]["env"]
    if twice := [e["name"] for e in env if e.get("value") and e.get("valueFrom")]:
        bad.append(f"B: on {what} the patch leaves a value and a source on {', '.join(twice)}, which the API server refuses")
    back = patch("tunnel/console-unpatch.yaml", there)
    if back is None or pruned(json.loads(back)) != pruned(json.loads(plain)):
        bad.append(f"B: tunnel/console-unpatch.yaml does not take {what} back to what it was")

for b in bad:
    print("FAIL:", b)
if bad:
    sys.exit(1)
print(f"OK: tunnel/up.sh applies {len(own)} objects of its own and none of the {len(stack)} manifests/ declares, gives the console its")
print("    settings by a patch, and stops on a refusal; tunnel/down.sh takes that patch back exactly and applies nothing.")
PY
