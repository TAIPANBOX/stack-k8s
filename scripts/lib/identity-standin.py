# A stand-in API server for exactly the calls lib/identity-mint.sh and lib/bedrock-door.sh's
# identity half make (CLAUDE.md invariants 50 and 102). It reads the ONE string the deploy
# scripts' runner is given, as a shell would, and fails loudly on anything else, so a changed
# library is noticed rather than faked. State is a JSON file (K_STATE); every call is logged
# to K_CALLS, so a gate can look for a secret on a command line.
#
# The identity map preflight (identity_map_preflight) creates a List of a ConfigMap and a Pod.
# The pod's verdict comes from st["preflight"]: "listening" (default), "refused", "nopull" or
# "silent"; st["preflight_log"] is what its logs say when refused. Each map it was given is
# appended to st["preflight_maps"], and the pod's spec to st["preflight_pods"].
import base64, copy, json, os, re, shlex, sys
cmd = sys.argv[1]
with open(os.environ["K_CALLS"], "a") as f:
    f.write(cmd + "\n")
a = shlex.split(cmd)
st = json.load(open(os.environ["K_STATE"]))
st.setdefault("preflight_maps", [])
st.setdefault("preflight_pods", [])
ns = None
if a[:1] == ["-n"]:
    ns, a = a[1], a[2:]
def save():
    json.dump(st, open(os.environ["K_STATE"], "w"), indent=1)
def die(msg, code=97):
    sys.stderr.write("stand-in kubectl: " + msg + ": " + cmd + "\n")
    sys.exit(code)
def bump():
    st["rv"] += 1
    return str(st["rv"])
def opt(name):
    return a[a.index(name) + 1] if name in a else None
def jsonpath(obj, expr):
    out = ""
    for lit, path in re.findall(r"([^{]*)\{([^}]*)\}", expr):
        out += lit
        cur = obj
        for part in re.split(r"(?<!\\)\.", path.lstrip(".")):
            part = part.replace("\\.", ".")
            m = re.match(r"^(.*)\[(\d+)\]$", part)
            if m:
                cur = cur.get(m.group(1)) if isinstance(cur, dict) else None
                cur = cur[int(m.group(2))] if isinstance(cur, list) and len(cur) > int(m.group(2)) else None
            else:
                cur = cur.get(part) if isinstance(cur, dict) else None
            if cur is None:
                break
        out += "" if cur is None else str(cur)
    return out
KINDS = {"secret": "secret", "configmap": "configmap", "cm": "configmap", "deployment": "deployment",
         "deploy": "deployment", "pod": "pod"}
def key(kind, name):
    k = KINDS.get(kind)
    if k is None:
        die("an unexpected kind")
    return k + "/" + name
def merge(x, y):
    for k, v in y.items():
        if v is None:
            x.pop(k, None)
        elif isinstance(v, dict) and isinstance(x.get(k), dict):
            merge(x[k], v)
        else:
            x[k] = copy.deepcopy(v)
objs = st["objects"]
def create(o):
    r = key(o["kind"].lower(), o["metadata"]["name"])
    if r in objs:
        die("AlreadyExists", 1)
    if "stringData" in o:
        o.setdefault("data", {})
        for k, v in o.pop("stringData").items():
            o["data"][k] = base64.b64encode(v.encode()).decode()
    o["metadata"]["resourceVersion"] = bump()
    if o["kind"] == "Pod":
        st["preflight_pods"].append(o)
        cm = objs.get("configmap/" + o["metadata"]["name"], {})
        st["preflight_maps"].append((cm.get("data") or {}).get("identity.json", ""))
        verdict = st.get("preflight", "listening")
        o["status"] = {"phase": {"refused": "Failed"}.get(verdict, "Pending")}
        if verdict == "nopull":
            o["status"]["containerStatuses"] = [{"state": {"waiting": {"reason": "ImagePullBackOff"}}}]
    objs[r] = o
    if o["kind"] != "Pod" and not o["metadata"]["name"].endswith("-preflight"):
        st["writes"].append("create " + r)
if a[:1] == ["get"]:
    o = opt("-o")
    names = [x for x in a[1:] if not x.startswith("-") and x not in (o or "",)]
    if o == "name":
        if all("/" in x for x in names):
            refs = [key(*x.split("/", 1)) for x in names]
        else:
            refs = [key(names[0], names[1])]
        for r in refs:
            if r in objs:
                print(r)
            elif "--ignore-not-found" not in a:
                die("NotFound", 1)
        sys.exit(0)
    r = key(names[0], names[1])
    if r not in objs:
        if "--ignore-not-found" in a:
            sys.exit(0)
        die("NotFound", 1)
    if o == "json":
        print(json.dumps(objs[r]))
        sys.exit(0)
    if o and o.startswith("jsonpath="):
        sys.stdout.write(jsonpath(objs[r], o[len("jsonpath="):]))
        sys.exit(0)
    die("an unexpected get")
elif a[:1] == ["logs"]:
    r = key("pod", a[1])
    if r not in objs:
        die("NotFound", 1)
    verdict = st.get("preflight", "listening")
    if verdict == "listening":
        print("tokenfuse gateway listening on 0.0.0.0:4100")
    elif verdict == "refused":
        print(st.get("preflight_log", "tokenfuse: TOKENFUSE_IDENTITY_MAP: refused"))
    sys.exit(0)
elif a[:1] == ["delete"]:
    if "--ignore-not-found" not in a:
        die("a delete that would fail on an absent object")
    r = key(a[1], a[2])
    objs.pop(r, None)
    save()
    sys.exit(0)
elif a[:3] == ["create", "-f", "-"]:
    o = json.load(sys.stdin)
    for item in (o["items"] if o.get("kind") == "List" else [o]):
        create(item)
    save()
elif a[:3] == ["create", "secret", "generic"]:
    r = key("secret", a[3])
    if r in objs:
        die("AlreadyExists", 1)
    o = {"kind": "Secret", "metadata": {"name": a[3], "resourceVersion": bump()}, "data": {}}
    for x in a[4:]:
        if x.startswith("--from-literal="):
            k, v = x[len("--from-literal="):].split("=", 1)
            o["data"][k] = base64.b64encode(v.encode()).decode()
    objs[r] = o
    st["writes"].append("create " + r)
    save()
elif a[:1] == ["patch"] and opt("--type") == "merge":
    r = key(a[1], a[2])
    if r not in objs:
        die("NotFound", 1)
    body = json.load(sys.stdin) if opt("--patch-file") == "/dev/stdin" else json.loads(opt("-p"))
    if "stringData" in body:
        body.setdefault("data", {})
        for k, v in body.pop("stringData").items():
            body["data"][k] = base64.b64encode(v.encode()).decode()
    before = json.dumps(objs[r], sort_keys=True)
    merge(objs[r], body)
    if json.dumps(objs[r], sort_keys=True) != before:
        objs[r]["metadata"]["resourceVersion"] = bump()
        st["writes"].append("patch " + r)
        if r.startswith("deployment/"):
            st["rolls"][a[2]] = st["rolls"].get(a[2], 0) + 1
    save()
else:
    die("an unexpected call")
