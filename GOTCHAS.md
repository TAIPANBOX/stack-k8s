# What bites you, and what this repo already does about it

Every item here is something that actually went wrong while bringing this
cluster up, not a theoretical warning. Each one is FIXED in the files here, so
following the README should not reproduce any of them. They are written down
anyway, because a fix you cannot see is a fix you will undo by accident.

`scripts/gotchas-classified.sh` prints how many there are. Most carry a line saying which KIND of trap it is,
because the three kinds are worth very different amounts to you:

- **Platform.** Kubernetes, Docker, k3s, WireGuard or the distro behaves this
  way for everyone. These are the
  ones worth reading even if you never run this stack, because the next thing
  you deploy will hit them too.
- **The stack's own contract.** A default or a coupling in our services. Not
  bugs, properties: the money plane binds loopback, the planes talk through a
  shared file, the gateway asks the policy plane only if you wire it to.
  Invisible until they bite, so they are written down.
- **Ours, and fixed.** We wrote it wrong in this repository. A missing Secret
  generator, a script that died silently, a check that reported FAIL on a
  healthy stack, an audit line written to a directory nobody reads. They stay
  in the list rather than being quietly deleted, because the honest count of
  your own mistakes is the only reason to trust the rest.

If you are here to learn rather than to deploy, read the platform ones. If you
are here because something broke, the symptom lines are ordered the way you
will meet them: build, install, wire, run, attack.

Where they came from, because the provenance says what each group is worth:

| Items | Where |
|---|---|
| 1 to 30 | the first five-node cluster on Hetzner, brought up and then attacked |
| 31 to 40 | one day of the operator's WireGuard tunnel, TLS and the audit trail |
| 41 to 55 | hardening, and the first AWS cluster |
| 56 to 62 | running the installer a SECOND time on a machine that already had state |
| 63 to 70 | the AWS and GCP runs, and the reruns that made the comparison honest |

Two of those groups are worth more than their size. Four of items 31 to 40 were
invisible to a green install run and to every test: the checks passed, each
command reported success, and the damage only showed when a human opened the
console and looked at it. And every one of 56 to 62 was a step that is correct
once and impossible the second time, sitting under a script whose own preflight
printed "this script is idempotent". Nobody had ever run it twice.

## 1. The Go builder image is older than the code

> **Platform.** Kubernetes, Docker or the distro does this to everyone.

**Symptom:** `go: go.mod requires go >= 1.27 (running go 1.26.5; GOTOOLCHAIN=local)`,
and the image build stops.

**Why:** the official `golang:` images pin `GOTOOLCHAIN=local`, so the compiler
in the image is the only compiler allowed. The moment any repo in the stack
moves to a newer Go than the tag you pinned, the build breaks. Chasing it by
bumping the tag does not work either: `golang:1.27-alpine` did not exist yet
when its `go.mod` already asked for 1.27.

**Fixed here:** the builder stages set `ENV GOTOOLCHAIN=auto`, so Go downloads
exactly the toolchain `go.mod` names. The image tag stops mattering and the
build keeps working as the repos move.

## 2. k3s ships a CNI that ignores NetworkPolicy

> **Platform.** Kubernetes, Docker or the distro does this to everyone.

**Symptom:** none, which is the problem. `kubectl apply` accepts every
NetworkPolicy, `kubectl get networkpolicy` lists them, and nothing is enforced.

**Why:** k3s defaults to Flannel, which does not implement NetworkPolicy.

**Fixed here:** k3s is installed with `--flannel-backend=none
--disable-network-policy` and Calico provides both. If you skip this, the
default-deny posture in `manifests/30-network-policy.yaml` is decoration.

## 3. Two default StorageClasses

> **Platform.** Kubernetes, Docker or the distro does this to everyone.

**Symptom:** a PVC with no `storageClassName` binds to whichever default the
API server picks, and you find out later when a volume is on the wrong class.

**Why:** k3s ships `local-path` marked default; Longhorn also installs itself
as default.

**Fixed here:** the servers are installed with `--disable=local-storage`, so
k3s never ships the provisioner or its class and Longhorn is the only default.

The patch everyone reaches for first does work, and does not LAST:

```bash
kubectl patch storageclass local-path \
  -p '{"metadata":{"annotations":{"storageclass.kubernetes.io/is-default-class":"false"}}}'
```

k3s re-applies its bundled manifests from
`/var/lib/rancher/k3s/server/manifests/` on every server restart, which
rewrites that annotation back to `true`. Measured on 2026-07-25: the patch was
applied at bring-up, a restart for `--secrets-encryption` at 02:56 silently
restored the second default, and `verify.sh` caught it hours later. That is the
whole argument for a standing check rather than a one-off fix: this repaired
itself into being broken again with nobody touching storage at all.

## 4. The hcloud cloud-controller-manager fights k3s and Calico

> **Platform.** Kubernetes, Docker or the distro does this to everyone.

**Symptom:** `failed to listen on 0.0.0.0:10258: address already in use`, the
pod crash-loops, and the log is a wall of usage text that hides the one real
line.

**Why:** two things at once. k3s runs its own cloud controller on :10258, and
the upstream manifest passes `--allocate-node-cidrs=true
--cluster-cidr=10.244.0.0/16`, which is neither this cluster's CIDR (k3s uses
`10.42.0.0/16`) nor this cluster's IPAM (Calico owns it).

**Fixed here:** the CCM is narrowed to the single job it is wanted for,
provisioning load balancers, and moved off the contended port:

```
--cloud-provider=hcloud
--leader-elect=false
--allow-untagged-cloud
--secure-port=10268
--webhook-secure-port=0
--controllers=service-lb-controller
```

Node lifecycle stays with k3s, pod routing stays with Calico, and nothing
overlaps.

## 5. Nodes join over the public internet

> **Platform.** Kubernetes, Docker or the distro does this to everyone.

**Symptom:** the cluster works, so nobody notices. etcd peer traffic, the
kubelet API and the VXLAN overlay are all crossing the public network.

**Why:** `--node-ip` defaults to the interface with the default route, which on
a Hetzner cloud server is the public one.

**Fixed here:** every node is attached to a private network and installed with
`--node-ip`/`--advertise-address` on its `10.10.0.x` address. The public IP
stays in `--tls-san` only, so an operator's kubectl can still reach the API.
A Hetzner private network costs nothing, so there is no reason to skip it.

## 6. The stack's own coupling: a shared event log

> **The stack's own contract.** A property of our services, not a bug.

**Symptom:** put the planes on different nodes with the default storage class
and idryx sees an empty identity graph, because the file it loads from is on
another node's disk.

**Why:** the planes couple through `events/*.ndjson`, not through APIs. See
README, "Fact 1".

**Fixed here:** a `stack-rwx` StorageClass backed by Longhorn with three
replicas, and the manifests ask for it BY NAME so a cluster without RWX fails
at apply time instead of quietly scheduling everything onto one node.

## 7. The console hosts the tools it runs

> **The stack's own contract.** A property of our services, not a bug.

**Symptom:** you split qryx, verdryx, engram and mockryx into their own
Deployments, everything comes up green, and the Crypto, Quality, Memory and
Drills tabs are permanently empty.

**Why:** the console EXECUTES those four (engram over MCP on stdio). A sidecar
cannot be another container's stdin.

**Fixed here:** they are built into the console image. See README, "Fact 2".

## 8. `USER nonroot` is not a non-root user, as far as kubelet is concerned

> **Platform.** Kubernetes, Docker or the distro does this to everyone.

**Symptom:** every pod sits in `CreateContainerConfigError` with
`container has runAsNonRoot and image has non-numeric user (nonroot), cannot
verify user is non-root`.

**Why:** distroless images set `USER nonroot`, and a `useradd`-based image sets
`USER stack`. Both are NAMES. The kubelet resolves the image's user before the
container exists, cannot map a name to a uid without running it, and with
`runAsNonRoot: true` it refuses rather than assume. A hardened pod spec and a
conventional Dockerfile therefore deadlock, which is a surprising place to
land when both halves are individually correct.

**Fixed here:** every image ends with a NUMERIC user (`USER 65532:65532` for
the distroless Go images, `USER 10001:10001` for the Debian-based tokenfuse
and console), and the manifests also state `runAsUser` explicitly so the
intent survives an image rebuild.

## 9. A service that binds loopback on purpose looks like a broken app in a pod

> **The stack's own contract.** A property of our services, not a bug.

**Symptom:** `tokenfuse-cloud` runs, its log says
`tokenfuse cloud control plane listening on 127.0.0.1:8080`, and its readiness
probe fails forever. The Service has no endpoints, so the console reports no
money plane while the container is demonstrably healthy.

**Why:** the code binds loopback by DEFAULT, deliberately, so that a naive
local run never publishes the money-plane API, and it offers
`TOKENFUSE_CLOUD_HOST` for a deployment that fronts it with a firewall or a
tunnel. In a pod the default is wrong in the least obvious way: kubelet probes
the POD's address, not the container's loopback, so the probe cannot ever pass.

**Fixed here:** the manifest opts in through that variable, and opts in as
narrowly as the code allows - the pod's OWN address, from
`fieldRef: status.podIP`, rather than `0.0.0.0`. The wildcard also works and is
what most charts write, but it means "every interface this container ever
gets", which stops being loopback-equivalent the moment something adds
hostNetwork or a second interface.

What replaces loopback as the boundary is not politeness: the default-deny
NetworkPolicy admits port 8080 only from `plane: console` and `plane: money`,
the Service is ClusterIP, and there is no host port and no NodePort. That is a
strictly SMALLER reachable set than loopback on a shared box, where every local
process of every local user can connect.

## 10. The cloud controller cannot see nodes that k3s named

> **Platform.** Kubernetes, Docker or the distro does this to everyone.

**Symptom:** a `type=LoadBalancer` Service gets a real Hetzner load balancer,
a real public IP, and zero targets. `curl` connects and gets an empty reply.
The CCM log says `Ensured load balancer` and nothing else; at `-v=4` it still
says nothing about targets.

**Why:** the hcloud CCM maps a Node to a Hetzner server by parsing
`spec.providerID` as `hcloud://<server-id>`. k3s sets its own
`k3s://<node-name>`, and the CCM SKIPS unknown prefixes - it records a Warning
event on the Node object (`UnknownProviderIDPrefix`) and moves on. Nothing
fails, so nothing draws attention.

`kubectl get events -A --field-selector reason=UnknownProviderIDPrefix` is the
one command that names this outright.

**Fixed here:** `install.sh` installs every node with
`--kubelet-arg=provider-id=hcloud://<server-id>`, reading the id from the
Hetzner metadata service on the node itself so it is never typed by hand. The
kubelet then REGISTERS with the right providerID and the CCM needs no node
controller enabled (so gotcha 4's narrowing still stands).

**Why at install time and not later:** `spec.providerID` is immutable once set,
so retrofitting means deleting the Node object, and that is expensive in three
ways this cluster paid for:

- on a k3s SERVER, deleting the Node object also removes its etcd member;
- Longhorn deletes its own `nodes.longhorn.io` object with the Node, and does
  not recreate it until that node's `longhorn-manager` pod restarts. Until then
  volumes fail to attach with `node.longhorn.io "<name>" not found`;
- a volume attached at that moment can lose its mount outright. On this cluster
  the console's ext4 came back mounted `rw,relatime,shutdown` - every write
  returning `EIO` - and needed the pod deleted so Longhorn could detach and
  reattach cleanly.

Also: after `kubectl delete node`, a k3s agent does not re-register on its own.
Restart `k3s-agent` on that node.

## 11. Default-deny drops the load balancer's health check

> **Platform.** Kubernetes, Docker or the distro does this to everyone.

**Symptom:** the pod is Ready, the Service has an endpoint, and the cloud
console shows the target `unhealthy`. No log line anywhere says why, because
nothing logs a dropped packet.

**Why:** `externalTrafficPolicy: Local` deliberately does not masquerade, so
the packet arriving at the pod carries the BALANCER's private address as its
source. Under a default-deny NetworkPolicy that is an unmatched source, and
Calico drops it - including the health check.

**Fixed here:** `console-ingress-lb` in `manifests/30-network-policy.yaml`
admits the Hetzner private network on 7420 only. Narrow it to the balancer's
/32 if you want it tighter; do not widen it to `0.0.0.0/0`.

## 12. The money plane was a factory reset waiting to happen

> **The stack's own contract.** A property of our services, not a bug.

**Symptom:** everything works, then a rollout happens and the console reads
`$0` across a fleet of 9,288 runs.

**Why:** `tokenfuse-cloud` keeps runs, budgets, incidents and the savings
ledger in memory and snapshots them only when `TOKENFUSE_CLOUD_DATA` names a
path. Unset, it keeps nothing. On one long-lived box that is survivable. On
Kubernetes a restart is not an incident, it is Tuesday.

**Fixed here:** a `cloud-state` claim, `TOKENFUSE_CLOUD_DATA` pointing into it,
`strategy: Recreate` (one RWO volume, so never two pods), and `fsGroup: 10001`
so a non-root container can write a freshly provisioned volume. Verified by
killing the pod: 9,288 runs and $4,254.67 came back.

## 13. The operator's tunnel has to land where the pod is

> **Platform.** Kubernetes, Docker or the distro does this to everyone.

**Symptom:** `ssh -L 7420:<console clusterIP>:7420 root@<any node>` gives a
tunnel that connects and then times out - but only when you pick the wrong
node.

**Why:** the private network's interfaces are /32, so Calico treats every node
as its own subnet and `VXLANCrossSubnet` encapsulates node-to-node traffic.
Host-originated traffic to a pod on ANOTHER node therefore arrives with
Calico's tunnel address (inside the pod CIDR) as its source, which the console's
ingress rule does not admit. From the node hosting the pod, the source is the
node itself and it passes.

**Fixed here:** documented, not widened. Admitting the whole pod CIDR would let
any pod in the cluster reach the console, which is a real loss for one
convenience. `install.sh` prints the tunnel command and says which node to aim
it at; `kubectl -n agent-stack get pod -l app=genaryx-console -o wide` answers
that in one line.

## 14. An enforcement control that forgets is worse than no control

> **The stack's own contract.** A property of our services, not a bug.

**Symptom:** none, which is what makes it the worst item on this list. Freeze
an agent, restart the policy plane's pod for any ordinary reason, and the
agent is running again while the console still shows it frozen.

**Why:** `wardryx serve` without `-db` keeps policies AND approvals in memory.
It says so on startup (`no -db given; using an in-memory approval store (state
is lost on restart)`) and that line scrolls away. What the console writes there
is not decoration: freezing an agent PUTs deny-all policies named
`console-block:<kind>:<key>`, and the console rehydrates what is frozen by
reading them back. Measured on this cluster before the fix: 7 policies and 5
approvals before a pod restart, 0 and 0 after.

**Fixed here:** `manifests/15-policy-store.yaml` runs a Postgres StatefulSet on
its own volume; wardryx gets `WARDRYX_DB` and `WARDRYX_APPROVAL_SECRET` from a
Secret `install.sh` generates on the cluster (never in this repo); a
NetworkPolicy admits exactly one client pod on 5432. wardryx applies its own
schema on connect, so there is no migration step.

Verified by killing the wardryx pod after a freeze: 7 policies including the
`console-block:*` one, 5 approvals, and the PDP still answering `deny` with
that policy named as the reason.

The same startup run also revealed the second half: without
`WARDRYX_APPROVAL_SECRET` a `require_human_above_usd` policy is accepted and
its holds can never be GRANTED. Same Secret, same fix.

## 15. Building the frontend without its mode ships a different product

> **The stack's own contract.** A property of our services, not a bug.

**Symptom:** the console loads, shows its whole chrome, and every panel says
"No environment found. Run `taipan up` ...". No sign-in screen appears, and the
backend's own API answers correctly to `curl` from the same pod.

**Why:** `apps/web` decides whether a backend exists at all from
`VITE_GENARYX_API`, which is set by `.env.web`, which is loaded only by
`vite build --mode web` (what `pnpm build` runs). A bare `vite build` produces
the NO-BACKEND preview bundle: it never calls `genaryx-web`, so the sign-in
gate never renders and every plane draws its own empty state. The cluster then
looks broken while the cluster is fine and the browser is simply not talking
to it.

**Fixed here:** `images/console.Dockerfile` builds with `--mode web`, with a
comment saying why the flag is not a preference.

## 16. With no environment descriptor, the console invents a fleet

> **The stack's own contract.** A property of our services, not a bug.

**Symptom:** the Graph tab draws 35 agents named
`agent://taipanbox.dev/demo/*` on a cluster whose identity plane holds 29
completely different, real ones. The Bus Explorer shows matching traffic. Both
look entirely plausible.

**Why:** two panels resolve from a `taipan up` descriptor
(`$TAIPAN_HOME/environments/<name>.json`) and from NOTHING ELSE - the Bus, and
the delegation Graph built from it. No descriptor means no environment, and the
bus feeder then starts its DEMO generator, writes fixtures into a scratch
directory and serves them. `bus_status` reports `{"kind":"demo"}` honestly, but
the Graph does not, and a governance console showing invented agents as real is
the worst failure mode available to it. On a cluster, it was the DEFAULT.

The Identity plane has no env-var fallback at all (unlike money and policy), so
it simply reported no environment.

**Fixed here:** `manifests/00-base.yaml` carries the descriptor as a ConfigMap
and the console mounts it read-only at `TAIPAN_HOME`, with the keyfile it
references coming from an optional Secret. Bus goes `{"kind":"live"}` on the
real event directory, Identity resolves idryx, and the Graph draws the 30 real
nodes - including a `lifecycle: frozen` marker on the frozen one.

Related, and fixed in `genaryx-a360` rather than here: the money plane's
env-var fallback hardcoded `127.0.0.1:8080` and ignored `TOKENFUSE_CLOUD_URL`,
while the policy plane's honoured `WARDRYX_URL`. On Kubernetes the Cloud is a
Service on another pod, so the loopback default could never be right. The two
planes now resolve the same way (`crates/api/src/money/env.rs`).

## 17. Five nodes, one node's worth of resilience

> **Ours, and fixed.** We wrote this wrong in this repository.

**Symptom:** `kubectl get pods -o wide` after a few rollouts: five pods, five
nodes, all five pods on the same node.

**Why:** every Deployment here is a single replica, so a topology-spread
constraint does nothing (it spreads replicas of one workload, and there is only
ever one). Nothing told the scheduler that DIFFERENT planes should not share a
node, so it packed them onto whichever node scored best.

**Fixed here:** one kustomize patch adds a `preferred` podAntiAffinity on
`plane: Exists` to every Deployment. Preferred, not required, so a two-node
cluster or one node under maintenance can still run the stack. After it: console
on node 1, idryx on 2, gateway on 3, wardryx on 4, cloud on 5, all five sharing
the RWX event volume.

## 18. Secrets sit in etcd as plaintext unless you say otherwise

> **Platform.** Kubernetes, Docker or the distro does this to everyone.

**Symptom:** none from inside the cluster. From a copy of etcd, everything.

**Why:** k3s does not encrypt Secrets at rest by default. Proven by attack on
the first live cluster: the policy store's Postgres password, its full DSN and
`WARDRYX_APPROVAL_SECRET` were read straight out of etcd with `etcdctl get`, as
ordinary strings. An etcd snapshot, a stolen disk image or a backup tarball is
therefore the entire credential set.

**Fixed here:** `install.sh` starts every server with `--secrets-encryption`,
so an aescbc provider is active from the first boot and no Secret is ever
written in the clear. `security-tests.sh` writes a canary Secret and greps it
out of etcd to prove it.

**And this is where the honesty has to be uncomfortable: do NOT retrofit this
onto a running cluster. We did, and it cost us the cluster's secrets.**

The retrofit looks like it works. Write your own
`/var/lib/rancher/k3s/server/cred/encryption-config.json` with an aescbc key,
and the API server hot-reloads it (`--encryption-provider-config-automatic-reload`
is on), new Secrets get written encrypted, a canary in etcd shows `k8s:enc:`,
and everything reads back correctly for hours. What none of that tells you is
that k3s keeps its own copy of that file in the DATASTORE, and the datastore is
authoritative. Measured, in this order:

1. hand-written config installed, hot-reloaded, all 20 Secrets rewritten
   encrypted, verified in etcd. Cluster healthy for two hours.
2. the next k3s restart (for an unrelated flag) refused to start at all:
   `encryption-config.json newer than datastore and could cause a cluster
   outage. Remove the file(s) from disk and restart to be recreated from
   datastore.`
3. making the file not-newer let k3s start - and k3s then OVERWROTE it with the
   datastore's copy, which was the identity-only config from before the
   retrofit. The key was gone; 18 Secrets were now ciphertext nobody could read.
4. making the file immutable so it could not be overwritten produced
   `failed to reconcile with local datastore: ... operation not permitted` and a
   refusal to start. There is no third option: the datastore wins.
5. the supported command, `k3s secrets-encrypt enable`, returned
   `Put "https://127.0.0.1:6443/v1-k3s/encrypt/config": EOF` with nothing in the
   server log, on v1.36.2+k3s1, both before and after the flag was present.

What was actually lost: `kube-system/k3s-serving`, all five
`*.node-password.k3s`, Calico's `tigera-ca-private`/`typha-certs`/`node-certs`,
Longhorn's webhook certs, and our own two. The control plane then would not
become Ready at all, because k3s cannot read its own serving secret.

**Recovery, if you are reading this too late:** delete the undecryptable Secrets
straight out of etcd with `etcdctl` (the API server cannot, and etcd keeps
running while the API server fails), restart the servers, and let each owner
regenerate its own - k3s recreates `k3s-serving` and the node passwords, the
tigera operator recreates Calico's CA and certs, Longhorn recreates its webhook
pair. Recreate your own Secrets from your own copies; if you do not have copies,
you do not have those secrets any more.

The one-line version: **encryption at rest is an install-time decision on k3s.**
Before this cluster, that sentence was a preference. Now it is a scar.

## 19. The kubelet API is on the public internet by default

> **Platform.** Kubernetes, Docker or the distro does this to everyone.

**Symptom:** none. `10250` answers `401` to an anonymous request, so a scan
looks clean.

**Why:** a Hetzner cloud server has a public interface, and the kubelet binds
`0.0.0.0:10250` on it. A scan of the first live cluster found `10250` open to
the whole internet on all five nodes, and `6443` on the three servers. `401`
is not safety: it is one authorization bug, or one leaked node credential,
away from remote code execution on every node.

**Fixed here:** `install.sh` creates a Hetzner cloud firewall FIRST, before
k3s exists, admitting `22` and `6443` only from the operator's own address and
dropping everything else inbound. It is enforced outside the host, so a
compromised node cannot switch it off. Cluster traffic already runs on the
private network (GOTCHAS 5), so nothing internal depends on the public ports.

## 20. A pod label is not a credential, and `devkey` is not a secret

> **Ours, meeting a platform fact.** Our defaults did the damage; self-assigned pod labels are simply how Kubernetes works.

**Symptom:** an agent frozen from the console keeps being enforced, until any
workload in the namespace deletes the block. No console, no passkey, no
operator, and it works.

**Why:** two defaults meeting. `TOKENFUSE_CLOUD_ALLOW_DEVKEY=1` with an empty
key list makes the literal string `devkey` an admin bearer, and wardryx with
no `WARDRYX_KEYS` accepts ANY bearer. The NetworkPolicy that decides who may
reach the planes authorises by the pod label `plane: console` - which a pod
assigns to ITSELF (the stack's own `drills` CronJob does exactly that). So the
whole authorisation story was "a pod that calls itself console, using a
password that is the word devkey". Proven: a pod labelled `plane: console`
read every policy and `DELETE`d a `console-block:*` freeze with
`Authorization: Bearer devkey`, and the PDP went from `deny` to `allow`.

**Fixed here:** `install.sh` generates real bearer keys per cluster into the
`stack-keys` Secret; the manifests reference them and set `WARDRYX_KEYS` so the
policy plane enforces bearer auth; `ALLOW_DEVKEY` is gone. After the fix the
same attack gets `401` on every plane and every verb, while the console's own
Secret-provided key still works. The forged label still grants network reach -
that is the label's job - but reach without a credential is nothing.

`security-tests.sh` runs this exact attack as a standing check.

## 21. The gateway never asks the PDP unless you wire it to

> **The stack's own contract.** A property of our services, not a bug.

**Symptom:** the policy plane answers the console, shows its policies, denies in
`/v1/decide` when asked - and a frozen agent's real traffic sails straight
through it.

**Why:** the enforcement hook on the DATA PATH is off by default and reads its
OWN variables. It needs `TOKENFUSE_WARDRYX_MODE=enforce` and
`TOKENFUSE_WARDRYX_URL` - NOT the `WARDRYX_URL` in `stack-wiring` that every
other component uses. Wire the cluster the obvious way and you get a policy
plane that is consulted by the console and ignored by the traffic, which is the
one place enforcement actually has to happen.

**Fixed here:** the gateway is given the hook explicitly, with a VIEWER key
(the enforcement point must not be able to rewrite the policy it enforces),
`FAILMODE=closed` (an unreachable PDP denies rather than permits; the durable
policy store in 15-policy-store.yaml is what makes that survivable), and a
timeout widened to 250ms against a measured p99 of 18.8ms cross-node. Proven
end to end against the real provider: a frozen agent gets `403` in ~20ms and
the provider is never contacted; an untouched agent's call reaches the model,
returns real usage, and is metered. Time-to-effect of a freeze on live traffic:
one PDP round trip, measured at 5ms, because a freeze policy sets per-request
dimensions and wardryx marks it `cacheable: false`.

## 22. No upstream means the gateway invents the answer

> **The stack's own contract.** A property of our services, not a bug.

**Symptom:** every call succeeds, returns a plausible model reply, and is
metered - and none of it is real.

**Why:** with `TOKENFUSE_UPSTREAM` unset the gateway does not fail and does not
warn. It answers from `StubProvider`: a canned body and a fixed 1000 input /
500 output tokens, metered as spend. Measured: `{"stub": true, "usage":
{"input_tokens": 1000, "output_tokens": 500}}` billed at $0.0035. A console
full of fabricated money and answers that never came from a model, all of it
looking exactly like the real thing.

**Fixed here, and then fixed properly in the code.** The manifest pins
`TOKENFUSE_UPSTREAM` to the FULL provider endpoint
(`https://api.anthropic.com/v1/messages` - a base URL alone answers 404, the
gateway POSTs to exactly this path). But a manifest value only protects the
deployment that has it, so the gateway itself now REFUSES TO START with no
upstream, printing what it would otherwise have invented and how to opt in:

    tokenfuse: refusing to start: TOKENFUSE_UPSTREAM is not set.
    Without it this gateway would answer every request from a built-in stub and
    meter a fixed 1000 input / 500 output tokens as real spend, so both the model
    answers and the money would be invented.

`TOKENFUSE_ALLOW_STUB=1` keeps the offline dev loop, and logs a warning that says
every figure from then on is fictional. Verified on the cluster: removing the
variable puts the new pod in `CrashLoopBackOff` with that message while the old
pod keeps serving, so a forgotten variable can never replace a working gateway
with one that fabricates spend.

## 23. The neighbouring namespace is the platform's job, not the manifests'

> **Platform.** Kubernetes, Docker or the distro does this to everyone.

**Symptom:** `agent-stack` is locked down - default-deny, restricted Pod
Security, non-root everything - and a privileged pod with the host filesystem
mounted starts freely in the `default` namespace right next to it.

**Why:** NetworkPolicy and Pod Security are PER-NAMESPACE. The manifests here
harden their own namespace and cannot harden a neighbour. Tested: a privileged,
hostPID pod with `/` mounted came up in `default` with no objection. Our own
containment held from the outside - it could reach NONE of our five services,
because our policies key on label AND namespace, and it read no host secret
because it ran as our image's uid 10001, not root - but a root image in that
same unprotected namespace would own the node.

**Fixed here:** it cannot be, and pretending otherwise would be the dishonest
move. Documented instead: apply `pod-security.kubernetes.io/enforce: restricted`
and a default-deny NetworkPolicy to every namespace that will run workloads, or
keep this cluster single-tenant. `security-tests.sh` reports the posture of
neighbouring namespaces so the gap is visible rather than assumed closed.

## 24. A shared RWX reader can lag the writer

> **Platform.** Kubernetes, Docker or the distro does this to everyone.

**Symptom:** the gateway writes an event, and a `stat` from the console pod on
another node shows the file unchanged for seconds. Looks like the write was
lost.

**Why:** the RWX event volume is NFS-backed (Longhorn), and NFS caches file
attributes on the client. The writer's node sees the new size immediately; a
reader on a different node can serve a cached `stat` for a few seconds. The
data is there - a `grep`, which forces a read, finds it - but a size check
does not. This is a read-consistency property of the shared volume, not a lost
write, and it is why "the console has not shown the event yet" is usually
latency, not failure.

**Not a fix, a caveat:** the console tails the file, so it converges within the
attribute-cache window. Anything that needs the writer's exact byte offset must
read on the writer's node or force a read, never trust a cross-node `stat`.

## 25. `tr </dev/urandom | head -c N` kills a `pipefail` script, silently

> **Ours, and fixed.** We wrote this wrong in this repository.

**Symptom:** the deploy runs cleanly through every image build, prints its
`credentials` heading, and stops. No error, no stack trace, no partial output.
Nothing is deployed. Re-running does the same thing at the same place.

**Why:** the idiom everyone writes to generate a password is a pipeline whose
last stage exits early. Once `head` has its N bytes it closes the pipe, `tr`
is killed by SIGPIPE and reports 141, `set -o pipefail` promotes that to the
pipeline's status, and `set -e` ends the script right there. Nothing prints
because SIGPIPE is not an error message, it is a signal. Reproduce it in one
line:

```
bash -c 'set -euo pipefail; v="$(tr -dc A-Za-z0-9 </dev/urandom | head -c 32)"; echo unreachable'; echo $?
# 141
```

Note which pipelines are safe: `head -c 18 /dev/urandom | od -An -tx1 | tr -d " "`
has the same commands and never fails, because there `head` reads a file and
exits normally while every later stage consumes all of its input.

**Fixed here:** the generator turns `pipefail` off for exactly that one
pipeline, in a subshell, and then asserts the length it got, so a genuinely
unreadable `/dev/urandom` still fails loudly rather than producing a short
secret:

```
v="$( set +o pipefail; LC_ALL=C tr -dc 'A-Za-z0-9' </dev/urandom | head -c "$n" )"
[ "${#v}" = "$n" ] || die "could not generate a $n-character secret"
```

That fix holds only while SIGPIPE is at its default. Where it is ignored the same
pipeline never ends on a Mac; see 125, which replaced it with a bounded read.

## 26. A `set -e` script that dies mid-run looks like one that finished

> **Ours, and fixed.** We wrote this wrong in this repository.

**Symptom:** the log's last line is a section heading. Whether that means
"still working", "done", or "dead" is not knowable from the output, and the
honest reading, that it is still running, is the wrong one.

**Why:** this is what `set -e` does by design. It ends the script at the
failing command, and the failing command is usually the one that printed
nothing. Gotcha 25 is one instance; any command with a bad exit code is
another. An installer is the worst place for it, because the reader has no
prior sense of how long each step should take.

**Fixed here:** both `install.sh` and `deploy.sh` carry an EXIT trap that names
the line and the exit code every time, and translates 141 rather than leaving
a bare number. Failures already explained by `die()` are not narrated twice.

```
trap 'rc=$?; { [ $rc -eq 0 ] || [ "${EXPLAINED:-0}" = 1 ]; } && exit $rc
      printf "\n!! stopped at line %s (exit %s)\n" "$LINENO" "$rc" >&2
      ...' EXIT
```

## 27. `"${ARRAY[@]}"` inside a larger quoted string is not one argument

> **Ours, and fixed.** We wrote this wrong in this repository.

**Symptom:** every check that runs a command inside a container reports FAIL,
while the stack is demonstrably healthy and the same command works by hand.

**Why:** `check "name" "\"${COMPOSE[@]}\" exec -T svc curl ..."` reads like one
string, and is not. With `COMPOSE=(docker compose)` the array expands to
separate words even inside the quotes, the function receives three arguments
instead of two, and `$2` is the fragment `"docker`. `eval` on that fragment
fails, so the check fails, and the failure is indistinguishable from a real
one:

```
bash -c 'COMPOSE=(docker compose); f() { echo "argc=$# arg2=[$2]"; }
         f "name" "\"${COMPOSE[@]}\" exec -T svc true"'
# argc=3 arg2=["docker]
```

**Fixed here:** build the command string with `[*]`, which joins the elements
into the single word `eval` needs, and assert the argument count inside the
helper so a future slip is loud rather than a phantom FAIL:

```
DC="${COMPOSE[*]}"
check() { [ "$#" -eq 2 ] || die "internal: check() got $# arguments, expected 2"; ... }
```

## 28. A random string is not a key spec, and the plane will not tell you twice

> **Ours, and fixed.** We wrote this wrong in this repository.

**Symptom:** every service is `Up`, every health endpoint answers, and the
console can authenticate to nothing. The money plane logs one ERROR at startup
and then behaves normally, serving 401 to every caller including the gateway.

**Why:** both planes take a bearer-key SPEC of the form `key:org[:role]`, and
parse it by splitting on `,` and then `:`. An entry with no `:org` half is
skipped, so a plain random secret in `TOKENFUSE_CLOUD_KEYS` or `WARDRYX_KEYS`
yields an EMPTY key map. Empty is not "allow everyone", it is "authenticate
no one", which is the right default and also the quietest possible failure:
the plane is healthy, reachable, and useless.

The client side takes the BARE key, not the spec. Reusing one value for both,
which is the obvious thing to do, is wrong in both directions at once.

**Fixed here:** `install.sh` generates three secrets into five values and both
deployments use the same split:

```
cloud_keys      = <secret>:default:admin      # what the plane accepts
cloud_admin     = <secret>                    # what the gateway presents
wardryx_keys    = <admin>:default:admin,<gw>:default:viewer
wardryx_admin   = <admin>                     # the console administers policy
wardryx_gateway = <gw>                        # VIEWER: /v1/decide needs no more
```

The gateway's viewer key is not tidiness. `/v1/decide` accepts any
authenticated principal, and an enforcement point holding an admin key can
rewrite the policy it is enforcing. The single-instance installer asserts all
three states: 200 for the admin key, 401 for an unknown one, 403 when the
gateway's key tries to read policy.

Related: until this was written, `stack-keys` was referenced by five
`secretKeyRef`s and created by nothing at all. A fresh cluster applied the
manifests and sat in `CreateContainerConfigError` with no clue what the values
should look like. Reachability checks cannot catch either failure. Check the
credential, not the port.

## 29. Compose has no `fsGroup`, and a fresh volume belongs to root

> **Platform.** Kubernetes, Docker or the distro does this to everyone.

**Symptom:** on Docker Compose, the policy plane crash-loops with
`permission denied` writing its own event file, the identity plane exits
because the log it was told to load does not exist, and the gateway drops
every trace behind a single WARN while continuing to serve.

**Why:** two platform differences at once. Kubernetes has `fsGroup`, which
chowns a volume to the pod's group on mount; Compose has no equivalent, and a
fresh Docker named volume is `root:root 0755` unless the image happens to
contain that path (in which case it silently inherits the image's ownership
instead, which is its own surprise). The cluster never showed this because its
RWX volume came from a provisioner that hands out a permissive share.

Two UID families share the event log, so a single `chown` cannot serve both:
the Go planes are 65532 (distroless nonroot) and the Rust and Python ones are
10001. And the identity plane's `--load` is not lazy: on a box that has served
no traffic there is no log to load, and it treats that as fatal.

**Fixed here** (in the single-instance sibling, `stack-single`): a one-shot
`init-volumes` service runs as root before anything else, gives the event
directory to GROUP 10001 with the setgid bit so every file created inside
inherits it, chowns the trace and cloud-state volumes to their single writer,
and pre-creates the two `.ndjson` files empty. The Go planes then run as
`65532:10001`: static binaries read no `/etc/passwd`, so a numeric pair the
image was not built with is fine. Each plane appends only to its own file, so
no writer ever needs write access to another's.

## 30. Distroless images have no `curl`, so a check that uses one is a lie

> **Ours, and fixed.** We wrote this wrong in this repository.

**Symptom:** `docker compose exec <svc> curl ...` reports FAIL for three
services on a stack that is provably healthy.

**Why:** these images are distroless on purpose. Two have no shell at all and
none has curl, so the check fails on the tooling rather than the service, and
a tooling failure is indistinguishable from a real one in a pass/fail line.
The negative checks in the same run kept passing, which made the result look
even more credible.

**Fixed here:** probe from a throwaway `busybox` attached to the same network.
That is what a neighbouring container sees, which is what the check was
supposed to be asking about in the first place, and it needs nothing from the
images being tested.

## 31. `wireguard-go` daemonises, so your supervisor supervises nothing

> **Platform.** Kubernetes, Docker or the distro does this to everyone.

**Symptom:** the container restart-loops with exit code **0**. A UAPI socket
appears and vanishes between restarts, and `wg set` fails with
`Unable to access interface: Protocol error` against a daemon that was alive a
moment ago.

**Why:** `wireguard-go <iface>` forks and the parent exits immediately. A
script that starts it in the background captures the PARENT's pid, so `$!`
names a process that is already gone, `wait` returns at once, the script ends,
and the container stops - taking the tunnel with it. `WG_PROCESS_FOREGROUND=1`
is documented but did not hold here; the `-f` flag did.

**Fixed here:** `images/wg.Dockerfile` starts it as `wireguard-go -f`, which
makes the container's lifecycle the tunnel's.

## 32. `wireguard-go` refuses to run on a kernel that has WireGuard

> **Platform.** Kubernetes, Docker or the distro does this to everyone.

**Symptom:** a box drawn in the logs telling you the kernel supports WireGuard
natively and to install the kernel module - on a machine where it is already
there. The tunnel never comes up.

**Why:** the userspace implementation deliberately steps aside when the kernel
can do the job. That is right for a normal tunnel and wrong when you need the
UAPI socket specifically: a kernel interface is driven over netlink inside one
network namespace, so a console in a DIFFERENT container could never manage
peers on it. The whole point of userspace here is that the socket crosses that
boundary as a plain file.

**Fixed here:** the entrypoint sets
`WG_I_PREFER_BUGGY_USERSPACE_TO_POLISHED_KMOD=1`, deliberately and with the
reason written next to it.

## 33. A UAPI socket on a volume outlives the daemon that made it

> **Platform.** Kubernetes, Docker or the distro does this to everyone.

**Symptom:** after one ungraceful stop, every subsequent start fails with
`UAPI listen error: unix socket in use`. A single hard restart becomes a
permanent restart loop, and the logs blame the kernel module (see #32), which
is not the cause.

**Why:** the socket directory must be a volume for another container to reach
it, and a volume survives the container. The next `wireguard-go` finds a file
where its socket goes and refuses.

**Fixed here:** the entrypoint removes a stale socket on start, but ONLY after
checking that nothing answers on it - so a second copy started by mistake
fails loudly instead of silently stealing a live tunnel's socket.

## 34. The socket file appears before the daemon will answer on it

> **Platform.** Kubernetes, Docker or the distro does this to everyone.

**Symptom:** `wg set <iface> private-key ...` reports success, and the
interface then has no public key. Reads as a corrupt key file or a broken
image; it is neither, and it passes every time you add a `sleep`.

**Why:** the file is created first and the daemon becomes ready a moment
later. A wait on `[ -S "$SOCK" ]` therefore returns after about 100ms and
everything after it lands in the gap, where writes are accepted and dropped.

**Fixed here:** the entrypoint waits for `wg show <iface>` to ANSWER, which is
the same round trip the configuration that follows performs. Wait for the
answer, never for the file.

## 35. `chmod` on a UAPI socket breaks the daemon behind it

> **Platform.** Kubernetes, Docker or the distro does this to everyone.

**Symptom:** you widen the socket so another container can use it, and the
interface immediately starts answering `Unable to access interface: Protocol
error` - to everyone, including the daemon's own tooling.

**Why:** `wireguard-go` requires its socket to stay `0700` and treats a
changed mode as a reason to stop serving. Verified directly: the interface
reports its public key before the `chmod` and errors after it. So the obvious
fix - loosen the socket - does not grant access, it removes it.

**Fixed here:** a `socat` relay beside the real socket, group-readable and
forwarding to it. The daemon keeps the posture it insists on, the console gets
exactly the access it needs, and the forwarder is a place a later version can
log or restrict what crosses.

## 36. A tunnel that terminates nowhere looks identical to one that works

> **Ours, and fixed.** We wrote this wrong in this repository.

**Symptom:** a client completes a handshake, traffic counters move, and every
request to the console times out or is refused.

**Why:** the tunnel address lives in the WireGuard container's network
namespace and the console runs in another. Nothing was listening on
`10.9.0.1:7420` at all. From the server side this is invisible: the interface
is up, the peer is configured, the handshake is real.

**Fixed here:** the entrypoint forwards the console port from the tunnel
address to the console service by compose name - bound to the tunnel address
alone, never the host or the wildcard, so it cannot become a second way in.

## 37. Peers live only in the running daemon

> **Ours, and fixed.** We wrote this wrong in this repository.

**Symptom:** after any restart, every device ever issued silently stops
connecting. The configs on those phones still look valid, and the server
simply never completes a handshake with them again.

**Why:** the server key was persisted and the peer list was not, so a restart
produced a working tunnel with no members. Nothing reports it: an absent peer
is indistinguishable from one that has not dialled in yet.

**Fixed here:** the peer list is snapshotted to the volume and restored with
`wg addconf` on start. Snapshotted rather than saved on change, because peers
are changed by the console over the UAPI and this container never sees an
event to hook; a clean stop saves immediately via a trap.

## 38. WebAuthn cannot run over a tunnel to an IP, in any configuration

> **Platform.** Kubernetes, Docker or the distro does this to everyone.

**Symptom:** the passkey button does nothing, or the assertion is refused with
a binding mismatch, on a console reached at `http://10.9.0.1:7420` over the
tunnel.

**Why:** two independent barriers. WebAuthn only runs in a secure context
(HTTPS or `localhost`), and it scopes credentials to a DOMAIN, refusing a bare
IP as the relying party. No environment variable makes an IP work. A passkey
enrolled at one origin is also useless at another, so `ssh -L` on a different
port does not rescue it either.

**Fixed here** (in `stack-single`): a Caddy sidecar terminates TLS on the
tunnel address for a real name, and the console's relying party and origin are
derived from that same name - one value instead of three kept in agreement by
hand. Let's Encrypt via DNS-01, because the box publishes nothing on 80/443 and
HTTP-01 has nothing to answer.

## 39. `/v1/policies` is not the question "is anything enforced"

> **The stack's own contract.** Not a bug; a property worth knowing.

**Symptom:** a console posture check reports "governance fail-open: no
policies, every agent action is allowed" on a box that is demonstrably denying
`shell_exec` by name and holding a $5 call for human approval.

**Why:** `GET /v1/policies` lists the STORE's operator-managed policies only.
A deployment seeded from a `-policy` file has none there while enforcing all of
them, so reading that list to judge enforcement reports an enforcing plane as
wide open. That is the most damaging thing a posture check can do: an operator
who disproves one warning stops reading the rest.

**Fixed here** (wardryx `e9e29a6`): `GET /v1/status` reports what the PDP
actually evaluates against - the file-loaded base, the store's layer, and the
effective total. Zero effective policies, and only that, is a real fail-open.

## 40. An audit line written to the wrong directory is still "written"

> **Ours, and fixed.** We wrote this wrong in this repository.

**Symptom:** every privileged console action reports success, and the events
file the bus tails stays zero bytes forever. No error anywhere.

**Why:** the console's own store directory (fresh per launch, under `/tmp`)
and the directory the products write into are two different places, and one
struct field named `events_dir` carried the former while the code derived both
paths from it. So the database path was right and the events path was wrong:
lines went somewhere nothing tails and nothing keeps, and vanished on restart.
Invisible in demo mode, where the two directories happen to be the same.

Compounding it: the journal outcome is returned to the caller only on the
success path, so when the command itself failed, the fact that its audit line
had gone nowhere was discarded with it.

**Fixed here** (genaryx): the bootstrap carries both directories, the handle
takes both, and every journal failure is logged as well as returned - so a
broken audit trail cannot be silent whether or not the command succeeded.

## 41. `declare -A` needs bash 4, and macOS ships 3.2

> **Ours, and fixed.** We wrote this wrong in this repository.

**Symptom:** on the first line of the preflight, against servers that were
created seconds ago and are already billing:

```
install.sh: line 101: declare: -A: invalid option
declare: usage: declare [-afFirtx] [-p] [name[=value] ...]
!! install.sh stopped at line 102 (exit 2)
```

**Why:** associative arrays arrived in bash 4.0 in 2009. Apple has shipped
bash **3.2.57** as `/bin/bash` ever since, because 4.0 changed licence to
GPLv3, and a stock Mac has no newer bash anywhere in `PATH`. Both install
scripts kept their per-node facts (private address, instance or server id,
availability zone) in `declare -A`, so both died immediately when driven from
the machine most operators actually use.

It stayed hidden because the failure needs two things at once: a macOS
operator AND a real run. `bash -n` parses the file happily, shellcheck says
nothing, and every CI runner is Linux with bash 5.

**Cost:** measured on 2026-07-25 during the first AWS run. Five instances were
up and metering at USD 2.52/hour while the script that was supposed to
configure them had already exited. Nothing was damaged, but the cluster billed
for the whole diagnosis.

**Fixed here:** parallel INDEXED arrays plus a `node_index` lookup, in both
`install.sh` and `cloud/aws/install-aws.sh`. Indexed arrays work in bash 3.2,
so the scripts now need no bash newer than what the operator already has.

The wider lesson for anything in this repo that runs on an operator's own
machine rather than on a node: the nodes are a distribution we choose, and the
laptop is not. Test the operator side on macOS, or do not claim it works
there.

## 42. A GitHub release is not a published image

> **Upstream.** Someone else's project does this to everyone.

**Symptom:** the cloud controller sits in `ImagePullBackOff` on every control
plane node, and the install script times out waiting for a rollout that will
never finish:

```
Failed to pull image "registry.k8s.io/provider-aws/cloud-controller-manager:v1.36.1":
  failed to resolve reference: not found
```

**Why:** the version was chosen by reading `gh api
repos/kubernetes/cloud-provider-aws/releases`, which lists `v1.36.1` as the
newest, and matching it to the cluster's Kubernetes 1.36. That is a reasonable
way to pick a version and it is wrong: a GitHub release is a git tag plus
release notes, and says nothing about whether an image was built and pushed
under the same name. Asking the registry instead:

```
v1.36.2  404
v1.36.1  404      <- newest GitHub release
v1.36.0  404
v1.35.3  404
v1.35.2  200      <- newest image that exists
v1.35.1  404
```

Note that the published set is not even contiguous: `v1.35.1` and `v1.35.3`
are missing while `v1.35.2` is there, so "walk back one patch" is not a
reliable recovery either.

**Cost:** measured on 2026-07-25 during the first AWS run, on a five-node
cluster already metering at USD 2.52/hour. The error surfaced as
ImagePullBackOff, which reads like a network or credentials problem and sends
you to check the node's egress, the registry mirror and the image pull secrets
before you think to ask whether the tag was ever pushed.

**Fixed here:** pinned to `v1.35.2`, with the one-line check that establishes
it written into the comment above the pin, so the next person verifies rather
than infers:

```
curl -sLo /dev/null -w '%{http_code}\n' \
  https://registry.k8s.io/v2/provider-aws/cloud-controller-manager/manifests/<tag>
```

The `-L` matters: `registry.k8s.io` answers **307** and redirects to a regional
mirror, so a check without it reports 307 for tags that exist and for tags that
do not.

Running one minor behind the API server is fine for the only controller this
deployment enables. The service controller talks to the Kubernetes API through
long-stable types and to the AWS ELB API, neither of which changed in 1.36.

## 43. `rollout status` passes on a controller that never ran

> **Ours, and fixed.** We wrote this wrong in this repository.

**Symptom:** the install completes cleanly, every step green, and the cloud
controller has been in `CrashLoopBackOff` since the moment it was applied.
Nothing downstream complains until a `type=LoadBalancer` Service sits
`<pending>` with no reason given.

**Two separate mistakes, and the second is the dangerous one.**

**The crash.** The upstream example binds `cluster-admin` to the cloud
controller. We narrowed that to a ClusterRole covering Services, Nodes and
Events, on the same principle that a gateway must not be able to rewrite the
policy it enforces (item 20). One rule too few: any controller-manager that
serves an authenticated endpoint reads the request-header CA out of the
`extension-apiserver-authentication` ConfigMap in `kube-system` at startup, and
exits non-zero when it cannot:

```
unable to load configmap based request-header-client-ca-file:
configmaps "extension-apiserver-authentication" is forbidden
```

Kubernetes already ships the Role for exactly this, so the fix is a RoleBinding
to an existing Role, not a widening of the grant. Narrow RBAC stays narrow.

Worth noting how the error presents: the controller prints its **entire usage
text** before dying, so the terminal fills with flag documentation and the one
line that matters is the last one, far below. It reads like a bad flag. It is
not.

**The check that missed it.** This DaemonSet has no readiness probe, so a pod
is AVAILABLE as soon as its container starts. `kubectl rollout status` asks
whether pods are available, so a container that starts and exits two seconds
later satisfies it on the way past. The install script asked the wrong
question, got a true answer, and continued for another twenty minutes.

This is the same class as item 30 (a check that fails on its own tooling) and
item 22 (a component answering from a stub): **a green check that was never
capable of being red.** The cost is worse than a failure, because a failure
stops you.

**Fixed here:** after `rollout status`, sample the pods twice twenty seconds
apart and require that the expected number are `Running` AND that the restart
counts have stopped moving. A crash loop fails both halves. On failure the
script prints the last 15 log lines and says outright that the real error is
the last one.

The general rule this earns: **when a check can only ever pass, it is not a
check.** Before trusting one, ask what state would make it red, and if you
cannot name that state, the check is decoration.

## 44. EC2 drops your pod network, and blames nobody

> **Platform.** AWS does this to everyone who runs an unencapsulated overlay.

**Symptom:** every `PersistentVolumeClaim` sits `Pending`, so every pod sits
`Pending`, so the whole workload never starts. Longhorn is the visible victim:
four of its five `longhorn-manager` pods die on a loop with

```
Failed to check endpoint https://longhorn-conversion-webhook...:9501/v1/healthz:
  context deadline exceeded
level=fatal msg="Error starting manager: conversion webhook service is not
  accessible after 1m0s sec"
```

which reads like a Longhorn problem, a webhook problem, or a timeout that
wants raising. It is none of those. Cross-node pod-to-pod traffic does not
work at all, and Longhorn is simply the first component to need it.

**Why:** an EC2 network interface silently discards any packet whose SOURCE
address is not one of the addresses assigned to that interface. It is a
reasonable anti-spoofing default (`SourceDestCheck`, on by default) and it is
exactly what a pod network does: pod packets carry `10.42.x.x`, the interface
holds `10.10.0.x`, and they are dropped on the way out. No log, no counter
anyone thinks to look at, no ICMP back.

Three facts have to line up, and the third is the one we chose ourselves:

| | |
|---|---|
| Calico | `encapsulation: VXLANCrossSubnet`, so it wraps packets ONLY between different subnets |
| Nodes | all five in ONE subnet, deliberately, to avoid AWS cross-AZ charges at USD 0.01/GB each way |
| EC2 | `SourceDestCheck = true` on every interface |

Because the nodes share a subnet, Calico correctly decides encapsulation is
unnecessary and sends raw pod addresses. On Hetzner that is right and fast: a
Hetzner private network has no such check, which is why the identical Calico
configuration worked there and why nothing in the Hetzner run hinted at this.
**The cost optimisation is what triggered the outage.**

**Fixed here:** `source_dest_check = false` on the instances in `main.tf`.

The alternative, switching Calico to unconditional `VXLAN`, also works and
needs no cloud API call, but it makes the two clouds run different CNI
settings. Turning the check off keeps the Kubernetes configuration
byte-identical across Hetzner and AWS and confines the difference to Terraform,
which is where a cloud difference belongs.

**How to recognise it quickly next time.** Any "service unreachable inside the
cluster" on AWS, on a CNI that is not the VPC CNI, is this until proven
otherwise. Three commands:

```bash
kubectl get ippool default-ipv4-ippool -o jsonpath='{.spec.vxlanMode}'   # CrossSubnet?
kubectl get nodes -o wide                                                # one subnet?
aws ec2 describe-instances --query 'Reservations[].Instances[].[PrivateIpAddress,SourceDestCheck]'
```

`CrossSubnet` + one subnet + `True` is the signature. Note that a managed
cluster hides this: EKS with the VPC CNI gives pods real VPC addresses, so
there is no foreign source address and the check never fires. It returns the
moment you run your own CNI, which is the shape this repo deliberately tests.

## 45. A healthy load balancer carrying no traffic at all

> **Platform.** AWS does this to everyone using an NLB with instance targets.

**Symptom:** `kubectl get svc` shows an address. AWS shows the balancer
`active`. Target health shows exactly what it should for
`externalTrafficPolicy: Local`: one healthy target on the node running the pod,
the rest unhealthy. Every request from outside times out. Nothing appears in
any log, on either side.

**Why:** an AWS Network Load Balancer with **instance** targets preserves the
CLIENT address by default, and the health check does not go where the traffic
goes.

| | Health check | Real traffic |
|---|---|---|
| Destination port | `healthCheckNodePort` (its own port) | the Service `nodePort` |
| Answered by | kube-proxy, on the host | the pod, through Calico |
| Source address | the balancer's own interfaces, inside the subnet | **the browser's public address** |

So the check exercises a path that touches neither the pod nor any rule keyed
on source address, and passes. The traffic is then dropped **twice**, by two
independent default-deny layers that both key on exactly what the check never
tested:

- the security group admits the NodePort range from the subnet, and the packet
  now carries a public source
- `console-ingress-lb` admits `ipBlock: 10.10.0.0/16`, which is right on
  Hetzner because the hcloud balancer is told `use-private-ip`, and wrong here
  for the same reason

This is item 11 re-derived for AWS, exactly as `PORTABILITY.md` predicted the
rule would have to be. What it did not predict is that the check would go on
passing while both layers dropped everything.

**The obvious fix is not one.** Setting
`service.beta.kubernetes.io/aws-load-balancer-preserve-client-ip: "false"`
looks like the answer and does nothing: that annotation belongs to the separate
AWS Load Balancer Controller, and the **in-tree** service controller used here
ignores it. Verified on 2026-07-25 by deleting the Service and recreating it
with the annotation present from the start; the target group came up with
`preserve_client_ip.enabled = true` regardless.

**Fixed here:** `cloud/aws/loadbalancer.sh` sets the target-group attribute
directly after the controller creates it, then proves the result with a request
rather than with a status field.

The alternative is to open both layers to `0.0.0.0/0`, which also works and
costs the cluster its default-deny posture on the one port facing the internet.
Turning off client-IP preservation instead makes traffic arrive from inside the
subnet, exactly as it does on Hetzner, so the security group and the
NetworkPolicy stay as written and both clouds keep the same posture. The price
is that the console sees the balancer rather than the client, which is also
true on Hetzner, so the comparison stays honest.

**Timing, for the record:** `kubectl apply` to a request returning 200 took
**3 min 34 s** on AWS. The equivalent on Hetzner was about 20 s to create and
attach the balancer plus 15-45 s for the first health check to flip.

**The rule worth carrying:** a load balancer reporting healthy targets has told
you that its health check works. It has told you nothing about whether traffic
arrives. Prove the second thing with a request.

## 46. The stack's own posture forbids the operator's way in

> **Ours, and unresolved by design.** A real constraint, not a mistake.

**Symptom:** the tunnel overlay applies cleanly, `kubectl kustomize` renders,
a server-side `--dry-run` passes without a single complaint, and then no pod
appears at all. The Deployment exists, the ReplicaSet exists, replicas: zero.

```
ReplicaFailure=True FailedCreate: violates PodSecurity "restricted:latest":
  wg must not include "NET_ADMIN"      volume "tun" uses hostPath
  containers "wg","caddy" must not set runAsUser=0
```

**Why:** `manifests/00-base.yaml` puts
`pod-security.kubernetes.io/enforce: restricted` on the namespace on purpose,
so the API server enforces the posture rather than each pod promising it. The
tunnel cannot meet it, and the reason is irreducible:

- `wireguard-go` must create a TUN interface, which needs `CAP_NET_ADMIN` and a
  `/dev/net/tun` hostPath
- the console manages peers over a **unix socket**, and a unix socket cannot
  cross a pod boundary, so wg must share the console's pod

So the console's POD is privileged. Not the console CONTAINER, which still
drops every capability and runs as 10001.

**`baseline` does not help, and this cost a second cycle.** Baseline permits
exactly one added capability, `NET_BIND_SERVICE`, and forbids hostPath
outright. Kubernetes has three levels and nothing between baseline and
privileged, so `privileged` is the only label that admits this pod.

**What that actually costs:** in `agent-stack` the API server enforces; in the
console's namespace the pod only promises. A future edit that adds a capability
there will be accepted where in `agent-stack` it would be refused.

**Done here:** the console moved to its own namespace so the planes keep their
enforced `restricted`, `warn: baseline` keeps every apply printing what a
stricter cluster would refuse, and `security-tests.sh` scans BOTH namespaces
and asserts the console namespace holds exactly the expected violations and no
others. The warning cannot fail; the test can.

**The real fix is a product change:** give the console a network transport to
the UAPI so wg can live alone and the console goes back inside `restricted`.
Agreed as the next piece of work rather than left as a note.

**The check that missed it, again.** `kubectl kustomize` renders a Deployment
and `kubectl apply --dry-run=server` accepts it, because PodSecurity applies to
a POD and the pod is created later, by the ReplicaSet. A dry run on a workload
tells you the shape is valid. It cannot tell you the cluster will run it.

## 47. A heredoc without BuildKit builds an empty entrypoint, quietly

> **Platform.** Docker does this to everyone still on the classic builder.

**Symptom:** the image builds, `docker images` shows a sane size, and every
container dies immediately with:

```
exec /usr/local/bin/wg-entrypoint.sh: exec format error
```

which reads like an architecture mismatch and sends you to check the platform.

**Why:** the entrypoint is written with `RUN cat > file <<'ENTRY' ... ENTRY`.
Heredocs in `RUN` are a **BuildKit frontend** feature. The legacy builder
accepts the Dockerfile, reports success, and writes a **zero-byte** file, so
the kernel cannot find an interpreter and reports the exec failure above.

```
docker run --rm --entrypoint /bin/sh stack/wg:dev -c 'wc -c < /usr/local/bin/wg-entrypoint.sh'
0
```

It stayed hidden because nothing ever built these two images: no manifest
referenced them and neither `build.sh` nor `deploy-aws.sh` listed them. They
were written for a deployment that did not exist yet.

**Fixed here:** `# syntax=docker/dockerfile:1.7` as the first line of both
Dockerfiles, plus `RUN test -s <entrypoint>` immediately before `ENTRYPOINT`,
so an empty script fails the BUILD instead of the container. Build with
`DOCKER_BUILDKIT=1` and `docker-buildx` installed; Ubuntu ships it as a
separate package and `docker.io` does not pull it in.

## 48. The ACME DNS-01 solver does not use your cluster DNS

> **Platform.** Any DNS-01 issuer inside a namespace with a default-deny policy.

**Symptom:** a certificate never arrives. The ACME account registers fine, the
challenge starts, and then:

```
could not determine zone for domain "_acme-challenge.box.it-rat.com":
could not find the start of authority: dial tcp 8.8.8.8:53: i/o timeout
```

The message names the ZONE, so the first hour goes into the API token and its
permissions, which are fine.

**Why:** before writing a TXT record the solver has to know which zone owns the
name, and it finds out by querying the start of authority **against a public
resolver of its own choosing**, not through the cluster's DNS. An egress policy
that allows port 53 only to `k8s-app: kube-dns` therefore blocks it, while
ordinary name resolution in the same pod keeps working perfectly.

**Fixed here:** the ACME egress rule allows UDP and TCP 53 to the public
internet alongside 443, with the private ranges still excepted so nothing
inside the cluster is widened.

**The tell:** the ACME account registered, which proves outbound 443 works. If
443 works and the challenge still fails, the missing hole is 53.

## 49. A NetworkPolicy selects a POD, so a sidecar's egress is the app's egress

> **Ours, and unfixed in this shape.** Recorded so it cannot reach a demo.

**Symptom:** after moving the console into a pod that also holds Caddy,
`security-tests.sh` reports:

```
FAIL console -> the model provider (must go through the gateway): expected blocked, got open
FAIL console -> the open internet: expected blocked, got open
```

**Why:** Caddy needs egress on 443 to answer an ACME challenge, so the pod got
a rule allowing it. NetworkPolicy has no notion of a container: `podSelector`
picks the POD, and every container in it shares the result. The console
inherited Caddy's way out.

**Why it matters more than a failed check.** The deployment's central claim is
that the gateway is the only metered path out, which is what makes "no prompt
leaves without being metered" a property of the deployment rather than a
sentence in a README (item 3 of this suite). A console with its own Copilot
that can reach `api.anthropic.com` directly punctures exactly that. It did not
happen in `agent-stack`; it happened because the tunnel forced the console into
a pod with a component that legitimately needs the internet.

**Why it cannot be narrowed away.** Caddy needs `api.cloudflare.com` and
`acme-v02.api.letsencrypt.org`, both behind CDNs with moving addresses.
NetworkPolicy matches addresses, not names; FQDN egress rules are a Calico
Enterprise feature, not an open-source one. "Allow only those two" is not
expressible here.

**Three ways out, none of them a patch:**

1. take certificate issuance out of the pod entirely, so Caddy reads a Secret
   somebody else filled and needs no internet at all
2. give Caddy its own pod, which the tunnel can reach by Service instead of
   `127.0.0.1`, and which would also let it drop root by listening high
3. the network transport to the UAPI (item 46), which separates wg and Caddy
   from the console by construction and closes this as a side effect

The third is the agreed direction, so this is recorded rather than patched:
fixing it inside the current shape is work that the right shape discards.

**Until then, treat these two failures as expected and named.** A suite with a
known failure that is written down is honest; the same failure quietly removed
from the suite is not.

## 50. The console reads whether it has an operator once, at startup

> **Ours.** Harmless on one box, a dead end on Kubernetes.

**Symptom:** `genaryx-web set-password --username ops` prints
`operator 'ops' set in /var/lib/stack/.taipan/genaryx-web/operator.json` and
exits zero. The file is on disk with the right size and timestamp. The browser
still shows **"This box has no operator yet"**, and `/api/auth/session` still
answers `{"configured": false}`.

**Why:** the console resolves whether an operator exists when it starts, and
does not look again. On one machine that is invisible, because the operator is
set before the process runs. On Kubernetes the console starts automatically
with its Deployment, so the account is necessarily created AFTER it is already
running, and the console never notices.

Everything about the failure argues for a different cause: a command that
reports success, a file that exists, and a UI that tells you to run the command
you just ran.

**Fixed here:** `deploy.sh` and `cloud/aws/deploy-aws.sh` restart the console
after setting the password and wait for the rollout. One line each, and without
it every fresh cluster hands its operator a login they cannot use.

**Fixed at the source too, from console v1.1.36** (genaryx#106, `41972c6`, the
console's invariant 23): while the console holds no operator, a sign-in and
`/api/auth/session` read `operator.json` again, so an account set after start
works at the next sign-in. An operator the console already holds is still
never read again, so a password changed on a running console still needs a
restart. That is why the restart in the deploy scripts stays: they set the
password again on a re-run when the operator types one, and only the restart
makes that new password take effect. `evidence/closure-e2e/run.sh` no longer
restarts and checks that the running console picks the account up
(`RESTART_AFTER_SET_PASSWORD=1` restores the old step for an older image).

## 51. Dropping ALL drops CAP_CHOWN, and root does not get it back

> **Platform.** Linux capability semantics: `drop: ["ALL"]` removes
> CAP_CHOWN and uid 0 does not get it back.

`securityContext: { runAsUser: 0, capabilities: { drop: ["ALL"], add: ["NET_ADMIN"] } }`
reads like "root, with one extra power". It is the opposite: root with exactly
one power and none of the fifteen it normally has. `chown`, `chgrp`, and
anything that calls them, fail with `Operation not permitted` **as uid 0**,
which is a sentence that sends you looking for a filesystem problem.

Found through `socat`. The tunnel image relays the daemon's UAPI socket to a
second socket the console can open, and that relay is created with
`group=10001`, which is a `chown` underneath. On Docker Compose, where the
container is root with the default capability set, it works. On Kubernetes with
`drop: ALL` the relay never comes up:

```
socat[32] E chown("/var/run/wireguard/console.sock", -1, 10001): Operation not permitted
!! the console relay socket never appeared at /var/run/wireguard/console.sock
```

The second line is the entrypoint's own, and it killed the container, so the
tunnel died over a component that deployment did not need at all: the console
was in another pod, reaching the daemon over the network door, and a unix
socket cannot cross a pod boundary in the first place.

**Fixed here:** the two transports are written as alternatives. `WG_PROXY_LISTEN`
set means the console is elsewhere, so the unix relay is not started, not
required, and not waited for. If a future deployment genuinely needs both, the
capability to add is `CAP_CHOWN`, named explicitly.

**The general form:** `drop: ["ALL"]` is not a hardening decoration on top of
root. It is the whole capability set, and every `add:` is the complete list of
what the container may do. Anything the image did as root before, that is not
on that list, now fails.

## 52. A readiness probe is a client, and a silent one

> **Ours, meeting a platform fact.** A `tcpSocket` probe opening and closing
> a port is normal Kubernetes behaviour; logging every empty connection as a
> refusal was ours.

Adding a `tcpSocket` readiness probe to the tunnel fixed a real problem: without
it `rollout status` reported success on a container that was already dying
(item 43, in a new place). It created a quieter one.

The probe opens the port, sends nothing, and closes. Every three seconds.
Forever. The proxy behind that port logged every connection that carried no
valid request as a refusal, so the log filled with:

```
>> uapi-proxy: refused: empty request
>> uapi-proxy: refused: empty request
```

ten a minute, in front of every real refusal. A log where the interesting line
is one in three hundred is a log nobody reads, so an actual attempt to send
`replace_peers=true` would have scrolled past unseen. The check meant to make a
failure visible made a different failure invisible.

**Fixed here:** nothing attempted is nothing logged. A connection that closes
without sending a byte, and a connection that sends only the blank line that
terminates a request, both return the same sentinel and produce no output and
no reply. Everything else still logs loudly. The trade is stated in the source:
a bare connect from an unauthorised source goes unlogged, and what keeps such a
source away is the NetworkPolicy in front of the port, not a line in a file.

Both halves are asserted in `images/uapi-proxy/main_test.go`, including the
opposite direction, because a test that only proves silence would also pass on
a proxy that logged nothing at all.

## 53. A test that follows the namespace stops following the thing

> **Ours, and fixed.** Test 5b audited a namespace rather than the thing, so
> it passed by not looking.

Item 46 added test 5b to `security-tests.sh` because tests 4 and 5 scan one
namespace, and when the console moved out of it both kept passing purely by not
looking. 5b was written to audit "the console's namespace".

Then the console moved BACK, and the capabilities did not come with it. On the
next run 5b reported:

```
ok  the console runs inside agent-stack under enforced restricted:
    no exception to audit
```

which is true and useless. The NET_ADMIN, the `/dev/net/tun` hostPath and the
two root containers all still existed, one namespace over, unaudited, and the
suite said so in green. The exact failure 5b was written to prevent, recurring
inside the fix for it.

**Fixed here:** the test finds the namespace that holds `NET_ADMIN` by looking
for it, and audits that, whichever namespace it turns out to be. "No namespace
holds NET_ADMIN" is a separate, honest pass. The console's own posture is
asserted separately again.

**The general form:** name what a check is about by the PROPERTY, not by where
the property happened to live when the check was written. A location is a fact
about today's layout; a capability is the thing worth auditing, and it can move
without anybody editing the test that claims to cover it.

## 54. Let's Encrypt backdates notBefore, so counting by it counts wrong

> **Upstream.** Let's Encrypt backdates `notBefore`, so counting rate-limit
> usage by it counts wrong.

The duplicate-certificate rate limit is five per identical name set per seven
days, and hitting it makes the console unreachable in a way that reads like a
Caddy bug. So it is worth counting before deliberately discarding a `caddy-data`
volume, and the public CT log is the way to count without touching the CA.

The trap is which timestamp to count. A certificate obtained at 12:42 reads:

```
not_before:      2026-07-26T11:44:21     <- backdated ~1 hour
entry_timestamp: 2026-07-26T12:42:52     <- when it was actually logged
```

Let's Encrypt sets `notBefore` about an hour in the past to tolerate clock skew
on the machines that will validate it. Read `not_before` as issuance time and a
certificate issued minutes ago looks an hour old, so a fresh volume looks like
it reused an existing certificate rather than burning one of five.

That is the wrong direction to be wrong in: it says there is headroom that has
already been spent.

**Count `entry_timestamp`**, and confirm identity by serial rather than by time
at all:

```bash
SER=$(openssl x509 -in cert.crt -noout -serial | cut -d= -f2 | tr 'A-Z' 'a-z' | sed 's/^0*//')
curl -s "https://crt.sh/?serial=$SER&output=json"
```

`crt.sh/?q=<name>&output=json` also returns HTML rather than JSON under load, so
a script that pipes it straight into a parser fails with a decode error that
says nothing about rate limits. Retry, and check the body starts with `[`.

## 55. The process printing to your terminal is not the one that can see it

> **Platform.** `kubectl exec` without `-t` gives a pipe, so an is-a-
> terminal check answers no exactly when a human is watching.

`kubectl exec` without `-t` gives the container a pipe. So a program that
decides how to format its output by asking "am I on a terminal" gets the answer
`no` in exactly the case where a human is watching, and `yes` never.

Found while wiring `up.sh` to print the first device's QR. The QR renderer chose
ANSI colour with `std::io::stderr().is_terminal()`, which is the right check in
a program run directly on the box, and is always false when `up.sh` runs it. A
QR is dark modules on a LIGHT field; without colour the light field is the
terminal's background, so on a dark theme the code comes out inverted and a
scanner that does not try both polarities reads nothing.

The failure is quiet in the worst way: the QR appears, correctly shaped and
plausible, and simply does not scan. Nothing logs anything.

**Fixed here:** the decision moved to the caller that can make it. The CLI takes
`--color` and `--no-color`, keeps the automatic check only as the default for
someone running it directly, and `up.sh` passes `[ -t 2 ] && --color`. Whoever
owns the terminal owns the question.

**Guarded:** `the_terminal_qr_carries_the_same_modules_the_encoder_produced`
reads the drawing back, rebuilding the module matrix from the characters (each
carries two stacked modules) and comparing it with the encoder's own output.
Verified to go red by inverting the renderer on purpose: `module (7,0) differs`.
A test that only checked the output was non-empty would have passed on every
version of this bug.

**The general form:** any `isatty` in a program that something else invokes is
a guess about a terminal it cannot see. Environment-based colour detection has
the same hole. Let the outermost caller decide and pass it down.

## 56. k3s-uninstall.sh hangs forever on a Longhorn RWX volume

> **Platform.** The k3s uninstall script kills the Longhorn share-manager
> pod before unmounting the NFS share it serves.

Uninstalling k3s from a cluster that ran Longhorn with an RWX class stops dead,
with no error and no timeout. The last thing on screen is an ordinary-looking
line:

```
sh -c 'umount -f "$0" && rm -rf "$0"' /var/lib/kubelet/plugins/.../globalmount
```

and nothing follows it. Ten minutes later, nothing still. `ps` tells the story:

```
618245 D  rpc_wait_bit_killable  umount.nfs4
```

**Why:** Longhorn serves an RWX volume over NFS from a share-manager POD. The
uninstall script kills the pods first and unmounts afterwards, so by the time
it reaches that mount the NFS server it belongs to no longer exists. `umount -f`
on a dead NFS server does not fail: it blocks in the RPC layer, in
uninterruptible sleep, indefinitely. `-f` reads like "force" and here means the
opposite of giving up.

Nothing on screen mentions NFS, Longhorn, or a volume. The path scrolls past
looking like the fifty before it.

**The way out**, in order:

```bash
pkill -9 -x umount.nfs4          # -x, an exact name: see below
pkill -9 -f 'k3s-unin''stall'    # the script itself
mount | grep -E 'kubelet|longhorn' | awk '{print $3}' | sort -r |
  while read -r m; do umount -l "$m"; done
/usr/local/bin/k3s-uninstall.sh  # now completes
```

`umount -l` is the lazy unmount: it detaches the tree immediately and never
speaks to the server, which is exactly right when the server is gone.

**And the trap inside the fix.** `pkill -f k3s-uninstall` matches ANY process
whose command line contains that string, including the shell running the script
that contains the pkill. Written the obvious way it kills its own session
mid-cleanup, which is how this was found the second time. Split the literal, or
match the interpreter's argument precisely.

## 57. Apply-then-patch deadlocks a hostNetwork Deployment

> **Ours, and fixed.** Our install order applied the manifest and patched
> afterwards, which deadlocks a hostNetwork Deployment.

`install.sh` applied the upstream hcloud CCM manifest and then patched its
arguments, because the default `--secure-port=10258` collides with k3s's own
listener (item 4). The patch is correct. The ORDER made it unreachable.

What happens: the apply creates a pod with the default port. It crash-loops,
and the error is the fourth line of a wall of usage text:

```
failed to listen on 0.0.0.0:10258: bind: address already in use
```

The patch then creates a second ReplicaSet with `--secure-port=10268`. That pod
never starts:

```
0/1 nodes are available: 1 node(s) didn't have free ports for the requested pod ports
```

because the first pod is `hostNetwork: true` and holds the node's port budget
while it crash-loops. Under RollingUpdate the two wait for each other forever:
the old pod is not removed until the new one is Ready, and the new one cannot be
scheduled until the old is gone. What the operator sees is:

```
Waiting for deployment "hcloud-cloud-controller-manager" rollout to finish:
  1 old replicas are pending termination...
error: timed out waiting for the condition
```

Nothing in that message is about a port, and the pod that is actually wrong is
the one being waited ON, not the one being waited FOR.

**Fixed here:** the patch also sets `strategy: type: Recreate` (with
`rollingUpdate: null`, or the API server rejects the mixture). The old pod stops
before the new one starts. That is the right strategy regardless: two
single-replica hostNetwork controllers can never run side by side on one node,
so RollingUpdate was describing something that cannot happen.

**The general form:** RollingUpdate assumes old and new can coexist. Anything
claiming a node-wide resource, a host port, a host path lock, a fixed device,
breaks that assumption, and the failure is a deadlock rather than an error.

## 58. A Hetzner token is project-wide, so "all servers" is not "your cluster"

> **Ours, and fixed.** The installer is told which machines it owns and
> asked the project-wide API instead.

The firewall step read the server list from the API:

```python
servers = [s["id"] for s in api("servers?per_page=50")["servers"]]
api(f"firewalls/{fw['id']}/actions/apply_to_resources", ...)
```

and applied the firewall to every one of them. The installer is TOLD which
machines it owns, on the command line, and asked the API instead.

A Hetzner API token is scoped to a project, not to a server. So a project
holding anything besides this cluster gets that machine's inbound traffic
restricted to one operator's address by a script it was never named in. Found
with five servers in the project and one in the cluster: both firewalls this
repo creates were attached to all five.

Nothing warns you. The firewall applies cleanly, and the other machines stay
reachable from the operator's own address, so it looks fine from the desk of
the person who caused it.

**Also not idempotent.** `apply_to_resources` answers **HTTP 422 Unprocessable
Entity** for a resource the firewall already covers, so the second run of an
installer whose own error message says "Re-running is safe: every step here is
idempotent" died on its own previous success, with a Python traceback and no
sentence about what was unprocessable.

**Fixed here:** the nodes named in `--servers`/`--agents` are matched against
the project by public address, and anything not found is a hard stop rather
than a silent skip (a firewall applied to the wrong project is worse than
none). Servers the firewall already covers are subtracted before the call, so
a re-run reports "already covers all N node(s)" and makes no request at all.

**The general form:** when a script has been given the list, do not ask an API
for a bigger one. The token's scope and the task's scope are different
questions, and cloud APIs answer the first.

## 59. A fresh random k3s token makes the installer unrepeatable

> **Ours, and fixed.** A freshly generated k3s token is correct exactly
> once, which makes the installer unrepeatable.

`install.sh` generated the cluster token like this:

```bash
K3S_TOKEN_VALUE="${K3S_TOKEN_VALUE:-$(head -c 18 /dev/urandom | od -An -tx1 | tr -d ' \n')}"
```

which is correct exactly once. k3s encrypts its bootstrap data with the token
the cluster was created with, so the second run hands it a different one and
k3s refuses to start:

```
level=fatal msg="Error: preparing server: failed to bootstrap cluster data:
  failed to reconcile with local datastore:
  bootstrap data already found and encrypted with different token"
```

The operator sees only `Job for k3s.service failed because the control process
exited with error code`, and the journal buries the one line that matters under
a hundred repetitions of `Unit process NNNN (containerd-shim) remains running
after unit stopped`.

The script meanwhile prints, in its own preflight, `(k3s already present on X:
this script is idempotent, it will re-run the installer)`, and its error trap
promises `Re-running is safe: every step here is idempotent`. Both were false
for the one step that mattered.

**Fixed here:** the token is read from `/var/lib/rancher/k3s/server/token` when
that exists, and only generated when it does not.

**Read it from the DATASTORE, not from the environment file.** The k3s installer
rewrites `/etc/systemd/system/k3s.service.env` with whatever it was just given,
so after a failed run that file holds the WRONG token and the right one survives
only in the datastore's own copy. Measured on the box: 38 characters in the env
file, 112 in the datastore, and only the second one worked.

**The general form:** anything generated with `/dev/urandom` at the top of an
installer is a first-run value. If the thing it identifies persists, the second
run has to find it rather than mint it, and "idempotent" in a comment is not a
property, it is a claim that has to be true of every line under it.

## 60. multipathd arrives with open-iscsi and takes every Longhorn volume

> **Platform.** `open-iscsi` pulls in `multipath-tools` on Ubuntu, and
> multipathd claims every Longhorn volume.

Longhorn needs `open-iscsi` on the host, so `install.sh` installs it. On Ubuntu
that pulls in `multipath-tools`, which nobody asked for and which starts
`multipathd` by default.

Longhorn presents each volume over iSCSI as `IET / VIRTUAL-DISK`. multipathd
sees a SCSI device, claims it as a multipath map, and from then on the device
has a holder. Formatting fails:

```
format of disk "/dev/longhorn/pvc-..." failed: type:("ext4") ... output:(
mke2fs 1.47.0 (5-Feb-2023)
/dev/longhorn/pvc-... is apparently in use by the system;
will not make a filesystem here!)
```

Every PVC stays Pending, every pod waits on its volume, and the deployment
reports `0 of 1 updated replicas are available` forever. The pod event blames
the CSI driver. Nothing anywhere says `multipath`, and the package that caused
it was never named in any command the operator ran.

Confirm it in one line:

```bash
multipath -ll     # mpatha (36000...) dm-0 IET,VIRTUAL-DISK
```

**Fixed here:** node prep appends a blacklist to `/etc/multipath.conf`,
restarts multipathd, and runs `multipath -F` so maps already claimed are
dropped (without the flush, volumes created before the fix stay unformattable
until the node reboots).

**Blacklist by VENDOR, not by devnode.** The fix most often quoted for this is
`devnode "^sd[a-z0-9]+"`, which turns multipath off for every SCSI disk on the
host. Matching `vendor "IET" product "VIRTUAL-DISK"` excludes exactly the
Longhorn devices and leaves a genuine multipath configuration working.

## 61. verify.sh had a check a single-node cluster could never pass

> **Ours, and fixed.** `verify.sh` asserted a topology the installer itself
> offers cannot satisfy, so it was a permanent red.

`install.sh` supports one server and says so out loud: "one server means one
etcd member. Fine for a demo, not HA." `verify.sh` then asserted the workload
was spread over more than one node, and reported:

```
FAIL every pod is on one node: check the podAntiAffinity patch
```

There is no podAntiAffinity patch that can spread six pods over one node. The
line was a permanent red on a topology the installer offers, which trains an
operator to read the summary as "8 passed, 1 expected failure" and stop looking
at the failure count altogether.

**Fixed here:** with one node it is a `note`, counted separately from passes so
it cannot inflate them either. With more than one node it is still a hard
failure, because there it means something.

**The general form:** GOTCHAS collects checks that cannot go red. This is the
mirror image, and it costs more: a check that cannot go green teaches people to
ignore red.

## 62. Editing a shell script while it is running corrupts the running copy

> **Platform.** bash reads a script lazily and remembers a byte offset, so
> editing it mid-run corrupts the running copy.

A deploy was in its last step when its own file was edited on disk. It ended:

```
24 passed, 0 failed, 2 noted
./deploy.sh: line 308: unexpected EOF while looking for matching `"'
```

The script was syntactically perfect both before and after. `bash -n` passed on
both versions.

**Why:** bash does not read a script into memory. It reads it lazily, and it
remembers its position as a BYTE OFFSET into the open file. Insert forty lines
near the top while it is running and the offset it returns to no longer points
at the start of a command; it points into the middle of one. The interpreter
then reports a syntax error at a line number that is correct for neither the old
file nor the new one.

The failure lands wherever the script happens to be when it next reads, so it
looks unrelated to the edit and unrelated to whatever the script was doing. Here
it swallowed the block that prints the operator password, once, which is exactly
the output that cannot be reproduced by re-running.

**The rule:** never edit a script that is executing. If a fix cannot wait, write
it to a different file and swap the whole file with `mv`, which replaces the
directory entry and leaves the running process reading the original inode
undisturbed. In-place editors that truncate and rewrite (`>`, most editors' save)
do not do that.

Same hazard, same reason: `git pull` or `git checkout` in a repository whose
script is currently running.

## 63. An apostrophe inside a heredoc inside `$( )` breaks bash

> **Platform.** bash tokenises the whole `$( ... )` before it knows the
> heredoc body is data, so an apostrophe opens a quote.

This is a syntax error:

```bash
X="$(cat <<INNER
Set the operator's password here.
INNER
)"
```

```
unexpected EOF while looking for matching `''
syntax error: unexpected end of file
```

Remove the apostrophe and it parses. Nothing else about the file is wrong, and
`bash -n` reports the failure at the LAST line of the script rather than at the
line that caused it, so a long file gives no hint at all.

**Why:** bash tokenises the whole `$( ... )` before it knows the heredoc body is
data. The `'` opens a quote that never closes, and the search for its partner
runs off the end of the file.

**Found** writing three branches of a message, one of which said "the operator's
password". Two of the three parsed.

**The way out**, in preference order:

1. `printf -v VAR '%s\n' "line" "line"` and no heredoc at all. Readable,
   substitutes normally, and has no quoting hazard.
2. Quote the delimiter (`<<'INNER'`), which makes the body fully literal. Only
   works when nothing in it needs expanding.
3. Reword. Cheap, and the least honest of the three: the next person adds an
   apostrophe back.

**And the same character, one layer down.** An apostrophe in the DEFAULT of a
parameter expansion breaks it too, with a different message and at a different
time:

```bash
echo "${ADDR:-<that node's address>}"
```
```
bad substitution: no closing `}' in ...
```

This one `bash -n` cannot catch, because it is a RUNTIME error rather than a
parse error. It sat in `deploy.sh` for days, in the last block of the script, and
every syntax check passed. It surfaced only when somebody ran the whole thing to
completion for the first time, and it had been masked before that by an earlier
failure that stopped the script sooner.

Neither `bash -n` nor `shellcheck` is a substitute for running the last line.

**The general form:** a heredoc inside a command substitution is parsed twice,
and the first pass does not know it is looking at prose. `$'...'`, backticks and
unbalanced parentheses in the body are the same hazard. So is an apostrophe in
`${VAR:-...}`, anywhere.

## 64. The quota that stops a GCP apply is not in the quota list

> **Platform.** GCP does this to everyone whose cluster is newer than their
> project.

**Symptom:** `terraform apply` creates SOME of the instances and then fails,
leaving a partial cluster that is already billing:

```
Error: Error waiting for instance to create: Quota 'CPUS_PER_VM_FAMILY' exceeded.
  Limit: 24.0 in region europe-west3
  dimensions = map[region:europe-west3 vm_family:C3D]
```

**Why:** the preflight checked what `gcloud compute regions describe` reports,
and every one of those numbers was fine: `CPUS` 200 against 40 needed,
`INSTANCES` 24 against 5, `IN_USE_ADDRESSES` 8 against 5, and no `C3D_CPUS`
metric at all, which reads as "this family draws on the general pool".

It does not. `CPUS_PER_VM_FAMILY` is a separate, per-family ceiling that the
regions API does not list. It is readable, but only from Service Usage:

```bash
curl -s -H "Authorization: Bearer $(gcloud auth print-access-token)" \
 'https://serviceusage.googleapis.com/v1beta1/projects/PROJECT/services/compute.googleapis.com/consumerQuotaMetrics/compute.googleapis.com%2Fcpus_per_vm_family/limits/%2Fproject%2Fregion%2Fvm_family' \
 | jq -r '.quotaBuckets[]|select(.dimensions.region=="europe-west3")|"\(.dimensions.vm_family) \(.effectiveLimit)"'
```

On a fresh paid project in `europe-west3`, that answers with a shape nobody
plans for: the NEWEST families are the closed ones.

| Family | Ceiling |
|---|---|
| C3D, C4, C4A (current generation) | 24 |
| C2D (previous generation, same AMD Milan as Hetzner CPX42) | 100 |
| N4, N4A | 200 |
| N4D | 16 |

**There is a THIRD ceiling, and it is global.** `CPUS_ALL_REGIONS` defaults to
32 on a fresh project, lives on the PROJECT rather than the region, and is
therefore in neither of the two APIs above. It is read with

```bash
gcloud compute project-info describe --format=json \
  | jq -r '.quotas[]|select(.metric=="CPUS_ALL_REGIONS")|"\(.limit) \(.usage)"'
```

Five 8-vCPU nodes need 40, so a five-node cluster fails at the fifth instance
even when both regional ceilings are fine. Measured the same day, on the second
apply, with four instances already created and billing.

**And the increase request is auto-denied.** Filed through the Cloud Quotas API
with a justification, it came back in three seconds:

```json
"quotaConfig": { "preferredValue": "40", "grantedValue": "24",
                 "stateDetail": "Quota request denied" }
```

which is normal for a billing account with no spend history, and is not
something to wait on.

**But that rule is not the rule.** The GLOBAL increase, filed the same way, on
the same project, by the same account, minutes later, was APPROVED in under ten
seconds:

```json
"quotaConfig": { "preferredValue": "48", "grantedValue": "48",
                 "stateDetail": "Quota request approved to 48" }
```

So "a new account cannot raise quotas" is wrong, and worth not repeating: WHICH
quota decides. The premium current-generation machine families are the guarded
ones.

**Fixed here:** `cloud/gcp/preflight.sh` reads this ceiling from Service Usage
before anything is created, and says which families have room when the chosen
one does not. The machine type is a variable for exactly this reason.

**The comparison note:** AWS has one account-wide vCPU ceiling and it is the
same number for every instance type. GCP's is per family, invisible in the
obvious API, and inverted against generation. Two clouds, the same class of
trap, and only one of them can be checked with the command you would think to
run.

## 65. A Terraform output that assumes success blocks the fix for a failure

> **Ours, and fixed.** Our outputs sliced by the counts requested rather
> than the instances that exist, and a broken output breaks destroy.

**Symptom:** after the partial apply above, EVERY Terraform command fails,
including the destroy that would stop the billing:

```
Invalid value for "end_index" parameter: end index must not be greater than
the length of the list.
  local.node_count is 5
```

**Why:** the outputs sliced the instance list by the counts that were REQUESTED
(`slice(nodes, 0, var.server_count)`), and only three instances existed.
Terraform evaluates outputs on plan, apply AND destroy, so a broken output is a
broken destroy. The cluster kept billing until the outputs were repaired.

**Fixed here:** `cloud/gcp/outputs.tf` slices against `length()` of what exists.

**The general form:** anything that runs on the way OUT must not assume the way
in worked. An output, a teardown script, a status line: if it can only describe
a healthy cluster, it will be useless at the exact moment it is needed.

## 66. A GCE instance is RUNNING before it will accept your ssh key

> **Platform.** GCE reports RUNNING before the guest agent has installed the
> key from instance metadata.

**Symptom:** `terraform apply` finishes, the installer starts, and one node
refuses ssh while its siblings answer:

```
cannot ssh to ubuntu@34.141.35.26 (key: ~/.ssh/stack-k8s-gcp)
```

The node was 40 seconds old; the two that worked were four minutes old.

**Why:** the key does not come from the image. It comes from instance metadata,
installed by the guest agent, which starts AFTER sshd. So GCE reports RUNNING,
Terraform hands over an address, and the machine answers on port 22 with a host
key and no authorized key for perhaps another half minute.

**Fixed here:** `cloud/gcp/install-gcp.sh` retries for two minutes before
giving up, and only then suggests the other cause, which is OS Login being on.

## 67. GCE registers a node under its FULL internal name

> **Ours, meeting a platform fact.** GCE sets the fully qualified internal
> hostname; our lookup used the short name and never matched.

**Symptom:** nothing fails. Each server join simply takes 200 seconds longer
than it should, silently, and the install looks hung.

**Why:** the installer waits for the new node to appear, and looked it up by
the name the metadata service gives (`stack-k8s-server-2`). GCE sets the host's
name to the fully qualified internal one, so k3s registers
`stack-k8s-server-2.europe-west3-a.c.stack-k8s-gcp.internal` and the lookup
never matches. The loop runs its full 40 attempts and continues anyway, because
the join itself worked.

Costly in the only way that matters on a metered cluster: about seven minutes
of a five-node cluster, for nothing.

**Fixed here:** the wait asks the node for its own `hostname`, which is what
`cloud/aws/install-aws.sh` already did.

## 68. A rebuilt cluster gets the old addresses, and ssh refuses every node

> **Platform.** The cloud recycles ephemeral addresses, so a rebuilt cluster
> inherits host keys `known_hosts` already refuses.
>
> **Second-run only.** The first run of a deployment cannot see this, which is
> why it survived a full clean run and killed the next one.

**Symptom:** `terraform apply` succeeds, the installer starts, and EVERY node
fails the preflight. On its own the message reads like a network problem:

```
cannot ssh to ubuntu@34.141.35.26 after two minutes
```

Behind it, from a plain ssh:

```
@@@ WARNING: REMOTE HOST IDENTIFICATION HAS CHANGED! @@@
Offending ECDSA key in ~/.ssh/known_hosts:53
```

**Why:** the cloud recycles ephemeral addresses. Tear a cluster down and build
another in the same project, and there is a good chance the new machines are
handed the old machines' public addresses. The operator's `known_hosts` still
holds host keys for the destroyed instances, so ssh does exactly what it should
and refuses.

`StrictHostKeyChecking=accept-new`, which these scripts use, does NOT help. It
accepts a host never seen before and rejects one whose key changed. That is the
correct behaviour and precisely the wrong outcome here.

Measured on 2026-07-26: the first five-node run on this project was clean, the
teardown was clean, and the rebuild died in the preflight with all five nodes
refusing while the cluster billed at USD 2.04/hour.

**Fixed here:** both `install-gcp.sh` and `deploy-gcp.sh` run `ssh-keygen -R`
for every node address before connecting.

**What that is and is not.** It is not disabling host key verification, and the
difference matters enough to write down. Turning checking off
(`StrictHostKeyChecking=no` with a throwaway `known_hosts`) means never noticing
a substituted host. This forgets the key of a machine that no longer exists, for
an address the cloud has just re-issued, and then verifies normally from there.

**The general form:** any state keyed on a cloud's ephemeral addresses is state
that will be wrong after the next rebuild. `known_hosts` is the one that bites
first because it fails closed.

## 69. A GCP load balancer with a healthy backend that carries nothing

> **Platform.** Every GCP-side object checked out correct, so the fault sits
> below anything this repo configures.
>
> **Open.** This one is recorded because it was measured, not because it was
> solved. Anybody repeating the GCP run will meet it and should not spend the
> hour again before reading this.

**Symptom:** `kubectl apply -f loadbalancer-gcp.yaml`, the Service gets an
external address within 30 seconds, and nothing ever reaches it. Not slowly:
never, across 40 minutes and two separate load balancers.

**What was verified, and all of it was correct:**

| Checked | State |
|---|---|
| forwarding rule | exists, `EXTERNAL`, `PREMIUM`, TCP, points at the target pool |
| target pool | all 5 instances, 1 health check attached |
| backend health | the node running the console pod is `HEALTHY`, the other four `UNHEALTHY`, which is correct for `externalTrafficPolicy: Local` |
| health check | HTTP on the `healthCheckNodePort`, and that port answers 200 on the node |
| firewall, from the controller | `k8s-fw-*` allows `0.0.0.0/0` to tcp:80,443 on the node tag; `k8s-*-http-hc` allows the four Google probe ranges to the health check port |
| network tags | every instance carries `stack-k8s-node` |
| org policies | none; the project has no organization at all |
| routes | defaults only |

**What was ruled out by experiment, not by reasoning:**

- **The operator's own network.** An independent external fetcher got the same
  timeout, so the failure is not local.
- **`externalTrafficPolicy`.** Switching to `Cluster` changed nothing.
- **The multi-port forwarding rule.** The in-tree provider turns two ports into
  a single rule with the range `80-443`. A second, minimal Service with ONE
  port got its own address and behaved identically.
- **A half-built balancer from the earlier permission failure.** The Service was
  deleted, the controller cleaned up, and a fresh one was built with the role
  already correct. Same result.
- **Packets arriving and being dropped on the node.** `tcpdump` on the healthy
  node, filtered to the operator's address and excluding ssh, captured **zero**
  packets while requests were being made.

That last line is the important one: the packets never leave Google's side, so
nothing in the cluster can be the cause.

**What is left, in order of likelihood:**

1. Dataplane provisioning for a passthrough NLB in a project that has never had
   one. This project was created that morning, on a billing account upgraded
   from a trial an hour before.
2. Something about the account's state rather than its configuration, which is
   not visible from any API this run could read.

**What to do about it.** The deployment does not need it: the console's own
posture is an operator tunnel (`ssh -L`, or the WireGuard flow in `tunnel/`),
and the load balancer is opt-in for exactly this reason. If a run needs a public
entry point and hits this, prove it early rather than at the end, and be ready
to fall back to the tunnel.

**Do not leave it up while investigating.** A forwarding rule bills USD
0.030/hour whether or not it forwards anything.

## 70. A file on an RWX volume lies about its size to every reader but one

> **Platform.** Longhorn serves RWX over NFS, and NFS caches file
> attributes, so a reader is told a stale size.

**Symptom:** a benchmark that measures how fast the audit trail grows reports
**0 bytes over 18,500 decisions**, on a cluster that is writing the trail
correctly. Left unchecked it would have been published as "this cloud writes no
audit".

**Why:** `stack-events` is a ReadWriteMany claim, and Longhorn serves RWX over
NFS. The pod doing the measuring is a READER; `wardryx` is the writer, on
another node. NFS caches file attributes, so the reader is told a size that was
true some time ago and is not told when it changes:

| asked this way | answered |
|---|---|
| `os.path.getsize(p)` | 0 |
| `open(p).seek(0, 2)` | 0 |
| `ls -l` | 7,997,360, and unchanged across two runs |
| reading the file through and counting bytes | **10,106,250** |

Only the last one is true. `open()` revalidates on NFS in theory; in practice
the attribute cache still answered stale here.

**How to measure growth on an RWX volume:** count bytes, not size. Read the
file and add up the lines, or count lines and multiply by a measured average.
It costs a pass over the file and it is the only number that is real.

**The wider version:** any metric taken with `stat()` against a shared volume
is suspect, including "is the disk filling up" dashboards that watch a file
from a sidecar. The writer's own view is correct; every other pod's view is a
cache with no invalidation you control.

---

## 71. An apostrophe in a comment stops a script parsing, three constructs down

**Upstream.** Bash does this to everyone, and it does it silently until the
script will not parse at all.

Adding a probe to `security-tests.sh` produced

```
security-tests.sh: line 567: unexpected EOF while looking for matching `"'
security-tests.sh: line 568: syntax error: unexpected end of file
```

pointing at the LAST line of a 560-line file. The actual cause was line 32 of
the new block, and it was this, inside the Python body of a heredoc:

```
# Inward, on the planes' own ports and on a mail port: both must fail.
```

The construct is a heredoc, quoted (`<<'PY'`), inside a command substitution:

```sh
out="$(kubectl exec -i pod -- python3 - <<'PY' 2>/dev/null
...body...
PY
)"
```

A quoted heredoc is supposed to be literal, and its body is. But bash tracks
quotes across the WHOLE command substitution while it looks for the closing
paren, and an unpaired `'` inside the heredoc body is counted by that scan. The
block before it in the same file uses the identical construct and has always
worked, because nothing in its Python body happens to contain an apostrophe.

**What it costs:** the error names a line hundreds of lines away, in a
different block, so the first three attempts at diagnosis are spent on the
wrong code. Bisecting the new block with `head -n` and `bash -n` found it in
under a minute; reading did not find it at all.

**The rule:** no apostrophes in a heredoc body that sits inside `$( )`. Not in
prose, not in comments. Write "the ports the planes serve" rather than "the
planes' own ports". The same applies to a lone backtick or an unpaired double
quote.

**Why this is worth a ledger line rather than a fix:** there is nothing to fix.
The construct is correct, the quoting is correct, and the next person writing a
comment in a Python heredoc will do exactly the same thing. The two heredocs in
`security-tests.sh` now carry a one-line note pointing here.

Met again on 2026-10-13, by the next person writing a gate, exactly as
predicted: `scripts/identity-files-are-checked.sh` fed a manifest reader to
`python3 - <<'PY'` inside `"$(...)"`, its messages said "the map's own
ConfigMap", and bash 3.2 answered `line 99: unexpected EOF while looking for
matching ')'`. It never reached a commit. That gate now writes its reader to a
file and runs it from there, which no apostrophe can break.

---

## 72. `kubectl get -o yaml` shows configuration that is no longer applied

**Platform.** Every `kubectl apply` writes the manifest it applied into the
annotation `kubectl.kubernetes.io/last-applied-configuration`, verbatim, as a
string. `get -o yaml` prints it. So a `grep` over that output matches settings
that were applied once and deleted since, and it matches them forever.

Found while proving a new check in `verify.sh` actually fails on the defect it
was written for. The check asked "is the control plane's event exporter
configured", by grepping the deployment yaml for `EVENTS_PATH`. The variable
was deleted, the pod restarted without it, the plane genuinely stopped
exporting, and the check reported it wired. It was reading the ghost in the
annotation.

**What it costs:** the failure mode is a check that can only pass. It says the
right thing on a healthy cluster, which is exactly when nobody looks, and keeps
saying it after the setting is gone.

**The rule:** for any assertion about live configuration, read the field, not
the document:

```
kubectl get deploy X -o jsonpath='{range .spec.template.spec.containers[*].env[*]}{.name}{"\n"}{end}'
```

`jsonpath` addresses the object, so a removed field is absent. `get -o yaml`,
`describe` and anything that greps their text are all downstream of the same
annotation.

**Why this is worth a ledger line:** the trap only appears when a check is
tested against the broken state. A check written this way and never run against
the defect looks correct in review, passes in CI, and passes on a cluster where
the thing it guards is missing.

---

## 73. A whole verification section can disappear and still be counted as passing

**Ours, and fixed.** `verify.sh` printed a heading called "the data the console
governs" with nothing under it, and ended the run with "14 passed, 0 failed".

The section ran one Python program inside the console pod that fetched five
things and printed three lines at the end. Two of the five fetches had been
returning 401 for as long as the section existed, because it asked the policy
plane with the MONEY plane's admin key, and the two planes do not share one.
The first 401 raised, the program died before any print, `inpod` sends stderr
to /dev/null, and the section rendered as a bare heading.

**What it costs:** nothing about it looks wrong. There is no red, no missing
count, no exit code. The section that reports what the console can actually see
was the section that could no longer report anything, and the summary line said
everything passed. Both facts were true at once for weeks.

**The rule, which is this repo's invariant 5 written out:** a check produces a
verdict or it fails the run. Not a print. Specifically:

- one probe, many questions: gather each answer independently and name the ones
  that failed, rather than letting the first exception end the program;
- empty output is a failure, not a pass, and says so;
- a section that ends without `ok`, `bad` or `note` is invisible, and invisible
  is the same as absent.

Proven by pointing the fixed check at the wrong credential on a live cluster:
two `UNREACHABLE` lines and a FAIL, where the old shape printed a heading and
moved on.

**Why this is worth a ledger line:** the same shape is available to every check
that prints instead of judging, and this file has had two of them this week
(item 71's sibling in the notifier section, and this one).

---

## 74. An RWX volume can fail `stat` on its own mount point and list its files anyway

**Platform.** The shared event volume answered `Remote I/O error` for the
directory itself while listing the three logs inside it in the same command:

```
ls: /var/lib/stack/events/.: Remote I/O error
-rw-r--r--  1 10001 10001  5019  tokenfuse-cloud.ndjson
-rw-r--r--  1 10001 10001     0  tokenfuse.ndjson
-rw-r--r--  1 65532 65532     0  wardryx.ndjson
```

Same node, same claim, same read-only mount: a busybox pod started a minute
earlier saw everything, and a pod mirroring the notifier's exact mounts got the
error. It is intermittent, per-mount, and it does not stop the pod: the kubelet
mounted the volume, the container is Running, and the files are readable.

**What it costs:** any process that decides "is there anything to read here" by
stat'ing the directory concludes there is nothing, forever, with a fully
readable log underneath it. The notifier did exactly that: up, mounted,
authenticated to a mail server, input silently zero. Nothing in the deployment
said so, because from every other angle a notifier watching nothing looks like
a notifier watching a quiet fleet.

**The rule:** never let one `stat` decide whether a shared volume has content.
`ENOENT` is absence; anything else is a failure to answer, and a failure to
answer is not a "no". Read the directory. heraldyx now does, and reports the
count of logs it actually found at startup rather than the paths it was
configured with, which is the only reason this was visible at all.

**In this repo:** `verify.sh` compares the notifier's own count against what is
on the volume and fails the run when it watches zero of a non-zero number.

**Why this is worth a ledger line rather than a fix here:** there is nothing to
fix on this side. The volume is doing something intermittent that the CSI layer
does not surface, and the durable defence is in how a consumer asks the
question, not in the storage class.

---

## 75. A check read an ABSENT answer as a zero, and failed the run on it

**Ours, and fixed.** `verify.sh` compares what the notifier says it watches
against what is on the volume. It found no "watching" line in the pod's log,
treated that as "watches zero", and reported:

```
FAIL  the notifier sees none of the 3 event log(s) that exist
```

It was watching all three. The line was missing because that notifier had been
installed deliberately without mail, and in that case its build printed
"notifications are OFF" INSTEAD of the line naming its input.

**What it costs:** the same as item 73's, and this check was written the same
day as the fix for 73. A run that reports a failure nobody can reproduce is
worse than a run that says nothing: somebody spends an hour on a healthy
component, and everybody trusts the suite a little less afterwards.

**The rule, which this repo now has three entries about:** an ABSENT answer and
an answer of zero are different, and a check must not convert one into the
other. `${x:-0}` is exactly that conversion, which is why the fix is a case on
the raw value before any default is applied.

**Fixed on both sides.** Here, a missing line is a `note` naming what could not
be compared. In heraldyx, the process now reports what it reads and whether it
can send as two separate lines, because those are two facts and an operator
debugging silence needs both (TAIPANBOX/heraldyx#16).

**Why this is worth a ledger line rather than a one-word fix:** the pattern is
not about this line. Any check that greps for evidence of health has to decide
what silence means, and silence is not a measurement.

---

## 76. A CronJob sharing a ReadWriteOnce volume with a Deployment waits forever

**Ours, meeting a platform fact.** The nightly crypto scan mounts
`console-state` to read what the console keeps there. That claim is
ReadWriteOnce, and the console holds it for as long as it runs.

A ReadWriteOnce volume can be mounted by several pods on ONE node and by no pod
anywhere else. So the Job does not fail fast when the scheduler puts it
elsewhere: it sits `Pending` with

```
Multi-Attach error for volume "pvc-...": Volume is already used by pod(s) genaryx-console-...
```

and stays there. On a three-node cluster that is a two-in-three chance, every
night, of a scan that silently does not happen.

**What it costs:** a routine that fails loudly gets fixed. One that waits gets
noticed the day somebody asks for the report and finds none, which was
2026-08-03, the first time this job had ever been run at all.

**The fix:** `requiredDuringSchedulingIgnoredDuringExecution` pod affinity onto
the console's node. Required rather than preferred, because landing elsewhere is
not a degraded run, it is no run.

**The rule:** a Job that shares a volume with a long-running workload has to say
where it runs. RWO is not a hint, and "the scheduler will probably co-locate
them" is not a plan.

---

## 77. Three scheduled routines, none of which had ever run

**Ours, and fixed.** The stack ships three CronJobs. On 2026-08-03 all three
were triggered by hand for the first time, and only one worked.

`identity-sweep` ran and reported. `crypto-trend` was stuck on item 76, and
once that was fixed it exited immediately with `open /var/lib/stack/scan: no
such file or directory`: it scanned a subdirectory of its volume that nothing
creates. Two independent faults, and the first hid the second.

`drills` had three. Its image carried no scenarios, so `mockryx run` refused
before doing anything (fixed in that repo: the scenarios now ship inside the
image). Its pod carried no label any NetworkPolicy admits, so once it could
start, every request to the gateway was dropped and every scenario reported a
timeout instead of a verdict. And a drop is symmetrical, so it needed both an
egress rule of its own and an ingress rule on the gateway, each one port wide.

**What it costs:** each fault hides the ones behind it, so the count of what is
broken is never known until the first one is fixed. Three fixes in, the drill
finally reported something real: one guardrail proven (a forged delegation
chain refused), two reported as not configured on this deployment, and two
genuine gaps.

**The rule this repo keeps relearning:** a scheduled job that has never been
run once by hand is not a feature, it is an intention. Trigger every CronJob
manually on the first cluster that has them, because the schedule will not tell
you and a weekly job leaves nothing behind but a `Failed` pod that ages out.

---

## 78. The drill found real gaps and told nobody, because it had nowhere to write

**Ours, and fixed.** Item 77 ends with the drill finally reporting something
real: one guardrail proven, two not configured on this deployment, and two
genuine gaps. Those two gaps reached a job log and stopped there.

`mockryx` emits `sim_run`, `sim_finding` and `blast_radius_measured` only when
`MOCKRYX_EVENTS_PATH` is set, and it is best-effort by design: an unset path is
silence, not an error, because a pre-production rehearsal must never fail over
its own telemetry. The `drills` CronJob set no such path and mounted no events
volume at all, so the notifier had a sentence prepared for `sim_finding` and was
never going to use it.

Measured 2026-08-03 across the three deployment repositories, because one plane
being unwired suggested asking about the rest:

| plane | events destination wired |
|---|---|
| tokenfuse gateway | 3 of 3 |
| tokenfuse cloud | 2 of 3 |
| wardryx | 2 of 3 (env var here, a positional argument in stack-single) |
| mockryx | 0 of 3 |
| verdryx | 0 of 3 |

**What it costs:** the shape is identical to item 14, where the control plane
ran with its exporter off and the notifier read an empty directory in perfect
silence. That was fixed for that one plane and never swept for the others, so
the same defect sat in two more. A fix applied to the instance rather than to
the class is a fix that will be found again, on a different plane, by a
different person, on a different night.

**The tell to look for:** a plane whose emitter is opt-in, and a deployment that
does not opt in. Every emitter in this stack is opt-in on purpose, so this is a
class, not an accident: nothing here defaults to writing.

## 79. Longhorn says the volume is attached before the mount is usable

**Upstream.** Longhorn reports the attach complete before the mount it created can be stat'd, and
it does that to every workload that uses it, not to ours specifically.

`AttachVolume.Attach succeeded` is not the same event as "the path exists". A pod with a Longhorn
PVC can fail container creation twice with

```
failed to generate spec: failed to stat ".../volumes/kubernetes.io~csi/pvc-<id>/mount":
remote I/O error
```

and start cleanly on the third attempt, with no intervention and nothing wrong.

Measured 2026-08-04 on a fresh three-node AWS cluster: `wardryx` took two `CreateContainerError`
retries before it came up, and the event sequence is unambiguous, attach reporting success 4
seconds before the two stat failures.

**Why it matters, given kubelet recovers on its own.** It is a race, and races get worse exactly
where scale does. Seven pods cost a few seconds. A node coming back after a failure, an upgrade
that restarts everything at once, or a cluster rebuilt from scratch all attach many volumes in the
same instant, and the retry count grows with them.

**So do not take a stateful pod's start time from a run on an idle cluster.** It is not a constant.
Plan recovery-time estimates with room for retries, and if a start-up probe has a deadline, make
sure the deadline is longer than a few CSI retries rather than a few seconds.

Not our defect and nothing to fix in this repository. Written down because "it recovered by itself"
and "it will always recover by itself" are different claims.

## 80. heraldyx's mail egress needed a fourth port, and nobody wrote it down

**Ours, and fixed.** `45-heraldyx.yaml`'s `heraldyx-mail-egress` NetworkPolicy
was widened to allow port 2525 for outbound mail before this entry existed,
which is exactly the gap invariant 2 exists to catch: a gotcha is written when
it is found, not when it is convenient, and this one was found, fixed in the
manifest, and left unwritten until a 2026-08-05 audit asked why the README
still said three ports when the policy already granted four.

**Symptom:** a probe on a real cluster found that the policy's original three
ports, 587, 465 and 25, were not enough. An operator whose mail provider hands
them 2525 (SendGrid, Mailgun and others offer it precisely for networks where
25 and 587 are closed) hits this policy and gets a timeout, with nothing in
the deployment saying why: not a refused connection, which would at least name
itself, but silence until something times out.

**The same run found the other half of the picture.** On AWS, outbound port
25 is blocked by the cloud itself, by default, against spam. So the allowance
on 25 is honest but decorative there, and an operator who reads only the
policy and not this entry could spend an afternoon on a port that was never
going to work on that cloud regardless of what this repo permits.

**Fixed here:** `45-heraldyx.yaml`'s `heraldyx-mail-egress` NetworkPolicy
lists `587`, `465`, `2525` and `25`. The README's diagram alt text, which
still said "587, 465 and 25" after the manifest had already grown a fourth
port, is corrected in the same change that adds this entry.

**Why this is worth a ledger line rather than a silent diff:** the manifest
explains WHY 2525 is there to a reader who opens it, but nothing pointed a
reader at the manifest, and a future edit trimming an unfamiliar-looking port
back down to the "obvious" three would reintroduce exactly this gap, this time
for whoever depended on 2525 in the meantime.

## 81. The gateway's own Parquet trace directory cannot back a CronJob

**Ours, and unfixed in this shape.** stack-up runs five governance routines;
this deployment now runs three of them as CronJobs, crypto-trend,
identity-sweep and quality-drift (quality-drift added in the same change as
this entry), plus the opt-in drills. The fifth, focus-export, is not here, and
it is not an oversight.

**Why:** `tokenfuse-gateway focus-export --traces <dir> --out <file>`
(`tokenfuse/crates/gateway/src/focusexport.rs`) reads the gateway's own local
Parquet trace directory straight off disk. It is a filesystem operation, not
an HTTP call: there is no route on the gateway's own API that does the same
job remotely. In this deployment that directory is `10-planes.yaml`'s
`traces` volume on the `tokenfuse-gateway` Deployment, and it is an
`emptyDir`: ephemeral, and by Kubernetes' own design mountable ONLY by
containers inside that same pod. No affinity trick fixes this the way it
fixes crypto-trend's and quality-drift's access to `console-state`: those work
because `console-state` is a real PersistentVolumeClaim and `ReadWriteOnce`
means "one node", so a second pod scheduled onto that same node can mount it
too (item 76). An `emptyDir` is not a PVC. It has no claim a second pod could
reference, on any node, ever.

**What it costs:** an operator reading only the README's "What runs as what"
table before this change would believe all four of stack-up's default
routines run here. They do not, and the gap is invisible until someone goes
looking for a FOCUS-format CSV that was never produced.

**What would actually fix it, and why it is not done here:** giving the
gateway's trace directory a PersistentVolumeClaim of its own (or moving it
onto the existing `stack-events` RWX volume, which already crosses nodes)
would let a `focus-export` CronJob mount the same claim, following
quality-drift's pattern. That is a change to an already-deployed,
already-measured Deployment (`10-planes.yaml`, proven on Hetzner, AWS and GCP,
see `PORTABILITY.md`), not a CronJob addition, and it has a real side effect
that deserves its own decision rather than riding in on this one: trace data
would start surviving a gateway restart, which it does not today. Left as a
documented gap rather than forced through in a change that was scoped to
adding CronJobs.

**The rule:** a routine that reads local files is portable to a CronJob only
if those files live on a volume a second pod can also reach. Check what the
tool actually opens. README Fact 2 already drew this line for the four tools
the console spawns; it applies just as much to a tool the gateway spawns
nothing to help with.

---

## 82. Nothing here had ever schema-validated a manifest, and the obvious tool cannot

**Ours, meeting a platform fact.** Adding `47-scopyx.yaml` meant writing a manifest
with nobody to check it, and the check that should have existed did not.

**Why it matters more here than in most repositories.** The API server does not
reject an unknown field, it **ignores** it. `readOnlyRootFileSystem` with a
capital S is silently dropped: the pod starts, the rollout is green, and a
container an operator believes is read-only is writable. The manifest reads
correctly to a human, which is the whole problem. Every other gate in
`scripts/` checks policy, and policy checks read a document that Kubernetes may
be quietly discarding half of.

**The tool everybody reaches for first cannot do it.** `kubectl apply
--dry-run=client` fetches the OpenAPI schema **from a cluster**. On a machine or
a runner with no cluster it fails with

```
failed to download openapi: Get "http://localhost:8080/openapi/v2": connect: connection refused
```

which is not the same thing as a manifest being wrong, and a gate built on it
would be skipped in CI and would then be a gate that never runs.
`scripts/manifests-valid.sh` uses `kubeconform -strict` instead, which carries
its own schemas. `-strict` is the load-bearing flag: without it, kubeconform
accepts unknown fields exactly as the API server does, and the check passes on
the one defect it exists for.

**What the new gate found on its first run, in files that were already here.**
Two, and both are legitimate, which is its own lesson: `tunnel/console-patch.yaml`
is a kustomize strategic-merge patch and `manifests/55-copilot-cloud.yaml` is a
`kubectl patch --patch-file` body. Neither is a whole object and a validator is
right to reject both.

**The trap inside the fix.** They were first excluded by one shared rule, "a
patch fragment carries no `apiVersion`", and that rule is **wrong about
kustomize**. A kustomize patch DOES carry `apiVersion` and `kind`: that is
precisely how it names the object it merges into. Only the `kubectl patch` body
has neither. The guard written to stop the exclusion list hiding a real manifest
immediately refused its own author's assumption, which is the argument for
writing that kind of guard at all.

So each exclusion now carries a fact checked on every run, and they are
different facts: the kustomize patch had to be **listed under `patches:`** in a
kustomization (since invariant 107 it is applied by `tunnel/up.sh` with `kubectl
patch`, and that line is the fact), and the patch body must still carry **no `apiVersion`**. An
exclusion that stops being true is red, so the list cannot become somewhere to
put an inconvenient file.

**Cost:** nothing. `go install github.com/yannh/kubeconform/cmd/kubeconform@latest`,
a standard runner, a public repository.

## 83. Chromium refuses to start where the seccomp profile is doing its job

**Platform.** `48-scopyx-browser.yaml` runs a real browser, and the browser will
not start under `seccompProfile: RuntimeDefault`. It does not degrade: it exits
at startup with `No usable sandbox!` and a paragraph naming `--no-sandbox`.

**Why:** Chromium's renderer sandbox is built on unprivileged user namespaces,
and the runtime's default seccomp profile refuses the syscalls that create one.
Nothing is misconfigured on either side. The container runtime is protecting the
node exactly as intended, and the browser is refusing to run without its own
protection exactly as intended.

**What it costs to get wrong quietly.** The tempting fix is `--no-sandbox`,
because it is the first thing the error suggests and it works immediately. In
this pod it is the worse of the two options, and the reason is specific to what
this workload is: with Chrome's sandbox off, an exploit in a hostile page runs
as the container's user and can open sockets DIRECTLY. That is egress which
never passes scopyx's proxy and never reaches its journal, in the one pod in
this namespace permitted out to the internet. The seccomp profile protects the
node from the container; it does not protect the record from a compromised
renderer.

**Fixed by** choosing which sandbox to keep, visibly: the manifest sets
`seccompProfile: { type: Unconfined }` with the reasoning next to it, and an
operator whose policy is the other way round sets
`SCOPYX_CHROMIUM_NO_SANDBOX=1` and restores `RuntimeDefault`.

**Measured 2026-08-10 in Docker, not in a cluster.** With the default profile
the browser refuses to start and names the sandbox; with the filter relaxed it
renders a live page end to end through the assembled service. The Kubernetes
half of this entry is desk-established: `48-scopyx-browser.yaml` has not been
applied to a live cluster, because a cluster costs money and nobody has spent
it on this yet.

**And two container facts that come with it**, both ordinary and both silent
when missed. `/dev/shm` defaults to 64 MiB in a container, which Chromium
exhausts on ordinary pages: the symptom is not an error about memory, it is
renderers crashing and fetches returning empty. And a browser needs somewhere
to write with `readOnlyRootFilesystem: true`, which is what the `/tmp` emptyDir
is for: scopyx makes a fresh profile directory per fetch and removes it, so
nothing there may outlive the pod.

## 84. PodSecurity refused every pod and `kubectl apply` reported success

**Ours, meeting a platform fact.** `48-scopyx-browser.yaml` was written with
`seccompProfile: { type: Unconfined }`, to keep Chromium's renderer sandbox.
`00-base.yaml` puts this namespace at PodSecurity `restricted`, and restricted
FORBIDS Unconfined.

**How it failed, which is the part worth keeping.** It did not fail loudly:

    $ kubectl apply -f manifests/48-scopyx-browser.yaml
    Warning: would violate PodSecurity "restricted:latest": seccompProfile ...
    deployment.apps/scopyx created
    $ echo $?
    0

The Deployment exists. The rollout never completes. No pod is ever created, and
the actual refusal is one level down, in the ReplicaSet's events:

    Error creating: pods "scopyx-..." is forbidden: violates PodSecurity
    "restricted:latest": seccompProfile (pod must not set
    securityContext.seccompProfile.type to "Unconfined")

**And this file REPLACES 47's Deployment on purpose**, so applying it to a
running cluster would have deleted the working egress plane and put nothing in
its place, while the command that did it printed `created` and exited 0. That
combination, a destructive change reporting success and the reason hidden a
level down, is why this entry is here rather than in a commit message.

**Fixed by** taking the trade the platform allows: `RuntimeDefault` seccomp and
`SCOPYX_CHROMIUM_NO_SANDBOX=1`, with the loss stated next to it. The browser
runs without its own sandbox and the pod's other confinement carries the line:
non-root, no capabilities, no privilege escalation, read-only root filesystem,
and 47's NetworkPolicies. Two ways to keep Chrome's sandbox are recorded in the
manifest, a `Localhost` seccomp profile (permitted by restricted, needs a file
on every node) and a second namespace at `baseline`.

**Measured 2026-08-10 on a local kind cluster, at no cost.** The manifest had
been merged the same afternoon carrying a header that said honestly it had not
been applied to a live cluster, and named this exact question as unverified,
because a cloud cluster costs money. A cluster on the laptop answered it in
four minutes: the pod is refused, then with the fix admitted, and it fetched a
live page through Chromium, refused `169.254.169.254`, and wrote both to its
journal on its own PVC.

**The lesson is about which cluster, not about spending.** "It needs a real
cluster" was true and "a real cluster costs money" was false: kind is a real
API server with real admission control, and admission is where this failed.
What it still does not answer is the pull of a 1 GB image over a real network
onto a real node, and memory under a page heavier than a fixture.

**One false finding on the way, recorded because it nearly shipped as a
defect.** DNS timed out from the pod and it looked like `scopyx-web-egress`
forbidding port 53. It was not: `allow-dns` in `30-network-policy.yaml` covers
every pod in the namespace, and the test had not applied that file. A missing
piece of the deployment reads exactly like a fault in the piece under test.

**Since 2026-11-08 the file takes neither trade.** The browser runs under a
`Localhost` profile with Chromium's sandbox on (CLAUDE.md invariant 84), and
entries 161 and 162 are what that route met on a node.

## 85. The browser image could not render on a real node, and a local cluster had said it could

**Ours, and fixed.** `48-scopyx-browser.yaml` was applied to a local kind
cluster on 2026-08-10, came up, and served a governed fetch. On a t3.xlarge
running k3s the same manifest came up and failed EVERY fetch:

    cdp: Target.createTarget: the browser closed the connection.
    The browser said: chrome_crashpad_handler: --database is required |
    Try 'chrome_crashpad_handler --help' for more information.

**Why:** the image's `useradd -M` creates no home directory, so `HOME` pointed
at `/home/nonroot`, which does not exist. Chromium writes before it opens
anything and died. The message names a crash-handler database and says nothing
about a home directory, which is why reading it does not lead anywhere.

**Fixed by** `ENV HOME=/tmp` in the image, published as `v0.1.2`, and the
manifests here repinned. `/tmp` is writable in every deployment of this image:
an emptyDir here, a tmpfs in compose, the container's own layer under docker.

**Not reproduced off that node**, and that is stated rather than glossed. The
same amd64 image under `docker run` renders with the old HOME, with a read-only
root filesystem, with all capabilities dropped, with no-new-privileges and as
uid 65532. The trigger is something else about that runtime and it is not
isolated; the fix stands on its own, because HOME must name a directory that
exists.

**The lesson is the pair of entries, 84 and this one.** kind caught what kind
can catch, admission, for nothing. It could not catch this, and no amount of
running it again would have. Six cents of EC2 caught it in twenty minutes. The
question to ask before spending is not "is a cluster needed" but "which layer
answers this", and the two answers are different layers.

**What that node also measured, which is worth more than the bug:** the pod was
Running 48 seconds after apply with the 267 MB pull included, and every request
of every page was decided, 40 on a Wikipedia article, 113 on bbc.com/news, 144
on a GitHub repository page and 343 on nytimes.com, with a peak of 517 MiB for
the whole pod against a 2 GiB limit.

## 86. The deploy took the operator's ssh away from two nodes and did not notice for four steps

**Ours, and fixed.** On the 2026-08-27 GCP range, `deploy-gcp.sh` reached step
3/5 and died on `Permission denied (publickey)` against a node it had been
talking to minutes earlier. The key had not changed, the operator's address had
not changed, `enable-oslogin` was FALSE, the firewall was untouched, the serial
console showed the node healthy with k3s running, and re-syncing the instance
metadata did nothing.

**What gave it away** was which nodes were affected. Two of three refused; the
third did not. The third is the BUILDER, and `BUILDER` is the last node in the
list. The distribution-key loop skips the builder and touches every other node,
so the set that broke is exactly the set this script rewrites
`~/.ssh/authorized_keys` on.

**Why:** the removal step ended `> ~/.ssh/authorized_keys.new && mv
~/.ssh/authorized_keys.new ~/.ssh/authorized_keys`. `mv` replaces the inode, so
the key file comes back owned and moded by whatever the shell's umask gave the
temporary. sshd is deliberately strict about that file and refuses it, and the
refusal it gives is `Permission denied (publickey)`: a completed TCP connection,
a finished handshake, a rejected key. Nothing in that message suggests the file
was written by the tool that is now failing to connect.

A reboot restored access on the node that was rebooted, which fits: the GCE
guest agent rebuilds `authorized_keys` from instance metadata at boot. The node
that was never rebooted was still refusing an hour later.

**Fixed by** writing THROUGH the file instead of over it, `cat tmp >
authorized_keys`, which keeps the original inode, mode and owner, guarded by a
`-s` test so an empty filter result can never truncate the operator's own key
and lock everyone out of a running cluster. Both `deploy-gcp.sh` and
`deploy-aws.sh` carried the same line and both are fixed.

**And then checked**, which is the part that was missing entirely: the loop is
followed by an ssh to every node, so a broken key fails immediately, at the step
that broke it, with a message naming the remedy. Before this the deploy carried
on for four steps and failed somewhere unrelated.

**The lesson is about the class, not the line.** The cluster was green
throughout. Every Kubernetes check passed, all 44 pods were Running, etcd had
quorum, and the operator had simply lost the ability to log in and fix any of
it. Nothing in a health check looks at whether the people who own the cluster
can still reach it.

## 87. A teardown made the next deploy impossible for days, and left nothing to clean up

**Platform.** `terraform destroy` removes the project's custom IAM role. GCP
does not delete it, it SOFT-deletes it and reserves the id. A fresh
`terraform apply` inside that window fails:

    Error creating the custom project role
    projects/stack-k8s-gcp/roles/stack_k8s_ccm: googleapi: Error 400:
    You can't create a role_id (stack_k8s_ccm) which has been marked for
    deletion., failedPrecondition

**What makes it worse than a wait** is that the role is invisible from both
directions. `gcloud iam roles list --project P` shows nothing.
`gcloud iam roles list --project P --show-deleted` shows nothing. And
`gcloud iam roles undelete stack_k8s_ccm --project P` answers `NOT_FOUND: The
role named ... was not found`, as project Owner. So the id is reserved by
something the API will neither show nor restore, and there is no manual step
that clears it.

This is invariant 4 in CLAUDE.md, the second run being the real test, broken by
the platform rather than by us: the deploy worked once and could not be repeated
until the reservation aged out.

**Fixed by** giving the role id a nonce that lives and dies with the cluster:

    resource "random_id" "role_nonce" { byte_length = 3 }
    role_id = replace("${var.cluster_name}_ccm_${random_id.role_nonce.hex}", "-", "_")

Destroying the cluster destroys the nonce, so the next apply picks an id that
cannot collide with the reserved one. Custom roles cost nothing and the
abandoned ids age out by themselves.

**Measured 2026-08-27**, teardown at 17:24 and the next apply at 17:57, on the
second GCP range of the same day. The first range never hit it because it was
the first deploy after a long gap.

## 88. The record profile had never run on a cluster, and four things stood between it and one

**The stack's own contract.** Three of the four obstacles below are properties
of this stack rather than bugs: the namespace really does refuse a pod that is
not `restricted`, the bus really is ReadWriteMany, and a hostPath really does
ignore `fsGroup`. Only the binding-mode deadlock is a property of the test.

Recorded 2026-08-28, the day it first ran on real Kubernetes.

`record-seal` was added to this repository on 2026-08-28 and everything about it
was proved locally: the image built, the shell it runs verified against a real
bus, `trailryx-verify` printed VERIFIED. What had never happened was a CronJob
executing it inside a cluster, which is the only thing that answers whether the
manifests are right.

They were. It took four unrelated obstacles to find that out, and each is worth
writing down because three of them are properties of this stack rather than of
the test.

**One. The namespace refuses a pod that does not meet `restricted`.** A seeding
Job written the obvious way (busybox, no `securityContext`) was rejected four
times by the PodSecurity admission controller before any pod existed:
`allowPrivilegeEscalation != false`, `unrestricted capabilities`,
`runAsNonRoot != true`, `seccompProfile`. That is 00-base.yaml doing exactly its
job, and it means anything an operator adds by hand needs the same four lines
the real workloads carry.

**Two. `stack-events` is ReadWriteMany and most local clusters cannot provide
it.** kind's `local-path` provisioner answers plainly: `NodePath only supports
ReadWriteOnce and ReadWriteOncePod access modes`. Four components append to the
bus from different pods, so RWX is the requirement rather than a preference. A
single-node test can stand in a `hostPath` PersistentVolume with RWX and one
matching StorageClass, and that stand-in is exactly what it sounds like: it
proves the manifests, not the storage.

**Three. `WaitForFirstConsumer` and a manually created volume deadlock.** The
claim waited for a pod, the pod waited for the claim, and neither moved for
eleven minutes. `volumeBindingMode: Immediate` on the test StorageClass is what
breaks it. On a real cluster the provisioner makes the volume, so the question
never arises.

**Four. `fsGroup` does nothing for a hostPath volume.** The directory arrives
`root:root`, the workloads run as 10001, and a write fails. A real RWX
provisioner sets ownership; a hostPath test has to `chown` the directory on the
node.

WHAT THE RUN ACTUALLY PROVED, once it ran:

    12 events on the bus  ->  24 records in 1 segment, 4827-byte pack, VERIFIED
    6 more events, TRAILRYX_TRUST_DOMAIN deliberately wrong:
        refused: foreign_trust_domain 6
        cursor: NOT moved
    domain corrected, same CronJob:
        seg-2, 12 records, 36 rows total, VERIFIED

That middle step is the one worth having. Before trailryx held the cursor for
this case (2026-08-27), a run under the wrong domain committed the position it
reached, and the next correct run answered "nothing new" about events that were
then permanently outside the record. Here the cluster shows it refusing, keeping
the position, and the same six events being sealed a minute later once the
domain was right. Nothing was lost and nothing had to be recovered by hand.

Total wall time from `kind create cluster` to VERIFIED: about eleven minutes, of
which nine were the four obstacles above.

## 89. The finops plane had no deployment unit anywhere, and the notifier cannot see the passports it writes

**The stack's own contract.** Neither half of this is a bug. CostCrew was built
as a laptop console and never given a cluster shape, and heraldyx reads
passports from a ConfigMap on purpose. Both are properties somebody adding a
plane has to know, and neither is visible from the manifests alone.

Recorded 2026-09-01, when 49-costcrew.yaml was written. **Ran on a live GCP cluster the same day**, three
c3d-highcpu-8 nodes in europe-west3, and what that run found is entry 90.

**One. The plane that reads the bills could not be deployed where bills
arrive.** Measured by grep on 2026-09-01: zero occurrences of `costcrew` in
`manifests/`, and zero in `stack-single/compose.yaml`. The same is true of
`vouchryx`. Both exist only in `stack-up`, behind `--with-finops` and
`--with-delegation`, and `stack-up` binds 127.0.0.1 by design and stops when you
press Ctrl-C.

So the stack had three deployment shapes and its finops plane was in exactly
one of them, the one that cannot receive a real bill or outlive a terminal. It
reads as an oversight only in hindsight: every document describing CostCrew is
accurate, none of them claims a cluster shape, and nothing anywhere says the
shape is missing. An absent thing raises no alert.

**Two. Passports written at runtime never reach the notifier.** `45-heraldyx.yaml`
mounts `/var/lib/stack/passports` from a ConfigMap named `heraldyx-passports`,
with `optional: true`, and the operator creates that ConfigMap by hand. It does
NOT mount the shared `stack-events` claim.

That is a deliberate posture and the manifest says so: heraldyx opens a passport
to learn one field and has no business editing one, and a ConfigMap is read-only
by construction in a way a shared volume is not.

The consequence for any new plane is the part worth writing down. CostCrew
writes Agent Passport documents continuously, as it hires and re-briefs
analysts. Those land on its own claim, heraldyx never sees them, and an alert
about a CostCrew agent then names the agent and not the team to call. Nothing
fails, nothing logs, and the alert that arrives looks complete.

The three ways out, none of them free:

1. **An operator refreshes the ConfigMap on a schedule.** Works today, needs no
   change here, and is stale between refreshes.
2. **heraldyx also mounts the shared claim.** One line in another plane's
   manifest, and it widens what the notifier can read from a volume four
   components write.
3. **Passports become a service rather than a directory.** The correct long-term
   answer and the same shape as the event-log question in the README: a file
   stops being an interface. Out of scope here, and named rather than pretended
   away.

Until one of them is chosen, 49-costcrew.yaml writes passports to its own claim
and says in its header that they do not meet.

## 90. The first live run of the finops plane found four things, and no gate here could have found any of them

**Ours, and fixed.** All four are our own, all four passed every static gate in
this repository, and all four needed a cluster with money on it to appear.

Measured 2026-09-01 on three c3d-highcpu-8 nodes in europe-west3, burning USD
1.1258/hour, running the crew live against a real model account.

**One. A plane that WRITES to a claim needs `fsGroup`, and 49-costcrew.yaml did
not have it.** The pod came up, the volume attached, and the container exited
with

    costcrew: opening the store in /var/lib/costcrew: unable to open database file (14)

which is SQLITE_CANTOPEN wearing a number. A freshly provisioned Longhorn volume
arrives root-owned, the container runs as 65532, and without `fsGroup` the
kubelet never chowns it. Every other plane here that writes to a claim already
carries the line, each with the reason beside it: console 10001, heraldyx 65532,
scopyx 65532. The mistake was copying idryx's `securityContext`, which mounts
the event log READ-ONLY and therefore correctly has no `fsGroup` at all. Copying
the wrong neighbour is the whole failure, and kubeconform cannot see it: the
manifest is a perfectly valid document either way.

**Two. `kubectl apply -k` reverts an operator's ConfigMap patch, and only some
of it.** `00-base.yaml` ships `TRAILRYX_TRUST_DOMAIN: set-me.invalid`
deliberately, because there is no defensible default, so an operator sets it by
hand. The next run of the deploy script put the placeholder back.

The asymmetry is what makes it a trap rather than an annoyance. `apply` reverts
the fields it manages and leaves alone the ones it does not, so on the same
ConfigMap in the same command: `COSTCREW_OWNER` and `COSTCREW_CEILING`, which
the operator ADDED, survived; `TRAILRYX_TRUST_DOMAIN`, which the manifest
DECLARES, was overwritten. Both behaviours are correct. Together they mean the
one key that must be set is the one key that cannot stay set.

What it costs is silent, which is the reason it is here rather than in a
changelog. The record plane accepts an event only if its agent id begins
`agent://<domain>/`. Measured on the bus afterwards: every event this cluster
produced carried `agent://set-me.invalid/...`, so the seal would refuse all of
them as foreign, and a refusal that fires on everything reads exactly like a
quiet night.

Fixed with `--trust-domain` on both cloud deploy scripts, applied AFTER the
kustomization, which is the entire point of where it sits.

Measured again on GCP, 2026-09-13, with the placeholder deliberately left
standing and the seal job fired by hand: the "would refuse" above was half a
reading. Writers that build their agent id from the ConfigMap (the finops
runner and the console read `$(TRAILRYX_TRUST_DOMAIN)`) wrote
`agent://set-me.invalid/...`, and the seal job, handed `--trust-domain
set-me.invalid` from the same ConfigMap, accepted every one of them:
`foreign_trust_domain 0`, 9 records written, a segment sealed, a pack that
`trailryx-verify` called VERIFIED. A signed history under a domain nobody owns.
Writers that carry their own id are the other half: the gateway stamps whatever
a caller sends in `x-fuse-agent-id`, the drills are `agent://mockryx.local/*`,
and those are refused as foreign exactly as described. Two quiet nights, not
one, and not a red line between them. `verify.sh` now fails on the placeholder,
which is the only place an operator was going to look.

**Three. The record plane could never have sealed anything on GCP or AWS.**
`40-routines-and-secrets.yaml` applies the `record-seal` CronJob on every cloud
and that CronJob runs `stack/trailryx:dev`. The Hetzner `deploy.sh` builds that
image; `cloud/gcp/deploy-gcp.sh` and `cloud/aws/deploy-aws.sh` did not, and
never had. Triggering the job by hand on the live cluster:

    Error from server (BadRequest): container "trailryx" in pod "seal-foreign-..."
    is waiting to start: image can't be pulled

It is invisible by construction. The job fires at 05:27, its failure is one pod
in ImagePullBackOff in a namespace nobody watches overnight, and the visible
symptom the next morning is an empty record rather than an error. This is the
same shape as 78, and it survived because the three deploy scripts diverged in a
list that no check compares.

**Four. The scopyx setup instructions produce a credential the policy plane
refuses.** The header of `47-scopyx.yaml` said to build `SCOPYX_WARDRYX_KEY`
with `... | cut -d, -f1`. But `wardryx_keys` holds comma-separated
`<key>:<tenant>:<role>` triples, so that yields `<key>:default:admin`. Both
forms, against the live PDP, same request:

| bearer | answer |
|---|---|
| `<key>:default:admin`, as documented | `{"error": "missing or invalid bearer token"}` |
| `<key>`, the first field | `{"decision":"allow","policy_version":"da10bac8cf9a", ...}` |

scopyx starts perfectly well on the wrong one. What breaks is every policy
decision it ever asks for, which is the only reason it stands in front of the
web at all. An operator following the header exactly gets a governed egress
plane that is not governed.

## 91. What a delete leaves behind, and the one thing it cannot take back

**Platform.** Three of the four below are Kubernetes doing exactly what it says:
a delete removes what the manifest owns and nothing else, a cloud load balancer
gets whatever address is free, and a label on somebody else's object outlives
the file that put it there. Only the last, 48 deleting the plain scopyx with it,
is a property of our own manifests.

Nothing below is a bug. They are the removal half of "install by function", and
until this run nobody had measured them, because every test this repo had was
about putting things IN.

Measured 2026-09-01 by cycling ten units through install, delete and install
again on a live cluster: six optional manifests and four core planes removed one
at a time. **All ten installed, deleted and reinstalled.** The four core planes
come back with the same command that installed them, `kubectl apply -k`, which
is the property that makes a plane removable rather than merely absent.

**A claim in the manifest dies with it; a secret outside the manifest does not.**
Deleting `49-costcrew.yaml` takes `costcrew-state` with it, so the finops
plane's database, and every draft in it that a person had not yet stamped, is
gone. The same delete leaves `costcrew-engine` behind, which is a model provider
API key sitting in the namespace with nothing left to use it. Both are correct
Kubernetes and the pairing is the wrong way round from what an operator would
choose: the thing you want to keep is destroyed and the thing you want destroyed
is kept.

**A load balancer comes back at a different address.** First install
34.185.221.164, delete, reinstall 35.246.210.3. GCP had zero orphaned forwarding
rules afterwards, so the cloud controller cleans up after itself and the meter
does stop, which is the part that costs money and the part that was worth
checking. The address is not stable across a reinstall, so anything that wrote
it into DNS is pointing at somebody else's cluster now.

**`60-harden-neighbours.yaml` cannot be uninstalled, and that is structural.**
`kubectl delete -f` returned a failure, and the PodSecurity `enforce: restricted`
label on the `default` namespace survived it. It has to: the manifest LABELS a
namespace it did not create, and a delete cannot remove an object it does not
own, only the labels' host. So an operator who tries this file and changes their
mind is left with somebody else's namespace still restricted and no obvious way
back. The two NetworkPolicies it adds to `default` do go away.

**48-scopyx-browser is a swap and its delete removes the plain one too.** Both
files name one Deployment, `scopyx`, which is the property that stops a cluster
round-robining an agent's fetches between a browser and a fetcher. Deleting the
browser file therefore leaves NO scopyx at all: recovery is applying 47 again,
which works. The header says they replace each other; it does not say that
deleting the replacement deletes the original, and now it does.

## 92. An optional ConfigMap key used in `$(VAR)` substitution fails open into a literal

**Ours, and fixed.** Measured 2026-09-01 on a live AWS cluster, on the first
run of the crew job anywhere.

`49-costcrew.yaml` passed the run's ceiling as `-ceiling $(COSTCREW_CEILING)`,
with the variable read from `stack-wiring` as `optional: true`. Nothing creates
that key: it is a spending decision, so an operator sets it.

`optional: true` on a missing key does not mean "run without it". It means the
variable is never set, and Kubernetes then leaves `$(COSTCREW_CEILING)` in the
args AS A LITERAL STRING. The runner receives the text and reports

    run: the ceiling must look like 25.00: not a decimal amount: "$(COSTCREW_CEILING)"

which is true, is about the wrong thing, and names nothing an operator can act
on. The pod starts, the job runs, and it fails five layers away from the cause.

Fixed by making it required, which is the shape the decision actually has. A
ceiling is a number somebody chose: `tools/run` refuses to default one, and a
manifest that defaults one on the operator's behalf would be undoing that
refusal from the outside. Missing now stops the pod with `couldn't find key
COSTCREW_CEILING in ConfigMap`, which says what is wrong.

**The general shape, which is what makes it a gotcha rather than a typo.**
`optional: true` is right for a variable a program can do without, and
`45-heraldyx.yaml` uses it correctly for exactly that. It is wrong for a
variable used in `$()` substitution, because there the absence is not an absence
the program sees: it is a wrong VALUE the program is handed. Anywhere the two
are combined, a missing key becomes a confusing runtime error instead of a
clear startup one.

Three other places in these manifests combine them, and all three are safe for
the same checkable reason: the value goes to an `env` the program reads and
tests for itself, never into `args`.

## 93. The crew's own egress rule blocks the credential source its cloud engine needs

**The stack's own contract.** Both halves are right and they disagree, which is
worth writing down before somebody "fixes" one of them.

`49-costcrew.yaml`'s egress rule grants the crew pod the public internet on 443
MINUS the private ranges and 169.254.0.0/16, the metadata address every cloud
parks credentials on. That exclusion is the point of the rule: a compromised
runner must not be able to turn an outbound grant into the node's own identity.

CostCrew's Bedrock engine, added the same day, exists precisely so that an
agent already inside somebody's AWS account can be given a model bill with no
key anywhere: it signs with whatever the AWS chain resolves. On plain EC2 that
chain IS the metadata service, so on a cluster like this one the engine cannot
get credentials, and the reason is our own rule.

Not a defect in either. The resolution is the one a production deployment
wants anyway:

- **In EKS, use IRSA.** The pod gets a projected web-identity token from a file
  and exchanges it at STS, which is an ordinary public endpoint on 443 and
  therefore already permitted. No metadata access is needed and no rule changes.
- **On plain EC2, hand the pod its own credentials as a Secret**, or do not use
  the Bedrock engine there. Widening the rule to reach 169.254.169.254 would
  give every crew pod the whole node's role, which is a strictly worse trade
  than a scoped key.

Recorded rather than resolved because the right answer is deployment-shaped,
and because the failure otherwise looks like a broken engine rather than a
policy doing its job.

## 94. A published image is not the local one with a registry in front of it

**Ours, and fixed.** Found while moving this repository off building what is
already published, 2026-09-01, by inspecting the published images rather than
assuming they matched.

`stack/tokenfuse:dev` is what `images/tokenfuse.Dockerfile` makes: ONE image
holding both binaries, at `/usr/local/bin/tokenfuse-cloud` and
`/usr/local/bin/tokenfuse-gateway`, named for the two things they do. That is
this repository's own composition and nothing upstream promised it.

What tokenfuse actually publishes is TWO images, and the binary in the gateway
one is called `tokenfuse`:

    ghcr.io/taipanbox/tokenfuse                entrypoint [tokenfuse]
    ghcr.io/taipanbox/tokenfuse-control-plane  entrypoint [tokenfuse-cloud]

So swapping the image line and leaving the `command` alone gives a pod that
pulls fine, starts fine and dies on `no such file or directory` for a path that
was correct yesterday. The control plane happens to match and the gateway does
not, which is worse than both being wrong: half of it works.

Three things were checked before the swap, and each could have failed:

1. **The binary path**, above. One changed, one did not.
2. **Whether there is a shell.** `10-planes.yaml` runs `focus-export` as a
   sidecar in the gateway's pod with `command: ["/bin/sh", "-c"]` and a loop.
   A published image built `FROM scratch` or on distroless would have had no
   shell, and that sidecar would have failed at 3600 seconds rather than at
   startup. Both published images have one.
3. **The user.** The published images declare `USER tokenfuse` by NAME while
   these manifests pin `runAsUser: 10001` numerically. The manifest wins, so
   the numeric pin is what runs, but an image whose files were owned by a
   different uid would fail on writes rather than on start.

None of the three is visible from the manifest, the registry listing, or the
tag. All three are one `docker inspect` and one `docker run --entrypoint
/bin/sh` away, and that is the whole lesson: an image is a filesystem and a
config, and swapping one for another that shares a NAME is not a rename.

**And the arm64 half of it, closed the same day.** `docker pull` of either
published tokenfuse image on an arm64 machine answered `no matching manifest for
linux/arm64/v8`: that workflow had no `platforms:` line, so it published amd64
only, and the console's was the same. Fixed in tokenfuse v0.4.1 and stack-k8s
v0.1.1 by building each architecture on a runner of that architecture and merging
the digests, rather than emulating a Rust compiler under QEMU. Verified against
the registry afterwards: all eight images this estate publishes carry
linux/amd64 and linux/arm64 under one manifest each.

## 95. A test's own probe pod depended on an image the deploy happened to build

**Ours, and fixed.** Measured 2026-09-01, on the run that proved the images
migration and on the same run that broke this.

`security-tests.sh` starts four probe pods of its own: an unlabelled one to
prove the namespace contains a compromised workload, one wearing a forged
`plane: console` label to prove a label is not authority, and two more. They ran
`stack/genaryx-console:dev` with `imagePullPolicy: IfNotPresent`, which is a
reasonable choice for a cluster where every deploy builds that image onto every
node, and which stops being one the day the manifests start PULLING the console
instead.

The image was then on no node, the pods never became Ready, and the suite said

    note  could not start the probe pod; skipping the in-namespace containment test
    note  could not start the forged-label pod; that attack path is unverified here

**and reported `0 failed`.** That is the part worth the entry. A probe that
cannot start is not a failing check, it is an absent one, and reporting it as a
note is the honest thing to do. But the summary line most people read is
`N passed, 0 failed`, and it stayed green while two of the sharpest checks in
the file quietly stopped running. The only visible difference was the counts:
24 passed / 5 noted where the same cluster had given 27 / 3.

Fixed by naming the published, pinned console image, which is what the cluster
already pulls: the probes now get it the same way every workload does, and
there is no second thing to trust. Verified by re-running the deploy's own step
5 afterwards: back to 27 passed, 0 failed, 3 noted.

**The general shape.** Any test that runs a pod inherits that pod's image as a
dependency, and `IfNotPresent` turns a missing image into a skipped test rather
than a failing one. A suite whose summary counts failures and not absences will
report health either way. This file's own invariant 5 says a verification check
must be able to fail; the sibling to it, learned here, is that a check must also
be able to say it did not run, in the line somebody actually reads.

## 96. A CronJob that graduates out of `manual_jobs` has nowhere the estate already recognises

**The stack's own contract.** Both halves are right and they disagree, which
is worth writing down before somebody "fixes" one of them, the same shape as
entry 93.

Recorded 2026-09-03, when `49-costcrew.yaml` un-suspended `costcrew-crew`.
`@decided 2026-09-03`: the crew CronJob is un-suspended, with the console's
own cadence switch as the inner guard, now that costcrew v0.2.0's runner
understands `-due`.

`manifest-is-true.sh`'s `manual_jobs` bucket exists for exactly one shape: a
CronJob that is a Job TEMPLATE, shipped suspended, run by a person with
`kubectl create job --from=cronjob/<name>`, and the check holds it to that by
reading the object rather than the word: anything declared manual must
actually carry `suspend: true`. costcrew-crew no longer does. It fires daily,
and what stops it from spending is `-due`, refusing with exit 2 unless a
person has turned cadence on at the console's own /cadence page: an
application-level gate, not a Kubernetes one. Leaving it under `manual_jobs`
with `suspend: false` would make that bucket assert something false about the
object, which the check exists specifically to catch.

So it moved to `schedules_routines`, mapped to `costcrew-run`, which is where
every actually-scheduled CronJob in this manifest lives and is correct about
this one now. It is also where the second half of the disagreement lives:
`schedules_routines` entries have to map to a name in `ESTATE_ROUTINES`, a
closed set kept here so a local rename cannot silently drift from what
estate-gates' C5 knows, and C5 carries its OWN closed set, `ROUTINE_KIND`, in
a different repository this one may not edit. Adding `costcrew-run` to the
local set is this repository correctly declaring what it now believes; it
cannot make the other repository agree.

**What actually happens when both gates run.** `scripts/manifest-is-true.sh`
is green: `costcrew-crew` maps to `costcrew-run`, which this repository's own
`ESTATE_ROUTINES` now names, so the local check has nothing to disagree with
itself about. `estate-gates/gates/c5-deployment-parity.py` is not: its
`ROUTINE_KIND` has never heard of `costcrew-run`, so it reports
`c5.routine-unmapped`, correctly, because from the estate's side nothing has
told it this routine exists yet.

**Not resolved here, on purpose.** Fixing the C5 finding needs an edit to
`ROUTINE_KIND` in `estate-gates`, a repository this change does not touch: a
finding in another repository is fixed in that repository, by a person, not
worked around from here. `components.json`'s `declared` bucket carries the
same explanation beside the fact, so a reader who opens only the manifest
still finds it.

**The teeth cost, paid in the same commit.** `gates-have-teeth.sh` had two
cases proving `manual_jobs`'s two checks can fail on purpose, and both mutated
whatever the real `manual_jobs` entry happened to be, which was always
`costcrew-crew`. With `manual_jobs` correctly empty now, both cases plant a
SYNTHETIC entry onto `drills` (a real CronJob that really does carry
`suspend: true` today) for the one mutation's lifetime, rather than either
losing the coverage or keeping a permanently-suspended job around only so a
test has something to point at.

## 97. The gateway's observability routes carry no credential, and the next image would start refusing them

**Ours, meeting a platform fact.** Recorded 2026-09-06, from the estate
security review.

`tokenfuse` main (PR #254) puts `/v1/runs`, `/v1/runs/{id}/kill`,
`/v1/keys`, `/v1/policy-plane` and `/v1/agent-ids` behind a gate: with
`TOKENFUSE_ADMIN_KEYS` unset and a non-loopback bind they answer
`403 admin_keys_required` unless `TOKENFUSE_ALLOW_OPEN_OBS=1`. The gateway
here binds `0.0.0.0:4100`, because a pod has no other useful bind, so once
the image in `10-planes.yaml` moves past v0.4.3 those five routes close, and
the console's reachability probe, which reads `/v1/keys` with no credential
(`genaryx/crates/connectors/src/gateway.rs`), reads a healthy gateway as
unreachable.

What holds today: the NetworkPolicy decides which pods may reach 4100 at
all, and the plane-to-plane rules admit the console. Inside that admitted
set the routes carry no credential, which is the same posture as before the
review, and `TOKENFUSE_ALLOW_OPEN_OBS=1` in `10-planes.yaml` keeps it across
the bump rather than letting a version change close a door nobody decided
to close.

The follow-up, not done here: a generated admin key in the `stack-keys`
Secret, `TOKENFUSE_ADMIN_KEYS` on the gateway, and the console presenting it
as a bearer on that probe. That needs a genaryx change and a release of both
images, so it is a decision for the owner, recorded rather than implied by a
variable that reads like a temporary flag.

**2026-09-07.** The plumbing above is in, on `main`. `install.sh` mints a
sixth value, `gateway_admin`, into `stack-keys` on a fresh cluster, and
patches it into an existing one that predates this key rather than leaving
that Secret "as is" the way its neighbours are (there is nothing to leave
alone: the key never existed on those clusters). `10-planes.yaml` sets
`TOKENFUSE_ADMIN_KEYS` on the gateway from that key, and `20-console.yaml`
sets `TOKENFUSE_GATEWAY_ADMIN_KEY` on the console from the same key,
alongside its two sibling admin bearers. `TOKENFUSE_ALLOW_OPEN_OBS` stays,
unchanged, because both new variables are inert against the images pinned
today: v0.4.3 predates the gate PR #254 implements, and the console image
(v0.1.1) predates the genaryx change that would make it read
`TOKENFUSE_GATEWAY_ADMIN_KEY` and present it. The console-side genaryx
change itself is a separate PR, not this repository's to carry.

What still waits, both phase 2 of the same plan and both the owner's call
to make as an outward action: tokenfuse `v0.4.4`, the release that actually
starts refusing the five routes without a key, and the console image bump
that ships the genaryx change consuming this key. `verify.sh` gets its
must-fail check (`/v1/runs` refused with no key, accepted with one) only
once those two land, in phase 3, alongside deleting
`TOKENFUSE_ALLOW_OPEN_OBS`. Nothing here was proven against a live cluster:
the money rule at the bottom of `CLAUDE.md` still applies, and this is
manifests and a bring-up script read, not run.

**2026-09-07, phase 3 closed.** Both images phase 2 waited on are out:
`ghcr.io/taipanbox/tokenfuse:v0.4.4` and `-control-plane:v0.4.4` implement
PR #254, `ghcr.io/taipanbox/genaryx-console:v0.1.2` presents
`TOKENFUSE_GATEWAY_ADMIN_KEY`. `10-planes.yaml` is bumped to both v0.4.4
tags and `TOKENFUSE_ALLOW_OPEN_OBS` is deleted, not left inert: the gateway
now enforces `TOKENFUSE_ADMIN_KEYS` on all five routes, with nothing left
to fall back to if the key were ever unset. `20-console.yaml` and the
`quality-drift` CronJob in `40-routines-and-secrets.yaml` are bumped to
v0.1.2.

What holds now: the NetworkPolicy still decides which pods may reach 4100
at all, and inside that admitted set the five routes now also require the
per-cluster `gateway_admin` key from `stack-keys`, presented by the console
as a bearer. A sibling container or pod on the same network that used to
list runs or kill one by virtue of reaching the port alone can no longer do
either without that key.

The live check is `verify.sh`'s new section, "the gateway's admin key is
enforced": from inside the console pod, `/v1/runs` with no key must come
back 401 or 403, and the same call with `TOKENFUSE_GATEWAY_ADMIN_KEY` must
come back 200. **Not yet run on a cluster**, per the money rule at the
bottom of `CLAUDE.md`: this is manifests and a verify script read, not
brought up.

**2026-09-07, the standing attack suite now covers it.** `verify.sh` asks
whether the gateway is enforcing; `security-tests.sh` test 10, the GOTCHAS
20 regression, now asks whether the gateway REFUSES an attacker who never
had the key. The forged-label pod's probe list gained `GET /v1/runs` and
`GET /v1/keys` against `tokenfuse-gateway:4100`, each tried with the
GOTCHAS 20 `Bearer devkey` and with no `Authorization` header at all, and a
200 from any of them fails the run naming the gateway and this entry.
`POST /v1/runs/{id}/kill` stays unprobed here on purpose: this suite runs
against a live cluster and a kill is a state change, unlike the reads.
**Live-cluster only**, same as the rest of `security-tests.sh`: nothing
above was run against a real deployment, per the money rule.

## 98. Enrolling a passkey needs the tunnel's own domain, never a port-forward or SSH

**Platform.** WebAuthn does this to everyone. Recorded 2026-09-06, from the
estate security review that set `GENARYX_WEB_REQUIRE_PASSKEY=1` in
`manifests/20-console.yaml`.

WebAuthn checks the calling origin against the relying party the console was
configured with, and `GENARYX_WEB_ORIGIN` here is `https://<CONSOLE_DOMAIN>`
(`tunnel/console-patch.yaml`, from `stack-tunnel`'s `console_origin`). A
device reaching the console any other way, a `kubectl port-forward` to the
pod or an SSH tunnel to a NodePort, arrives as `http://localhost:<port>` or
similar, a different origin, and the browser refuses the ceremony outright:
not a wrong credential, an origin WebAuthn will not run at all.

That is why the first device cannot come from the browser. Before a tunnel
exists there is nowhere WebAuthn will run, so nothing can be enrolled, so
none of the five now-gated commands, issuing a device included, can be
exercised from the browser either. `tunnel/up.sh` issues that first device
itself (`kubectl exec ... genaryx-web issue-device`), a call straight into
the operator's own container that carries no passkey gate on purpose,
because it is the one channel that exists before the tunnel it is
bootstrapping.

The internal-CA path adds a second precondition on top of the first. With no
`CLOUDFLARE_API_TOKEN`, Caddy signs the console's certificate with its own
CA, and WebAuthn's secure-context check refuses an untrusted certificate the
same way it refuses plain HTTP. A device has to be told to trust that CA
before enrolment works, resolving the domain is not enough on its own.
## 99. A gitignore pattern that names an exact suffix does not cover the backup beside it

**Ours, and fixed.** Not a platform trap: the pattern was ours, the backup was
ours, and the repository is public.

Found 2026-09-09, while reading this repository to write its architecture
dossier. `cloud/gcp/terraform.tfvars.bak` was tracked, committed in `557df89`
and present on `origin/main`, and its own first line says "Not committed:
.gitignore excludes *.tfvars". That sentence was true of the file it describes
and false of itself: the pattern was `cloud/**/*.tfvars`, which matches a name
ENDING in `.tfvars`, and this one ends in `.bak`. `preflight.sh` writes the
backup next to the real tfvars, and one `git add -A` was enough.

What it exposed: a GCP project id, an operator's own address as
`operator_cidr` in `/32` form, and a home directory path carrying the machine's
user name. No credential, no key, no state. Low value to a stranger and still
not ours to publish.

The rule, which generalises past terraform: **an ignore pattern for a file a
tool writes must cover what the tool writes NEXT TO it.** Editors, terraform
and shell scripts all leave `.bak`, `.orig`, `.save` and `~` copies, and every
one of them carries the same content as the file the pattern was written to
protect. A trailing glob costs nothing: `cloud/**/*.tfvars*`.

Checked at the same time, so the next person does not repeat the search: over
the whole history, across every branch, this is the ONLY file of that shape
this repository has ever tracked (`git log --all --diff-filter=A -- '*.bak'
'*.orig' '*.backup' '*.save' '*~' '*.tfvars'` returns this one path and
nothing else). `manifests/secrets.example.yaml` and
`manifests/40-routines-and-secrets.yaml` are templates and reference-only; they
hold no literal value.

The fix untracks the file and leaves it on the operator's disk, and it does not
rewrite history: the content still sits in `557df89` and in every clone made
since. Purging it would need a force-push over a public repository, which is a
separate decision and a larger one than the value of what leaked.

## 100. None of this repository's gates ask whether a tracked file should exist at all

**Ours, and fixed.** Not a platform trap: every gate here was ours to write,
and this repository has now met the same gap twice.

Found rereading entry 99 next to the rest of `scripts/` while writing this
repository's architecture dossier. Every gate before this one answers "is what
is here correct": `gotchas-classified.sh` reads GOTCHAS.md, `manifest-is-
true.sh` and `pinned-images.sh` read manifests/ and security-tests.sh,
`closed-by-default.sh` reads kustomization.yaml. Each opens files it already
expects to find, by name, and has nothing to say about a file it was never
told to expect. "Should this be here at all" is a different question, and no
amount of care spent reading content answers it.

`cloud/gcp/terraform.tfvars.bak` (entry 99) is the incident that shipped:
tracked and published for 76 commits because `cloud/**/*.tfvars` matched the
file `preflight.sh` writes and not the `.bak` copy beside it. Commit
`6cfe51b`, 2026-07-26, is the one that did not: an issued WireGuard device
`.conf`, carrying that device's private key, caught sitting untracked in `git
status` output, "one `git add -A` away from handing a way in to everyone who
can read the repository" in that commit's own words. Both are the same root
cause wearing a different extension: an operator-only file's safety depended
entirely on somebody remembering to add the right `.gitignore` line before
running `git add`, and a gitignore line stops a file from being staged, it
does not notice one that already was.

The fix, `scripts/no-operator-files-tracked.sh`, wired into both callers on
this commit, reads `git ls-files` and fails on any tracked path shaped like a
terraform var file, a state file, a private key, an issued kubeconfig, or a
backup left beside one of those, by name rather than by content. It is the
other half of what already exists here, not a replacement: teaching a content
gate every shape a secret can take on the inside is a much harder and much
less reliable question than what an operator-only file is usually named. Its
allow list carries zero entries today, checked against `git ls-files` before
it was written, and an entry for a path that stops being tracked fails the
gate itself, so the list cannot go stale the way `*.tfvars` did.

## 101. Three copies of the block that generates `stack-keys`, and two of them missed the newest key

**Ours, and fixed.** `10-planes.yaml` and `20-console.yaml` started reading
`gateway_admin` from the `stack-keys` Secret on 2026-09-07 (entry 97). The root
`install.sh` grew the key the same day, with a migration branch for clusters
installed before it existed. `cloud/gcp/install-gcp.sh` and
`cloud/aws/install-aws.sh` carry their own copy of the same block and got
neither.

Measured on the first fresh cluster after that change, GCP, 2026-09-13:
`tokenfuse-gateway` 1/2 and `genaryx-console` 0/1, both
`CreateContainerConfigError`, `couldn't find key gateway_admin in Secret
agent-stack/stack-keys`; `idryx` in `CrashLoopBackOff` behind them because the
events file the gateway writes did not exist yet. `deploy-gcp.sh` waited its
full 300 s per rollout and its own verify then went red. Nothing in
`scripts/` had a view of it: every gate read manifests or scripts, none
compared what a manifest READS with what an installer WRITES.

This is the second time the same three files drifted apart on the same shape.
Entry 90 and invariant 14 are the `--trust-domain` flag reaching two of three
deploy scripts. The fix is the same shape too: port the block, then a gate over
the block. `scripts/secret-keys-agree.sh` derives its subjects from every
`create secret generic <name>` in tracked scripts and requires each to create
every key a `secretKeyRef` in `manifests/` names on that Secret. The migration
branch cannot be read from text; it is a live-cluster property, measured by the
second `deploy-gcp.sh` run over the existing Secret on the same cluster.

## 102. The second run of the AWS installer killed the first server, because it alone minted a new token

**Ours, and fixed.** The trap itself is entry 59: a freshly generated k3s token
is correct exactly once. This entry is the drift. `install.sh` has reused the
cluster's token since a0250b8 ("reuse the cluster's token, so the second run is
possible at all") and `install-gcp.sh` was written with that block the same
day. `install-aws.sh` never got it: it generated a fresh `K3S_TOKEN` on every
run and handed it to the k3s install script, which rewrote
`/etc/systemd/system/k3s.service.env` on the first server and restarted k3s.
1dfc242, eight hours after a0250b8, carried three of that day's fixes into
`install-aws.sh` and not this one: diligence was tried the same day and missed
it, which is the argument for a gate rather than for more diligence.

Measured on AWS, 2026-09-13, the second `deploy-aws.sh` over a healthy
five-node cluster, 23 seconds in:

    Job for k3s.service failed because the control process exited with error code.
    level=fatal msg="Error: preparing server: failed to bootstrap cluster data:
      failed to reconcile with local datastore: bootstrap data already found and
      encrypted with different token"

The two other servers kept etcd quorum, every pod not on server-1 kept running,
and `kubectl` failed only because the kubeconfig points at server-1. Read from a
distance the cluster was fine; read from the operator's chair it was gone.
Restored by copying the `K3S_TOKEN=` line from server-2's env file into
server-1's and restarting k3s. After that the one pod on server-1 (idryx) kept
running but stayed not Ready until it was recreated; cause not investigated,
recorded as collateral of the hand restore, not as a defect of anything here.

This is the third time a block copied across the three clouds drifted: the
deploy scripts once (entry 90, invariant 14, `--trust-domain` in two of three),
the installers twice (entry 101, invariant 17, `gateway_admin` in one of three,
and this). The fix is the same shape each time: port the block, then a gate
over the block. `scripts/k3s-token-is-reused.sh` finds every script that
invokes the k3s installer as a server and requires an assignment from the
token file, over the same ssh helper as the install (the file is root 0600, so
a read over the login helper comes back empty and mints a fresh token with
every line of the block in place), above the first-server install, whether
that install sits on one line or wraps. The read itself now tells absent from
failed: `test -f ... && cat ... || echo __ABSENT__`, and a failed ssh or sudo
stops the installer instead of minting a token, the same discipline entry 101
gave the `gateway_admin` read.

Proved on a fresh cluster the same evening: run 1 from bare machines, run 2
over it printed `reusing the token this cluster was created with`; both runs
`verify.sh` 15 passed / 0 failed / 1 noted and `security-tests.sh` 27 passed /
0 failed / 3 noted.

## 103. The GCP preflight rewrote the operator's machine type with its own default, and reported the quota against the wrong family

**Ours, and fixed.** `cloud/gcp/preflight.sh` writes `terraform.tfvars` so no
long command line has to be retyped, and its header has said "written, not
clobbered" since 2026-08-02, when it learned to read the node counts back from
an existing file (the script's own comment records why: an operator building
three nodes was told five would not fit). It read the counts and nothing else. The machine type,
disk size and region came from the environment or the script's defaults every
run, and section 10 wrote them over whatever the file said.

Measured 2026-09-13 on R2 of the 1.0 proving run (issue #79). The file said
`machine_type = "c2d-highcpu-8"`, the family with a 100 vCPU ceiling in
europe-west3 (entry 64: the NEWEST families, C3D, C4, C4A, are capped at 24
there and the increase request is auto-denied). The preflight rewrote it to
`c3d-highcpu-8`, checked `CPUS_PER_VM_FAMILY` for C3D, printed
`wrote terraform.tfvars`, and would have handed `terraform apply` a cluster
the quota step had just been written to refuse: 40 vCPU against a ceiling of
24, three of five instances created and billing while the other two are
refused, which is what happened on 2026-07-26 before the quota step existed
(entry 64).
The operator read the file, set it back to c2d by hand, and applied. The
finding is in estate-gates `PROVEN.md` (the R2 row on the 1.0 set) and was
carried as "set the file back before apply" in the session handoff until this
entry.

The shape is the one the counts fix already had, one variable over: a script that
reads part of the file it rewrites is a script that clobbers the rest, and the
comment that says it does not was written for the part. Fixed the way the
counts were fixed: `machine_type`, `disk_gb` and `region` are read back from an
existing file before anything is checked, with the precedence the counts
already had, the environment (set on purpose for one run), then the file, then
the default. `scripts/preflight-keeps-tfvars.sh` runs the real script in a
scratch directory with a stub `gcloud`, `terraform` and `curl` on PATH (enough
to reach section 10; nothing real is called and nothing is created) over a
seeded tfvars, twice: with nothing in the environment every value and the
operator's own line must survive and the quota line must name
`5 x c2d-highcpu-8` in the file's region; with `MACHINE_TYPE` set the
environment must win without resetting the others. Six problems on the unfixed
script, none on the fixed one; invariant 19; three cases in
`gates-have-teeth.sh`.

## 104. Every pod on the shared events volume can write a line in another plane's name, and nothing checks

**The stack's own contract.** Named, not fixed. `stack-events` is one RWX PersistentVolumeClaim mounted
read-write into the money-plane pods, `wardryx` and `idryx`
(`manifests/10-planes.yaml`), and read by `heraldyx` and the record plane. A
line on the bus is a plain append, and the `source` field is whatever the
writer put there: heraldyx alerts on it and trailryx seals it as history
without asking which process wrote the file. So a compromised pod with that
mount can write `policy_allow` or `approval_granted` under `source:
"wardryx"` and both readers take it as wardryx's word. The one plane whose
log is kept apart, on purpose and with the reason in the manifest, is scopyx
(`manifests/47-scopyx.yaml`): the workload that reaches the public internet
must not be able to rewrite anyone else's trail. The same reasoning applies
to every other writer and was not applied. The honest description of the
current design is that the pods sharing `stack-events` trust each other as
much as they trust the node they run on. A per-writer volume, the scopyx
shape, or a per-line signature on the bus would close it; neither is built.
Read together with 20 (a forged pod label) and 91.

## 106. A feature named in a manifest can be true of a repository's `main` and false of its only published tag

**Ours, and fixed.** `manifests/51-typryx.yaml` sets
`TYPRYX_ACCEPT_KEY_IN_META=1` and `manifests/52-tokenfuse-mcp-broker.yaml`
configures tokenfuse's MCP broker to authenticate to typryx through it
(typryx#6, commit `96fc5c3`). That commit is NOT an ancestor of the `v0.1.0` tag `51-typryx.yaml` pins
(`ghcr.io/taipanbox/typryx:v0.1.0`, tagged 2026-09-25T13:31:39Z; `96fc5c3`
committed 2026-09-26T08:13:32Z), confirmed with
`git merge-base --is-ancestor 96fc5c3 v0.1.0` in the typryx checkout, which
answers false. The running image therefore has no `_meta` bypass at all:
every `/mcp` request needs `X-Typryx-Key` (`internal/api/api.go` at the tag,
`mux.HandleFunc("/mcp", s.withDoor(s.handleMCP))`), and the broker forwards
only a `content-type` header, never the caller's own credential
(`mcpbroker.rs`'s forward sets `content-type` alone). So on a kind cluster
with this exact pin, EVERY call through the broker to typryx answers
`401 {"error":"unauthorized"}` from typryx, whatever the broker's own vault
resolves into `_meta`. Measured 2026-09-26: `tools/list` and a `tools/call`
"ask" both refused this way through the broker; the identical `tools/call`
sent directly to typryx with `X-Typryx-Key` set succeeds and its
`typed_answer` lands on `stack-events`, and the broker still records its own
`tool_call` line (`decision: allowed-ungoverned`) before the forward, exactly
per tokenfuse invariant 36, because that record is written before the
upstream is even contacted.

The wiring is correct and becomes live the moment a typryx release
containing `96fc5c3` is tagged and this repository's pin moves to it: nothing
in these two manifests needs to change for that. Recorded here rather than
worked around, because the honest state of a change wired "by configuration
alone" is that configuration can be complete and correct while still being
inert, and a reader comparing the manifest to a live cluster deserves to know
which one they are looking at.

Fixed 2026-09-26: typryx `v0.2.0` was tagged on `96fc5c3` and
`51-typryx.yaml` pins it. @measured on kind v0.33, 2026-09-26, with 30-network-policy.yaml, 51-typryx.yaml and 52-tokenfuse-mcp-broker.yaml applied as committed (default-deny and DNS included): an `ask` whose typryx key travelled only as
`{{secret:typryx_key}}` through the broker was answered (`"isError":false`),
its `typed_answer` landed on `stack-events` under the key's agent with the
caller's `run_id`, the broker's own `tool_call` line beside it; a call with no
broker key was refused 401; a pod without the console or money label timed out
reaching both typryx and the broker. The lesson stands: check a pinned tag for
the commit a configuration relies on, not `main`.

## 105. Delegation is verified nowhere unless you turn it on, and no launcher turns it on

**The stack's own contract.** Named, not fixed. The gateway's two delegation doors verify a vouchryx
token only when `TOKENFUSE_DELEGATION_ISSUER` and `TOKENFUSE_DELEGATION_JWKS`
are set (tokenfuse `crates/gateway/src/chainproof.rs`), and the `stack-wiring`
ConfigMap sets neither; the Go planes do not verify one at all (measured
2026-09-16 with a grep for the `agent-stack-go/delegation` import over the
nine Go repositories: only vouchryx itself imports it). So on this
deployment `on_behalf_of` travels as a claim the caller wrote, and a wardryx
policy carrying `deny_if_chain_unproven` or `require_root_principal` refuses
only callers honest enough to say they did not prove it. Turning it on means
vouchryx becomes a required component with a signing key provisioned at
install and its JWKS fetched before the gateway starts, which stack-up does
behind `--with-delegation` and this repository does not do yet.

**Fixed 2026-09-27.** `manifests/54-delegation.yaml` and `delegation/up.sh`
add vouchryx as an opt-in delegation plane, off by default: `kubectl apply -k
manifests/` still installs nothing that verifies a chain, and turning it on
is `./delegation/up.sh --issuer ... --audience ... --jwks-file ...`, which
refuses before applying anything unless all three are given (CLAUDE.md
invariant 24). It mints vouchryx's signing key and revoke key once, into the
`vouchryx-keys` Secret, reused on every later run, and patches
`tokenfuse-gateway` and `genaryx-console` with the two `TOKENFUSE_DELEGATION_*`
/ `GENARYX_VOUCHRYX_*` variable sets through `kubectl patch --patch-file`
rather than through a manifest, so `kubectl apply -k manifests/`
(`delegation/down.sh`'s own last step) reverts both.

Measured the same day, on the exact shape this entry already named as the
risk: a JWKS minted by `vouchryx-demo keygen` names its key `vx-lab`, which is
not the RFC 7638 thumbprint vouchryx actually signs with, and every token
this gateway saw was refused `BadToken`. `delegation/up.sh` does not make
that mistake: it fetches vouchryx's OWN served JWKS from
`/.well-known/jwks.json` after the pod is Ready and hands that to the
gateway, never the operator's own upstream JWKS (which is a different file,
for a different purpose: the operator's IdP that vouchryx itself trusts).
See `go-to-market-2026-09/evidence/forge-n4-n10-2026-09-27/SUMMARY.md`,
section N3, for the lab run this repeats the shape of, and this PR's own
forge transcript for the run against these exact files.

## 107. A one-replica plane sits on a dead node for five minutes, because that is the default

**Platform.** Fixed here by invariant 21. Kubernetes adds a NoExecute toleration of 300 s for
`node.kubernetes.io/unreachable` and `node.kubernetes.io/not-ready` to every pod that does not
set its own, so a pod on a node that dies is evicted five minutes after the node is marked
NotReady, not when it dies. Every Deployment here is one replica, so for those five minutes the
plane is simply gone.

Measured on k3d on forge, 2026-09-26 (1 server + 2 agents, k3s v1.36.2, Calico v3.29.1,
stack-k8s v1.1.10, a probe from the console pod every 0.25 s): `docker kill` of the node
running the gateway, idryx and policy-db. NotReady at +47 s; the gateway and idryx were
rescheduled at +351 s; the probe saw the gateway refused for **360 s** and idryx for **347 s**.
policy-db stayed Terminating until the node came back, because its `local-path` volume was on
that node; it was ready 17 s after the node returned, and wardryx answered `/healthz` 200 the
whole time and `/readyz` 503 `store: unreachable` until then, which is its documented contract.

The same shape as the coredns finding behind invariant 12: nothing was broken, the
configuration said five minutes and charged exactly that. The fix is 30 s tolerations on the
three Deployments that roll, the ones with no ReadWriteOnce claim tying them to a node; the two
Recreate Deployments keep the default, because evicting them early cannot move their volume.
Evidence: `go-to-market-2026-09/evidence/forge-k3d-2026-09-26/`.

## 108. A rolling update of a one-replica plane refuses traffic for the moment its endpoint takes to leave

**Platform.** Fixed here by invariant 21. With `maxSurge: 25%` and `maxUnavailable: 25%` on one
replica the new pod is Ready before the old one is told to stop, which reads as a zero-downtime
rollout. It is not quite: the old pod stops at once, and kube-proxy on every node keeps routing
to its address until the endpoint removal reaches it. Measured on the same k3d cluster,
2026-09-26, during the rolling upgrade from v1.1.7 to v1.1.10: 3 gateway probes refused in a
**0.8 s** window, 17 s after the apply; wardryx, rolled in the same apply, lost none, which is
timing rather than immunity. A `preStop` sleep of 5 s on every container that serves a port
keeps the process answering while its endpoint leaves; the native `sleep` action needs no shell,
which these distroless images do not have.

## 109. Longhorn keeps a dead node's volume, so a ReadWriteOnce plane never fails over by itself

**Upstream**, and ours meeting it: fixed here by invariants 21 and 22. Longhorn's
`node-down-pod-deletion-policy` defaults to `do-nothing`. A pod on a node that dies is evicted
after its toleration, sits Terminating on that node, and holds its Longhorn volume; a StatefulSet
or a Recreate Deployment does not start the replacement until the old pod is confirmed gone,
which a dead node never confirms. So the plane is down until the node returns, however long
that is.

Measured on GCP, 2026-09-26 (N2/G1: six VMs, c2d/n2/t2a, three zones of europe-west4, stack-k8s
v1.1.11), the VM running `policy-db` stopped with `gcloud compute instances stop`, three ways on
the same cluster:

| Configuration | policy store unreachable |
|---|---|
| as shipped (`do-nothing`, default 300 s toleration) | until the VM returned; policy-db ready 199 s after `instances start` |
| Longhorn `delete-both-statefulset-and-deployment-pod` | about 400 s, then running on another node |
| that, and 30 s NoExecute tolerations on policy-db | about 150 s |

wardryx kept answering `/healthz` 200 and deciding throughout, with `/readyz` 503
`store: unreachable` (its documented contract); what was down is what the store holds: approvals
and freezes. Invariant 21's first version had excluded exactly these workloads on the premise
that early eviction cannot move a ReadWriteOnce volume, which is true of k3d's local-path, where
it was written, and false of Longhorn. Evidence: `go-to-market-2026-09/evidence/gcp-g1-2026-09-26/`.

## 110. Dropping ALL capabilities can refuse the exec itself, before the binary's own code runs

**Upstream.** `manifests/53-hub-entry.yaml`'s Caddy container ships PodSecurity's own
recommended posture, `capabilities: { drop: ["ALL"] }`, the same as every other container in
this namespace. The first apply died anyway: `exec /usr/bin/caddy: operation not permitted`, the
kernel refusing to start the process at all, before a single line of Caddy's own code ran.

The cause is the official `caddy:2.11.4-alpine` image itself: its `/usr/bin/caddy` carries a
Linux FILE capability (`cap_net_bind_service`, set with `setcap` at image build time), the
mechanism that lets the binary bind a port under 1024 while running as a non-root user. Dropping
every capability from the container is not the same operation as a binary simply not USING one:
when a binary asks the kernel for a capability its own file metadata claims but the calling
process's capability set does not grant, `execve()` itself refuses, `EPERM`, and no amount of
retrying, no log line from the application, explains why. Measured on GCP 2026-09-26 (N2/G2):
reproduced locally with the pod's exact security context before touching a cluster a second
time, fixed by adding back exactly `NET_BIND_SERVICE`, the one capability PodSecurity
`restricted` allows adding at all.

**The rule worth carrying to the next image that binds a low port as non-root:** `drop: ["ALL"]`
is not free to assume works with every upstream image that manages to run privileged-port code
without being root. Check what the image's own binary is doing to earn that (a file capability,
a wrapper that already ran as root and dropped down, or something else) before assuming the
container will simply start.

## 111. A `type: LoadBalancer` Service is provisioned outside Terraform's own bookkeeping

**Platform.** Kubernetes' cloud-controller-manager, not Terraform, creates the actual load
balancer behind a `type: LoadBalancer` Service: a real forwarding rule on GCP, an NLB on AWS, an
lb11 on Hetzner, billed hourly from the moment the controller finishes provisioning it. Neither
`cloud/gcp/main.tf` nor `cloud/aws/main.tf` declares this object, so `terraform destroy` has
never heard of it and cannot remove it: on GCP the forwarding rule alone is enough to make the
whole VPC undeletable, and on AWS the NLB sits inside the subnet Terraform is trying to tear
down, which fails with a `DependencyViolation`.

Already true of `50-loadbalancer.yaml`, the console's own balancer, and both
`cloud/gcp/teardown.sh` and `cloud/aws/teardown.sh` already sweep every `type=LoadBalancer`
Service in the cluster BEFORE `terraform destroy`, for exactly this reason (checked while
building `manifests/53-hub-entry.yaml`: neither teardown script needed a change, because
neither one is scoped to a single Service by name). `manifests/53-hub-entry.yaml` and `hub/`
inherit the same fact rather than introducing a new one: `hub/down.sh` deletes the
`hub-ingress` Service and waits for it to be gone before removing anything else, the same
order the two cloud teardown scripts already use for the console's own balancer.

**What this costs when it is forgotten:** not a failed apply, a failed TEARDOWN, discovered only
when the bill for a cluster believed to be gone keeps arriving. Measured 2026-09-26: deleting the
Service first took the forwarding rule, its target pool and two `k8s-*` firewall rules down in
about 3 seconds; `terraform destroy` afterward had nothing of Kubernetes' own making left to trip
over.

## 112. security-tests.sh returned while its own probe pods were still terminating

**Ours, and fixed.** `security-tests.sh` starts four probe pods (`sec-probe-notify`, `sec-probe`,
`sec-privileged`, `sec-forged`) and deletes each with `--wait=false`, so the script returned while
the last one was still `Terminating`. `verify.sh` counts every pod that is neither Running nor
Completed as a failure, so a verify started right after it failed on a healthy stack. Measured on
the forge k3d cluster, 2026-09-27, twice: `15 passed, 1 failed`, the one failure
`sec-forged 1/1 Terminating 11s`, and `16 passed, 0 failed` a few seconds later with nothing
changed. The script now waits, bounded at 60 s per pod, for all four to be gone before it prints
its result. Nothing about a real stack was wrong; the check was reading the test's own residue.

## 113. `kubectl apply -k` does not revert a `kubectl patch --patch-file`, because the patch never touched the annotation apply reads

**Ours, and fixed.** `delegation/down.sh`'s first version undid
`manifests/54-delegation-gateway-patch.yaml` and
`manifests/54-delegation-console-patch.yaml` by re-running `kubectl apply -k
manifests/`, on the strength of invariant 14's own words, "apply reverts what
it manages", and `55-copilot-cloud.yaml`'s header suggesting the same move
for its own patch. Measured on forge, 2026-09-27: every
`TOKENFUSE_DELEGATION_*` env var and the `vouchryx-jwks` volume were still on
the live `tokenfuse-gateway` Deployment after the apply.

The mechanism invariant 14 describes is a three-way diff between what
`apply` applied LAST time (recorded in the
`kubectl.kubernetes.io/last-applied-configuration` annotation), what it wants
to apply NOW, and what is actually live. `kubectl patch --patch-file` writes
straight to the live object and never touches that annotation, so from
apply's point of view the desired state never changed, and it computes an
empty diff for the fields the patch touched. The invariant's own trap
example (`TRAILRYX_TRUST_DOMAIN`) is not this: an operator's hand-edit to a
field the KUSTOMIZATION already governs is what apply correctly reverts; a
field added by something OTHER than apply, that apply was never told to want
differently, is not.

Met a second time in the same session, by accident: the first (wrong)
`down.sh` also ran `kubectl apply -k manifests/` for this reason, and its
side effect reverted this forge cluster's own `TRAILRYX_TRUST_DOMAIN` from
`taipanbox.dev` back to the `00-base.yaml` placeholder, `verify.sh`'s
`TRAILRYX_TRUST_DOMAIN is 'set-me.invalid'` failing on a cluster nothing else
had touched. Fixed by hand (`kubectl patch configmap stack-wiring` back to
the operator's value, then a rollout restart of the two pods that had
already started with the placeholder) before the run continued; this is the
exact shape invariant 14 already names, met while working around a different
gap in the same mechanism.

The fix: two more `kubectl patch --patch-file` bodies
(`manifests/54-delegation-gateway-unpatch.yaml`,
`manifests/54-delegation-console-unpatch.yaml`), each carrying a
strategic-merge-patch `$patch: delete` directive per field the enabling
patch added, keyed by that list's own merge key (`name` for `env` and
`volumes`, `mountPath` for `volumeMounts`, which is NOT `name` and is the
part that is easy to get wrong: the first attempt at the unpatch file used
`name` for the volumeMount and the API server refused it outright,
`does not contain declared merge key: mountPath`). `delegation/down.sh` now
patches with these instead of re-applying the kustomization at all.


## 114. Applying a bare Namespace drops the Pod Security labels the install put on it

**Ours, and fixed.** `delegation/up.sh`'s first version made sure the namespace
existed with `kubectl create namespace "$NS" --dry-run=client -o yaml |
kubectl apply -f -`, a common idiom that is harmless on an empty cluster and
destructive on this one. The install applies `agent-stack` with
`pod-security.kubernetes.io/enforce: restricted`; apply's three-way merge sees
those labels in the object it last applied and absent from the bare one, and
removes them. Measured on forge, 2026-09-27 (stack-k8s v1.1.16, k3d): after one
`delegation/up.sh` and its `down.sh`, `kubectl get ns agent-stack
--show-labels` showed only `kubernetes.io/metadata.name`, and
`security-tests.sh` went from 24/0/3 to 23/1/3 on "the namespace refuses a
privileged pod": a privileged pod was ACCEPTED. Nothing else looked wrong, and
verify.sh stayed 16/0/1. Restored on forge with `kubectl label ns agent-stack
pod-security.kubernetes.io/enforce=restricted
pod-security.kubernetes.io/enforce-version=latest --overwrite`.

The fix: an opt-in script requires the installed namespace and refuses without
it; it never applies one. *(gate: `scripts/delegation-off-by-default.sh` fails
on any script under `delegation/` that applies a Namespace object; one case in
`gates-have-teeth.sh`.)*

Two more found in the same review, neither a platform surprise: the gateway's
`TOKENFUSE_DELEGATION_AUDIENCE` was the operator's `--audience`, which is the
`aud` the upstream IdP stamps on tokens FOR vouchryx, not the `aud` vouchryx
stamps on the tokens it mints (the exchange's `audience`, or `VOUCHRYX_ISSUER`),
so any `--audience` other than `http://vouchryx:4310` refused every delegated
call; it is now empty, the choice stack-single makes. And
`--revocations-interval-ms` was accepted and printed but never applied: the
patch carried 12000 whatever the flag said. Both measured red on forge before
the fix (a correct token refused `delegation_refused`; the gateway env 12000
after `--revocations-interval-ms 1000`) and green after (accepted; 1000, a
revoked subject refused 1.4 s after the revoke).


## 115. A CronJob's memory cannot live in an emptyDir, and the only other home for it is a billed disk

**Platform.** A CronJob starts a new pod for every run, and an `emptyDir` lives and
dies with its pod, so anything a routine must remember between runs is gone before
the next one starts. Met placing `agent-conform`'s state file (the list of breaks it
has already announced; invariant 31). The tool announces each `(file, kind, line)`
once, through that file, so a break that stays broken is one alert and not one every
fifteen minutes. Measured 2026-10-04 with the pinned `agent-conform:v1.1.0` image
(uid 10002, read-only root, no capabilities) over a bus with one edited line: with
the state on a fresh tmpfs per run, three runs wrote three `chain_broken` events for
the same break (`grep -c chain_broken agent-conform.ndjson` read 3); with the state
file beside the output on a persistent volume, run 1 announced it (exit 1) and run 3
exited 0 saying `already reported`. The other persistent home is a claim of its own,
and a PersistentVolumeClaim is a billed disk from creation (`00-base.yaml`, GOTCHAS
81), which is the operator's spending decision and not a routine's side effect.

The fix: the state file sits beside the verifier's output on `stack-events`, the claim
that already exists and has to carry the output anyway for heraldyx and the console to
see it. No new disk. The cost is stated in the CronJob: a second non-stream file on the
bus, and a verifier that holds the bus read-write, so that it writes only its own files
is the tool's guarantee and not the mount's. *(gate: `scripts/chain-verifier-watches-the-
bus.sh` fails on an emptyDir and on a second claim; two cases in
`gates-have-teeth.sh`.)*


## 116. heraldyx mails a broken chain without saying which stream broke

**Ours, and unfixed in this shape.** heraldyx v0.3.0 has no catalog sentence for
`chain_broken`, the event the on-box verifier writes (invariant 31), so it renders it
with its generic fallback, and the data keys that say WHICH stream broke (`file`,
`line`, `breaks`) are not among the keys it prints. Measured 2026-10-04: heraldyx built
from its v0.3.0 tag, file delivery, floor `high`, one `chain_broken` from the verifier
appended to the bus it watched. The mail it wrote, in full, apart from the footer:

```
Subject: [test-box] agent://agent-conform.internal/verifier: chain_broken

Agent agent://agent-conform.internal/verifier raised an event this build does not
have a description for.
Kind prev_hash_mismatch.

What this box already did: Nothing automatic.
If nobody acts: Open the console to see what the plane that raised it says about it.
```

It is neutral and true, and it reaches the operator. It does not say that a hash chain
broke, which stream, or at which line: that is in `agent-conform.ndjson`
on the bus and in the failed verifier pod's log. Left as it is here because a catalog
sentence and three allow-listed keys are heraldyx's change, not this repository's.
Until it lands, an operator who gets this mail reads the failed `agent-conform` Job's
pod log (`kubectl -n agent-stack logs <pod>`), which names the file and the line.

## 117. The typed risk proxy could not read the key it was given, because its pod had no fsGroup

**Ours, and fixed.** `--typed-risk-signal` with `--typed-mode jev` (or
`own-model` with a key file) mounts the same key Secret into
`typryx-wardryx-proxy` that it mounts into `typryx`, at `defaultMode: 0440`.
Kubernetes writes Secret files owned by root, with the group set to the pod's
`fsGroup` when it has one and to root's otherwise. `typryx` carries
`fsGroup: 10001` for the shared bus, so its copy was `root:10001 0440` and it
read it. The proxy mounts no claim, so `manifests/56-typryx-wardryx-proxy.yaml`
gave it no `fsGroup`, its copy stayed `root:root 0440`, and uid 65532 could not
open it:

```
typryx: TYPRYX_JEV_KEY_FILE=/etc/typryx/jev/key could not be read: open /etc/typryx/jev/key: permission denied
```

Measured on k3d on forge 2026-10-05, stack-k8s `0dd0011`, by applying
`typed/mode.sh render --typed-mode jev --typed-jev-key-file <file>
--typed-risk-signal` exactly as `deploy.sh` does: the proxy went
CrashLoopBackOff. A `kubectl patch` adding `fsGroup` to the proxy pod made it
log `typryx jev backend configured` and listen on 4330 (a lab workaround on that
cluster only).

Reproduced and the fix proved on kind (v0.33, one node, on the Mac,
2026-10-05), the proxy Deployment as each render emits it beside the Secrets
`typed/mode.sh secrets` emits, fake keys: at `0dd0011` both the jev and the
own-model-with-key proxy CrashLoopBackOff with `permission denied`, the files
`root:root 440` on the node; with `fsGroup: 65532` both 1/1 Ready, the files
`root:65532 440`, the jev one logging `typryx jev backend configured`. The
cluster was deleted afterwards.

Every static gate passed it: kubeconform accepts the pod, and
`typed-mode-is-honest.sh` checked that the proxy mounts the SAME key as typryx,
which it did. Nothing asked whether the user could open it, and invariant 29
said plainly that no pod had run behind it. The fix is `fsGroup: 65532` on the
proxy pod, its own group rather than the stack group 10001, since it never
writes to the bus; `scripts/mounted-keys-are-readable.sh` (invariant 32) now
judges every mounted Secret, ConfigMap and projected file in every manifest and
every typed render against the pod's user.


## 118. A route the hub entry keeps closed breaks a gateway feature only at a remote site

**Ours, and fixed.** tokenfuse's gateway seeds each run's spend from the Cloud at startup
(tokenfuse invariant 70) by reading `GET /v1/runs`. The hub entry (invariant 23) answers that
path 404 on purpose, because it lists the whole org. Nothing failed anywhere: in-cluster
gateways reach the Cloud directly and seed fine, every gate here was green, and the remote
site's gateway only logged one WARN at startup ("pending run spend could not be seeded").
Measured 2026-10-05 on a hub migration forge -> GCP -> forge: run `mig-flint` had 2566 uUSD at
the hub and a 4500 budget; through the GCP hub a call estimated at about 2550 PASSED, because
the site gateway counted only the 1278 it had seen since it restarted; at home the same call at
the same budget got 402.

The fix is a narrower route rather than a wider entry: tokenfuse's Cloud answers
`GET /v1/run-spend` only to a key bound to a site, only about that site's runs (tokenfuse
invariant 75), and the entry routes that one path. The habit worth keeping: when a gateway
release starts reading a new Cloud path, check it against the entry's route list in the same
change, because the remote site is the only place its absence shows, and it shows as a log
line, not a failure. *(gate: `scripts/hub-entry-is-narrow.sh` expects the run-spend route; the
teeth case "the site run-spend route is dropped" fails the gate without it.)*

## 119. The dead-node gate judged only what the kustomization includes, and the hub entry sat on a dead node for 300 s

**Ours, and fixed.** Invariant 21 says every Deployment and StatefulSet leaves a
dead node within 60 s, and `scripts/planes-leave-a-dead-node.sh` enforced it, but
it took its subjects from `manifests/kustomization.yaml`. Every opt-in manifest is
applied by an installer flag or a script on its own (`hub/up.sh` for 53,
`--with-typed` for 51 and 52, `--typed-risk-signal` for 56, the heraldyx, scopyx
and costcrew opt-ins), so none of them was a subject, and none of them carried the
tolerations. The gate said OK over six workloads while the cluster could run fifteen.

Measured on a GCP hub 2026-10-05 (stack-k8s v1.1.27 through `deploy-gcp.sh`,
`hub/up.sh`, three e2-standard-2), with a remote site's gateway asking the hub's
wardryx on every call (cache 0, fail closed): `instances stop` of the node that
carried wardryx, policy-db and hub-ingress. wardryx and policy-db were recreated
elsewhere about 110 s after the stop and ready about 320 s after it; hub-ingress was
recreated only after the full 300 s, at about 380 s, and the site's first allowed
call came at 468 s. 436 s refused at the site, about 4.5 minutes of it the entry's
default toleration. Every refusal was a fail-closed 403; nothing passed undecided.

The fix: the 30 s tolerations on all eight opt-in workloads, the preStop sleep on
the two that roll and serve a port (the MCP broker and the typed risk proxy), and the
gate's subjects are now every `manifests/*.yaml`, found rather than listed. A patch
file has no top-level kind and is skipped by construction.

Two things it does not change, said so they are not read as fixed. A moved entry
still re-requests its two certificates, because its ACME state is an emptyDir
(53's own header): about 70 s and two Let's Encrypt issuances per move, five per
name per week. And one replica is still an outage while the new pod starts.
*(gate: `scripts/planes-leave-a-dead-node.sh`, invariant 21; teeth cases "an opt-in
manifest outside the kustomization drops its toleration" and "an opt-in rolling
Deployment loses its preStop sleep")*

## 120. A read-only root with no writable temp: SQLite could not VACUUM, and said so only as a warning

**Ours, meeting a platform fact.** The platform fact is SQLite's: a VACUUM
writes its working copy to a temp file, and so does a sort too big for memory,
and the unix VFS looks for a writable directory (`SQLITE_TMPDIR`, `TMPDIR`,
`/var/tmp`, `/usr/tmp`, `/tmp`, `.`) and gives up with `disk I/O error (6410)`,
`SQLITE_IOERR_GETTEMPPATH`, when it finds none. Ours: `49-costcrew.yaml` runs
the console and the crew runner with `readOnlyRootFilesystem: true` and mounts
nothing writable but the store and the bus, so there was no such directory.

Found by the costcrew v0.4.0 pin (stack-single#93, this repository's #133). The
first start of v0.4.0 over a v0.3.0 store migrates the session table: it drops
the clear-text tokens and then VACUUMs so their bytes leave the file's free
pages. On a read-only root the drop worked and the VACUUM did not, and the
console printed `WARNING: old session tokens were dropped but the database could
not be vacuumed, so a copy may remain in free space: disk I/O error (6410)` and
carried on serving. Nothing went red: kubeconform accepted the pod, every gate
here passed, and the bytes the migration exists to erase stayed in the file.

Measured on Docker Desktop with the same image and a read-only root
(stack-single's compose, 2026-10-08): v0.3.0, one signed-in session, then
v0.4.0 on the same volume. Without a temp, the warning above and
an app.db of 3,444,736 bytes. With a 128 MB tmpfs at /tmp, no warning,
`sessions_reset` journaled with `ended: 1`, app.db 3,284,992 bytes, and the old
cookie's 43 bytes found 0 times in app.db and in its -wal.

The fix: a memory emptyDir with a sizeLimit at /tmp in both pods that open the
store, the console and `costcrew-crew` (the runner opens the same store and can
be the first to after an upgrade). Memory rather than disk on purpose: a disk
emptyDir past its sizeLimit gets the pod evicted, a tmpfs at its limit fails
one statement with "database or disk is full". Not run on a cluster: the pod
shape is validated by kubeconform and judged by the gate, the behaviour was
measured on Docker.
*(gate: `scripts/read-only-root-has-a-temp.sh`, invariant 35; teeth cases in
`scripts/gates-have-teeth.sh`)*

## 121. A teeth case that runs `git -C` into a scratch repository passes, wrongly, when a hook runs it

**Ours, and fixed.** The "no tracked text file to judge" case for
`no-owner-quotes.sh` (#134) builds an empty repository with
`git -C "$d" init` and runs the gate there, expecting "measured NOTHING". A git
hook exports `GIT_DIR` pointing at the repository being pushed, and neither
`git -C` nor a change of directory clears it. With it set, `git init`
reinitialised the pushed repository instead of `$d`, and the gate's own
`git ls-files` listed that repository's files, so the gate passed and the case
would have read TOOTHLESS. From a terminal it failed correctly, which is why
nothing here noticed: the fault only exists where nobody debugs from.

Measured 2026-10-08 in a throwaway clone at e6f2917, the case's command run
with `GIT_DIR` exported: exit 0 and no `.git` in `$d`; without it, the expected
"measured NOTHING" and exit 1. With both calls prefixed
`env -u GIT_DIR -u GIT_WORK_TREE -u GIT_INDEX_FILE`, exit 1 and "measured
NOTHING" either way. `gates-have-teeth.sh` is not in `.githooks/pre-push`
today, so no push reached this; the prefix makes the case independent of who
calls it. stack-single carries the same case and the same fix.
*(gate: estate-gates C9, `c9.foreign-git-keeps-the-environment`, which reads
`scripts/` and `.githooks/` for a `git -C` aimed elsewhere without that prefix)*

## 122. The record plane pinned a trailryx that refused the events a newer TokenFuse writes, and moved past them

**Ours, and fixed.** On 2026-10-12 the TokenFuse pin moved to 1.10.0 on both launchers (stack-single v1.1.26, stack-k8s v1.1.38). That release writes two event types, `call_retained` and `retained_closed`, to the events bus. The record plane's `trailryx-node` was still on v1.0.0, which maps neither type. `trailryx-node events` refused each line as an unknown type and committed its position past it, so the line was never read again. Measured that day with a constructed `call_retained` line taken from trailryx's own test suite, not a live TokenFuse event: v1.0.0 refused it, and v1.2.0 run over the same data directory afterwards reported nothing new.

The pin moved to trailryx-node v1.2.0 in the next releases (stack-single v1.1.27, stack-k8s v1.1.39). That does not repair what was refused. A data directory whose position already passed a refusal does not read those lines again, and trailryx's own 1.2.0 notes say the same of its readers. On each launcher the window ran from the TokenFuse move to the trailryx move.

The gap was a producer pinned ahead of its consumer. A grep on 2026-10-12 found no script under `scripts/` that names both `trailryx` and `tokenfuse`, so nothing here compares the event types a pinned producer writes with the types a pinned consumer maps. The next event type a producer adds would pass every gate in this repository.

*(not enforced: a check comparing the event types of each pinned producer with the event types of each pinned consumer would hold this. The two pins live in different files.)*

## 123. A misspelt TokenFuse firewall mode starts the gateway in shadow without a word

**Upstream.** TokenFuse reads `TOKENFUSE_FIREWALL` by exact match against `enforce`, `shadow`
and `off` (`crates/gateway/src/firewall.rs`, `from_env`), and ignores any other value. The
unset default is `shadow`. So a mode written as `enforce ` (a trailing space), `Enforce` or
`enforced` starts the gateway in shadow, which refuses nothing and records what it would have
refused, and nothing in the gateway's own output says the mode was not the one written.

Found on 2026-10-13 while this launcher was made to run the firewall in enforce by default. It
is not hit on a cluster. The answer here is `firewall/mode.sh`, which accepts exactly the three
words before anything is installed, and `scripts/firewall-is-enforce-by-default.sh`, which
requires the literal `enforce` on every gateway start. The trap stays live in any other
deployment of the same image that passes the mode through without a check.

## 124. A mounted ConfigMap changes under a running gateway that keeps the map it read at start

**Platform.** Kubernetes rewrites a ConfigMap volume in place when the ConfigMap
changes (any mount but a `subPath` one) and restarts nothing, while a variable taken
from a ConfigMap or Secret key is fixed when the container starts. TokenFuse's
gateway reads its identity map once, at start. So after an edit to
`gateway-identity-map` the file inside the running pod is the new map and the
gateway enforces the old one: an operator who checks with `kubectl exec ... cat`
sees the map they meant, and is wrong about what is in force.

Measured on kind on 2026-10-13 (`evidence/identity-kind/run.sh`, step 8, three
runs): the running pod's `/etc/tokenfuse/identity/identity.json` became the edited
map after 29, 31, 46, 48 and 52 s across five runs, in the same pod, with no restart. A Secret behind an environment variable
does not even do that much: the old value stays until the pod is replaced.

The answer here (CLAUDE.md invariant 39): `identity/up.sh` writes the map's sha256
and the Secret's resourceVersion onto the gateway's pod template, so a change made
through it rolls the gateway; `verify.sh` compares the template with both objects
and fails when another hand changed one; and a re-run of `up.sh` with no file lets
the gateway image read the edited map before rolling the gateway onto it.

## 125. The fix for 25 never ends where SIGPIPE is ignored

> **Ours, and fixed.** Entry 25's fix, carried by all three deploy scripts, was half a fix.

**Symptom:** none here yet. In stack-single the same idiom made a pre-push hook
hang on a Mac with no output, and the three deploy scripts in this repository
generated the operator password with that line (`deploy.sh`,
`cloud/gcp/deploy-gcp.sh`, `cloud/aws/deploy-aws.sh`). Nothing here runs a deploy
under a hook, so nothing hung; the line was one hook away from it.

**Why:** `tr </dev/urandom | head -c N` reads a stream that never ends, and the
only thing that stops `tr` is the pipe `head` closes. Entry 25 turned `pipefail`
off for that pipeline, which deals with `tr` dying of SIGPIPE. With SIGPIPE
IGNORED, which is how git runs a hook and how some supervisors start a child,
`tr` does not die: its next write fails, macOS's `tr` keeps reading forever, and
GNU `tr` exits and prints `write error: Broken pipe`. Measured on macOS 27.0.1
with bash 3.2.57, 2026-10-14:

```
perl -e '$SIG{PIPE}="IGNORE"; alarm 5; exec @ARGV' bash -c \
  'set -euo pipefail; v="$( set +o pipefail; LC_ALL=C tr -dc A-Za-z0-9 </dev/urandom | head -c 28 )"; echo "len ${#v}"'
# killed by the alarm after 5 s, exit 142
```

**Fixed here:** `lib/gen.sh`, the one generator, sourced by the three deploy
scripts. It reads `head -c 4096 /dev/urandom`, keeps the 62 characters with `tr`,
which reads to the end of a finite input, and cuts to N in bash, so nothing
closes a pipe early and SIGPIPE does not matter. The same command with `gen 28`
printed 28 characters at once. `scripts/gen-is-bounded.sh` (CLAUDE.md invariant
41) runs every generator with SIGPIPE ignored and refuses an unbounded read of
`/dev/urandom` anywhere in the tracked shell.

## 126. A typed deploy waited ten minutes on two Secrets nobody made, and ended red

> **Ours, and fixed.** We wrote the step down for an operator and left it out of the deploy.

**Symptom:** `deploy-gcp.sh --with-typed --typed-risk-signal`, measured on a GCP test cluster
on 2026-10-14: every plane rolled out but two. `typryx` and `tokenfuse-mcp-broker` stayed
Pending, each rollout timed out after its 300 s, and verify ended 15 passed, 1 failed, 3
noted. With the two Secrets made by hand afterwards, 16, 0, 3.

**Why:** typryx reads `typryx-keys` and the MCP broker reads `tokenfuse-mcp-broker-keys`,
both through an `envFrom` that is not optional on purpose (a plane with no door must not
start), and a container whose `envFrom` names a missing Secret waits in
CreateContainerConfigError. Both Secrets were documented as made by hand, in the two
manifests' headers, the README and `typed/mode.sh`; the deploy scripts said in a comment
that the pod would crash-loop, which it does not, and named only one of the two. Invariant
17 did not see it, because it reads `secretKeyRef`s against `create secret generic`
blocks, and nothing created these at all. stack-single's installer mints the same pair.

**Fixed here:** `typed/mode.sh door-secrets`, called by the three deploy scripts in their
typed branch before the render, mints both when neither exists, mints the broker's from
the existing bearer when only `typryx-keys` exists, keeps both when both exist, and stops
with the reason when only the broker's exists. It creates them with `kubectl create -f -`
on stdin, so a Secret that exists is never replaced, and prints how to read a value back,
never a value. `scripts/typed-door-is-minted.sh` (CLAUDE.md invariant 42) requires every
non-optional Secret a typed manifest reads to be made by something here.


## 127. The cost report priced a running machine it had no rate for at zero

> **Ours, and fixed.** The table was short and the script counted the gap as nothing.

**Symptom:** a run on AWS on 2026-10-14, reported to us, printed `TOTAL 0.0902 USD/hour` for a
cluster that costs about 1.30 USD/hour. The instance line read `?` and "unknown type, add its
rate above", and it still added zero to the total. The GCP script had the same table, and its
unknown-type path printed a total marked INCOMPLETE and still exited 0.

**Why:** `rate_instance` and `rate_machine` answered `0` for a type they did not know, and the
caller treated `0` as a price. The table covered the types this stack was first measured on
and nothing added after them, so the next type a cluster was resized to was silently free.
The GCP report had already been caught once under-reporting a five-node cluster (its own header
records it), and the fix there was a warning rather than a refusal.

**Fixed here:** both scripts return non-zero from the rate lookup for an unknown type, and the
caller stops with `unknown rate for <type>` before any total prints. The AWS table gains
`m7i.xlarge` at 0.2415 USD/hour (eu-central-1, on demand, Linux, shared), from the AWS Pricing
API as read on 2026-10-14 by the person who reported the run; this change did not re-read it.
`scripts/cost-live-refuses-unknown-rates.sh` (CLAUDE.md invariant 44) runs both scripts with a
stub cloud CLI on PATH, so it needs no account, and it fails on the two fault shapes above.
## 128. A dead node's coredns replica keeps answering for the Service until the node is NotReady

**Platform.** Two replicas spread over two nodes (invariant 12) do not keep cluster DNS whole
when one of those nodes goes away. The replica's address stays in the kube-dns Service, and
kube-proxy goes on sending a share of the lookups to it, until the control plane marks the node
NotReady and the pod not ready: `node-monitor-grace-period`, 50 s by Kubernetes' default (read
in `pkg/controller/nodelifecycle/config/v1alpha1/defaults.go` at v1.36.0). Measured on GCP on 2026-10-14: an agent stopped with one of the two replicas on it, and
lookups failed now and then for about 90 s.

Measured on a local kind cluster (v0.33.0, three workers, one replica per worker, a probe on the
control plane resolving the API server's name every 0.25 s), the worker holding one replica
killed, one run each:

| Variant | failed or slower than 1 s | last bad lookup after the kill |
|---|---|---|
| two replicas, as k3s and the installers ship them | 5 of 393 | 53 s |
| `node-monitor-grace-period` 20 s | 2 of 525 | 16 s |
| two replicas, resolver `timeout:1 attempts:3` in the client | 10 of 384 | 51 s |
| three replicas | 5 of 426 | 43 s |
| `docker stop` (systemd halt) instead of a kill | 5 of 405 | 51 s |

Only the grace period moves the window, and it is not taken here: Kubernetes' own default
carries the reason it is 50 s, which is to stay above the 45 s an HTTP/2 health check takes to
notice a dead connection, so a shorter grace marks LIVE nodes NotReady when an API server goes
away (a k3s server reboot is exactly that) and invariant 21's 30 s then evicts their pods. A
third replica moved the last bad lookup from 53 s to 43 s in that one run, which is not a closed
window. Client retries did not help: glibc resolves a retry over the same socket, so the retry goes
to the same dead backend. What the installers do instead (invariant 45): three replicas from five
nodes, so one dead replica is a third of the answers and not a half, and a PodDisruptionBudget of
one for coredns, so a drain, the planned way a node goes away, never takes every replica; k3s ships
none. A crashed node still costs the detection window. A node stopped
cleanly is a different matter: its kubelet can stop its pods first, if graceful node shutdown is
on, and that is its own change.

How the replica count is set, and why k3s does not undo it. k3s's packaged components page says
that packaged manifests are managed by K3s, should not be altered, and are re-written to disk on
every start (docs.k3s.io/installation/packaged-components). HelmChartConfig reaches HelmChart-based
components only; CoreDNS is an AddOn from the manifests directory, so no HelmChartConfig applies.
The k3s v1.36.2 manifest for CoreDNS (`manifests/coredns.yaml` in the k3s source) sets no replica
count and spreads its pods over host names with `DoNotSchedule`, so `kubectl scale` is the one
change, and the scale is not in the file k3s re-writes. `@claude` 2026-10-14: read from the k3s
docs and source, not seen on a running cluster; a restart of k3s on a live cluster is what would
prove the count survives it.

## 129. A two-minute cut of one node left the policy store's only volume with no readable replica; the repair was a hand-run pg_resetwal

> **Ours, meeting a platform fact, and fixed here.** We put the policy store on Longhorn's default StorageClass. Its defaults are chosen for speed, and the kubelet's format step does what it does to any device it cannot read. The defaults are Longhorn's; the choice to keep them for the one store that holds approvals was ours.

**Symptom:** GCP, stack-k8s v1.1.44, 2026-10-14 (drill D7). The node that ran the policy store's engine (agent-2) was cut from the node network for 120 s by an iptables INPUT drop on 10.10.0.0/24, and healed itself. Afterwards every replica of the policy-db volume was in error. The engine logged `I/O error ... error="no backend available"` from 16:48:08 BST, then `Removing replica`. The pod's mount failed for more than seven minutes with `format of disk "/dev/longhorn/pvc-..." failed: type:("ext4")` and `mkfs.ext4: Input/output error` on every attempt. After the StatefulSet was scaled to 0 and back, Postgres refused to start: `invalid record length at 0/198D9E0: expected at least 24, got 0` and `PANIC: could not locate a valid checkpoint record`. It was brought back at 17:06 BST by `pg_resetwal -f` run on the live volume (a copy was kept on the same volume). Wardryx stayed up with its store unreachable for the whole time. Evidence: `go-to-market-2026-09/evidence/gcp-2026-10-14b/logs/D/d7-*`.

**Why:** the chain, each step with its source. Steps 2 and 4 to 6 are readings, not measurements, and the live rerun is what settles them.

1. **The engine sits with the pod.** "The Longhorn Engine always runs in the same node as the Pod that uses the Longhorn volume" (Longhorn 1.7.2 concepts, https://longhorn.io/docs/1.7.2/concepts/). The cut dropped the traffic of the node network, which is also the path of cross-node pod traffic, so every replica on another node was unreachable from the engine for the two minutes.
2. **The default class keeps no replica on that node.** Longhorn v1.7.2's `deploy/longhorn.yaml` ships a default `longhorn` class with `dataLocality: "disabled"`, `staleReplicaTimeout: "30"`, `disableRevisionCounter: "true"`, `numberOfReplicas: "3"`, `reclaimPolicy: Delete` and the default-class annotation (https://raw.githubusercontent.com/longhorn/longhorn/v1.7.2/deploy/longhorn.yaml). Under `disabled`, "there may or may not be a replica on the same node as the attached volume". The policy-db claim had no `storageClassName`, so it took this class (`manifests/15-policy-store.yaml` before this change). `@claude`: that all three replicas were remote is the inference that fits the log; the replica list was not captured at the time.
3. **Replicas that cannot be reached are marked in error.** "When the controller detects failures in one of its replicas, it marks the replica as being in an error state" (Longhorn concepts). With all of them in error the volume has no backend, and every write returns an I/O error.
4. **The format step runs on a device it cannot read.** The CSI node plugin's NodeStageVolume calls `FormatAndMount` with the `fsType` (ext4 here) and does not check for data itself (longhorn-manager `csi/node_server.go`, v1.7.2, https://raw.githubusercontent.com/longhorn/longhorn-manager/v1.7.2/csi/node_server.go). mount-utils runs `blkid -p -s TYPE -s PTTYPE -o export`; exit status 2 is taken as "no filesystem", returns `""` with no error, and then `if existingFormat == "" {` runs `mkfs` (https://github.com/kubernetes/mount-utils/blob/master/mount_linux.go, read at master on 2026-10-14, not pinned to a Kubernetes release). Only a blkid failure with another status stops the format. Here the block-0 read failed with EIO and the format ran, so blkid returned no signature, not an error. The exit status itself was not captured. A mkfs that had got a write through would have rewritten the ext4 superblock and metadata; it failed only because every write failed too. Nothing in the default settings stops this: a readable device is the only protection.
5. **The volume the pod got was not one consistent image.** The server log reports a shutdown at 15:45:50 UTC, and pg_controldata on the same volume named checkpoint 0/198D930, but the WAL at 0/198D9E0 read as zeros, so the checkpoint record was not there to read. With `disableRevisionCounter` true, a faulted volume is salvaged by picking the replica with the newest `volume-head` file timestamp and the largest head file, and "the engine ... uses the ... last modified time and head file size" (Longhorn 1.7.2 revision counter page, https://longhorn.io/docs/1.7.2/advanced-resources/deploy/revision_counter/). That is a timestamp heuristic, not a write count. `@claude`: a replica that missed the last writes winning that choice is the most likely cause of the zeroed tail. The replica files were not read.
6. **Nothing repaired it automatically.** `auto-salvage` is on by default ("volumes will be automatically salvaged when all the replicas become faulty", Longhorn 1.7.2 settings, https://longhorn.io/docs/1.7.2/references/settings/). The evidence does not show whether it ran. The store was then repaired by hand, which is the step that can lose committed data (below).

**Fixed here:** CLAUDE.md invariant 43 and `scripts/policy-store-survives-a-partition.sh`, eleven teeth cases.

- The policy-db claim names `stack-policy`. Each of the three Longhorn installers (`install.sh`, `cloud/aws/install-aws.sh`, `cloud/gcp/install-gcp.sh`) writes that class and applies it, with `dataLocality: best-effort` (one replica on the store's own node; Longhorn "will not stop the volume" when it cannot place it there), `disableRevisionCounter: "false"` (the salvage source is the replica with the largest counter, which the docs call a best-effort heuristic and not a guarantee), `staleReplicaTimeout: "2880"` (a failed replica is kept 48 h, not 30 minutes), `reclaimPolicy: Retain`, and `numberOfReplicas: "3"` and `fsType: "ext4"` as before. It is not marked default, so unnamed claims stay on `longhorn`.
- No installer turns `auto-salvage` off.
- **Migration, and why an existing cluster is not changed by merging.** The claim of an existing StatefulSet cannot change. Measured on a local kind cluster (kindest/node 1.x image, 2026-10-14): a StatefulSet applied with `storageClassName: standard` in its claim, then applied with `stack-policy` in that claim, was refused with `The StatefulSet "policy-db" is invalid: spec.volumeClaimTemplates: Invalid value ... "StorageClassName":"stack-policy"`, exit 1. So on a cluster that already runs policy-db, `kubectl apply -k manifests/` fails on that object until the store is moved. The move is planned, not automatic: scale to 0, copy the data off (step 5 below), create the `stack-policy` claim, restore into it, then re-apply. The old volume stays until someone deletes it. Until then, `deploy.sh`, `cloud/gcp/deploy-gcp.sh` and `cloud/aws/deploy-aws.sh` stop before their first apply, with one sentence that names these steps (`lib/policy-store.sh`), instead of stopping partway through it. There is no opt-out flag: an opt-out would only bring the mid-apply stop back.
- **Costs.** Disk: the same three 5 GiB replicas, plus up to one more replica (5 GiB) kept for 48 h after each failure event, plus a 5 GiB rebuilt copy whenever the pod moves to a node without a replica (best-effort creates one). A released claim keeps its 5 GiB volume until it is removed by hand (Retain). Write latency: NOT measured. The docs give no figure for the revision counter; the value of this change is unmeasured until a fio run on both classes is made.

**Runbook: policy-db, all replicas in error.** Start here, not at pg_resetwal. The order is the point.

1. Do not delete the pod, the claim or the volume, and do not force-delete the pod. "Force deletions do not wait for confirmation from the kubelet that the Pod has been terminated" and "can lead to the duplication of a still-running Pod" (https://kubernetes.io/docs/tasks/run-application/force-delete-stateful-set-pod/). Scale policy-db to 0 and wait for the volume to detach. Wardryx then answers `/readyz` 503 with `store: unreachable` (GOTCHAS 109); decisions stay closed.
2. Before anything changes, save the state: `kubectl -n longhorn-system get volumes.longhorn.io,engines.longhorn.io,replicas.longhorn.io -o yaml` into the incident folder, plus the longhorn-manager and instance-manager logs for that volume, and the pod's events. Pods are recreated; logs are not.
3. Record the replica list: each replica's state, its last failure and healthy times, and its node. If placement shows a replica on the engine's node, that is the copy to read first.
4. Let Longhorn salvage, or salvage it deliberately, after step 2. Check the events for an automatic salvage before doing it again. Confirm the field or button name on the pinned version (`kubectl -n longhorn-system explain volumes.longhorn.io.spec`) before using it.
5. Copy the data off before any write to the volume. Mount it read-only in a debug pod with Postgres stopped, copy the whole `pgdata` directory out (`kubectl cp`), and check the copy with checksums. The volume is the only copy until this is done.
6. On the copy only: `pg_controldata` and `pg_waldump` find the last valid record and the zeroed range. Compare with what the approvals and freezes should contain: the wardryx events on `stack-events` and the policy archive (`WARDRYX_POLICY_ARCHIVE`). Record what a repair would lose before any repair.
7. Only if Postgres still refuses to start on the copy: `pg_resetwal -f` on the COPY, not the volume. It is "a last resort", and the docs say the database "might contain inconsistent data due to partially-committed transactions. You should immediately dump your data, run initdb, and restore" (https://www.postgresql.org/docs/16/app-pgresetwal.html). Dump what can be read, restore into a fresh `stack-policy` claim, and write the lost range into this entry.

**What the D7 repair did and did not show.** `pg_resetwal -f` ran on the live volume, with a copy kept on the same volume; the approvals and policies afterwards matched the pre-D5 snapshot. Whether any committed approval after that snapshot was lost is not known, because the runbook above was not followed in that order.

**NOT proven.** (a) Whether a replica sat on the engine's node in D7, and whether auto-salvage ran. (b) That `best-effort` keeps the engine serving through a partition: the live partition rerun on a cluster built from this branch decides it. (c) The write-latency cost of the revision counter. (d) The migration of an existing cluster, which has not been run. (e) Whether kubelet formats a device on the new class under the same EIO; the class makes that less likely, it does not forbid it.

## 130. A node stopped with its pods running takes its network down under a volume writer, and the reboot hangs

**Platform.** k3s's unit stops with `KillMode=process`, so on a reboot or a stop the containers
outlive the kubelet, and systemd brings the network down while a pod may still be writing to the
RWX (NFS) volume. Measured on GCP on 2026-10-14, 16:08 to 16:16: a reboot of a server with a
tokenfuse process writing to that volume hung for 7 minutes in systemd-shutdown, "Waiting for
process (tokenfuse)", and took 8m19s instead of about one.

The kubelet's graceful node shutdown is the fix, and it is off unless configured: Kubernetes'
node-shutdown page says that by default `shutdownGracePeriod` and `shutdownGracePeriodCriticalPods`
are zero, "thus not activating the graceful node shutdown functionality". k3s v1.36.2 sets neither.

Two more settings are needed, and the second is the one that is easy to miss. systemd-logind
holds the kubelet's delay inhibitor, and systemd waits for it only `InhibitDelayMaxSec`, which is
5 s by default (logind.conf, `#InhibitDelayMaxSec=5`, systemd source). A kubelet period above 5 s
is cut short without a drop-in in `/etc/systemd/logind.conf.d/`.

What the installers write, on every node before its k3s starts (CLAUDE.md invariant 46):

- A KubeletConfiguration drop-in, `99-stack-graceful-shutdown.conf`, in the directory k3s passes to
  the kubelet as `--config-dir`. k3s's source sets that argument unconditionally:
  `"config-dir": cfg.KubeletConfigDir` in `kubeletArgsAndConfig` (`pkg/daemons/agent`, k3s
  v1.36.2), and the directory is `<DataDir>/agent/etc/kubelet.conf.d`, that is
  `/var/lib/rancher/k3s/agent/etc/kubelet.conf.d`. The drop-in sets `shutdownGracePeriod: 60s` and
  `shutdownGracePeriodCriticalPods: 15s`: our pods get 45 s, the critical pods (Calico, coredns)
  the last 15 s.
- A systemd-logind drop-in, `99-stack-graceful-shutdown.conf`, with `InhibitDelayMaxSec=180`, and
  logind restarted so it reads it now. The `99-` prefix sorts it after any other drop-in in the
  directory, so it wins over a shorter value set there.

Two things the sources do not settle, and what was done instead. The shutdown period as a kubelet
command-line flag (`--shutdown-grace-period`) is not in the part of the v1.36 kubelet reference that
was read (the entries between `--serialize-image-pulls` and `--streaming-connection-idle-timeout`),
so the drop-in is the way; the earlier part of the reference was not read.
Priority bands (`shutdownGracePeriodByPodPriority`), which would stop Longhorn's volume managers
after the workloads that write through them, need the GracefulNodeShutdownBasedOnPodPriority
feature gate and a band table; not done here, so the Longhorn managers stop in the same window as
the workloads. That is the named limitation.

The cost: a node that is shut down waits up to 60 s longer, when its pods do not stop sooner. A
pod that ignores SIGTERM takes the whole 45 s. A rack of nodes shut down at once waits in parallel,
not one after another.

What a shutdown does to `verify.sh`: a pod the kubelet stopped for a node shutdown stays behind as
a Failed object with reason `Terminated` (Kubernetes' node-shutdown page: "Terminated"), and its
replacement is already running. `verify.sh` now notes such pods by name and does not count them,
and still counts a crash loop.

`@claude` 2026-10-14: read from the k3s source, the k3s and Kubernetes docs and the systemd source
template; not run on a cluster. The live check, a reboot of a node with the files in place and the
time it takes, is scheduled by the supervisor and is what proves the change. Not proven: that the
logind restart during bring-up leaves the installer's own ssh session alone on every distribution
the installers meet.

## 131. security-tests.sh did not parse on a Mac, so its later sections never ran, and its node checks read ssh banners

**Ours.** `security-tests.sh` had a syntax error at line 650 that `bash -n` reports under the bash a Mac ships
(`/bin/bash`, 3.2.57). It was not in CI: no gate parsed the script under bash 3.2, and CI's bash 5 reads the same
text without complaint. The cause was a heredoc inside a command substitution (`x="$(kc exec ... <<'PY' ... PY
)"`). bash 3.2 does not parse those, and it reported the failure several lines after the block that caused it, at
the first line of the next section, which is why the first reading pointed at the wrong place. Five such heredocs
were in the file; each now writes to a temporary file that `kc exec` reads. The GCP run of 2026-10-14 saw the
effect: sections 10 and later never ran.

The node checks had a second fault, found on an operator's Mac against an Ubuntu node. `ssh` writes a login
banner to the same stdout as the probe's answer, and the etcd check read the banner as the count of plaintext
Secrets and failed a healthy cluster. A probe that finds nothing also printed a `0`, because `grep -c` of nothing
is zero, so a failed `etcdctl` read as "not plaintext". Now every node probe runs through `node_probe`: `ssh -q -o
LogLevel=ERROR`, the probe's lines prefixed `SECCHK:` on the node, and only those lines read here. The etcd count
is taken only when `etcdctl` returned the Secret's key itself (the control), so a failed read is "could not look",
not a pass.

Invariant 47 holds both: `scripts/shell-scripts-parse.sh` parses every tracked shell script under `/bin/bash` and
under the `bash` on PATH when they differ, and refuses bash-4-only constructs in code; and
`scripts/node-checks-read-their-own-answer.sh` checks that `ssh` appears only inside `node_probe`, and that a
stand-in `ssh` printing a banner gives the command's answer alone.

`@claude` 2026-10-14: the bash 3.2 parse was reproduced on this Mac with `/bin/bash -n`, before and after; the
node probe was checked with a stand-in `ssh`, not against a real node. Not proven: a `security-tests.sh --nodes`
run from a Mac against a live cluster; sections 10 and later have run only where bash parses them.

## 132. Every server here starts with --secrets-encryption, and the flag in a script does not show that a running cluster encrypts

**Ours.** Every installer passes `--secrets-encryption` on the first k3s server and on every joining server
(`install.sh`, `cloud/gcp/install-gcp.sh`, `cloud/aws/install-aws.sh`). On 2026-10-14 a GCP cluster built
from `395846e` (and `v1.1.44`, which carry the same flag in the same two places) failed `security-tests.sh`
section 7: a freshly written canary Secret was readable in etcd. So the script text does not account for the
result. It is not established here whether the first server ran with the flag, whether a join ran with it
and not the first, or whether a process started without it. The read-only checks the supervisor's live run
can make, none of them run here:

- `sudo k3s secrets-encrypt status` on each server (read-only);
- `sudo ls -l /var/lib/rancher/k3s/server/cred/encryption-config.json`, which exists only once encryption is on;
- `ps -o args= -C k3s`, to see the flag on the running process;
- `sudo journalctl -u k3s --no-pager | grep -i encrypt | tail`.

What the k3s docs say for a cluster that already exists (docs.k3s.io, `secrets-encrypt`): a single server
gets `--secrets-encryption` added to its arguments and is restarted; an HA cluster restarts all its servers
with the flag. Key rotation runs `rotate-keys` on the first server, waits until `status` shows
`reencrypt_finished`, restarts it, then restarts the others. The docs say a wrong order "can leave your
cluster permanently corrupted". GOTCHAS 18 records the retrofit that went wrong on a live cluster, and that
`k3s secrets-encrypt enable` returned an EOF with nothing in the server log on v1.36.2. So an existing
cluster is not changed in place from this repository: the path is a rebuild, or a rotation proven first on a
throwaway cluster.

`@claude` 2026-10-14: the flag's presence is read from the installers at `395846e`, `v1.1.44` and `main`; the
k3s steps are from the docs page as read on 2026-10-14. The cause of the plaintext result is not known. Not
proven: that any running cluster encrypts; the gate reads the installers, not the clusters.

## 133. A keyed call to a gateway with no control plane to seed from is refused 503 before identity is judged

**The stack's own contract.** tokenfuse v1.14.0 (its invariant 103) seeds each unit's month from the
control plane at start when `TOKENFUSE_CLOUD_URL` is set, and until it has read the month it refuses a
call a unit governs with `503 seed_pending`, in enforce. Measured 2026-10-17 on kind with the minted keys
(`evidence/identity-kind/mint.sh`, CLAUDE.md invariant 50) and no control plane in the cluster: every call
carrying a key, the agents' key speaking as Felyx included, came back `503 seed_pending`, so the identity
check never got to say `403 identity_mismatch`; a call with no key was still `401`. With the URL blanked in
the harness's copy of `stack-wiring`, the same calls read `403 identity_mismatch` for a key speaking as
another agent and got past identity for a key speaking as its own. On a cluster the control plane runs, so a
deploy is not affected; a test harness that leaves the control plane out is. `evidence/identity-kind/run.sh`
(2026-10-13, tokenfuse v1.11.0, keys optional) predates both this and invariant 50 and is not re-run here.

`@claude` 2026-10-17: the order (seed before identity) is read from the measurement, not from tokenfuse's
code. Not proven: what a cluster whose control plane is down at the gateway's start does for longer than
the gateway's background retry.

## 134. The admission controller finds no signature on a TAIPANBOX image, because the release workflows sign in a format it does not read

**Upstream.** The release workflows sign with cosign v3.1.3. cosign v3 writes the signature as an OCI referrer at the fallback tag `sha256-<digest>` and writes no `.sig` tag. Sigstore's policy-controller v0.15.1 (the newest release) reads only the legacy `.sig` tag for image signatures, and its `signatureFormat: bundle` option is not implemented for image signatures. Measured 2026-10-19 on kind v0.33.0 (Kubernetes v1.37.0) with `policy/up.sh --enforce`: `ghcr.io/taipanbox/wardryx@sha256:9e6a9a9e…` refused with `no signatures found`, the same as the unsigned `genaryx-console`. `cosign verify` with v3.1.3 passes for the same image, and cosign v2.4.0 and v2.6.5 write a `.sig` tag that the controller does read (a legacy keyless signature by a third party was admitted on the same cluster). `enable-oci11` changed nothing. Run `evidence/verified-images-kind/run.sh` to reproduce; `evidence/verified-images-kind/signing-format.txt` has the commands.

Consequence for this repository: the policy is opt-in, and `policy/up.sh` does not opt the stack in without `--enforce`, because enforcing refuses the whole stack. See `policy/README.md` for what unblocks it.

A second trap found on the way, in the same change: an upstream glob has to name the registry the controller normalises to (`index.docker.io/library/postgres@sha256:…`), and it matches without the tag. A glob of `postgres:16-alpine@sha256:…` matches nothing and the pod is refused as `no matching policies`, although the digest is the one the manifest names.

## 135. A v2 writer refuses to start on a volume whose root belongs to root, because it will not create a stream file in a directory it does not own

**Ours, and fixed.** agent-stack-go v2 (`event/create.go`, `openAppend`) creates a missing stream only when its directory belongs to the process (`dirOwnedByUs`: the directory's uid equals the effective uid). The root of the shared `stack-events` volume, and of every per-service claim, belongs to root. A writer whose stream file did not exist yet therefore exited at start: wardryx v2.2.1 with `open events writer: ... does not exist and its directory is not owned by this process, so it is not created here`, and agent-conform's bus verifier with exit 2 on its first run. An existing file is opened as it is, so the refusal shows only on an empty volume or a new stream. The pins this release carries (wardryx v2.1.0, agent-conform v1.1.0) are not moved by this change; the refusal was measured on v2.2.1 and v2.0.1.

The fix is made by the writer itself, not by a root step. Each writer's pod has an init container `precreate-streams` that runs busybox pinned by digest as the writer's own uid, sets `umask 027`, and creates the file only when it is absent, so the file is `uid 0640` in group 10001, the group the readers share. Pod Security `restricted`, which this namespace enforces, admits it; stack-single's root init service would not run here. The readers (idryx, the identity sweep and heraldyx) carry `supplementalGroups: [10001]`, since a file they read is group 10001 and not their own. The keyryx witness is not in the table: its alerts directory is created by its own uid in `root-key-copy`, so the ownership test passes without a precreate.

Measured on kind v0.33.0 (Kubernetes v1.37.0) with `evidence/stream-precreate-kind/run.sh` on 2026-10-19, output in `output.txt` beside it. A broken prev_hash seeded in `tokenfuse.ndjson`: the unfixed wardryx exited 1 and the unfixed agent-conform exited 2, both with the refusal above. The fixed wardryx became Ready with `wardryx.ndjson` as `65532 10001 0640`, and the fixed agent-conform exited 1 with one `chain_broken` alert written to `agent-conform.ndjson` (`10002 10001 0640`), which is the job failing on a break as invariant 31 says it should.

## 136. A notifier that keeps its own journal cannot open it on a fresh volume, and sends mail anyway with no record of it

**Ours, and fixed.** heraldyx keeps its dispatch journal, `sent.ndjson`, on its own `heraldyx-state` claim and opens it with agent-stack-go v2's event writer. That writer creates a missing file only in a directory its own process owns (GOTCHAS 135), and the root of a fresh claim belongs to root. `manifests/45-heraldyx.yaml` had no init container, so on a fresh volume `record.Open` fails. heraldyx does not stop there: `cmd/heraldyx/main.go` logs the error and carries on with a disabled journal, so alerts go out with no entry in the trail. Found by reading heraldyx 0.8.0's source for the precreate table, then measured.

Measured on kind v0.33.0 (Kubernetes v1.37.0) on 2026-10-19 with `evidence/heraldyx-journal-kind/run.sh` (output beside it): the heraldyx 0.8.0 image and this manifest's own Deployment, on a fresh 1 GiB claim: without the init, the pod is Running with 0 restarts and logs `record: open /var/lib/stack/heraldyx/sent.ndjson: event: ... does not exist and its directory is not owned by this process`; with the init, the init container completes, `sent.ndjson` is created as `65532:65532`, mode `0640`, and the same start logs no journal error.

Fixed: the heraldyx pod has a `precreate-streams` init container, the same shape as the bus writers, as uid 65532 with `umask 027`, and `scripts/stream-files-are-precreated.sh` lists the journal as a writer. An existing journal is left as it is.

**What it does not cover.** The fresh-volume start was run on kind with an emptyDir in place of the bus claim and no mail transport. The gate reads the manifest. The same release (heraldyx 0.8.0) also refuses a remote mail server without STARTTLS unless `HERALDYX_SMTP_TLS` says otherwise, so the three deploy scripts pass that key through into the `heraldyx-mail` Secret when the operator sets it, and the manifest reads it as an optional key.

## 137. The agent-token audience must be an https URL from tokenfuse v1.17.0, so the broker, the gateway and vouchryx have to name the same one

**Upstream.** tokenfuse v1.17.0 refuses to start an MCP broker with the agent-token door on unless `TOKENFUSE_DELEGATION_AUDIENCE` is an absolute https URL (its invariant 126). tokenfuse v1.18.0 refuses a broker that names a taint gateway without `TOKENFUSE_MCP_TAINT_GATEWAY_KEY_FILE` (its invariant 129). This launcher set `http://vouchryx:4310` on the gateway door and on the broker door, so the pin move alone would have stopped the broker at start.

Fixed: one identifier, `https://vouchryx.agent-stack.invalid`, on the gateway door, the broker door and vouchryx's `VOUCHRYX_ALLOWED_AUDIENCES`, so one agent token verifies at both doors. The workload audience, which is the audience a pod's projected service-account token carries when vouchryx exchanges it, stays `http://vouchryx:4310`: it is a different credential. The identifier is not an address and nothing serves it. The cost is that the broker's protected-resource document names an https URL nothing serves, so a third-party MCP client cannot discover the broker through it; the agents in this stack get their tokens from vouchryx directly.

`scripts/agent-tokens-are-wired.sh` checks the three values against each other and checks the identifier is an absolute https URL; three teeth cases were added for a door, the broker and vouchryx that name another audience, and one for an http audience.

**What it does not cover.** The kind run in `evidence/agent-tokens-kind/` was measured on the http audience with tokenfuse v1.16.0 and was not re-run with v1.18.0 in this change, so the new broker and the audience have no live run here.


## 138. One signer for every TAIPANBOX image admitted an image that another repository's release signed

**Ours, and fixed.** The first admission policy, `taipanbox-signed` in `policy/image-policy.yaml` (invariant 58), matched every `ghcr.io/taipanbox/**` image against one subject expression: the `release.yml` of any TAIPANBOX repository, or stack-k8s's console and tunnel workflows, on a version tag. The expression bound an image to no repository. A release signed by repository A therefore admitted an image named for repository B, and the gate had checked that the expression refused a fork and a branch, but not another TAIPANBOX repository.

Fixed: one ClusterImagePolicy per repository, each glob naming one image name, digest-anchored, and each identity naming that repository's own workflow. `scripts/verified-images-are-enforced.sh` holds the table of image name to repository and workflow (`BINDINGS`), requires every TAIPANBOX image a tracked file names to have a row, and fails any policy whose identity accepts another row's identity. Measured on kind with `evidence/verified-images-kind/admission-v120.sh`: the mockryx digest, signed by mockryx's own release, is refused under a policy that names tokenfuse's release and admitted under its own policy.

Also measured through the webhook: a pod image written `name:tag@sha256:digest`, as the manifests write it, matches a glob written `name@sha256:*`, which names no tag. The probes in section 2 of `admission-v120.sh` use the manifests' own strings and all match. The identities were checked with cosign v3.1.3 for all sixteen TAIPANBOX digests the tracked files pin (`evidence/verified-images-kind/identity-per-repo-v120.txt`), each against its own repository's `release.yml` (or stack-k8s's `console-image.yml`, `tunnel-images.yml`) on a version tag.

**What it does not cover.** The table is hand-kept, and the gate checks it only one way: a name the manifests use must have a row, and a row must have a policy that names it. A new repository that signs under a workflow other than `release.yml` is refused until its row says so, which is the intent but is not a discovery of the signer from the registry.


## 139. The launchers accepted a node's host key on its first connection, and the cloud scripts forgot the old keys without checking the new ones

**Ours, and fixed.** Every launcher connected with `StrictHostKeyChecking=accept-new`: the key a node offered on the first connection became its key for good, and a recycled address could hand a new machine to a host the operator never pinned (finding F-029 of the 2026-10-17 review). GOTCHAS 68 is the opposite trap, the old keys left in `known_hosts`, and the cloud installers answered it with `ssh-keygen -R`, which forgets a key and verifies nothing. Both were true at once: the scripts forgot the old machines and then trusted the new ones on sight.

Fixed: `lib/hostkeys.sh` fills a per-run known_hosts file before the first connection, from a channel the connection does not cross. On GCE the guest agent publishes the host keys as guest attributes through the authenticated API. On AWS cloud-init prints the fingerprints to the console, and the keyscan of the node is accepted only when its fingerprints are exactly those. A mismatch is refused at once. A console block or a keyscan that is not there yet is retried until a deadline (300 s by default), then refused with the reason. The four cloud launchers connect with `StrictHostKeyChecking=yes` against that file alone. `install.sh` and `deploy.sh` (servers the operator brought) take `SSH_KNOWN_HOSTS=<file>`, which makes every connection strict; without it they keep `accept-new`, as before, and print each key they accepted with the line that pins it, so nothing is accepted in silence.

**What it does not cover.** The launchers were not run against a cloud: that costs money and was not started. The parsers were written from the documented output fields, and the real output of `get-guest-attributes` and of the console block has not been read from a live instance, so the first live run is the test. The image distribution from the builder to its peers used `ssh -o StrictHostKeyChecking=no` in `deploy.sh` and in both cloud deploy scripts. That was the one place the cluster still trusted a host on first use. It is now checked against a peer file the launcher wrote over its verified connection: each peer under its public and its private address, with the verified key, and `StrictHostKeyChecking=yes`. The gate proves the option is gone from every tracked script and that the file is written first; it does not prove a live peer answers with that key.

Gate: `scripts/hostkeys-are-verified.sh` (invariant 61), with stubbed clouds and real `ssh-keygen`.

## 140. A cluster secret was an argument of the process that carried it, on the local ssh and on the node's shell

**Ours, and fixed.** The installers built `kubectl create secret ... --from-literal=password='$PW'` inside an ssh command string, so every plane credential sat in the argv of the local `ssh` and of the remote shell for as long as the command ran (finding F-015). The same was true of the k3s cluster token (`K3S_TOKEN='...' sh -s - server`), the Hetzner token (a firewall script's environment set on the remote command line, and `--from-literal=token=` in a Secret), the console bearer (a curl header on the command line), the IMDSv2 session token (curl's header, on the node), the GitHub clone URL with the token in its user info, the tunnel's TLS private key (a `--from-literal` argument that carries a whole PEM), and the operator's `--token` flag passed from `deploy.sh` to `install.sh`.

Fixed: each secret is the first line of stdin, or a manifest on stdin. `lib/secret-doc.sh` builds the Secret manifest, base64 per value, and its values are arguments to a shell function, which runs no process. `kubectl create -f -` or `patch --patch-file /dev/stdin` takes it. The k3s and Hetzner tokens are read by the far shell (`IFS= read -r`) and exported before the command that needs them. Bearers are read by `curl --config -` or a process substitution, and the clone uses a credential helper with the URL bare. The `--token` flag became an environment variable.

**What it does not cover.** The gate reads text and proves no line puts a value on argv; it does not see what a process writes to its environment or its log. The `StrictHostKeyChecking=no` of GOTCHAS 139 is not an argv question and is not closed here.

Gate: `scripts/no-secret-on-argv.sh` (invariant 60). Red first on the unfixed tree: the gate found the sites listed above before any of them was changed.

## 141. A pod with a signed, pinned image is admitted while the policy controller that already verified it keeps running with Sigstore cut off, and a fresh controller refuses it

**Upstream.** Measured on kind v1.37.0 with policy-controller v0.15.1 (`evidence/verified-images-kind/sigstore-unreachable-output.txt`, produced by `evidence/verified-images-kind/sigstore-unreachable.sh`). Egress from the controller's namespace was cut with a NetworkPolicy that allows DNS and the API server only, and step 0 of the script shows that this CNI enforces that policy. A new pod with the signed TAIPANBOX image was admitted, from the controller pod that had verified the same digest before the cut. Once that controller was restarted, the same image was refused, with a webhook timeout (`failed calling webhook ... context deadline exceeded`), and so were a signed digest the controller had not verified before and an unsigned TAIPANBOX image. The controller's log names the cause: `failed validSignatures for authority authority-0 with fulcio for ghcr.io/...: Get ...`, the signature fetch that the cut blocks.

The reading is that the running controller holds its verification results in memory, so a digest it has already verified needs no network until the process restarts. This is inferred from the four outcomes; the cache, its key and its lifetime were not read from the controller's source, and the lifetime was not measured.

Fail closed still holds for a fresh controller, and for every digest that was not verified before the cut. A cut that begins while a controller is running leaves the verified digests admitted for as long as that process lives, which is the window the admission step should be judged on. Nothing was changed for this, as asked.

**What it does not cover.** The Sigstore outage was simulated by cutting the controller's egress in one namespace, not by an outage of Sigstore. The cut was checked by a probe in that namespace: in the recorded run ghcr.io was unreachable and the controller's signature fetches failed, but tuf-repo-cdn.sigstore.dev answered the probe. An earlier run of the same script had refused that host, and the difference was not investigated; so the cut is established for the registry, not for every Sigstore host. The cut's effect on pods in other namespaces, and on a controller whose pods are rescheduled rather than restarted, was not measured. The run is on kind, not on a k3s node.

## 142. vouchryx refuses to start with no upstream issuer and no enrolled agent, so a default install that drops the IdP starts nothing

**Ours, meeting a platform fact.** vouchryx's config requires `VOUCHRYX_TRUSTED_ISSUERS` unless `VOUCHRYX_AGENTS` enrols at least one agent (vouchryx v0.6.0, `internal/config/config.go`). Until 2026-10-19 this launcher kept vouchryx out of the default install, and `54-delegation.yaml` required the trusted-issuers ConfigMap, so no default install could issue an agent token at all. Making the plane default without an IdP would have crashed it at start with that message.

Fixed: the default install enrols one agent, the operator's own, at deploy time. `lib/vouchryx-mint.sh` writes the registry ConfigMap `vouchryx-agents` (one line, the digest of the enrolment key, written to `agent-enrol-key` with mode 0600), and the trusted-issuers ConfigMap and the workload issuers become optional. The registry is required, because it is the thing that makes vouchryx start.

Two traps for the next change. A registry that `agent-tokens/up.sh` writes replaces the whole ConfigMap, so an operator who enrols a second agent must include the first. And the enrolment key is a secret on the deploy machine: it is never in a manifest, and the gitignore names it.

`scripts/vouchryx-runs-agents-only.sh` checks the default apply set, that the IdP inputs stay optional, and that the deploy mints the keys and the registry. Teeth in `scripts/gates-have-teeth.sh`.

## 143. A static key that worked before the door required agent tokens stops at the gateway, with a 401 that names no list

**The stack's own contract.** With `TOKENFUSE_AGENT_TOKENS=require`, tokenfuse admits a static client key only when its key id is named in `TOKENFUSE_AGENT_TOKENS_STATIC_KEYS` (tokenfuse v1.19.0, invariant 138). A caller holding a valid key that is not on the list is refused `401 agent_token_required`, and the body does not say which list or why. The list is the decision: a key left off it is a client that now needs an agent token.

Set on this launcher: `felyx`, `agents`, `drills`, `costcrew` and `broker` on the gateway, and `broker-caller` on the broker, each with its reason beside it in `manifests/10-planes.yaml` and `manifests/52-tokenfuse-mcp-broker.yaml`. The operator's own additions go in the ConfigMap `gateway-static-keys`, read at start, so they take effect on a rollout of the gateway. The gateway refuses to start if a listed id is not in its client keys (tokenfuse v1.19.0 Upgrade item 6), and the broker refuses the same way against `TOKENFUSE_MCP_KEYS`, which is why `agents` is not on the broker's list. Since invariant 85 the gateway also lists `drills-broker` and `broker-caller`, the broker lists `drills-broker` beside `broker-caller`, and each key on the broker's list is a gateway key of the same id (entry 163).

The check that keeps this honest is `scripts/static-keys-are-named.sh`, which refuses a list id the stack does not mint and a listed id without a reason.

## 144. A kubectl patch on the gateway's key set could not be reverted by apply, and the JWKS now comes from an init container instead

**Ours.** Before this release the gateway's delegation door was added by `kubectl patch --patch-file` (GOTCHAS 113 and invariant 24), so `apply -k` did not remove it and a rollback needed its own unpatch file. The agent-token door had the same shape, with a key set fetched by `delegation/up.sh` through a port-forward and written to a ConfigMap.

Fixed: the door is a manifest value now (`10-planes.yaml`, `52-tokenfuse-mcp-broker.yaml`), and the key set is fetched at pod start by an init container from `http://vouchryx:4310/.well-known/jwks.json`, into a memory volume. The fetch is over the Service, admitted by the NetworkPolicy in `54-delegation.yaml` from the gateway and the broker alone, where the port-forward was not. The trust is the same as wardryx's poll of the same URL (invariant 63): the key set is public, and the policy in the cluster decides who may reach it. A key rotation in vouchryx needs the pods restarted, which the key set's own refresh does not do for the gateway.

Sources: `manifests/10-planes.yaml`, `manifests/52-tokenfuse-mcp-broker.yaml`, `manifests/54-delegation.yaml`.

## 145. On EC2 every line of the host key fingerprint block carries cloud-init's syslog prefix, and the console parser read no fingerprint

**Ours, and fixed.** The first live AWS run of the out-of-band host key check (GOTCHAS 139) refused all three nodes of a fresh cluster before connecting to any. Measured 2026-10-19 on 3 x m7i.xlarge in eu-central-1 (Ubuntu, cloud-init): `aws ec2 get-console-output` prints the block as `<14>Oct 19 17:25:04 cloud-init: 256 SHA256:... root@ip-... (ECDSA)`, one syslog prefix per line, BEGIN and END lines included. The parser took the second field of each line as the fingerprint, which on that shape is the month, so it read none and refused every node as a mismatch. A keyscan of the node from outside matched the console's three fingerprints exactly. The refusal was the safe outcome (nothing was connected to, nothing written) and it stopped the deploy.

Fixed: `hostkeys_console_fingerprints` in `lib/hostkeys.sh` removes that prefix only in its exact shape and only when the program is `cloud-init`, then reads a line only when it is exactly `<bits> SHA256:<base64> <comment> (<TYPE>)`. A fingerprint printed under another program's prefix is not read. Matching `SHA256:` anywhere on the line would also have worked on this instance, and was not done: anything that can write to the console could then supply the fingerprint the check trusts.

Gate: `scripts/hostkeys-are-verified.sh` cases D2 (the live shape is read) and D3 (another program's line is not), red first on the old parser (D2 refused, rc 2); two teeth cases in `gates-have-teeth.sh`.

## 146. GCE published no host keys, because the Terraform never turned guest attributes on

**Ours, and fixed.** The first live GCP run of the out-of-band host key check refused all three nodes at the 300 s deadline: "no SSH host keys in the guest attributes". Measured 2026-10-19 on 3 x e2-standard-4 in europe-west3-a: `gcloud compute instances get-guest-attributes --query-path=hostkeys/` answered HTTP 404, and the instance metadata had no `enable-guest-attributes`. The guest agent writes the `hostkeys/` attributes only when that key is `TRUE`, and `cloud/gcp/main.tf` never set it. Setting it on a running node did not publish keys within about four minutes; on nodes created with it, all three key types (ecdsa, ed25519, rsa) were published about 30 s after boot. The refusal was the safe outcome: nothing was connected to.

Fixed: `enable-guest-attributes = "TRUE"` in the node metadata. Gate: `scripts/hostkeys-are-verified.sh` case N, which counts the instance resources in `cloud/gcp/main.tf` and requires the key on each; one teeth case.

## 147. gcloud prints each guest attribute as an object whose key is the key type, and the GCE parser looked only for whole key lines

**Ours, and fixed.** With guest attributes on (GOTCHAS 146), the second live GCP deploy of 2026-10-19 still refused all three nodes with "no SSH host keys in the guest attributes", although `get-guest-attributes --query-path=hostkeys/` now listed three keys per node. `gcloud ... --format=json` prints a list of objects `{"namespace": "hostkeys", "key": "ssh-ed25519", "value": "<base64>"}`: the type is the key and the base64 is the value. The parser was written from the documented API shape and matched only strings that are a whole `type base64` line, so it found none. The refusal was the safe outcome: nothing was connected to.

Fixed: `hostkeys_gcp_lines` also reads an object in the `hostkeys` namespace whose key is a known SSH key type and whose value is base64 only, as `type base64`. The third deploy passed the host key step on all three nodes with nine key lines. Gate: `scripts/hostkeys-are-verified.sh` case E2, red first on the old parser with the live run's own refusal text; one teeth case.

## 148. The EC2 console text ends every line in CRLF, and 1.5.1's parser read no fingerprint again

**Ours, and fixed.** The 1.5.1 deploy on the same three m7i.xlarge nodes refused them again at the host key step, nine seconds in, before connecting to any (2026-10-19). `aws ec2 get-console-output --query Output --output text` returns the console with a carriage return before every newline (702 of them in that capture). After the syslog prefix of GOTCHAS 145 was removed, the last field of each fingerprint line was `(ECDSA)\r`, which the strict line shape does not accept, so again no line was read. The 1.5.1 test fixture had the prefix but not the CRLF, because it was written from the lines as a terminal shows them rather than from the bytes. The refusal was the safe outcome: nothing was connected to.

Fixed: `hostkeys_console_fingerprints` removes every carriage return before anything else. On the captured live console of that instance the function now returns three fingerprints, equal to the keyscan of the node. Gate: `scripts/hostkeys-are-verified.sh` case D4, whose fixture carries the prefix and CRLF ends; one teeth case.

**The lesson kept here.** A fixture for a parser of outside output is built from the captured bytes (`od -c` or a byte count of `\r`), not from what a terminal displays.

## 149. A command substitution in the agent's command string ran its own ssh, which ate the token and the k3s script from the pipeline's stdin

**Ours, and fixed.** The first live GCP run of 2026-10-19 (stack-k8s v1.5.0, one server and two agents) brought up the server and Calico, then waited on Longhorn: neither agent had joined, and the deploy printed `== k3s agent: <ip>` for each and nothing else. The agent loop sent the cluster token and the k3s install script on the stdin of `... | su_ "$n" "sh -c \"IFS= read -r K3S_TOKEN; ... sh -s - agent --node-name '$(node_name_of "$n")' ...\""`. `node_name_of` runs `ssh ... hostname`, and bash runs that substitution while it builds the arguments of the outer ssh, after the pipe is connected, so the inner ssh inherited the pipe and read the token and the script. The outer command then read an empty token and `sh -s` read no script, and both exited 0. The same pipeline run by hand on a node, with nothing else reading its stdin, installed the agent. The server-join loop never had the fault: it reads the name into `JOINED_NAME` before the pipeline. The fault arrived with the token's move to stdin (GOTCHAS 140), which no gate here could see, because a single-node kind run joins no agent.

Fixed in the three installers: the name is read into `AGENT_NAME` before the pipeline, and each agent is waited for by that name, with a stop after 200 s that says it did not register. Gate: `scripts/stdin-is-read-once.sh`, red first on the unfixed tree with six problems; five teeth cases.


## 150. idryx loads tokenfuse.ndjson at start, but the gateway creates that file only on its first call, so idryx restarted until traffic arrived

**Ours, and fixed.** On the GCP live run of 2026-10-19, idryx restarted three times with `read tokenfuse.ndjson: no such file` while the rest of the stack came up. idryx's Deployment starts with `--load tokenfuse:/var/lib/stack/events/tokenfuse.ndjson`, and the gateway (tokenfuse, a Rust binary) creates its event stream when it writes the first event, not when it starts. On a cluster with no call through the gateway yet, the file does not exist, idryx exits, and the pod restarts. Invariant 59 precreates the streams of the Go writers, and this writer is not one of them, so nothing made the file.

Fixed in the gateway pod: an init container `precreate-streams`, busybox pinned by digest, runs as the gateway's own uid 10001 and creates `tokenfuse.ndjson` only when it is absent, with `umask 027`. The file is therefore 0640 in group 10001, the gateway's own fsGroup, and idryx's read path is unchanged. The gate `scripts/stream-files-are-precreated.sh` has a row for the gateway, and `scripts/gates-have-teeth.sh` has five cases for it: the init removed, the wrong file, a root uid, a wrong group and a wider umask.

Not run on a cluster. The gate and its teeth show the manifest creates the file; that idryx now starts on a fresh volume with no traffic is what the next live run has to show.

## 151. The record-seal's fallback exited 0 whenever `trailryx-node read --pack` failed, so a pack that never sealed read as a quiet night

**Ours, and fixed.** The record-seal command ran `trailryx-node read --pack` and, on any failure, printed "nothing sealed here to pack yet" and exited 0. The fallback was written for one case, an empty ledger, and it caught every other failure too: a permission error on the records volume, a signature that could not be read, a pack that could not be written. The job then reported Complete with nothing sealed, the same shape as GOTCHAS 90. Found while wiring the Keyryx witness (invariant 70), where the one way to fail was the one this fallback hid.

Fixed in `manifests/40-routines-and-secrets.yaml`: the command keeps trailryx-node's output and status. Only the line trailryx-node prints for an empty ledger exits 0, and that run does not verify. Any other failure exits with trailryx-node's own status and prints its reason. The gate `scripts/record-seal-fails-closed.sh` runs the script under stand-in binaries, and five cases in `scripts/gates-have-teeth.sh` cover it. On the unfixed manifest the gate failed on a failed pack that exited 0.

Not run on a cluster. The empty-case line is trailryx-node v1.4.0's wording, read from its tag, not from the image. A later release that changes the wording makes the job fail loudly until the gate and the manifest carry the new line.

## 152. The record seal could not read the witness's attestations: keyryx wrote them 0600 under the witness's uid, so the attestation read stayed withheld

**Ours, and fixed.** keyryx v0.1.1 wrote each attestation with `os.CreateTemp`, which is mode 0600, owned by the witness's uid 20100. The record-seal runs as uid 10001, so `trailryx-node read --pack` could not open the file. The variable `TRAILRYX_WITNESS_ATTESTATIONS` could not be set without every pack failing, so the read was left out and the wiring stayed half done. Found while wiring the witness (invariant 70).

Fixed in v1.6.1: keyryx v0.1.2 writes attestations 0640 in 0750 directories, and the witness and its root-key-copy init run as group 10001, the record plane's group. The record-seal reads only the attestations directory, read only, through `TRAILRYX_WITNESS_ATTESTATIONS`. The gate `scripts/keyryx-witness-shares-the-record.sh` holds the group, the mount and the variable, and its teeth cases cover each.

Not run on a cluster. Attestation files that v0.1.1 wrote keep mode 0600, because the witness does not rewrite earlier roots; keyryx's v0.1.2 notes give the one-time `chmod` the witness's account must run for them. Whether a pack that meets such a root reports it as unattested is not measured here.

## 153. The Keyryx policy declared trailryx-root as ES256, which trailryx-node cannot pin: its key is P-384

**Ours, and fixed.** `keyryx/policy.json.tmpl` declared trailryx-root as ES256 from v1.6.0 on. trailryx-node v1.5.0 signs under a P-384 key only, named by its RFC 7638 thumbprint (`docs/releases/v1.5.0.md` in the trailryx repository), so no pin could name a key custody published for trailryx-root. The seal would have refused to start. Found while writing the pin (invariant 73), before any cluster ran it.

Fixed in v1.6.1: trailryx-root is ES384, and `keyryx_pin_trailryx_kid` pins the kid of that key. Not run on a cluster: whether custody mints the ES384 key for an existing install without a rotation of `keyryx-root` is not measured here, and the launcher refuses rather than guesses if the set has no ES384 key.

## 154. The cloud launchers applied the Felyx model patch whenever a provider key was given, so the copilot moved off its configured model without anyone choosing that

**Ours, and fixed.** `--anthropic-key-file` gave the gateway its provider key and then applied `manifests/55-copilot-cloud.yaml`, which sets Felyx's model to `claude-sonnet-5`. The launchers' default model is `claude-haiku-4-5`. A run that gave a key therefore moved the copilot to a larger, metered model it was never asked to use: the flag was about the key, not the model. The step's own comment called it opt-in, which it was not. Found while reviewing the copilot path for 1.6.1.

Fixed in v1.6.1: both cloud launchers keep the configured model and apply nothing to the copilot. `manifests/55-copilot-cloud.yaml` is applied by hand by an operator who has chosen the larger model, and it is metered on that key's account. Not run on a cluster: the model a console reports after a deploy with a key is read from the live Deployment, not measured here.

## 155. A record-seal Job made before `keyryx/down.sh` kept its pod affinity to the witness, so once the witness was gone its pod could wait Pending and Forbid held back every later seal

**Ours, and fixed, meeting a platform fact.** A Job keeps the pod template it was made from: unpatching a CronJob changes the Jobs it makes next, never the ones it already made. `keyryx/record-seal-patch.yaml` gives the record-seal's template a required pod affinity to `app: keyryx-witness`, and `keyryx/down.sh` unpatched the CronJob and then deleted the witness. A record-seal Job made before the unpatch, whose pod had not started or was made again (a pod that is evicted or deleted, on a node drain for example), then waits Pending for a witness that no longer exists, and `concurrencyPolicy: Forbid` (`manifests/40-routines-and-secrets.yaml`) keeps the CronJob from starting any later seal while it is active. The record stops being sealed, and no step reports it. Found by a review of v1.7.0, not hit on a cluster.

Fixed: `keyryx_remove_settle`, which `keyryx/down.sh` and `--without-keyryx` both run, calls `keyryx_release_seal` right after the record-seal unpatch. A record-seal Job that has not finished and still carries the Keyryx wiring is let finish while one of its pods runs, for `KEYRYX_SEAL_WAIT` seconds (300 by default); then every such Job is deleted with its pods (`--cascade=foreground --wait=true`), and the Jobs and pods are read again, so a seal still bound to the witness, or a Pending pod with the affinity, stops the run before anything of Keyryx is deleted. A seal that had not started loses nothing: the next scheduled run reads every event file again. The gate `scripts/keyryx-off-leaves-nothing-bound.sh` runs `keyryx/down.sh` and the opt-out against a stand-in kubectl (invariant 76). On the unfixed tree it failed thirteen times. Not run on a cluster: how long a real seal runs, and whether 300 s is enough for it, are not measured.

## 156. A cluster read inside `[ -n "$(kubectl get ...)" ]` swallowed its own failure, so a failed read skipped `keyryx/down.sh`'s rollout wait and the reader's findings patch with exit 0

**Ours, and fixed.** `set -e` does not stop on a failed command substitution inside a test's argument: the substitution's output is empty and the test reads it as "not there". `keyryx/down.sh` read each Deployment it waits on that way, so a read that failed (an API server that did not answer) skipped the rollout wait and went on to delete the witness. `keyryx_patch_reader` in `lib/keyryx-install.sh` ran `get deployment` with every error sent to `/dev/null`, so the same failure printed "not installed" and left the console or heraldyx without the witness's findings. Found by the same review.

Fixed: both read into a variable with `--ignore-not-found -o name`, which prints nothing for an object that is not there and fails on any other error, and a failed read stops the run with the read it could not make, the shape `keyryx_unpatch` already had. `scripts/keyryx-off-leaves-nothing-bound.sh` fails the read on purpose in both places (invariant 76).

## 157. A `gates` check that took 14 to 18 minutes was runner queue time: the jobs sat unstarted, and the check's own work took the usual four

**Platform.** On 2026-10-28 the `gates` workflow took 14 min 34 s to 18 min 15 s on three runs (40735634829, 40738464522, 40739414968), against 3 min 47 s to 4 min 37 s on three earlier ones (40283711030, 40283252705, 39451814175). The jobs ran as long as before, a teeth shard 171 to 249 s. What grew was the wait for a runner: 46 to 459 s before a job started, and 329 to 383 s before the last job, `gates`, which is queued only when the others end and so waits for a runner a second time. Every repository in the account draws on one pool of hosted runners, and several sessions were pushing at once. Nothing in this repository's job order, setup or step lengths explains it, and a plan to shorten the check by reordering its jobs would have changed nothing.

Read it from the jobs, not from the run's total: `gh api repos/TAIPANBOX/stack-k8s/actions/runs/<id>/jobs` gives `created_at`, `started_at` and `completed_at` for each, and `started_at - created_at` is the wait. What this repository can do about the part it owns is in the same change as this entry: six teeth shards instead of four (invariant 49), and kubeconform restored from a cache rather than compiled in every job. What it cannot: the queue itself, and the second wait of the last job. Running `gates` from the start and polling the other jobs would remove that wait, and was not done, because it holds a runner idle for the whole run in the pool that is short of them.

Cancelling a pull request's superseded run (`concurrency` with `cancel-in-progress`) was tried and left out. It would free the runners the old run holds, but the replacement run waited 109 s to start (run 40760497785 created 20:07:53, its jobs 20:09:42, on 2026-10-28, with the pool idle), because the old run has to finish cancelling first and its `gates` job, which runs under `if: always()` so that a cancelled shard reads red and not as a skipped check that counts as passing, needs a runner of its own to do that. On a queue that wait is longer, so the head that was just pushed would be the one to pay.

@decided 2026-12-09, paraphrased: every pull-request workflow in the estate cancels its superseded run, and this repository is no exception. The 109 s above is now the accepted price, set against an old run that holds eight or more runners for four to fifteen minutes on a pool capped at twenty concurrent jobs. On that day 33 runs sat queued across the account, most of them on heads already replaced. `gates` keeps `if: always()`: switching it to `if: ${{ !cancelled() }}` would remove the wait, and would also let a run cancelled by hand on the current head skip the required check, which then reads as passing. The block is held by estate-gates C30.

## 158. `manifests/30-network-policy.yaml` read as the governance rule "enforced per packet", and the namespace it governs holds no agent

**Ours, and fixed.** The header of the file called itself "the governance story told at the network layer: the same 'an agent may do only what it was granted' rule the PDP enforces per call, enforced per packet". Every NetworkPolicy in it is in `agent-stack`, which holds the stack's own planes and no agent workload; the agents a customer runs sit on their own machines, in other namespaces or in other clusters, and none of these objects touches them. A reader who took the header at its word left an agent unconfined. Found by estate-gates' review of the file (its gap G2.3, written 2026-08-09 and re-checked 2026-10-28), not by anything here: no gate read the prose.

The header and the README now say which side of the line the policy sits on, and `manifests/58-agent-tokens-network.yaml` is the policy written for an agent pod, with `agent-tokens/confined-agent` to put one under it and `agent-tokens/confine-check.sh` to prove it (invariant 77). Measured on k3d, 2026-11-04 (`evidence/agent-confinement-k3d/`): the labelled pod reaches vouchryx and the gateway and nothing else, DNS stays open to every pod of the namespace, and a pod of the namespace with no label reaches nothing. The header's other sentence, that k3s ships Flannel, which does not implement NetworkPolicy, was also not the whole truth: k3s's embedded policy controller enforced these objects on k3d with no Calico installed, and a cluster whose controller was off enforced nothing and was caught by the same check.

## 159. A probe run through `kubectl exec` into the first pod a label matched was killed halfway, because that pod was the previous run's and was still terminating

**Ours, and fixed.** `agent-tokens/confine-check.sh` first picked its agent pod with `get pod -l app=agent-confined -o jsonpath='{.items[0]...}'`. A run straight after another's cleanup picked the old pod: `kubectl delete -k` returns when the Deployment object is gone, not when its pods are, and the stand-in container was `sleep` as PID 1, which ignores SIGTERM, so the pod lived out its 30 s grace period and was then killed. The probes that were running in it ended with exit code 137 or `container not found`, and the check reported 4 of 17 rows as not measured. Found on the second live run of the harness; reproduced by running the check four times in a row on one cluster. Fixed three ways: the check waits for pods of the label to be gone before it applies the overlay and after it deletes it, it picks only a pod with no `deletionTimestamp`, and the overlay's stand-in exits on SIGTERM. A probe that does not run is now reported with what `kubectl` said, so a pod killed under a probe reads as that.

## 160. A gate failed on a healthy tree, and failed more the busier the machine was, because a pipe into `grep -q` reports the writer too

**Ours, and fixed.** A pull request of release notes failed `teeth (4)` with `FAIL: cloud/gcp/deploy-gcp.sh does not parse --costcrew-ceiling`, and that launcher parsed it. A re-run of the failed job passed, which is the part that hides this: the tree was never the subject. `set -o pipefail` makes a pipeline report its writer as well as its reader. `grep -q` leaves at its first match, so a writer with more to write takes SIGPIPE, the pipeline returns 141, and `if ! printf '%s\n' "$live" | grep -q x` reports that a line is missing while it is there. Text of one write cannot fail, since the writer has finished before the reader starts. Text over one buffer can, and whether it does depends on which process the machine ran first, so the rate follows the load: on the same script 1 of 300 idle and 151 of 300 beside four busy loops.

The negative form is the worse one: `! ... | grep -q bad` reads as clean when the 141 turns it around, so a refused line passes.

`grep -q x <<<"$text"` has no pipe to leave. Where the writer's status has to count, or the text is a key and must not reach a file on bash before 5.1, `command | grep -c x >/dev/null` reads to the end. `grep >/dev/null` happens to read to the end on GNU grep, and `grep -l` leaves early on a Mac's grep and not on GNU's, so neither is a thing to lean on. `scripts/no-reader-leaves-a-pipe-early.sh` (CLAUDE.md invariant 81) reads every tracked shell file and workflow step for it.

## 161. A seccomp profile in Docker's format loads on a Kubernetes node and silently loses every condition in it

**Platform.** stack-single runs the browser under `seccomp/chromium-v1.json`, which is Docker's
default profile plus three rules, in Docker's format. That format carries three keys the OCI runtime
spec does not have: `archMap`, and on each rule `includes` and `excludes`, which Docker decides per
container at start ("allow mount, setns and unshare of any namespace, but only with CAP_SYS_ADMIN").
A Kubernetes node does not run Docker. containerd reads a `Localhost` profile with `json.Unmarshal`
into the runtime spec's `LinuxSeccomp` (`contrib/seccomp/seccomp.go`, `WithProfile`), so the three
keys are dropped without a word and every conditional rule applies to every container.

**How it fails, which is not at all.** The file copied to the node as it is loads. The pod starts,
the browser renders, and nothing anywhere says the filter is wider than the file reads. Not even
the one place where two rules now contradict each other (clone3 allowed for CAP_SYS_ADMIN, refused
with ENOSYS without it) stops it: libseccomp takes both. Measured 2026-11-08 by
`evidence/browser-sandbox-k3s/run.sh` on k3s v1.36.2+k3s1 (containerd 2.3.2-k3s2, runc 1.4.2,
libseccomp 2.6.0) on Ubuntu 26.04, amd64 and arm64: under the Docker-format file the seccomp section
of the spec containerd built (`crictl inspect`) allows `bpf clone fsopen mount move_mount open_tree
setns unshare` with no condition, to a container that holds no capability.

**Fixed by** resolving the file the way Docker would for this container, and shipping that:
`seccomp/resolve.py` keeps a rule that excludes a capability, drops one that includes a capability,
keeps amd64 and arm64 with their sub-architectures, and writes plain OCI JSON. The node gets
`seccomp/chromium-v1.json`; `seccomp/chromium-v1.docker.json` is stack-single's file byte for byte,
kept so the gate can prove the first is the second resolved. `scripts/browser-keeps-its-sandbox.sh`
fails on any of Docker's keys in the node file and on any call Docker allows only with
CAP_SYS_ADMIN appearing there unconditionally.

## 162. On an Ubuntu node every container is stacked with `unconfined`, and Chromium's user namespace gets through only because Ubuntu ships a profile for Chromium

**Platform.** On an Ubuntu 26.04 node running k3s v1.36.2+k3s1, the runtime's default AppArmor
profile reads `cri-containerd.apparmor.d//&unconfined (enforce)` on a container's PID 1: a stack of
two, not the profile alone. Ubuntu sets `kernel.apparmor_restrict_unprivileged_userns=1`, and that
restriction acts on the `unconfined` half. A process in the container that creates a user namespace
is moved to the `unprivileged_userns` profile and loses its capabilities in it, so `unshare -Ur`
from a shell in the browser's container fails writing its uid_map, and the kernel logs
`apparmor="DENIED" operation="capable" profile="unprivileged_userns"`.

Chromium is not refused, and the reason is the host, not the cluster. Ubuntu ships
`/etc/apparmor.d/chromium`, `profile chromium /usr/lib/@{chromium}/@{chromium} flags=(unconfined)`
with `userns,`, and that path is where Debian puts Chromium in the browser image. When the
container executes it, the `unconfined` half of the stack attaches to Ubuntu's profile, the browser's
processes run as `chromium//&cri-containerd.apparmor.d (mixed)`, and the renderer gets its user and
PID namespaces with both seccomp filters on.

**A Localhost AppArmor profile does not change this, so none is shipped.** The runtime's default
profile with `userns,` added, loaded on the node and named in the pod, which `restricted` admits, is
stacked the same way (`taipanbox-apparmor-probe//&unconfined`), and a shell's user namespace is still
refused its capabilities. Measured 2026-11-08 by `evidence/browser-sandbox-k3s/run.sh`, amd64 and
arm64, AppArmor parser 5.0.2, kernel 7.0.0-1019-azure.

**What it costs to know.** The browser's sandbox on such a node rests on two paths agreeing: Ubuntu's
profile attaching to `/usr/lib/chromium/chromium`, and the image putting Chromium there. If either
moves, Chromium does not run unsandboxed: it refuses to start with `No usable sandbox!`, scopyx
returns that sentence on every fetch, and the browser-sandbox workflow goes red on the next change
to these files.

## 163. A static key the MCP broker admits is refused at the gateway, so every tool call with it is refused closed

**Ours, and fixed.** The MCP broker asks the gateway's tool-call check (`TOKENFUSE_MCP_TAINT_GATEWAY`, fail
closed since invariant 54) about every `tools/call`, and for a static key it asks with the CALLER's own key:
tokenfuse invariant 118, "the gateway answers a keyed caller only about its own runs", and the broker holds no
key of its own for that question by design (its own key is used only to relay an agent token). So a key the
broker admits and the gateway does not hold reaches the check and is refused 401, and the broker answers the
caller `-32004 blocked: the taint gate answered 401`. A call that names no run is refused before that, with
`blocked: the taint gate needs x-fuse-run-id`.

**How it hid.** The broker starts, its door admits the key, the secret scan still refuses a raw secret
(`-32002`, it runs before the check), and every gate here read text or ran the broker with no taint gateway.
The typed door's own `broker-caller` had been refused this way on every call since the taint gateway was set,
and the only run that crossed the check was an agent token's (invariant 54's kind evidence). Found on forge
2026-11-08 by firing mockryx v0.5.0's broker drills at the broker on 52's settings with a real gateway behind
it: the secret drill passed, and the PII drill and both steps of the tool-hold drill failed on that refusal.

**Fixed by** making each key the broker admits a gateway key of the same id and secret, `broker-caller` and
`drills-broker`, minted with the gateway's keys and copied into the broker's door (CLAUDE.md invariant 85).
`scripts/broker-drills-pass.sh` runs the drills and an agent's `broker-caller` call against the pinned
gateway, broker and wardryx, and fails when either key leaves the gateway's list.

## 164. Every plane that wrote the events bus could rename any stream on it, because the root of a Longhorn RWX volume is 0777

**Ours, meeting a platform fact, and fixed.** The planes mounted the `stack-events` claim at its root, read-write, and each made
its own stream there as its own uid, mode 0640 (invariant 59). Two platform facts made that layout weaker than it read. The root
of a Longhorn RWX volume is `root:root 0777`, and kubelet applies no `fsGroup` to it, because Longhorn's CSIDriver says
`fsGroupPolicy: ReadWriteOnceWithFSType` (on k3s's `local-path` the root is `2777` in the `fsGroup`). With no sticky bit, write
on the directory is all `rename(2)` and `unlink(2)` ask for, so any pod with the mount could rename another plane's stream away,
write its own under the name and remove the original, whatever its uid. And five planes ran as 65532, so between them the 0640
mode kept nobody out: a costcrew pod could append to `wardryx.ndjson`, the decision journal. GAPS G3.16 recorded the second half;
the run below found the first.

Measured on 2026-11-11 with `evidence/bus-per-producer-longhorn/run.sh` on k3s v1.36.2+k3s1 and Longhorn v1.7.2, in a guest on the
build machine: in the old shape, a pod as costcrew appended a forged `policy_allow` to `wardryx.ndjson`, and a pod as typryx (uid
65532, fsGroup 10001) renamed `tokenfuse.ndjson` (uid 10001) away, wrote its own and removed the original. A third fact decides how
the fix starts: kubelet makes a subPath that does not exist yet itself, as `root 0777`, even for a read-only mount, so a plane that
started before the bus was made would make it, wide open and owned by root.

**Fixed by** an owner uid no plane runs as (invariant 89). The Job `bus-owner`, uid 20000, is the only pod that mounts the claim's
root read-write; it makes `streams/` `20000:10001 2750` and each stream in it `20000:<producer gid> 0664`, and each producer runs
under its own uid and group and appends through that group. Every pod mounts `streams/` by subPath, so no path it holds leads to
the root, and waits in `bus-ready` for the owner's marker. On the same stand the layout let each producer append to its own stream,
refused another producer's append, truncate, create, rename, remove, link and chmod, refused a reader's write with the mount
read-write, and wardryx v2.6.1 (agent-stack-go v2.0.2) and tokenfuse-cloud v1.24.0 opened a stream they do not own. NFS with
AUTH_SYS carries sixteen groups (the seventeenth chgrp was refused), and the owner needs twelve.

**The owner itself, found by a review of the first version of the fix and measured.** Two directories the owner makes are
writable by a producer's group on purpose: wardryx's policy archive (group 20001) and the chain verifier's `conform/` (group
10002). The first owner script wrote its copies of the old layout through a temp file in those directories, and `cat >`, `chgrp`
and `chmod` follow a symbolic link. With `evidence/bus-per-producer-longhorn/owner-symlink.sh`: as wardryx, remove the copied
archive version and link `.copy.tmp` to `typryx.ndjson`; on its next run the owner wrote the old policy into typryx's stream (17
bytes over an empty file) and stopped on the chgrp, so the planted link turned the owner's write onto another producer's
stream. Fixed: every file the owner writes is written in `streams/`, which only it can write, given its group and mode there,
and moved into place with `mv -T`, which replaces a planted name and never follows it; the same run then leaves both streams
`20000:<producer> 0664` and empty, and the owner completes. `scripts/bus-writers-are-separate.sh` refuses a write outside
`streams/` and a move without `-T` (red on the first version, `gate-red-on-03868f9-owner.txt`).

## 165. The console image's install fell back to `npm install`, and took whichever pnpm the registry called latest

**Ours, and fixed.** `images/console.Dockerfile` copied the web lockfile as `pnpm-lock.yam[l]` and ran
`corepack enable && (pnpm install --frozen-lockfile || npm install)`. The bracket is a glob, and a glob that matches nothing is
not an error to `COPY`, so a checkout without the lockfile built on. `corepack enable` with no `packageManager` field and no
version on the command line downloads the registry's latest pnpm. And `||` turned every refusal of the frozen install, a missing
lockfile or one out of step with `package.json`, into `npm install`, which reads no pnpm lockfile and resolves every range again.
The image is published under a version tag and signed, so the same tag could name different JavaScript dependencies from one
build to the next.

Measured on 2026-11-23 with `docker build --target web` in an Incus VM on the build machine, genaryx at `cb7f779` with its
`pnpm-lock.yaml` taken out: corepack downloaded pnpm 12.23.0 (genaryx's own CI uses pnpm 11), pnpm refused with
`ERR_PNPM_NO_LOCKFILE`, and the build went on into `npm install`. That run ended only because npm crashed on its own
(`Cannot read properties of null (reading 'edgesOut')`); on another day it would have finished.

**Fixed by** invariant 93: the lockfile copied by its literal name, `corepack prepare pnpm@11.29.0+sha512.<hash> --activate`, and
`pnpm install --frozen-lockfile` alone. The same run then stopped at the COPY with no lockfile, stopped at `corepack prepare` with
`Mismatch hashes` when one hex digit of the hash was changed, and built the locked stage. `scripts/console-install-is-locked.sh`
holds it.

## 166. `git archive --add-virtual-file` ignores `--prefix`, so the release tree's RELEASE file landed outside the tree

**Upstream.** git's documentation for `--add-virtual-file=<path>:<content>` reads as though the file joins the
archive like any other, and every other member of `git archive --prefix=stack-k8s/` is under `stack-k8s/`. The
virtual file is not: its path is taken whole. The first version of `.github/workflows/release.yml` wrote
`--add-virtual-file="RELEASE:$TAG"`, and the archive held `RELEASE` at its root beside `stack-k8s/`.

Measured on 2026-11-23 before any tag was pushed, with the workflow's own line run against this repository at
HEAD (git 2.54.0 on the Mac): `tar -xzOf ... stack-k8s/RELEASE` answered "Not found in archive", and the
bootstrap's listing check (every member under `stack-k8s/`) refused the archive on both bsdtar and GNU tar 1.35
(forge). Every piped deploy of the first signed release would have stopped there.

**Fixed by** writing the prefix into the path, `--add-virtual-file="stack-k8s/RELEASE:$TAG"`, and by
`scripts/piped-tree-is-verified.sh` building its release fixture with the workflow's own `git archive` line
rather than by hand (invariant 94), so a workflow and a bootstrap that disagree about the archive go red
together.
## 167. focus-export called a binary the image does not ship, and printed "nothing to export" every hour for three months

**Ours, and fixed.** The gateway pod's `focus-export` sidecar ran `tokenfuse-gateway focus-export ...`. The tokenfuse image
ships `/usr/local/bin/tokenfuse` and nothing called `tokenfuse-gateway`; the gateway container itself runs
`/usr/local/bin/tokenfuse`. The script read any non-zero exit as an idle window and printed `focus-export: nothing to export
in this window`, so the shell's `tokenfuse-gateway: not found` never reached the log, and from 2026-08-28 every window of every
cluster exported nothing while looking like a quiet hour.

Measured on 2026-11-23 by `evidence/costcrew-focus-kind/run.sh` on kind v0.33.0 in an Incus VM on the build machine, with
tokenfuse v1.25.0: the first run, with the script printing the tool's own words instead, logged `/bin/sh: 14:
tokenfuse-gateway: not found` on every window; `ls /usr/local/bin` in the container shows `tokenfuse` alone. Every static gate
here passed, because none of them could know which names an image carries.

**Fixed by** invariant 95: the script calls `tokenfuse`, and `scripts/costcrew-reads-the-gateway-spend.sh` requires the binary
the script calls to be the one the gateway container's command names, and runs the script against a stub of that name; a
failed window now prints what the tool said.

## 168. keyryx v0.2.0 writes its announcements only into a file its own uid owns, and every file on this bus belongs to the bus owner

**The stack's own contract.** Two of our own rules meet and neither is wrong. keyryx v0.2.0 custody announces every rotation
and revocation into `KEYRYX_EVENTS`, and to keep a link planted on a shared bus from turning its append onto another file it
writes only into a regular file with one link that custody's own uid owns, and refuses anything else at start
(`internal/announce/bus.go`, `ownStream`). Here every file in `streams/` belongs to the bus owner, uid 20000 (invariant 89),
and Pod Security `restricted` forbids the root `chown` stack-single's init uses to give a stream to its writer. So the path
the briefs gave, `/var/lib/stack/events/keyryx-custody.ndjson` inside `streams/`, would stop custody on every start with
`belongs to uid 20000, not to custody's uid 20101`.

**Resolved by** invariant 97: the bus owner makes `custody/` `20000:20101 0771` beside `streams/`, custody mounts it by subPath
at `/var/lib/stack/events` (so the variable is stack-single's string), its init makes the file as 20101 in the bus group, and
heraldyx mounts `custody/` read only. The second trap in the same place: a cluster upgraded from 1.18 already has the owner's
marker, so a custody pod that waited for the marker alone could start before the new owner Job ran; kubelet would then make
`custody/` itself, as root 0777, and the owner refuses a directory it did not make, on every later run. custody's `bus-ready`
waits for `custody/` as the owner leaves it, `20000:20101:771`, as the gateway pod waits for `focus/gateway` (invariant 95).
Measured on k3s with Longhorn RWX 2026-11-26, `evidence/keyryx-custody-k3s/output.txt`.

## 169. On Ubuntu 26.04's kernel 7.0 images a container's own processes cannot signal each other under containerd's default AppArmor profile

**Platform.** Ubuntu ships `kernel.apparmor_restrict_unprivileged_unconfined=1` (`/usr/lib/sysctl.d/10-apparmor.conf`). runc
runs unconfined and without `CAP_MAC_OVERRIDE`, so its change to the container profile is converted to a stack, and every
process in the container carries `cri-containerd.apparmor.d//&unconfined`. containerd's default profile allows `signal` and
`ptrace` only to the literal name (`signal (send,receive) peer=cri-containerd.apparmor.d,`), so a container's processes are
denied signals to each other: on the AWS run of 2026-11-27 (`ami-05e5fa80bad7f28e0`, kernel `7.0.0-1018-aws`) Postgres could
not stop the server its entrypoint started (`pg_ctl: could not send stop signal: Permission denied`), `policy-db-0` stayed in
recovery and wardryx never became ready; every Go binary's SIGURG preemption was denied too
(`cloud/aws/evidence/aws-run-2026-11-27/failure-ami-20261127-apparmor.txt`). Earlier kernel 7.0 builds stacked rarely; the
reports in containerd#14485 put the change between `7.0.0-38` and `7.0.0-42`. The fix upstream is containerd#14487 (merged
2026-11-16, backported to release/2.3 in #14590 and release/2.4 in #14591), which adds `peer=<name>//&unconfined` to exactly
those two rules. As of 2026-11-27 no containerd tag (latest v2.3.7, v2.4.2) and no k3s release carries it; k3s v1.36.2+k3s1
embeds k3s-io/containerd v2.3.2-k3s2.

**Resolved by** invariant 98: containerd loads its default profile only when no profile of that name is loaded
(`contrib/apparmor/apparmor.go`, `LoadDefaultProfile`), so every installer loads containerd's own profile with the two rules of
#14487 before k3s starts, from `lib/host-runtime.sh`, and keeps it in `/etc/apparmor.d/stack-cri-containerd`, where
apparmor.service loads it on every boot. Each node first loads the profile as containerd ships it under a probe name and
signals a child from an unprivileged process in it, then does the same in the fixed profile, and the install stops if that is
still denied. Not `Unconfined` and not the sysctl: both drop confinement that the fix keeps. A cluster these installers did not make
needs the same on every node before `deploy.sh`; no manifest can give it. From this repository, as root on the node:
`bash -c '. lib/host-runtime.sh; host_runtime_script' | sudo sh -s`, and then delete the pod `policy-db-0` if it is already stuck
in recovery. The k3s of this repository's own CI runs had not been given it, and `policy-db` hung there in the same way on
2026-12-30 (kernel `7.0.0-1024-azure`); `evidence/per-agent-keys-k3s/k3s-up.sh` gives it now. Once a k3s release ships a
containerd with #14487, the host copy is the profile containerd would load itself and can be removed.

## 170. A Linux 7.0 NFS client gets EREMOTEIO listing a Longhorn v1.7.2 RWX volume, because ganesha answers its directory delegation request with OP_ILLEGAL

**Upstream.** Linux 6.19 and later ask for a directory delegation: when revalidating a directory the client appends
`GET_DIR_DELEGATION` (NFSv4.1 op 46) to its GETATTR compound (`fs/nfs/nfs4proc.c`, `should_request_dir_deleg`). The nfs-ganesha
in Longhorn v1.7.2's share-manager answers that op with `OP_ILLEGAL` instead of `NFS4ERR_NOTSUPP`; the client cannot decode the
reply and the whole call fails with EREMOTEIO (121). On the AWS run of 2026-11-27 the `bus-owner` Job, the one pod that mounts
the events claim's root, got `ls: /bus/streams: Remote I/O error` on every retry while the export on disk was whole and the
planes, which open known files by subPath, kept writing (`cloud/aws/evidence/aws-run-2026-11-27/bus-owner-rwx-evidence.txt`).
It happened on the July image as well, which also runs kernel 7.0. Fixed in nfs-ganesha 9.11 (nfs-ganesha#1385); Longhorn ships
a fixed ganesha from v1.11.3 (longhorn#13268).

**Resolved by** invariant 98: every installer sets the nfsv4 module's own parameter `directory_delegations=N`
(`fs/nfs/delegation.c`, default on, mode 0644) in `/etc/modprobe.d` and in `/sys/module/nfsv4/parameters` before k3s starts, and
the install stops if it does not read back `N`. A directory delegation is a client cache; without it the client behaves as every
kernel before 6.19 did. Moving Longhorn to a release with the fixed ganesha is the other half and a change of its own: v1.7.2 is
long out of support, and the jump touches the classes invariant 43 describes.

## 171. The launcher took peer settings vouchryx refuses, and vouchryx refuses its whole registry for one of them

**Ours, and fixed.** `lib/vouchryx-federation.sh` judged the peer settings with rules written by hand beside vouchryx's, and
two of them were wider than vouchryx's own. A peer agent's local id took upper-case letters (`agent://peer.<td>/Forge-Bot`),
while vouchryx's agent id is `^agent://[a-z0-9.-]+/[a-z0-9._/-]+$` (v0.10.0 `internal/agents`, `agentEntry`). The peer key set
was scanned as text for `"keys"` and `"kty"`, while vouchryx decodes it as JSON and refuses it whole for a key with no `kid` or
no `kty` (`internal/config/keysource.go`, `parseKeySet`), so a key with no kid, a second key with no kty and text that only
looked like JSON all passed. vouchryx refuses its WHOLE registry, or the whole workload issuer list, on one entry it cannot read:
it exits 2 with `vouchryx: refusing to start`, and since its Deployment is Recreate, nothing serves tokens, the site's own agents
included. The deploy did not wait for vouchryx after restarting it, so it ended green over the outage. Found by a review of the
same feature in stack-single, reproduced there on the v0.10.0 binary; nothing here had run it.

**Resolved by** invariant 99's widened half: the rules now mirror vouchryx's (lower-case agent ids, the key set decoded as JSON
with a kty and a kid on every key and every member agent-stack-go reads as a string a string or null, NaN refused, and a member
named twice or spelled in another letter case refused, since Go's JSON reader folds case and keeps the last); `scripts/vouchryx-reads-what-the-launcher-writes.sh` starts the pinned vouchryx image on what the
launcher writes for a corpus of hostile settings and fails when the launcher accepts what vouchryx refuses; and the settle waits
for vouchryx after a restart and compares the agents and workload issuers its start line counts with the ConfigMaps, as
`verify.sh` does, which the launchers now copy to the first node with the library it reads. A review of the first fix found
five more (a key member of another JSON type, NaN, a line break in the agents spec, a rollback after a run cut short that
restarted nothing, and a hard deadline on a vouchryx still starting); they are held by the same gates. Red first on `adcb4f9`:
`evidence/vouchryx-grammar/gate-red-on-adcb4f9.txt`, and on `9e860d4`: `gate-red-on-9e860d4-review.txt`.

Run on a live k3s cluster by `.github/workflows/vouchryx-federation.yml` (`evidence/vouchryx-federation-k3s/`, 2026-12-10): with
the library from before the fix, a deploy over a key set with no kid ended green while vouchryx refused to start on it, which
is this entry's whole shape; with the fixed library the same deploy fails, nothing is written, and the vouchryx pod keeps running.

## 172. Every key the launcher minted could speak for many agents, and nothing bounded what one leaked key could spend

**Ours, and fixed.** The cluster runs of 2026-12-10 (finding K1) read the identity map `lib/identity-mint.sh` wrote and the
gateway's settings, and found three gaps that every gate here passed. The `agents` key spoke for every id under
`agent://<td>/agents/*`, so one agent's leaked key could act as any other agent and take its policy and its budget; the
`broker` key spoke for every id under `agent://<td>/*`. No unit of the map had `budget_usd_month`, so a unit's spend had no
monthly bound, and the gateway ran with no `TOKENFUSE_KEY_RPS`, so a key could call as fast as the upstream answered. The run id
is the caller's, so a new run id per call stepped round the per-run ceiling too. With fifty keys leaked, that was a spend of
about USD 2,540 an hour at the measured price, bounded by nothing a deploy set. TokenFuse #582 (its invariant 159) closes the
gateway half: a key that names more than one agent and is not marked `"shared": true` stops the gateway at start, so the map
this launcher minted would have stopped every gateway the day that release was pinned.

**Resolved by** invariant 102: one key per agent named in `AGENT_KEYS`, bound to exactly that agent; four process keys marked
shared and narrowed (the broker's key to `agents/*` alone); a monthly budget on every minted unit and a per-key rate, burst and
concurrency on the gateway and the Bedrock door, each a setting checked before the install and kept; and the pinned gateway
loading every map in a one-shot pod before it is put in force, which also makes the launcher work on the current pin and on the
release that carries #582. The shared `agents` key is retired only when the operator says which agents replace it, because a
deploy that took it away unasked would refuse every agent that holds it. Red first on `be990b6`:
`evidence/per-agent-keys-k3s/gate-red-on-be990b6.txt`. Run on a live k3s cluster by `.github/workflows/per-agent-keys.yml`
(`evidence/per-agent-keys-k3s/`): a key naming another agent refused 403 `identity_mismatch`, a burst refused 429
`rate_limited`, the unit at its budget refused 402 `unit_budget_exceeded` whatever run id a call named; the same run deploying
main from before this change goes red on each, and the gateway of TokenFuse #582 refuses the map main minted at the preflight.
What stays open is upstream: TokenFuse does not assign a run id or bind one to a key, so the run id is still the caller's, and
the unit budget and the key's rate are what bound a caller that names a new one per call.

## 173. The tunnel came last and applied the whole stack again, so the values a launcher had just set went back to the declared ones

**Ours, and fixed.** `deploy.sh` applies `manifests/` and then sets what the operator asked for with `set env` and `patch`, because an
apply puts a declared value back (GOTCHAS 90). Its last step runs `tunnel/up.sh`, and `tunnel/kustomization.yaml` listed `../manifests`
to have a console to patch, so the whole stack was applied a second time, after every one of those values. The deploy had printed each
as set, and nothing was red at the end but what `verify.sh` had already looked at, one step earlier. `tunnel/up.sh` run by itself, weeks
later, did the same.

`scripts/deploy-flags-agree.sh` existed for exactly this order and had looked at the tunnel: it counted the launchers' own applies and
set this one aside, because "the tunnel overlay carries no trust domain". A kustomization carries what it is built on. Found in the
review of stack-k8s#315, which had just taught the same script to keep one object, the policy file, out of the same apply.

**Measured** on k3s by `.github/workflows/tunnel-keeps-values.yml` (`evidence/tunnel-keeps-values-k3s/`, 2026-12-22), comparing every
object in `agent-stack` before and after: the run ceiling 2.50 went back to 5.00, the firewall
from shadow to enforce, the PII scanners from mask to shadow, the trust domain from the operator's to `set-me.invalid` (every event
then refused as foreign, in silence), a Deployment scaled to zero came back, and the gateway's `traces` volume went from its claim
back to an emptyDir. What an apply does not manage stayed: the Keyryx patches, annotations, `COSTCREW_CEILING`. The same run found
two more in the script: a refused apply ended it green, hidden by `| grep -v unchanged || true`, and on a console whose origin the GCP
launcher had written as a plain value the apply was refused, so that hiding was not idle.

**Resolved by** invariant 107: the tunnel's kustomization holds its own objects, and the console is given its settings by a patch that
`tunnel/down.sh` takes back.

**Once, after an upgrade from 1.23.0 or older:** the old script put the console's tunnel settings into the annotation apply reads, so the
first `apply -k manifests/` after the upgrade still takes them off. `deploy.sh` runs `tunnel/up.sh` after its apply and puts them back; after
`deploy.sh --no-tunnel`, a cloud launcher or an apply by hand, run `./tunnel/up.sh` once. From then on they stay.
