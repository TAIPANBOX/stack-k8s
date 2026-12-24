# Agent tokens

An agent holds its own short-lived token, bound to a proof key, and the doors check it. The gateway and
the MCP broker require it in the default install (`TOKENFUSE_AGENT_TOKENS=require`), and a static client
key is admitted only from a named list. wardryx checks the token and its proof itself and answers 403
when the agent it is asked about is not the token's subject (CLAUDE.md invariants 54, 62 and 63).

Enrol more agents, or add an agent pod, with the registry tool. It writes the registry (vouchryx rereads it itself, no
restart) and switches nothing:

```sh
./agent-tokens/up.sh --registry agents.txt --check-only   # what it would check
./agent-tokens/up.sh --registry agents.txt                # write the registry
```

The file replaces the whole registry, so it must hold every agent, the operator's own included
(`agent://<td>/agents/operator|agents|stack|sha256:<digest>`, the digest of the key in `agent-enrol-key`,
which the deploy wrote to this machine with mode 0600).

An agent pod gets its token the way `agent-tokens/example-agent.yaml` shows: a projected service-account
token for `http://vouchryx:4310`, no Kubernetes API token, and a label, `taipanbox.dev/agent-token=true`,
which opens the two egress rules it needs (vouchryx and the gateway). It asks vouchryx for
`resource=https://vouchryx.agent-stack.invalid` (RFC 8707). A request that names no resource, or another
one, is refused, and vouchryx does not fall back to its own issuer.

A stop is one call: `POST /v1/revoke` on vouchryx with `ban:true`. The gateway and the broker poll the
revocation list every 3 s and refuse a list older than 60 s, so a stopped agent is refused at every door
within one poll while vouchryx answers.

vouchryx 1.0 is one instance per issuer: its store is locked, so the Deployment stays at one replica with the
`Recreate` strategy, and an outage while it restarts is the high availability there is. wardryx polls at the same
3 s as the two tokenfuse doors (`WARDRYX_AGENT_TOKEN_REVOCATION_INTERVAL_SECONDS`). Every operator revoke, ban, lift
and agent removal is also a line of the audit journal, `audit.ndjson` on the `vouchryx-state` claim. A site that
trusts a peer site's vouchryx writes `<peer>|unread` as its revocation line, because no carrier runs here: a
revocation at the peer does not reach this site by list (CLAUDE.md invariant 104).

**Static keys still admitted, by name.** The gateway's list is the stack's own, `felyx,drills,costcrew,broker,drills-broker,broker-caller`, each with
its reason in `manifests/10-planes.yaml`, then one `agent-<name>` per agent a deploy minted a key for (read from the ConfigMap
`gateway-identity-settings`, key `agent_key_ids`, so a deploy keeps it in step), then the operator's additions; the broker's is
`broker-caller,drills-broker`, each a gateway key of the same id. The shared `agents` key is on no list: a key that spoke for every agent
under `agents/` is retired (CLAUDE.md invariant 102). Move each client to an agent token and drop its key when you can. The operator's
additions go in the ConfigMap `gateway-static-keys` (key `operator_key_ids`, a comma list that begins with a
comma), and the gateway reads them at start:

```sh
kubectl -n agent-stack patch configmap gateway-static-keys --type merge -p '{"data":{"operator_key_ids":",claude-code"}}'
kubectl -n agent-stack rollout restart deployment/tokenfuse-gateway
```

## One issuer per site, and a peer site

Every door that takes an agent token (the gateway, the MCP broker, the Bedrock door and wardryx) and every
agent template reads the issuer from one place, ConfigMap `vouchryx-federation`, which the deploy writes from
`VOUCHRYX_ISSUER` (CLAUDE.md invariant 99). Unset, it is the issuer the last deploy wrote, else
`http://vouchryx:4310`, the in-cluster Service, which every default site shares. Two sites that trust each
other each need an issuer of their own, and each names the other as its peer, with the other's public key set:

```sh
# on the cloud (trust domain cloud.example): the forge's vouchryx is a peer, and its operator agent is
# enrolled here as agent://peer.cloud.example/edge
VOUCHRYX_ISSUER=https://vouchryx.cloud.example \
VOUCHRYX_PEER_ISSUER=https://vouchryx.forge.example \
VOUCHRYX_PEER_JWKS_FILE=./forge.jwks.json \
VOUCHRYX_PEER_AGENTS=agent://peer.cloud.example/edge=agent://forge.example/agents/operator \
  ./cloud/aws/deploy-aws.sh ...

# on the forge: the cloud is its peer, so its agents may ask for a token addressed to the cloud
VOUCHRYX_ISSUER=https://vouchryx.forge.example \
VOUCHRYX_PEER_ISSUER=https://vouchryx.cloud.example \
VOUCHRYX_PEER_JWKS_FILE=./cloud.jwks.json \
  ./deploy.sh ...
```

Each setting is kept in `vouchryx-federation`, so a later deploy that names none keeps the issuer, the peer,
its key set and its agents; `VOUCHRYX_PEER_ISSUER=none` takes the peer away. A change restarts vouchryx and
every door, and a deploy cut short before the restarts finished restarts them again the next time.

The deploy refuses, before it installs anything: a peer without the site's own issuer given with it; a peer
equal to the site's issuer or to the shared default; an issuer that is not http or https with a host of
lower-case labels, with a trailing dot or slash, with a port that starts with 0, or with userinfo, a query or
a fragment; a peer key set with no key or with a private member; and a peer agent that is not one
`<local id>=<peer subject>` pair. The peer subject is the `sub` of the peer's agent token, the forge agent's
own id. The local id is `agent://peer.<trust domain>/<name>`: peer agents are enrolled in unit `peer`, apart
from this site's agents and their budget, no gateway map names that namespace, and the Bedrock door refuses
them.

Agents reach vouchryx at `VOUCHRYX_URL` (`http://vouchryx:4310` in the cluster) and build every DPoP proof
from `VOUCHRYX_ISSUER`, both set in the agent templates, because vouchryx checks a proof's `htu` against its
issuer and not against the address it was called at. The cloud's issuer must be reachable from the forge's
agents over the network you choose: nothing here publishes vouchryx, and the forge's key set file has to
follow the forge when it rotates its key.

## An agent run as a Job

`agent-tokens/agent-job.yaml` is a template for an agent that runs once and ends: nothing applies it. Each
Job is one run. Put a run id in when you create it, and the agent sends that id as `x-fuse-run-id` on every
model call, so its budget, its trace and its FOCUS line count the run once:

```bash
sed "s/REPLACE-WITH-A-RUN-ID/run-$(date -u +%Y%m%dT%H%M%SZ)-$(od -An -N4 -tx4 /dev/urandom | tr -d ' ')/" \
  agent-tokens/agent-job.yaml | kubectl create -f -
```

The Job has one pod and no retries, so a run id is never shared by two pods; a retry is a new Job with a
new id. The agent calls `http://tokenfuse-gateway:4100`, or the Bedrock door when it runs, with Claude
Haiku 5.5 (`claude-haiku-5-5`) and no `temperature`. It holds no provider key: its credential is its agent
token, exchanged at vouchryx for the projected workload token, so enrol its ServiceAccount with
`agent-tokens/up.sh` first. Replace the placeholder image with your agent's own, pinned by digest.
CLAUDE.md invariant 101 holds the template, and `scripts/agent-job-is-one-run.sh` checks it.
