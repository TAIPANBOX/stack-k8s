# The objects run.sh applies: those of evidence/per-agent-keys-k3s (the gateway on tokenfuse's own stub, no provider key), and
# beside them, as manifests/ ships them, what a held call goes through: the policy plane with its store, the identity plane,
# the console and the network policies. Changed: the stand-in console is the real one, the gateway asks wardryx again as 10-planes.yaml
# has it, and stack-keys holds wardryx's keys too.
import json, os, secrets, subprocess, sys
sys.path.insert(0, "scripts/lib")
import miniyaml
td = sys.argv[1]


def load(p): return [d for d in miniyaml.load_all(open("manifests/" + p).read()) if isinstance(d, dict)]
def find(ds, kind, name): return next(d for d in ds if d["kind"] == kind and d["metadata"]["name"] == name)


base = subprocess.run([sys.executable, "evidence/per-agent-keys-k3s/objects.py", ".", td, ""], check=True, capture_output=True, text=True)
out = [d for d in json.loads(base.stdout)["items"]
       if (d["kind"], d["metadata"]["name"]) not in {("Deployment", "genaryx-console"), ("NetworkPolicy", "allow-dns"), ("Secret", "stack-keys")}]
planes, zero = load("10-planes.yaml"), load("00-base.yaml")

gateway = find(out, "Deployment", "tokenfuse-gateway")["spec"]["template"]["spec"]["containers"][0]
shipped = find(planes, "Deployment", "tokenfuse-gateway")["spec"]["template"]["spec"]["containers"]
mode = next(e for c in shipped if c["name"] == "gateway" for e in c["env"] if e["name"] == "TOKENFUSE_WARDRYX_MODE")
gateway["env"] = [mode if e["name"] == mode["name"] else e for e in gateway["env"]]
assert not any("UPSTREAM" in e["name"] for e in gateway["env"]), "the gateway of this run would name a provider"

admin, pep, password = (secrets.token_urlsafe(24) for _ in range(3))
out.append({"apiVersion": "v1", "kind": "Secret", "metadata": {"name": "stack-keys", "namespace": "agent-stack"}, "stringData": {
    **{k: secrets.token_urlsafe(24) for k in ("gateway_admin", "declassify_key", "cloud_admin")},
    "wardryx_keys": f"{admin}:default:admin,{pep}:default:pep", "wardryx_admin": admin, "wardryx_gateway": pep}})
out.append({"apiVersion": "v1", "kind": "Secret", "metadata": {"name": "stack-policy-db", "namespace": "agent-stack"}, "stringData": {
    "password": password, "dsn": "postgres://" + ":".join(("wardryx", password)) + "@policy-db:5432/wardryx?sslmode=disable",
    "approval_secret": secrets.token_hex(32)}})
out += load("15-policy-store.yaml") + load("20-console.yaml") + load("30-network-policy.yaml")
out += [find(planes, k, n) for n in ("wardryx", "idryx") for k in ("Deployment", "Service")]
out += [find(zero, "PersistentVolumeClaim", "console-state"), find(zero, "ConfigMap", "stack-environment"), find(zero, "ConfigMap", "wardryx-policy")]

# One node, no Longhorn: the store's class is k3s's own local-path under the name the manifest asks for, and stack-rwx is one
# folder of the node, open to all as the root of a Longhorn ReadWriteMany volume is (evidence/bus-per-producer-longhorn).
out.append({"apiVersion": "storage.k8s.io/v1", "kind": "StorageClass", "metadata": {"name": "stack-policy"},
            "provisioner": "rancher.io/local-path", "volumeBindingMode": "WaitForFirstConsumer"})
out.append({"apiVersion": "storage.k8s.io/v1", "kind": "StorageClass", "metadata": {"name": "stack-rwx"},
            "provisioner": "kubernetes.io/no-provisioner", "volumeBindingMode": "Immediate"})
out.append({"apiVersion": "v1", "kind": "PersistentVolume", "metadata": {"name": "gateway-traces-of-this-run"}, "spec": {
    "capacity": {"storage": "2Gi"}, "accessModes": ["ReadWriteMany"], "storageClassName": "stack-rwx",
    "hostPath": {"path": os.environ["TRACES_DIR"], "type": "Directory"}}})
print(json.dumps({"apiVersion": "v1", "kind": "List", "items": out}))
