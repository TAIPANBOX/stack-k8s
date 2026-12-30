# What runs as what

| Kubernetes object | Component | Port |
|---|---|---|
| Deployment + Service | `tokenfuse-cloud` | 8080 |
| Deployment + Service | `tokenfuse-gateway` | 4100 |
| Deployment + Service | `wardryx` | 8090 |
| Deployment + Service | `idryx` | 8081 |
| Deployment + Service | `genaryx-console` (with qryx, verdryx, engram, mockryx inside) | 7420 |
| StatefulSet + Service | the policy store: Postgres behind `wardryx`, holding its approvals and its runtime policy documents | 5432 |
| PersistentVolumeClaim (RWX) | the shared event directory; the planes mount its `streams/` subdirectory | |
| Job | `bus-owner`, the bus's one owner: makes `streams/` and every stream in it on each apply, and is the only pod that can create, rename or remove a name there (see [The events bus](../README.md#the-events-bus-one-owner-one-uid-and-one-group-per-writer)) | |
| PersistentVolumeClaim | `verdryx.db`, `engram.engram` stores | |
| CronJob | four of the six governance routines that `stack-up`'s `routines.sh` installs by default, as CronJobs: crypto trend, quality drift, identity sweep (`qryx-trend`, `verdryx-drift`, `idryx-detect`), plus the record seal (`trailryx-seal`, at 5:27, last because it seals what the others did). The fifth, the chain verification, is the row below. FinOps export (`focus-export`) cannot run as a CronJob here and does not: its data lives in a per-pod `emptyDir` (GOTCHAS 81), so since 2026-08-28 it runs as a SIDECAR in the `tokenfuse-gateway` pod. Every 15 minutes it writes one FOCUS CSV into `focus/gateway` on the events claim, beside the bus, where the CostCrew console reads it (see "CostCrew, the FinOps plane"). The alternative was a PersistentVolumeClaim for the trace directory, which is a billed disk and so a spending decision rather than a fix; `drills` (`mockryx-drill`) is separate: opt-in, suspended below | |
| CronJob | `agent-conform`, the on-box chain verifier, every 15 minutes: it verifies the `prev_hash` chain of every stream on the shared bus and writes a `chain_broken` event to `agent-conform.ndjson` on the bus when one is broken. In the default apply; keeps its memory in `conform/` beside the bus on `stack-events`, so it adds no disk. See [The on-box chain verifier](running.md#the-on-box-chain-verifier) | |
| NetworkPolicy | default-deny for the pods of `agent-stack`, then exactly the paths above. It covers the stack's own pods, not agents that run outside the namespace: see "What the NetworkPolicy confines, and where your agents run" below | |
| Deployment + PVC + NetworkPolicy | `heraldyx`, the notifier. **Not in the default apply**, see [Being told, rather than watching](running.md#being-told-rather-than-watching). No Service and no port: it reads the event log and sends mail, so nothing calls it | |
| Deployment + PVC + Service + NetworkPolicy x4 | `47-scopyx.yaml`, the web-egress enforcement point. **Not in the default apply**: it opens 80 and 443 to the whole public internet on behalf of agents, which is the widest grant in the namespace and the one decision an operator most needs to have made themselves. Refuses to start without a credential, deliberately. An agent reads the web through the MCP broker, which holds scopyx's key and is the only pod `scopyx-ingress` admits: see [How an agent reads the web](running.md#how-an-agent-reads-the-web) | |
| Deployment | `48-scopyx-browser.yaml`, the same plane with a real browser, for pages that assemble themselves. **Replaces 47's Deployment rather than running beside it**, so a cluster cannot round-robin an agent's fetches between a browser and a fetcher that runs no JavaScript. Costs 267 MB of pull against 3.5 MB. Chromium keeps its own sandbox, under a seccomp profile every installer puts on every node; on a cluster no installer here built, put `seccomp/chromium-v1.json` at `/var/lib/kubelet/seccomp/taipanbox/chromium-v1.json` on each node first (its header says why) | |
| Deployment + PVC + Service + CronJob + NetworkPolicy | `49-costcrew.yaml`, CostCrew, the FinOps plane: the console and its crew CronJob `costcrew-crew`. **Not in the default apply**, and **metered once cadence is on**: see "CostCrew, the FinOps plane" below | 8321 |
| Deployment + PVC + Service | `51-typryx.yaml`, the typed-answer plane: a typed question answered with a probability, scored later against what actually happened. **Not in the default apply**: a whole plane somebody may simply not want. Backend is `stub` (free, no outbound call) unless a launcher is given `--typed-mode` (see [Typed answers: choose where your data goes](running.md#typed-answers-choose-where-your-data-goes)). Refuses to start without a credential, the same as scopyx. Its journal is on the shared `stack-events` bus | |
| Deployment + Service + NetworkPolicy x4 | `52-tokenfuse-mcp-broker.yaml`, tokenfuse's own MCP credential broker fronting typryx. **Not in the default apply, applied by the same `--with-typed` flag as 51-typryx.yaml, right after it**. Free, reaches nowhere but typryx itself, and scopyx where the operator runs it ([How an agent reads the web](running.md#how-an-agent-reads-the-web)). Refuses to start without its own credential | |
| Deployment + Service + NetworkPolicy x4 | `56-typryx-wardryx-proxy.yaml`, typryx's `wardryx-proxy`: between the MCP broker and wardryx, it adds the risk class of a pending tool call to the decision request, so a `hold_if_signal` policy can hold the call for a person. **Not in the default apply, rendered only by `--typed-risk-signal`** (off by default, refused when the typed mode is off). No claim, no journal, no ledger: it keeps no state. See [A typed risk signal](running.md#a-typed-risk-signal) | 4330, 4331 (its counters, no door) |
| Deployment + Service + PVC + NetworkPolicy x4 | `54-delegation.yaml`, vouchryx, the agent-token service. **In the default apply**, agents-only: no identity provider, its keys and its first enrolled agent minted at deploy time (`lib/vouchryx-mint.sh`). Reachable from the gateway, the broker, wardryx and the console, and from agent pods. See [The delegation plane](delegation.md#the-delegation-plane) | |
| Patch (Deployment) | `55-copilot-cloud.yaml`: a larger model for the console's copilot, Felyx (`claude-sonnet-5`), applied by hand; no deploy script applies it, and `--anthropic-key-file` leaves Felyx on its configured model (`claude-haiku-4-5`). A model switch only: Felyx already reaches Anthropic through this stack's own gateway (by its Service name, under `agent://<trust domain>/genaryx/felyx`, metered and policy-checked like any agent) with its own client key, and the gateway holds the provider key (see [The provider key](gateway.md#the-provider-key)). **Not in the default apply**: the deploy scripts apply it when they are given `--anthropic-key-file`, and every conversation is METERED on that key's account. See its own header before applying | |
| Namespace labels + NetworkPolicy x2 | `60-harden-neighbours.yaml`: Pod Security `restricted` plus default-deny ingress and egress for the cluster's `default` namespace, i.e. hardening for a namespace this stack does not own (`security-tests.sh` check 12 reports on the gap this closes). **Not in the default apply**: it changes a namespace that belongs to whoever runs the cluster, and it WILL stop anything already running in `default`. Read its header before applying | |

## What the NetworkPolicy confines, and where your agents run

The NetworkPolicies in `manifests/30-network-policy.yaml` and `manifests/58-agent-tokens-network.yaml` apply to the pods of
the `agent-stack` namespace and to nothing else. That namespace holds the stack's own planes and no agent workload.
**Your agents are not in it.** They run on your machines, in other namespaces or in other clusters, and no policy in this
repository confines them. What stands between an agent outside the namespace and the stack is the door it has to pass: the
gateway and the MCP broker require an agent token (see [Agent tokens](agent-tokens.md#agent-tokens)), which is a check on each call and not a packet filter.

What the policies do confine is the stack itself: the planes reach each other only by the paths in `30`, a pod of another
namespace reaches none of them, and in the default install the gateway is the one pod allowed out to the internet, on 443.

An agent you choose to run inside this cluster can be put under a policy written for it. Place it in `agent-stack` and label
it `taipanbox.dev/agent-token=true`; `58` then leaves it DNS, vouchryx on 4310, the gateway on 4100 and the MCP broker (`tokenfuse-mcp-broker`) on 4200, and nothing else.
`agent-tokens/confined-agent` is an optional overlay that does exactly that (it is in no default apply), and
`agent-tokens/confine-check.sh` proves it on a live cluster:

```sh
kubectl apply -k agent-tokens/confined-agent
./agent-tokens/confine-check.sh --external 1.1.1.1:443
```

Measured on k3d (`evidence/agent-confinement-k3d/`, k3d v5.9.0, k3s v1.35.5, 2026-11-04): the labelled pod opened vouchryx and
the gateway and was refused by the stack's five other services (wardryx, idryx, tokenfuse-cloud, the policy store and the
console), by a listener in a namespace with no policy, by the Kubernetes API and by an address outside the cluster, while a
pod in a namespace with no policy reached the listener and the outside address and was itself refused by every service of the
stack. The same check went red on a policy widened to all egress, on the namespace's egress isolation stripped out, on a policy
without its gateway rule and on a missing policy, and it went red on a cluster whose policy controller was off. The stack's own pods in that
run were stand-ins with the real labels and ports, generated from these manifests; no stack image ran there.

No agent opens a connection to the console or to CostCrew's console. The console admits the load balancer's network and the
tunnel, both on 7420, because that is how a person gets in. CostCrew's console admits nobody: an operator reads it through
`kubectl port-forward`, and its crew leaves files for it.

What it does not confine, said plainly:

- **An agent outside `agent-stack`**: another namespace, another cluster, a laptop. Nothing here applies to it.
- **DNS**: every pod of the namespace, labelled or not, may query the cluster resolver, and in the run the labelled pod
  resolved a name outside the cluster. A connection is refused; a lookup is not.
- **The label is the pod's own claim.** Whoever can create pods in `agent-stack` chooses their labels (GOTCHAS 20), so the
  namespace's RBAC is part of the boundary.
- **A pod of `agent-stack` that carries no label** gets default-deny and DNS only. It reaches neither vouchryx nor the gateway,
  so it is isolated and it is not an agent: nothing it could do here is allowed.

## CostCrew, the FinOps plane

CostCrew reads the bills and works out what to do about them. It is off by default and is not in the default apply. `--with-finops` on `cloud/aws/deploy-aws.sh` and `cloud/gcp/deploy-gcp.sh` applies `49-costcrew.yaml`; on Hetzner (`deploy.sh`) it is applied by hand with `kubectl apply -f manifests/49-costcrew.yaml`.

Once applied, the crew CronJob `costcrew-crew` runs every day at 05:57. Each run does only the work that the console's cadence has marked due (`-due`), and the run's ceiling is the figure set with `--costcrew-ceiling`. With cadence off, which is the default, a run exits 2, creates nothing and spends nothing.

When cadence is on and a run has work, the crew calls a model through the gateway, with the crew's own client key from the optional `costcrew-client-key` Secret, minted with the gateway's keys. The gateway holds the provider key, and the provider bills it. Without the client key the run refuses at the call and names the missing variable. An analyst hired with the OpenRouter engine is refused, because no gateway route for OpenRouter exists in this stack yet. Two caps bound each run, and the smaller one applies: `COSTCREW_CEILING`, which the operator sets in `stack-wiring` (no value ships, and the pod does not start until the key exists), and the console's own `cadence.ceiling_cents`, set at the console's `/cadence` page.

**The gateway's spend reaches the console.** The gateway pod's `focus-export` sidecar exports what the gateway priced as one FOCUS CSV, `focus-gateway.csv`, rewritten whole every 15 minutes (it writes a `.partial` file and renames it, so the console never reads half of one), into `focus/gateway` on the events claim. The bus owner makes `focus/` and `focus/gateway/` beside the bus, so no new disk is billed. The console mounts `focus/` read only and starts with `-focus-dir /var/lib/stack/focus/gateway -focus-replace-generated`: it reads the folder at start and every 15 minutes, and the first read that finds a real call replaces the generated estate it starts with. A call therefore reaches the AI pages within about 30 minutes. There is no `-focus-dir-openai`, because this launcher runs one gateway door. The trace directory is an `emptyDir`, so after a gateway restart the file holds only the calls since; the console keeps what it imported before. **Retention, stated:** the console's copy of a call lives as long as the events claim does (a pod restart or a reschedule keeps it); the raw trace lives as long as the gateway pod does, so a restart can lose the calls priced since the console last read the folder, which is up to about 30 minutes of them, and deleting the namespace deletes both. A claim of its own for the trace would close that window and is a billed disk on a cloud cluster, so it is the owner's spending decision and is not made here (stack-k8s#296). Copy the trace out of the pod before a teardown whose evidence you want to keep. A window that exports nothing keeps the last good file and prints the tool's own words in `kubectl logs deploy/tokenfuse-gateway -c focus-export`.

To switch it on, the deploy has minted `costcrew-client-key` with the gateway's keys, set the ceiling with `--costcrew-ceiling USD` on the deploy (or `COSTCREW_CEILING` in `stack-wiring`), turn cadence on and set its ceiling at `/cadence`, To switch it off, turn cadence off at `/cadence`. Every deliverable the crew writes is a draft marked live, which only a person's stamp publishes.
