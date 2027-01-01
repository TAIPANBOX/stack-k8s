# The gateway: provider key, reservations, trail and the Bedrock door

## Closing a retained reservation

When a call reaches the model provider and the answer never comes back, the
gateway cannot know whether the provider billed it. It keeps that money
reserved, on purpose, until a person closes it with evidence: the usage the
provider reported, or its confirmation that nothing was billed. The console
asks for a passkey, then mints a short-lived token the gateway checks. Both
sides use one secret, and it is off unless you turn it on:

```sh
./closure/up.sh                     # mints closure-keys once, patches the gateway and the console
./closure/down.sh                   # reverses both patches, keeps the Secret
./closure/down.sh --delete-secrets  # also removes the Secret
```

A re-run of `up.sh` reuses the secret. It needs tokenfuse v1.9.0 or later and
console v1.1.34 or later. The images pinned here are tokenfuse v1.43.0 and, since 1.19.0, the console
from genaryx v0.4.0 (which replaced genaryx-console, last pinned as v1.14.0);
tokenfuse is later than its minimum, and an older image
ignores the setting.

## The provider key

The gateway holds your model provider's key, and nothing else in the cluster does.
Give it once, on the deploy:

```bash
./deploy.sh ... --anthropic-key-file /path/to/the/key
```

`deploy-gcp.sh` and `deploy-aws.sh` take the same flag (`--copilot-key-file`, its
older name, still works). The file is read on your machine, sent to the cluster on
stdin, and made into the Secret `gateway-upstream-key`, which only the gateway's pod
mounts, as a file it reads when it starts. The key is never printed and never a
value in a manifest. The console and the agents hold only their client keys, so a
caller that sends its own provider key is refused 401 `provider_credential_refused`
once the gateway holds one. Your agents then send their gateway key, not the
provider's: see [Client keys and the identity map](client-keys.md#client-keys-and-the-identity-map).

On a cluster you applied by hand, with `kubectl apply -k` and no deploy script, make
the Secret yourself, from the file, so no value reaches a command line:

```bash
kubectl -n agent-stack create secret generic gateway-upstream-key --from-file=anthropic_key=/path/to/the/key
kubectl -n agent-stack rollout restart deploy/tokenfuse-gateway
```

A re-run keeps the Secret it finds and says so; the file you pass again is not
read. To replace the key: delete `gateway-upstream-key`, deploy with the new file,
and restart the gateway (`kubectl -n agent-stack rollout restart deploy/tokenfuse-gateway`),
because it reads the file once. A deploy with no file and no Secret stops before
the rollouts, so a gateway that cannot start is not left to time out.

No named exception remains. The scheduled CostCrew run (the CronJob `costcrew-crew` in
`49-costcrew.yaml`, which is opt-in) presents its own client key, `costcrew-client-key`, and holds no
provider key. CLAUDE.md invariant 53 holds the rule and the gate that checks it.

## Keeping the gateway's trail across a restart (opt-in, a billed disk)

The gateway writes its trace directory, the cost and audit trail the FOCUS export and the budget check read, to an
`emptyDir`, so a pod restart or a reschedule loses what was in it. `./traces/up.sh [--size 2Gi] [--storage-class NAME]`
gives it a claim of its own, `gateway-traces`, and rolls the gateway onto it; `./traces/down.sh` puts the
`emptyDir` back and keeps the claim, and `--delete-claim` deletes it. It is opt-in because the claim is a **billed disk**: on k3s
with local-path it costs only the node's disk, but on AWS or GCP it creates an EBS volume or a persistent disk that bills hourly until
it is deleted. Nothing prunes the directory, so the claim keeps what the gateway writes until it is deleted or full: the size is
the retention. A later `kubectl apply -k manifests/` puts the `emptyDir` back, so run `traces/up.sh` again after one.
CLAUDE.md invariant 105 holds it; `evidence/per-agent-keys-k3s/` shows the trail surviving a deleted gateway pod on k3s.

**The console reads it too.** What a run cost by component and the budget proof both need the calls themselves, so the
same command mounts the claim into the console, read only, and sets its `TOKENFUSE_DATA_DIR`. For that the claim has to be
one that many nodes can mount: on a cluster with the class `stack-rwx` (the installers make it for the events bus) it is
`ReadWriteMany` on that class. With `--storage-class NAME`, or with a claim made before stack-k8s 1.29.0, it is
`ReadWriteOnce`, the gateway alone gets it, and the script says so; to move such a claim, `./traces/down.sh --delete-claim`
(which deletes the trail in it) and then `./traces/up.sh`. Until the claim is there the console says that the trace is
not configured. If you run the gateway with a `TOKENFUSE_PRICE_BOOK` file of your own, mount the same file into the
console and name it in the console's `TOKENFUSE_PRICE_BOOK`. CLAUDE.md invariant 113 holds this.

## The Bedrock door (opt-in)

A second gateway can sit in front of Amazon Bedrock, on the OpenAI wire, for agents that should run on
models AWS hosts. It is off unless you ask for it:

```bash
./deploy.sh ... --with-bedrock --bedrock-key-file /path/to/the/bedrock-api-key
```

`deploy-gcp.sh` and `deploy-aws.sh` take the same two flags. The door is
`tokenfuse-gateway-bedrock:4100`, it forwards to
`https://bedrock-runtime.eu-central-1.amazonaws.com/openai/v1/chat/completions`, and an agent names the
model in its request body. Three models are wired in our runs: `openai.gpt-oss-20b-1:0`,
`openai.gpt-oss-120b-1:0` and `amazon.nova-2-lite-v1:0`. Bedrock decides which models your account may
call in that region; the door does not.

What it shares with the first gateway, and what it keeps for itself:

- The same image by tag and digest, and every hardened setting at the same value: the firewall in
  enforce, the PII scanners in shadow, the run-budget ceiling, wardryx in enforce failing closed, the
  semantic cache off, strict identity, agent tokens required, the same security context and a memory
  limit. `--run-budget-ceiling`, `--firewall`, `--pii-mode` and `--dlp-unread` move the door with the first gateway.
- The Bedrock API key is read from your file once, sent on stdin and made into the Secret
  `gateway-bedrock-upstream-key`, which only the door mounts, as a file. It is never printed and never a
  value in a manifest. A re-run keeps the Secret; to replace the key, delete it and deploy again. The door
  carries the sha256 of the Secret's data as an annotation, so a replaced key restarts it on that deploy.
- Client keys and an identity map of its own (`gateway-bedrock-client-keys`,
  `gateway-bedrock-identity-map`), minted on the first run: a unit's monthly counter lives in one gateway
  process, so a unit shared with the first door would get its cap twice. The door admits no static key,
  so an agent calls it with its own agent token, as it calls the first gateway. Its map names a peer
  site's agents (`agent://peer.<trust domain>/*`) in unit `agents`, so a peer agent's token, which carries
  unit `peer`, is refused there.
- Its own traces (`traces/gateway-bedrock`), its own stream on the bus (`tokenfuse-openai.ndjson`, which
  heraldyx and idryx read as source `tokenfuse`) and its own FOCUS export, `focus/gateway-bedrock`, which
  the CostCrew console reads beside the first gateway's folder. The bus owner makes that folder on every
  cluster, so the console starts the same way whether or not the door runs. The console is pointed at it
  through `COSTCREW_FOCUS_DIR_BEDROCK`; the CostCrew release pinned here reads the folder once it carries
  that setting, and ignores it until then.

TokenFuse's price book has no Bedrock rows for these models yet, so each call is charged at the book's
fallback price, which is higher than what AWS bills. A run without `--with-bedrock` removes a door an
earlier run left, and keeps its Secrets and map. CLAUDE.md invariant 100 holds all of this, and
`scripts/bedrock-door-is-hardened.sh` checks it.
