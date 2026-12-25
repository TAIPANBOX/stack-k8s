# Client keys and the identity map

The gateway answers no caller without a client key, and a key may speak only as
the agent ids the identity map binds it to. Without them it admitted anything
the network let in and took the agent id a caller wrote, so one agent could
speak as another and take its policy and its budget. Its reference to the keys'
Secret is not optional, so a gateway with no keys waits rather than starting
open, and the map runs strict (`TOKENFUSE_IDENTITY_STRICT: enforce`).

**Given no files, every deploy mints six process keys and one key per agent**
after it applies the manifests (`lib/identity-mint.sh`), binds each in a map, and
puts the map in force only after the gateway image the manifests pin loaded it in
a one-shot pod (a map that gateway would refuse stops the deploy, in its own words,
with nothing written). A key speaks for the one agent it names. Four process keys
speak for many agents, each marked `"shared": true` and narrowed to the agents it
serves (TokenFuse invariant 159 refuses any other key that names more than one):

| Key id | Unit | May speak as | Its secret |
|---|---|---|---|
| `felyx` | `console` | `agent://<trust domain>/genaryx/felyx`, exactly | the Secret `felyx-client-key`, which the console sends for Felyx |
| `agent-<name>`, one per name in `AGENT_KEYS` | `agents` | `agent://<trust domain>/agents/<name>`, exactly | `agent-keys/<name>` beside the deploy script, 0600 in a 0700 directory, on the machine you deployed from |
| `costcrew`, shared | `costcrew` | `agent://<trust domain>/costcrew/*`, the crew's analysts: one crew process sends each analyst's id with one key (CostCrew, v0.12.0 as pinned here) | the Secret `costcrew-client-key`, which the scheduled crew reads as its client key |
| `drills`, shared | `drills` | `agent://mockryx.local/*`, the drill's own namespace | the Secret `drills-client-key`, mounted into the suspended drill job, which sends it to the gateway |
| `broker`, shared | `broker` | `agent://<trust domain>/agents/*`, the agents whose tool calls the broker relays, and no other id | the Secret `broker-taint-key`, which the MCP broker presents to the gateway's tool-call check when it relays an agent token |
| `drills-broker`, shared | `drills` | `agent://mockryx.local/*`, and `agent://ungranted.invalid/rehearsal/*`, the id the tool-hold drill sends to be held (no grant names it) | the Secret `drills-broker-key`, mounted into the suspended `drills-broker` job; the MCP broker admits the same secret under the same id |
| `broker-caller` | `broker` | `agent://<trust domain>/typed-broker`, exactly | the typed door's caller key: the broker's `tokenfuse-mcp-broker-keys` holds the same secret under the same id. A caller under it sends `x-fuse-agent-id: agent://<trust domain>/typed-broker` in every MCP call, `initialize` and `tools/list` included; from tokenfuse v1.30.0 the broker answers a call without it, or with another id, 403 |

The last two are the MCP broker's two static callers. The broker asks the gateway's tool-call
check about every tool call with the caller's own key, so a key the broker admits has to be a
gateway key of the same id, or every call with it is refused there (CLAUDE.md invariant 85).

The trust domain is the one `--trust-domain` sets. Name your agents with
`AGENT_KEYS` (a comma list of up to 64 names, each of `[a-z0-9-]`, at most 48 characters and not starting or ending with `-`; `none` mints no agent
key), and the deploy prints each key file's path and its agent id, never the key.
Each agent then sends, on every call, `x-fuse-key: <the secret in agent-keys/<name>>`,
`x-fuse-agent-id: agent://<trust domain>/agents/<name>`, and `x-fuse-run-id`. No key,
or one the gateway does not hold, is refused 401; a key speaking as any other agent,
Felyx's included, is refused 403 `identity_mismatch`. A re-run keeps every minted key
and file; a name dropped from `AGENT_KEYS` loses its key; a moved trust domain
rebinds the map alone. On another machine, read a key back from the cluster:

```bash
kubectl -n agent-stack get secret gateway-client-keys -o jsonpath='{.data.client_keys}' | base64 --decode | tr ',' '\n' | grep ':agent-<name>$'
```

**Every key has a rate, every unit a monthly budget.** Each setting below is read
from the environment of the deploy, checked before anything is installed, and kept
in the ConfigMap `gateway-identity-settings`, so a later deploy that names none
keeps the last value. The gateway and the Bedrock door read the three limits at
start, and a deploy that changes one rolls them.

| Setting | Default | What it bounds |
|---|---|---|
| `KEY_RPS` | `2` | calls a second on one key; a call over it is refused 429 `rate_limited` before identity is checked, so it spends nothing |
| `KEY_BURST` | `10` | calls one key may make at once above its rate |
| `KEY_CONCURRENCY` | `8` | calls one key may have in flight |
| `UNIT_BUDGETS` | `console=50,agents=100,peer=50,drills=10,broker=25,costcrew=50,bedrock=100` | US dollars a month per unit; a unit past its budget is refused 402 `unit_budget_exceeded`, whatever key or run id a call names. Name only the units you change |

The drills keep these defaults too: mockryx v0.6.0 waits out a `rate_limited` 429 (the `Retry-After` it gives) and sends the same step again, so the limit is never read as a guardrail's answer and `KEY_RPS` need not be raised for `drills`.

The run id stays the caller's: TokenFuse v1.36.1 neither assigns one nor binds one
in its map, so an agent that names a new run id per call escapes the per-run
ceiling (`--run-budget-ceiling`) but not its unit's monthly budget or its key's rate.

**What a budget counts.** The gateway seeds each unit's month from the control plane
(`tokenfuse-cloud`) when it starts, so a budget counts what the unit has already spent
this month, not only what it spends after the upgrade: a cluster that has spent more than
`console=50` or `agents=100` is refused 402 from the first call after this release, until
the month turns or you raise the figure (`UNIT_BUDGETS=agents=500`). Until the seed has
arrived, a call under a budget is answered 503 `seed_pending`, so a control plane that is
down when the gateway starts holds every call that has a budget. The Bedrock door reports
to the same control plane under the same unit name `agents`, so after either gateway
restarts, each door starts with the spend of both doors in that unit: the two draw on one
month, whatever figure each door's own map carries. A door that must have a month of its own
needs its own org key, which this release does not mint.

**One unit, one pool.** Every key of an agent, and every agent that holds a token under
`agents/`, spends from the one unit `agents`. A leaked key is held to its rate and to the
unit's budget, so it cannot spend more than the unit has left, and it can leave the other
agents of the unit refused 402 until the month turns. Per-agent budgets are not minted.

**Going back.** Redeploying an older tree over a cluster that holds the keys of this
release stops at "edited by hand", because the older mint does not know `agent-<name>`.
To go back: delete the minted Secret and the map (`kubectl -n agent-stack delete secret
gateway-client-keys configmap gateway-identity-map`), then deploy the older tree, which
mints its keys again. The keys are new (every agent's key changes); `agent-keys/` holds
the old files, which stop working, and `gateway-identity-settings` is harmless and can stay.

**Upgrading a cluster that holds the shared `agents` key.** A deploy refuses to go
on, before it applies anything, until you say which agents get a key of their own:
`AGENT_KEYS=support-bot,recon ./deploy.sh ...` mints those and retires `agents`, and
`AGENT_KEYS=none` retires it with no replacement. Every other key is kept byte for
byte. The old `agent-key` file is left where it is; delete it yourself once no
agent sends it. Agents enrolled by `agent-tokens/up.sh` outside `agents/` were
covered by the broker's key until this release (`agent://<trust domain>/*`); the
broker's key now speaks for `agents/` only, so their tool calls through the broker
are refused at the gateway's tool-call check until they are enrolled under `agents/`,
or you bring your own keys and map below.

A cluster applied by hand (`install.sh`, then `kubectl apply -k manifests/`) gets
the same keys from `KUBECONFIG=./kubeconfig.yaml ./identity/mint.sh`; until then
its gateway waits for them. A cluster deployed before this release gets them on
its next deploy, and its agents are refused 401 until they send one.

**Your own units and bindings.** To give agents units, budgets or bindings of your
own, bring two files, which you, or an onboarding agent, prepare outside the
cluster. On a cluster whose keys a deploy minted, give both together: the minted
map binds the minted keys only, and once you have, the deploy leaves your keys
alone:

- **a keys file**, one `secret:key_id` per line, the line the console's Onboard
  tab prints. The key id is a bare name such as `treasury-bots`; the secret is 24
  to 256 characters of `A-Z a-z 0-9 . _ ~ + / = @ : -`. Blank lines and `#`
  comments are ignored.
- **an identity map**, TokenFuse's JSON (`units[]`, `keys[]`, `prefixes[]`,
  TokenFuse docs/20): which agent ids each key may speak as, and which unit pays.

```bash
./identity/up.sh --client-keys-file keys.txt --identity-map-file identity.json
./identity/up.sh --identity-map-file identity.json   # a new map, the keys kept
./identity/up.sh                                     # check what the cluster holds again
./identity/up.sh --check-only --client-keys-file keys.txt --identity-map-file identity.json
```

Nothing in the cluster changes until the files pass two checks. First their
grammar. Then the gateway image the cluster runs reads them in a throwaway
container with no network, on the machine you run this from, so Docker is needed
there. Anything the gateway would refuse to start on is refused, and so are three
things it only warns about: a map that configures nothing, a map that binds a key
id no secret carries, and a key the map does not bind (under the gateway's default
strict mode every call with it is refused 403). A refusal never prints a secret.
`--check-only` runs both checks and touches no cluster.

Then the keys go into the Secret `gateway-client-keys` and the map into the
ConfigMap `gateway-identity-map`, mounted read only into the gateway at
`/etc/tokenfuse/identity`. The gateway reads both only at start, and a change to a
Secret or a ConfigMap restarts nothing, so `up.sh` rolls the gateway when what it
reads has changed, and only then. `verify.sh` reports a gateway running on
anything other than what the two objects hold. Neither object is in the
manifests, so a later deploy keeps both.

Every agent sends `x-fuse-key: <its secret>`, and an `x-fuse-agent-id` its key
may speak as, on every call. Felyx sends the key in `felyx-client-key`; with your
own files, give it a line in the keys file, a binding to its id, and the same
secret in that Secret. The drills send the key in `drills-client-key`, and the broker
drills the key in `drills-broker-key`: give each a line and a binding in the same way.
Your keys file also needs `<secret>:drills-broker` and `<secret>:broker-caller`, the
broker's two static callers, because the gateway's list names both and a gateway whose
list names a key it does not hold refuses to start; a deploy on your keys without them
stops before it applies anything and says so. `broker-caller`'s secret is the one your
typed door already holds, when it has one. `docs/releases/v1.9.0.md`, Upgrade item 1,
has the commands.

The map can be turned off: delete its ConfigMap and run `up.sh` with no file,
which rolls the gateway without it. The keys cannot: the gateway requires them,
and `up.sh` refuses a run that would leave none.

```bash
kubectl -n agent-stack delete configmap gateway-identity-map
./identity/up.sh
```
