# The CronJob `drills` and its scenario ConfigMap, exactly as manifests/40-routines-and-secrets.yaml ships them, for
# `kubectl create job drills-now --from=cronjob/drills` on the per-agent-keys cluster. Prints a List.
import json, os, sys
sys.path.insert(0, "scripts/lib")
import miniyaml
tree = sys.argv[1]
docs = [d for d in miniyaml.load_all(open(os.path.join(tree, "manifests/40-routines-and-secrets.yaml")).read()) if isinstance(d, dict)]
want = [d for d in docs if (d.get("kind"), d["metadata"]["name"]) in (("CronJob", "drills"), ("ConfigMap", "drills-scenarios"))]
assert len(want) == 2, "drills or drills-scenarios not found in 40-routines-and-secrets.yaml"
print(json.dumps({"apiVersion": "v1", "kind": "List", "items": want}))
