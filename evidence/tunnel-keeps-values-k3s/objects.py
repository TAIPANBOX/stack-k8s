#!/usr/bin/env python3
"""Every object of namespace agent-stack, as the API server holds it, and what differs between two moments.

  objects.py take FILE          the namespace and every object in it that somebody writes, into FILE
  objects.py differ A B         what changed from A to B, one line per field, sorted; nothing when nothing did
  objects.py without-tunnel A B A with the tunnel's own additions taken out, into B

What the API server or a controller writes by itself is dropped: status, the version and generation counters, the
two bookkeeping annotations. Lists with names are compared by name, so an added variable is one line.
"""
import json
import subprocess
import sys

KINDS = "deploy,sts,ds,cronjob,job,cm,svc,netpol,pvc,sa,pdb,role,rolebinding"
DROP_META = ("resourceVersion", "generation", "uid", "creationTimestamp", "managedFields", "selfLink")
DROP_NOTES = ("kubectl.kubernetes.io/last-applied-configuration", "deployment.kubernetes.io/revision")
# What the tunnel is there to add, and all of it.
TUNNEL_ENV = ("GENARYX_WG_IFACE", "GENARYX_WG_UAPI_SOCKET", "GENARYX_WG_UAPI_CERT", "GENARYX_WG_UAPI_TOKEN",
              "GENARYX_WG_ENDPOINT_HOST", "GENARYX_WEB_RP_ID", "GENARYX_WEB_ORIGIN")
TUNNEL_OBJECTS = ("ConfigMap/stack-tunnel", "NetworkPolicy/console-egress-tunnel", "NetworkPolicy/console-ingress-tunnel")


def get(*args):
    return json.loads(subprocess.run(["kubectl", *args, "-o", "json"], check=True, capture_output=True, text=True).stdout)


def take(path):
    out = {}
    for o in [get("get", "namespace", "agent-stack")] + get("-n", "agent-stack", "get", KINDS)["items"]:
        o.pop("status", None)
        m = o["metadata"]
        for k in DROP_META:
            m.pop(k, None)
        for k in DROP_NOTES:
            m.get("annotations", {}).pop(k, None)
        if not m.get("annotations"):
            m.pop("annotations", None)
        out[f"{o['kind']}/{m['name']}"] = o
    if len(out) < 30:
        sys.exit(f"only {len(out)} objects in agent-stack: this measured NOTHING")
    json.dump(out, open(path, "w"), indent=1, sort_keys=True)


def key(item):
    return (item.get("mountPath") or item.get("name")) if isinstance(item, dict) else None


def walk(a, b, at, out):
    if a == b:
        return
    if isinstance(a, dict) and isinstance(b, dict):
        for k in sorted(set(a) | set(b)):
            walk(a.get(k), b.get(k), f"{at}.{k}", out)
        return
    if isinstance(a, list) and isinstance(b, list):
        ka, kb = [key(x) for x in a], [key(x) for x in b]
        if None not in ka + kb and len(set(ka)) == len(ka) and len(set(kb)) == len(kb):
            for k in sorted(set(ka) | set(kb)):
                walk(dict(zip(ka, a)).get(k), dict(zip(kb, b)).get(k), f"{at}[{k}]", out)
            return
    short = lambda x: "absent" if x is None else json.dumps(x, sort_keys=True)[:110]
    out.append(f"{at}: {short(a)} -> {short(b)}")


def without_tunnel(src, dst):
    objs = json.load(open(src))
    for k in TUNNEL_OBJECTS:
        objs.pop(k, None)
    spec = objs["Deployment/genaryx-console"]["spec"]["template"]["spec"]
    c = next(c for c in spec["containers"] if c["name"] == "console")
    c["env"] = [e for e in c["env"] if e["name"] not in TUNNEL_ENV]
    c["volumeMounts"] = [v for v in c["volumeMounts"] if v["mountPath"] != "/etc/wg-uapi"]
    spec["volumes"] = [v for v in spec["volumes"] if v["name"] != "wg-uapi-ca"]
    json.dump(objs, open(dst, "w"), indent=1, sort_keys=True)


if sys.argv[1] == "take":
    take(sys.argv[2])
elif sys.argv[1] == "differ":
    lines = []
    walk(json.load(open(sys.argv[2])), json.load(open(sys.argv[3])), "", lines)
    print("\n".join(l.lstrip(".") for l in lines))
elif sys.argv[1] == "without-tunnel":
    without_tunnel(sys.argv[2], sys.argv[3])
else:
    sys.exit(__doc__)
