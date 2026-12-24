# A second site and the delegation plane

## A second site

Use this when a customer runs more than one site and wants ONE hub (this
cluster's tokenfuse Cloud, wardryx and policy store) with a gateway at each
site, reached with no VPN (`@decided 2026-09-26`). `manifests/53-hub-entry.yaml`
is the hub's one public entry: Caddy in front, terminating TLS with a free
Let's Encrypt certificate, exposing exactly the eight routes a remote gateway
calls and 404 to everything else, the console included. It needs
tokenfuse-cloud v1.2.0 or newer, which names a site from its own Cloud key.
One of the eight, `GET /v1/run-spend`, lets a site's gateway pick up its
runs' spend after a restart; the Cloud answers it only about that site's own
runs, and it needs a tokenfuse Cloud and gateway new enough to carry it (an
older pair keeps working, and a restarted site gateway then counts its runs
from zero, as before).

```bash
./hub/up.sh                     # applies the entry, waits for its address and
                                 # both certificates, prints the two URLs
./hub/add-site.sh acme-warehouse   # mints that site's two keys, writes
                                    # site-acme-warehouse.env
```

Then, on the site itself, set the four variables `hub/add-site.sh` wrote
(`TOKENFUSE_CLOUD_URL`, `TOKENFUSE_CLOUD_KEY`, `TOKENFUSE_WARDRYX_URL`,
`TOKENFUSE_WARDRYX_KEY`) on that site's own gateway, the same way any other
setting reaches it.

**Metered.** The entry is a `type: LoadBalancer` Service, same shape as
`50-loadbalancer.yaml`: a real forwarding rule billed hourly from the moment
it exists, created by Kubernetes rather than
Terraform, so `hub/down.sh` deletes it first, before anything else, the same
order `cloud/gcp/teardown.sh` and `cloud/aws/teardown.sh` already use for the
console's own balancer.

**What stays inside.** Every other Service in this namespace, the console
included, is unreachable through this entry: it proxies to exactly
tokenfuse-cloud and wardryx, on the eight paths named above, held narrow by
`scripts/hub-entry-is-narrow.sh` (CLAUDE.md invariant 23) rather than by
being merely unadvertised. A site's key is checked by the plane it reaches
the same way every other credential in this stack already is; TLS here is
transport, not authentication.

@measured 2026-09-26 on GCP (N2/G2): 17 of 17 outcomes in a local test with
no cloud, 12 of 12 from the public internet against a live entry.
@measured 2026-09-27 on GCP, this manifest and these scripts as committed:
`hub/up.sh` 66 s to both certificates, `hub/add-site.sh` minting a site that
then called through the hub and appeared by name on `/v1/gateways`, a second
`add-site.sh` for the same name refused, 16 of 16 from the public internet,
`hub/down.sh` leaving no forwarding rule or target pool behind. The lab's
second site was a k3d cluster sharing a home network with the operator's own
machine. Both runs measured the seven routes the manifest had then; `/v1/run-spend`,
the eighth, was added afterwards. The edge does not bind a site key to an address.

## The delegation plane

vouchryx is in the default install and runs agents-only. It issues the agent tokens that the gateway,
the MCP broker and wardryx verify (see [Agent tokens](agent-tokens.md#agent-tokens)), and it needs no identity provider to do
that. The deploy mints its signing key and its revoke key into the `vouchryx-keys` Secret, and it enrols
the operator's own agent, once, through `lib/vouchryx-mint.sh`. Both are kept on every later run.

Trusting an upstream identity provider is a separate, opt-in step, and it names its inputs in advance:

```sh
./delegation/up.sh --issuer https://idp.example.com \
                    --audience http://vouchryx:4310 \
                    --jwks-file /path/to/idp-jwks.json
```

All three flags are required and are checked before anything is applied. The script writes the trusted
issuer into the ConfigMap `vouchryx-trusted-issuers` and rolls vouchryx to read it. It also patches the
console's revoke command. `./delegation/down.sh` withdraws the trusted issuer and the console's wiring. It
keeps vouchryx, and the agents keep their tokens.

The revocation store lives on its own volume (`vouchryx-state`), so a revocation survives a pod restart.
A revocation is one call to vouchryx's `/v1/revoke`, with the bearer in the `revoke_key` of the
`vouchryx-keys` Secret. The Secret is read there, and never printed by these scripts.

Taking an agent out of the registry (`agent-tokens/up.sh` with a registry that no longer names it) ends the
tokens it holds with no restart. vouchryx reads the registry as a file (`VOUCHRYX_AGENTS_FILE`), which the
`agents-compose` container in its pod keeps equal to the two ConfigMaps' lines, and reads that file again every 5 s
(`VOUCHRYX_AGENTS_RELOAD_SECONDS`): the reread that drops the agent also puts a subject revocation for it on the list the
doors poll every 3 s. Kubelet syncs a ConfigMap into a pod on its own period, so the file can lag the edit by up to about a
minute. Measured on a real k3s cluster (GitHub-hosted runner, `per-agent-keys` run 50473092447, 2026-12-19): 72.0 s from the ConfigMap edit to the first refused new token and 75.0 s to the gateway's first 401 for a token already held, with the vouchryx pod unchanged; nearly all of it is kubelet's ConfigMap sync (vouchryx logged the removal at 71 s), the door's poll adds about 3 s. On the default per-key rate (2 a second, burst 10) the shipped `drills` CronJob met 429s where scenarios wait for 402 (`runaway-budget`, `token-flood`); `KEY_RPS=20 KEY_BURST=60` ran it with none, so set them where the drills run. A registry of no agents
is valid and refuses every agent. `up.sh` restarts vouchryx only when the workload issuer changed, which is read once at start.
An agent removed in the same deploy as an upgrade from a vouchryx older than v0.11.0 is not revoked by that start (it has no
record of who was enrolled): revoke it with `/v1/revoke` as above.

**Reachable from the gateway, the MCP broker, wardryx, the console and the agent pods only.** The
NetworkPolicies in `manifests/54-delegation.yaml` and `manifests/58-agent-tokens-network.yaml` admit port
4310 from those and nothing else.
