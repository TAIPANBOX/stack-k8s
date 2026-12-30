# The agent stack on Kubernetes

The agent-governance stack on Kubernetes: manifests, images, bring-up scripts
for Hetzner, AWS and GCP, and [`GOTCHAS.md`](GOTCHAS.md), a running ledger of every trap the
deployment actually hit. On Hetzner it installs with one command:

```bash
git clone https://github.com/TAIPANBOX/stack-k8s && cd stack-k8s
./deploy.sh --servers ip1,ip2,ip3 --agents ip4,ip5 --hcloud-token <token> \
  --trust-domain acme.example
```

It asks what it needs before the long part, installs, and ends by issuing your first
WireGuard device. What each question means, the flags for automation, the signed piped
install and the pieces one by one are in [Running it](docs/running.md). For AWS and GCP,
see [`cloud/aws/README.md`](cloud/aws/README.md) and [`cloud/gcp/README.md`](cloud/gcp/README.md).

<div align="center">

<img src="assets/diagram.svg" alt="The planes couple through one ReadWriteMany event volume rather than through APIs, the console pod hosts five tools rather than being a client of four services, egress from the stack's own pods is denied by default, the agents a customer runs sit outside that namespace and are not confined by it, the gateway reaches the model provider on 443, and heraldyx, applied from its own manifest, is the mail hole: permitted only TCP 587, 465, 2525 and 25, and only to addresses outside the cluster and the private network" width="960">

</div>

## Compared with stack-up

`stack-up`'s `up.sh` runs the whole open stack on one machine in one command.
This is the same stack as a Kubernetes workload: the same binaries, the same
ports, the same wiring, expressed as manifests instead of background processes.

Nothing here is a rewrite. It is a translation, and the translation is where
the interesting part lives: putting the stack on Kubernetes forces two facts
about its architecture into the open, and both are load-bearing.

## Fact 1: the planes couple through an event log, not through APIs

On one machine that coupling is invisible, because everything shares a
filesystem:

- `tokenfuse-gateway` appends every metered call to `events/tokenfuse.ndjson`
- `wardryx` appends every policy decision to `events/wardryx.ndjson`
- `idryx` is started with `--load tokenfuse:<events file>` and builds its
  identity graph by READING that file
- the Genaryx console's bus tails the same directory

So the event directory is a shared, writable dependency of four components. On
Kubernetes that is not a detail, it is the deployment's shape: pods on
different nodes do not share a filesystem, and the default k3s storage class
(`local-path`) is `ReadWriteOnce`, one node only.

Three honest ways out, in the order a real operator would consider them:

1. **One node.** Pin the four event-coupled pods to a single node with a
   `local-path` volume. Simple, and it works, but the cluster is then a
   scheduler, not a distribution.
2. **A ReadWriteMany volume.** Run an in-cluster NFS provisioner (or Longhorn)
   and give the event directory an RWX claim. The pods spread across nodes and
   the coupling stays exactly as the code expects it. This is what the
   manifests here do, because it is the only option that is genuinely
   multi-node without touching the stack's own code.
3. **Replace the file with a stream.** The correct long-term answer: the
   event log becomes a real append-only service (or a broker) and the
   filesystem stops being an interface. That is a change to the stack, not to
   its deployment, so it is out of scope here and named as future work rather
   than pretended away.

## The events bus: one owner, one uid and one group per writer

Every stream on `stack-events` is written by one plane and read by many, so who can write a name on it is
a security property, not housekeeping. The claim's root on Longhorn RWX is `root:root 0777`, and kubelet
gives it no `fsGroup` (Longhorn's CSI driver applies `fsGroup` to ReadWriteOnce volumes only). A pod that
mounts that root can create, rename or remove any name in it, whatever its uid. stack-single closes this
with a root init service; Pod Security `restricted`, which this namespace enforces, allows no root, so the
bus here is a subdirectory with an owner of its own (CLAUDE.md invariant 89):

- **The owner.** The Job `bus-owner` (`manifests/11-bus.yaml`) runs as uid 20000, which no plane runs as,
  and is the only pod that mounts the claim's root read-write. It makes `streams/` (`20000:10001 2750`: the
  bus group may enter and read it, nobody but the owner may add, rename or remove a name), each stream in it
  (`20000:<producer> 0664`), wardryx's policy archive (`20000:20001 0775`), `conform/` beside the bus
  for the chain verifier's memory (`20000:10002 2770`), and `focus/` (`20000:10003 2751`) with
  `focus/gateway/` (`20000:20010 2775`) beside it for the gateway's FOCUS export, which only the gateway's
  `focus-export` writes and only the CostCrew console reads (CLAUDE.md invariant 95), then writes
  `streams/.layout`. It runs on every
  apply, changes nothing that is already right, and refuses a `streams/` or a stream somebody else made.
- **The producers.** Each runs under a uid and a group of its own and appends through that group: wardryx
  20001, vouchryx 20002, typryx 20005, the gateway 20010, the MCP broker 20012, the control plane 20013,
  verdryx-slo 20020, the console 20030, the drills 20040, the chain verifier 10002, costcrew 10003 (the
  numbers stack-single gives them, where it has one). No producer carries another producer's group.
- **Everybody else.** Every pod mounts `streams/` by subPath at `/var/lib/stack/events`, so the paths the
  planes and readers already use did not move, and no path a pod holds leads to the root. Readers mount it
  read only and are in group 10001. Each pod waits first in an init container, `bus-ready`, that mounts the
  root read only and waits for the owner's marker: kubelet makes a subPath that does not exist yet itself,
  as `root 0777`, and a plane that started first would make the bus wide open.

Measured on 2026-11-11 on k3s v1.36.2 with Longhorn v1.7.2 (`evidence/bus-per-producer-longhorn/`): in the
layout before this one, a pod as costcrew appended a forged line to `wardryx.ndjson` and a pod as typryx
renamed the gateway's stream away and put its own in its place. In this layout each producer appends to its
own stream, and another producer's append, truncate, create, rename, remove, link and chmod are refused; a
reader cannot write even with the mount read-write; wardryx v2.6.1 and tokenfuse v1.24.0 open a stream they
do not own. NFS with AUTH_SYS carries sixteen groups of a process and the owner is in twelve, so the table
has room for four more producers. `scripts/bus-writers-are-separate.sh` holds the layout, and
`security-tests.sh` asks a live cluster the same question.


How to upgrade a cluster that already runs on the older layout is in
[Upgrading the bus layout](docs/events-bus.md).

## Fact 2: the console is not a client of four services, it is a host of five tools

The Genaryx console reaches the money, policy and identity planes over HTTP,
so those are ordinary `Service` objects. But it reaches four more tools by
EXECUTING them:

| Tool | How the console uses it |
|---|---|
| `qryx` | shells out to scan a path for crypto (`GENARYX_SCAN_TARGET`) |
| `verdryx` | shells out to read and run quality evals against `verdryx.db` |
| `engram-mcp` | speaks MCP over **stdio** to a child process |
| `mockryx` | shells out to fire the hostile drills at the gateway |

A sidecar container cannot be another container's stdin. So these four are not
pods: they are binaries that must exist **inside the console image**. That is
why the console image is a four-language build (Rust console, Go qryx and
mockryx, Python verdryx and engram) rather than four Deployments. Since 1.19.0
the image is genaryx's own release, `ghcr.io/taipanbox/genaryx:v0.2.0`, built,
smoke-tested and signed by genaryx's release workflow and pulled here by digest;
this repository no longer builds a console (`console-image.yml` and
`images/console.Dockerfile` are gone).

Two more binaries sit in that image, and they are not tools in this table:
`wardryx` (for `replay`) and `tokenfuse` (for `backtest`) are the engines of the
console's policy and budget proofs, copied into the image by digest and named
by its `dev.taipanbox.engine.*` labels. `images/console-engines.json` records
those labels, and a gate holds them to the planes the manifests run (CLAUDE.md
invariant 79): wardryx is v2.10.1 in the console while the policy plane runs v2.11.0, and tokenfuse
is v1.37.0 while the gateway runs v1.38.0, both recorded lags that a genaryx
release built with the current engines closes. The
budget proof reads the gateway's calls once `./traces/up.sh` has put them on a claim both pods mount; by default they are
a pod-local `emptyDir` that no other pod can mount, and the console says that no trace is configured
([docs/gateway.md](docs/gateway.md)).

Stated plainly because it is the opposite of the obvious guess, and getting it
wrong produces a cluster where half the console's tabs are permanently empty.

## What runs, and what confines it

The planes are Deployments and Services, the policy store is a StatefulSet, the routines are CronJobs,
and several planes (notifications, the web-egress door, the FinOps console, the typed-answer plane) are
not in the default apply. The pods of `agent-stack` are default-deny; the agents you run are outside that
namespace and are not confined by these policies. The full table, what the NetworkPolicy confines and
how CostCrew is switched on are in [What runs as what](docs/accounts.md).

## Running it

One command, `./deploy.sh`, and it asks the rest. **A node builds nothing**: every image is published
at `ghcr.io/taipanbox/<name>` and pinned, so every node needs to reach `ghcr.io`. Then check the
deployment with `./verify.sh --freeze` and `./security-tests.sh`. The settings worth knowing before you
run it in front of real agents are all in [Running it](docs/running.md):

- the [run-budget ceiling](docs/running.md#the-run-budget-ceiling), the [agent firewall](docs/running.md#the-agent-firewall),
  [which models an agent may use](docs/running.md#which-models-an-agent-may-use) and [personal data in prompts](docs/running.md#personal-data-in-prompts);
- [notifications](docs/running.md#being-told-rather-than-watching), [how an agent reads the web](docs/running.md#how-an-agent-reads-the-web)
  and [the typed-answer plane](docs/running.md#the-typed-answer-plane), including
  [where the data goes](docs/running.md#typed-answers-choose-where-your-data-goes);
- [holds that wait for a person](docs/running.md#an-agents-tool-call-waits-for-a-person-until-something-grants-the-tool),
  [your own policy file](docs/running.md#your-own-policy-file) and [the on-box chain verifier](docs/running.md#the-on-box-chain-verifier).

## Keys, identities and doors

Every door asks for a credential. The gateway answers no caller without a client key, and a key may speak
only as the agent ids the identity map binds it to ([Client keys and the identity map](docs/client-keys.md)).
An agent holds its own short-lived token, which the gateway, the MCP broker and wardryx check
([Agent tokens](docs/agent-tokens.md), [delegation](docs/delegation.md#the-delegation-plane)). The gateway
holds the model provider's key and nothing else in the cluster does
([the provider key](docs/gateway.md#the-provider-key)).

Opt-in: [a second site](docs/delegation.md#a-second-site) behind one public hub entry, [Keyryx](docs/keyryx.md)
for key custody and an independent witness of the record, [closing a retained
reservation](docs/gateway.md#closing-a-retained-reservation), [keeping the gateway's trail across a
restart](docs/gateway.md#keeping-the-gateways-trail-across-a-restart-opt-in-a-billed-disk) on a billed disk, and
[the Bedrock door](docs/gateway.md#the-bedrock-door-opt-in).

## Keys stay yours

Nothing here bakes a credential into an image, and nothing here ships one.
`install.sh` GENERATES the admin bearers for the money and policy planes, the
policy store's database password and its approval secret, straight into Secrets
on your own cluster. This repo never sees them.

One of them is easy to miss because nothing in the stack uses it: the gateway's
`POST /v1/fuse/declassify` (the release valve for its agent firewall: a person
reviews a run and the taint label comes off it) is not behind the gateway's
admin key. It has a key of its own, `x-fuse-declassify-key`, and the gateway
treats it as optional, so with none set anything that reaches port 4100 can
clear a run. The installers therefore mint `declassify_key` into the
`stack-keys` Secret (the gateway reads it as `TOKENFUSE_DECLASSIFY_KEY`) and
pass it in on stdin, never as a command-line argument. Clearing a run needs it:

```bash
kubectl -n agent-stack get secret stack-keys -o jsonpath='{.data.declassify_key}' | base64 -d
```

A cluster installed before this key existed gets it the next time an installer
runs against it. Applying the manifests alone leaves its gateway pod waiting
for a key that is not there, which is deliberate: an optional key would start
the gateway with the endpoint open.

That is a correction, not a design note. The manifests used to hand out
`TOKENFUSE_CLOUD_ALLOW_DEVKEY=1`, which makes the literal string `devkey` an
admin bearer, and to leave `WARDRYX_KEYS` unset, which makes the policy plane
accept ANY bearer. On one machine that is a dev convenience. In a cluster it is
a published credential: on 2026-07-25 a pod that labelled itself
`plane: console` used it to delete a freeze, and the frozen agent resumed while
the console still displayed FROZEN (GOTCHAS 20).

The operator's own login is separate and stays theirs: one account per box, set
with `genaryx-web set-password` reading the password from stdin, stored as an
Argon2id hash on the console's volume. There is no path by which we could
issue, see or reset it.

## Layout

```
deploy.sh       THE entry point. Asks what it needs, then: install.sh, images,
                manifests, verify.sh, security-tests.sh, and your way in.
install.sh      the cluster itself: k3s, Calico, Longhorn, the storage classes,
                the cloud controller. Hetzner-specific by design.
build.sh        build images from source at :dev and import them into every
                node over ssh. Nothing needs building any more, so this is the
                escape hatch: a change that is not released yet, or a cluster
                with no way out to ghcr.io. BUILD_PLANES=1 adds the Go planes
verify.sh       prove a cluster is running this stack, not merely green
security-tests.sh  attack it: every fix below re-run as a standing check, from
                a forged pod label to the bytes in etcd. Two dozen of them, and
                the exact count varies with what a given cloud exposes
tunnel/         the operator's way in: WireGuard, TLS, and the console behind
                both. Nothing here is published; see tunnel/README.md
hub/            a second site's way IN: up.sh, add-site.sh, down.sh for
                manifests/53-hub-entry.yaml, the hub's one metered public
                entry. See docs/delegation.md
delegation/     the opt-in identity provider: up.sh, down.sh for the upstream
                issuer (vouchryx itself is in the default install). See docs/delegation.md
identity/       up.sh: the gateway's client keys and identity map, from files,
                checked by the gateway image before the cluster is written;
                mint.sh: the keys a deploy mints, for a cluster applied by hand.
                See docs/client-keys.md
tool-hold/      agents.sh: give an agent a tool, take it back, list what is
                granted. See docs/running.md
manifests/      plain YAML + a kustomization, applied with kubectl -k (no Helm).
                Only the files listed in `kustomization.yaml` are in the default
                apply. Every other manifest is opt-in, applied by a flag, a script
                or by hand: among them 45-heraldyx.yaml (notifications),
                49-costcrew.yaml (the FinOps plane), 55-copilot-cloud.yaml (a
                larger copilot model) and 60-harden-neighbours.yaml (hardening for
                the cluster's other namespaces). See docs/accounts.md
images/         one Dockerfile per language family, plus the console's mixed build
GOTCHAS.md      every trap this cost us, each with the fix that is already applied
PORTABILITY.md  the measured Hetzner baseline, and what to compare AWS/GCP on
cloud/          the same cluster on AWS and on GCP: Terraform, the installer
                differences, the teardown, and COSTS.md for what each one burns
evidence/       command output from the live cluster, not claims about it
```

## Documentation

| File | What is in it |
|---|---|
| [docs/running.md](docs/running.md) | Deploying, the flags, the signed piped install, budgets, firewall, notifications, web reading, typed answers, holds |
| [docs/accounts.md](docs/accounts.md) | What runs as what, the ports, the NetworkPolicy boundary, CostCrew |
| [docs/events-bus.md](docs/events-bus.md) | Upgrading the shared event bus from the older layout |
| [docs/client-keys.md](docs/client-keys.md) | The gateway's client keys and the identity map |
| [docs/agent-tokens.md](docs/agent-tokens.md) | Agent tokens, enrolment, one issuer per site, an agent run as a Job |
| [docs/delegation.md](docs/delegation.md) | A second site and the delegation plane (vouchryx) |
| [docs/gateway.md](docs/gateway.md) | The provider key, retained reservations, the trace claim, the Bedrock door |
| [docs/keyryx.md](docs/keyryx.md) | Keyryx on the cluster |
| [docs/status.md](docs/status.md) | The runs this was proven on, across three clouds |
| [GOTCHAS.md](GOTCHAS.md) | Every trap, each with the fix that is already applied |
| [PORTABILITY.md](PORTABILITY.md) | The measured Hetzner baseline, and what to compare AWS and GCP on |
| [HANDOFF.md](HANDOFF.md) | The operator-facing sequence |
| [docs/releases](docs/releases) | Release notes |
| [SECURITY.md](SECURITY.md) | Reporting a security issue |

## Status

Proven on a live five-node Hetzner cluster on 2026-07-25, then on six clusters across three clouds
(25 to 27 July 2026) with the same `verify.sh` and `security-tests.sh`, and run again on AWS on
2026-11-27 with stack-k8s v1.19.0. Every trap those runs cost is written up in [`GOTCHAS.md`](GOTCHAS.md),
now **173 items** (52 platform, 90 ours, 19 the stack's own contract, 12 upstream;
`scripts/gotchas-classified.sh` prints the current split). The numbers, run by run, are in
[Status](docs/status.md); releases are on
[GitHub Releases](https://github.com/TAIPANBOX/stack-k8s/releases).

## License

Apache License 2.0. See [LICENSE](LICENSE).

The node addresses in `HANDOFF.md` and `evidence/` are placeholders: those
documents are a field report from the cluster this was proven on, and that
cluster is ephemeral. Substitute your own.
