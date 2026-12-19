# The objects run.sh and upgrade.sh apply, built from a tree's manifests (see run.sh's header).
import json, os, secrets, sys
sys.path.insert(0, "scripts/lib")
import miniyaml
tree, td, img = sys.argv[1], sys.argv[2], sys.argv[3]
def load(p): return [d for d in miniyaml.load_all(open(os.path.join(tree, p)).read()) if isinstance(d, dict)]
def find(ds, kind, name): return next(d for d in ds if d.get("kind") == kind and d["metadata"]["name"] == name)
base = load("manifests/00-base.yaml")
out = [find(base, "Namespace", "agent-stack")]
ev = find(base, "PersistentVolumeClaim", "stack-events")
ev["spec"].pop("storageClassName", None); ev["spec"]["accessModes"] = ["ReadWriteOnce"]
out.append(ev)
wiring = find(base, "ConfigMap", "stack-wiring")
wiring["data"]["TRAILRYX_TRUST_DOMAIN"] = td
wiring["data"].pop("TOKENFUSE_CLOUD_URL", None)
out.append(wiring)
bus = load("manifests/11-bus.yaml")
out += bus
out += load("manifests/54-delegation.yaml")
# 54's gateway-egress-vouchryx makes the gateway egress-isolated; in the full stack its DNS comes from 30's allow-dns,
# which selects every pod. Here 30 is not applied (the console is a stand-in), so allow-dns goes in narrowed to the gateway.
dns = find(load("manifests/30-network-policy.yaml"), "NetworkPolicy", "allow-dns")
dns["spec"]["podSelector"] = {"matchLabels": {"app": "tokenfuse-gateway"}}
out.append(dns)
out.append({"apiVersion": "v1", "kind": "Secret", "metadata": {"name": "stack-keys", "namespace": "agent-stack"},
            "stringData": {k: secrets.token_urlsafe(24) for k in ("gateway_admin", "declassify_key", "cloud_admin", "wardryx_gateway")}})
planes = load("manifests/10-planes.yaml")
gw = find(planes, "Deployment", "tokenfuse-gateway")
sp = gw["spec"]["template"]["spec"]
sp["containers"] = [c for c in sp["containers"] if c["name"] == "gateway"]
c = sp["containers"][0]
if img:
    c["image"] = img
    c["imagePullPolicy"] = "Never"
drop = {"TOKENFUSE_UPSTREAM", "TOKENFUSE_UPSTREAM_KEY_FILE", "TOKENFUSE_WARDRYX_MODE"}
c["env"] = [e for e in c["env"] if e["name"] not in drop]
c["env"] += [{"name": "TOKENFUSE_ALLOW_STUB", "value": "1"}, {"name": "TOKENFUSE_WARDRYX_MODE", "value": "off"}]
c["volumeMounts"] = [m for m in c["volumeMounts"] if m["name"] != "upstream"]
sp["volumes"] = [v for v in sp["volumes"] if v["name"] != "upstream"]
out.append(gw)
out.append(find(planes, "Service", "tokenfuse-gateway"))
busybox = find(bus, "Job", "bus-owner")["spec"]["template"]["spec"]["containers"][0]["image"]
out.append({"apiVersion": "apps/v1", "kind": "Deployment",
            "metadata": {"name": "genaryx-console", "namespace": "agent-stack", "labels": {"app": "genaryx-console", "stand-in": "console"}},
            "spec": {"replicas": 1, "selector": {"matchLabels": {"app": "genaryx-console"}},
                     "template": {"metadata": {"labels": {"app": "genaryx-console", "stand-in": "console"}},
                                  "spec": {"automountServiceAccountToken": False, "terminationGracePeriodSeconds": 1,
                                           "securityContext": {"runAsNonRoot": True, "runAsUser": 65534, "runAsGroup": 65534,
                                                               "seccompProfile": {"type": "RuntimeDefault"}},
                                           "containers": [{"name": "console",
                                                           "image": "python:3.12-alpine@sha256:e064671ca452259bab50e8e2c7bd896e39e9a343bb06ca25234adf6fe18d0fc7",
                                                           "command": ["sh", "-c", "exec sleep 1000000"],
                                                           "env": [{"name": "GENARYX_COPILOT_FUSE_KEY",
                                                                    "valueFrom": {"secretKeyRef": {"name": "felyx-client-key", "key": "client_key", "optional": True}}}],
                                                           "securityContext": {"allowPrivilegeEscalation": False, "readOnlyRootFilesystem": True,
                                                                               "capabilities": {"drop": ["ALL"]}},
                                                           "resources": {"limits": {"memory": "64Mi"}}}]}}}})
print(json.dumps({"apiVersion": "v1", "kind": "List", "items": out}))
