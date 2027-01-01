# CLAUDE.md, working instructions for stack-k8s

These instructions apply to any model working in this repo. Read this file
before changing anything. It holds process and invariants only: **no status.**
Status goes stale, and a stale instruction file is worse than none.

## Read before you change anything

1. **`GOTCHAS.md`, before touching any bring-up path.** It is the whole value of
   this repo. Every trap in it was paid for once already, and the classification
   next to each one is the point, not decoration.
2. `PORTABILITY.md` for what differs between Hetzner, AWS and GCP.
3. `HANDOFF.md` for the operator-facing sequence.

## What this is

The agent-governance stack on Kubernetes: manifests, images, bring-up scripts
for Hetzner, AWS and GCP, and `GOTCHAS.md`, a running ledger of every trap the
deployment actually hit.

## Why the classification matters more than the list

Every gotcha says whose fault it was, and the vocabulary is **four-way**, not
two. Getting this wrong is easy and was got wrong once already, so it is spelled
out:

| Label | Means |
|---|---|
| `**Platform.**` | Kubernetes, the distro or the cloud does this to everyone |
| `**Ours, ...**` | Our mistake. Qualified further: `and fixed`, `and unfixed in this shape`, `and unresolved by design`, `meeting a platform fact` |
| `**The stack's own contract.**` | A property of OUR SERVICES that is not a bug, and not a platform trap either |
| `**Upstream.**` | Another project does this to everyone |

The honest count of our own mistakes is what makes the platform classifications
worth believing. A ledger where everything is somebody else's fault is
marketing.

**Measured 2026-09-01 by `./scripts/gotchas-classified.sh`, not estimated: 95
entries, 40 platform, 38 ours, 13 the stack's own contract, 4 upstream. Nothing
unclassified.** (81 on 2026-08-06. The twelve added since are 82 to 88, then 89
to 91 from the first live run of the finops plane on GCP, and 92 and 93 from
the AWS run the same day. Between them: a plane with no cluster shape at all,
five of our own defects that every static gate here passed, the removal half of
"install by function" which nothing had ever measured because every test in
this repo was about putting things IN, and one place where two correct rules of
ours disagree with each other.)
(70 on 2026-07-31;
the nine added between 70 and 79 are 71, bash counting quotes inside a heredoc it was told
to treat literally; 72, `kubectl get -o yaml` printing configuration that was
deleted, which made a new check pass on the very defect it was written to
catch; 73, a whole verify.sh section rendering as an empty heading while the
run reported everything passing; 74, an RWX volume failing `stat` on its own mount
point while listing the files inside it, which left the notifier deaf with a
readable log underneath it; 75, a check reading an absent answer as a zero and failing the run on a
notifier that was working; 76, a CronJob sharing a ReadWriteOnce volume
with a Deployment and waiting forever; 77, three scheduled routines
that had never once run, two of them broken in more than one way; 78, the
drill from 77 finding real gaps and telling nobody, because its job had no
events destination and no events volume at all; and 79, Longhorn reporting a
volume attached before the mount it made can be stat'd. Two more added since,
on 2026-08-06: 80, heraldyx's mail egress needing a fourth port, 2525, fixed
in the manifest well before this entry was; and 81, the gateway's own Parquet
trace directory being unable to back a `focus-export` CronJob the way
`console-state` backs the new `quality-drift` one.)

A note on how that number was arrived at, because it is the point of this whole
file. The first version of the gate knew only `Platform` and `Ours`, reported
the ten "stack's own contract" and two "upstream" entries as unclassified, and
that wrong figure went into this file and into a pull request before anybody
read the ledger properly. Nineteen entries genuinely had no label; they were
classified from what each one already says about its own cause. A check that
does not know the domain does not measure it, it just produces a number.

Do not let the split drift by reclassifying inconvenient entries. The gate
cannot tell a correct label from a self-serving one, and it says so.

## The working loop

1. Branch off `main`, one logical increment per branch.
2. Run the gate below.
3. **Anything you learned the hard way goes into `GOTCHAS.md` in the same
   change.** A trap found and fixed but not written down will be paid for
   again, by you, in about a month.
4. Commit with Conventional Commits, ending with the standard co-author
   trailer.
5. Open a PR with `gh`. **Ask the user before merging.**

Two callers, one copy of each check: `.github/workflows/gates.yml` and
`.githooks/pre-push`. Never inline a check into either.

## Gates

```sh
./scripts/gotchas-classified.sh
./scripts/closed-by-default.sh
./scripts/portability-claims.sh
./scripts/pinned-images.sh
./scripts/kubeconform-is-cached.sh # invariant 109; no kubeconform needed
./scripts/manifests-valid.sh      # invariant 10; needs kubeconform on PATH
./scripts/manifest-is-true.sh     # invariant 13
./scripts/node-name-is-pinned.sh  # invariant 11
./scripts/deploy-flags-agree.sh   # invariant 14
./scripts/aws-takes-every-gcp-flag.sh # invariant 40
./scripts/no-sa-token-by-default.sh # invariant 15
./scripts/no-operator-files-tracked.sh # invariant 16; GOTCHAS 99 and 100
./scripts/secret-keys-agree.sh    # invariant 17; GOTCHAS 101
./scripts/k3s-token-is-reused.sh  # invariant 18; GOTCHAS 102
./scripts/preflight-keeps-tfvars.sh # invariant 19; GOTCHAS 103
./scripts/gateway-cache-is-off.sh # invariant 20
./scripts/declassify-is-keyed.sh  # invariant 27
./scripts/planes-leave-a-dead-node.sh # invariant 21
./scripts/longhorn-releases-a-dead-node.sh # invariant 22; GOTCHAS 109
./scripts/policy-store-survives-a-partition.sh # invariant 43; GOTCHAS 129
./scripts/policy-store-refuses-an-old-claim.sh # invariant 43; GOTCHAS 129
./scripts/hub-entry-is-narrow.sh  # invariant 23
./scripts/vouchryx-runs-agents-only.sh # invariant 24
./scripts/closure-off-by-default.sh # invariant 36
./scripts/gateway-traces-claim-is-opt-in.sh # invariant 105
./scripts/felyx-through-the-gateway.sh # invariant 25
./scripts/typed-mode-is-honest.sh # invariants 26 and 29; needs kubeconform on PATH
./scripts/typed-door-is-minted.sh # invariant 42; GOTCHAS 126; needs kubeconform on PATH
./scripts/risk-hold-follows-the-flag.sh # invariant 65
./scripts/costcrew-ceiling-is-set.sh # invariant 66
./scripts/workflow-checkouts-are-pinned.sh # invariant 68
./scripts/console-engines-are-the-stacks.sh # invariant 79
./scripts/tool-hold-is-seeded.sh # invariant 83; needs Docker
./scripts/operator-policy-is-kept.sh # invariant 106
./scripts/tunnel-applies-only-its-own.sh # invariant 107; GOTCHAS 173; needs kubectl on PATH (no cluster)
./scripts/browser-keeps-its-sandbox.sh # invariant 84; GOTCHAS 161
./scripts/base-images-are-pinned.sh # invariant 80
./scripts/no-binary-is-tracked.sh # invariant 86
./scripts/remote-fetches-are-verified.sh # invariant 87
./scripts/deploy-ends-red-when-its-proof-fails.sh # invariant 88
./scripts/hub-add-site-reads-the-pinned-image.sh # hub/add-site.sh reads a pinned image reference
./scripts/approver-key-is-minted.sh # invariant 67
./scripts/preview-key-is-minted.sh # invariant 91
./scripts/keyryx-is-default.sh # invariant 69
./scripts/keyryx-witness-shares-the-record.sh # invariant 70
./scripts/record-seal-fails-closed.sh # invariant 71; GOTCHAS 151
./scripts/keyryx-release-pins.sh # invariant 72
./scripts/bus-readers-have-room.sh # invariant 96
./scripts/keyryx-kid-is-pinned.sh # invariant 73
./scripts/tokenfuse-door-origins.sh # invariant 74
./scripts/scopyx-reads-go-through-the-broker.sh # invariant 78 (G2.1)
./scripts/cost-live-refuses-unknown-rates.sh # invariant 44; GOTCHAS 127
./scripts/cluster-dns-has-a-budget.sh # invariant 45; GOTCHAS 128
./scripts/run-budget-ceiling-is-set.sh # invariant 28 (its flag half is deploy-flags-agree.sh)
./scripts/firewall-is-enforce-by-default.sh # invariant 37 (its flag half is deploy-flags-agree.sh)
./scripts/pii-is-shadow-by-default.sh # invariant 38 (its flag half is deploy-flags-agree.sh)
./scripts/pii-config-reaches-every-door.sh # invariant 38
./scripts/dlp-unread-reaches-every-door.sh # invariant 118
./scripts/identity-files-are-checked.sh # invariant 39; needs Docker and pulls the gateway image
./scripts/metered-doors-require-keys.sh # invariant 50; needs Docker and pulls the gateway image
./scripts/broker-blocks-raw-secrets.sh # invariant 51; needs Docker and pulls the gateway image
./scripts/broker-drills-pass.sh # invariant 85; needs Docker and pulls the broker, gateway, wardryx and mockryx images
./scripts/wardryx-gateway-key-is-pep.sh # invariant 52
./scripts/no-provider-key-outside-the-gateway.sh # invariant 53
./scripts/agent-tokens-are-required.sh # invariant 54
./scripts/static-keys-are-named.sh # invariant 62
./scripts/wardryx-verifies-agent-tokens.sh # invariant 63
./scripts/network-policy-names-its-boundary.sh # invariant 77
./scripts/keyryx-root-is-not-in-env.sh # invariant 55 (Keyryx, opt-in: keyryx/up.sh)
./scripts/witness-is-separate.sh   # invariant 56 (Keyryx, opt-in)
./scripts/keyryx-reaches-only-consumers.sh # invariant 57 (Keyryx, opt-in)
./scripts/keyryx-custody-announces.sh # invariant 97 (keyryx v0.2.0)
./scripts/keyryx-alerts-reach-readers.sh # invariant 75
./scripts/keyryx-patches-round-trip.sh # invariants 69, 70 and 75; needs kubectl on PATH (no cluster)
./scripts/keyryx-off-leaves-nothing-bound.sh # invariant 76; a stand-in kubectl, no cluster
./scripts/verified-images-are-enforced.sh # invariant 58; policy/ is on for agent-stack in the default install (deploy.sh and both cloud launchers), one policy per repository
./scripts/stream-files-are-precreated.sh # invariant 59; GOTCHAS 135
./scripts/bus-writers-are-separate.sh # invariant 89; GAPS G3.16, GOTCHAS 164
./scripts/no-secret-on-argv.sh    # invariant 60; no secret value on a command line
./scripts/hostkeys-are-verified.sh # invariant 61; host keys verified before the first connection
./scripts/stdin-is-read-once.sh # invariant 64; GOTCHAS 149
./scripts/bus-names-match-the-source-rule.sh # invariant 30
./scripts/chain-verifier-watches-the-bus.sh # invariant 31
./scripts/mounted-keys-are-readable.sh # invariant 32; GOTCHAS 117
./scripts/client-key-ids-are-bare.sh # invariant 33
./scripts/no-owner-quotes.sh      # invariant 34
./scripts/read-only-root-has-a-temp.sh # invariant 35; GOTCHAS 120
./scripts/gen-is-bounded.sh      # invariant 41; GOTCHAS 125
./scripts/no-reader-leaves-a-pipe-early.sh   # invariant 81; GOTCHAS 160
./scripts/nodes-stop-their-pods-first.sh   # invariant 46; GOTCHAS 130
./scripts/nodes-fit-the-current-kernel.sh   # invariant 98; GOTCHAS 169, 170
./scripts/shell-scripts-parse.sh   # invariant 47; GOTCHAS 131
./scripts/node-checks-read-their-own-answer.sh   # invariant 47; GOTCHAS 131
./scripts/servers-encrypt-secrets.sh   # invariant 48; GOTCHAS 132
./scripts/features-are-bound.sh # invariant 92
./scripts/piped-tree-is-verified.sh # invariant 94
./scripts/downloads-are-retried.sh # invariants 87 and 94
./scripts/node-files-are-private.sh # invariant 111
./scripts/policy-probe-gets-its-verdicts.sh # invariant 112
./scripts/console-reads-the-gateway-trace.sh # invariant 113
./scripts/a-held-call-passes-once.sh # invariant 114
./scripts/broker-fits-its-memory.sh # invariant 115
./scripts/restarts-are-not-lost.sh # invariant 116
./scripts/the-risk-level-reaches-the-bus.sh # invariant 117
./scripts/costcrew-reads-the-gateway-spend.sh # invariant 95
./scripts/vouchryx-issuer-is-the-doors.sh # invariant 99
./scripts/bedrock-door-is-hardened.sh # invariant 100
./scripts/agent-job-is-one-run.sh # invariant 101
./scripts/keys-speak-for-one-agent.sh # invariant 102
./scripts/configmap-scan-skips-vault-handles.sh # invariant 103
./scripts/vouchryx-reads-what-the-launcher-writes.sh # invariant 99; needs Docker and pulls the vouchryx image
./scripts/invariants-are-indexed.sh # invariant 110
./scripts/teeth-shards-cover-every-case.sh # invariant 49; lists the cases, runs none
./scripts/gates-have-teeth.sh     # invariant 9; needs a clean tree (CI runs it in six shards, invariant 49); TEETH_ONLY=REGEX runs the matching cases
```

`felyx-through-the-gateway.sh` was in both callers and missing from this list until
2026-10-04, the same omission the paragraph below records for two others; the
callers are authoritative, and every gate named here is in both.

`manifest-is-true.sh` and `node-name-is-pinned.sh` were missing from this list until 2026-09-01, and
`manifest-is-true.sh` was missing from both callers as well, so for its whole
life it enforced nothing anywhere. It is the exact shape invariant 9 is about:
a gate that has quietly stopped catching anything looks like a gate with
nothing to catch. Adding a workload without declaring it is what finally ran it.

Anything that provisions real infrastructure is not a gate and never runs
unattended: see the money rule at the bottom.

## Running the gates

```sh
git config core.hooksPath .githooks   # once, per clone
```

**Until 2026-08-01 the hook was the only caller, and that was a hole.**
`core.hooksPath` is local configuration: it is not committed and does not travel
with a clone, so these gates enforced nothing for anybody who cloned this repo.
`.github/workflows/gates.yml` calls the same scripts, one copy each, and is what
makes them travel. This repo is public, so standard runners cost nothing.
`git push --no-verify` still skips the local half.

## Invariants

**The text of invariant N is `docs/invariants/N.md`.** Below are only the titles. A title is not the rule: before changing
anything, open every invariant the change can touch. Find them by the file, setting or function you are about to change,
then by area below:

```sh
grep -lF 'policy-store' docs/invariants/*.md
```

A new rule gets its own file, a line below and a gate wherever it can be checked, in the same session (how:
`docs/invariants/README.md`). Long text does not come back into this file: `scripts/invariants-are-indexed.sh` holds its
size. Invariants 2, 4 and 5 are held by no script. The open list is `docs/invariants/without-a-gate.md`.

### Gotchas, claims and records in this repository

- 1 Every gotcha carries a classification
- 2 A gotcha is written when it is found, not when it is convenient.
- 6 Never claim a cloud is validated without a run.
- 13 `components.json` says what this launcher actually installs, and a CronJob is either a routine or a suspended template, never neither.
- 16 A tracked file shaped like an operator-only secret is a failure, independent of content.
- 34 A public repository carries no quote of the owner.
- 86 No tracked file is a compiled executable.
- 93 Retired in 1.19.0: no image this repository builds installs JavaScript packages.

### Closed by default, and the network

- 3 The stack comes up closed.
- 15 No pod automounts the default ServiceAccount token.
- 23 The hub's one public entry for a remote site routes exactly the eight paths a gateway needs, and nothing else.
- 24 The delegation plane, vouchryx, is in the default install and runs agents-only. An upstream identity provider is trusted only by an opt-in step that names it in advance.
- 26 The typed-answer data mode is chosen on purpose, and what a mode renders is what it says.
- 29 The typed risk signal is off unless asked, and when on it is one stateless proxy that only the MCP broker reaches.
- 36 Closing a retained reservation is off by default, and when it is on the gateway and the console read the same secret.
- 57 Only consumers labelled `keyryx-consumer: "true"` reach custody on 4340, only `keyryx-witness-client: "true"` reaches the witness on 4341, and neither Keyryx role has an egress rule.
- 77 The NetworkPolicy says which side of the line it sits on, and what it says is the label, the ports and the files the cluster has.
- 105 The gateway's trace directory is an emptyDir by default, and a claim for it is an opt-in, billed disk that only `traces/up.sh` creates.
- 113 The console reads the gateway's call trace read only, on a claim that many nodes can mount, and names it only when it is there.

### Bring-up, re-runs, nodes and SSH

- 4 The second run is the real test.
- 11 A node's identity is decided by the install, never by a later boot.
- 14 Every deploy path can set the one key the manifests deliberately ship invalid, and sets it where it sticks.
- 17 Every installer that generates a Secret generates every key the manifests read from it.
- 18 Every installer that brings up a k3s server reads the token the cluster was created with, before it installs anything, over the helper that can read it.
- 19 The GCP preflight carries the operator's `terraform.tfvars` through: the machine type, disk size, region and node counts already in the file are what it checks the quota against and what it writes back, and only the environment, set on purpose for one run, overrides them.
- 40 The AWS deploy script takes every flag the GCP deploy script takes.
- 41 A secret is minted from a bounded read, by one generator, so minting one ends on its own whatever SIGPIPE is set to.
- 45 Cluster DNS keeps a replica through a drain, and the installers change k3s's coredns only in ways k3s's own reconcile leaves alone.
- 46 A node that is shut down stops its pods before its network, and verify.sh does not count the pods that stop left behind.
- 47 Every shell script in this repository parses under the bash a Mac ships, and a node check reads only the lines its own probe printed.
- 48 Every k3s server an installer starts is started with `--secrets-encryption`, and the suite that checks it expects encryption.
- 60 No secret value is on a command line, in any tracked shell script.
- 61 A cloud node's SSH host key is verified before the first connection, and a launcher never accepts one on first use.
- 64 A command fed on stdin over ssh gets that stdin once, and an agent that never registers stops the deploy.
- 87 Nothing another project publishes is applied or run by an installer before its sha256 is checked.
- 116 A restart asked for in the same second as another one is asked for again, and neither is lost nor ends a run.
- 88 A deploy whose own proof failed ends red.
- 94 A piped deploy runs only a release tree whose signed bundle cosign verified for this repository's release workflow at exactly that tag; main only when asked, unsigned and said so.
- 107 What a launcher set after its apply is still there after the tunnel: `tunnel/up.sh` applies the tunnel's own objects and nothing `manifests/` declares.
- 12 Cluster DNS runs on more than one node wherever there is more than one node.
- 98 Every node a k3s installer prepares gets containerd's own AppArmor profile with the stacked peer of containerd#14487, and an NFS client that asks for no directory delegations, before its k3s starts; a node that would still deny a container process a signal to its own child stops the install.
- 111 No script names a file in advance in a directory every user of a machine can write to, and an installer leaves no file of its own on a node.

### Volumes, the policy store and rollouts

- 21 A plane that can move leaves a dead node in seconds, and drains before it stops.
- 22 Every installer that installs Longhorn tells it to release a dead node's volumes.
- 32 Every file a pod mounts from a Secret, a ConfigMap or a projected volume is readable by the user the pod runs as.
- 35 A container that needs a temp directory and runs with a read-only root has a writable, size-limited one.
- 43 The policy store's volume is on the `stack-policy` class, which keeps a readable replica on the store's own node, keeps the revision counter on, keeps a failed replica for 48 hours and retains its data; no installer turns Longhorn's automatic salvage off.
- 96 Every container that reads the whole events bus has a memory limit of at least 1Gi.
- 106 A deploy replaces the policy file it shipped and leaves the operator's own.
- 108 An update of wardryx never runs two of its pods at once: the Deployment is `replicas: 1` and `strategy: Recreate`.

### Images, pins and manifests

- 7 What runs is pinned, or built here from a checkout the deploy names.
- 10 Every manifest is a document Kubernetes would accept, unknown fields included.
- 58 The stack's namespace admits only images whose signature verifies through the Sigstore policy-controller, and every image the stack names is pinned by digest.
- 68 A workflow that checks out another repository names the commit it builds, as a full 40-hex SHA, read from one env block per workflow; never a branch, a tag, or no ref.
- 72 The Keyryx custody and witness run one keyryx release, and the record seal runs one trailryx-node release, each pinned by tag and digest.
- 79 The console carries the two engines its proofs run, and each is the stack's own, digest for digest, or a lag written down with its reason.
- 80 Every image this repository builds from is pinned whole, so a rebuild of one tag reads the same inputs.
- 109 Every kubeconform run keeps the schemas it downloaded, and a missing schema is still an error.

### Gateway: budget, cache, firewall, PII, traces and spend

- 20 The gateway's semantic response cache is off in every install.
- 25 Felyx, the console's copilot, reaches its model through this stack's own gateway, by default.
- 28 Every gateway container sets the operator's ceiling on a run's budget, and the figure is one the gateway can start on.
- 37 The agent firewall runs in enforce on every gateway this launcher starts, and one switch changes it.
- 38 The PII scanners run in shadow on every gateway and every MCP broker this launcher starts, and one switch changes them.
- 118 A file no scanner reads is refused by tokenfuse's default, one flag changes that on every gateway door, and the operator's word outlives an upgrade.
- 44 A cost report never under-reports: a running machine type with no published rate makes `cloud/aws/cost-live.sh` and `cloud/gcp/cost-live.sh` exit non-zero and name the type, and no total prints.
- 66 The CostCrew run ceiling is a figure a person chose, validated before anything is installed and written after the last apply; the crew runs on its schedule, and cadence and that ceiling bound what it spends.
- 95 The gateway's spend reaches the FinOps console: focus-export writes one whole FOCUS CSV into `focus/gateway` on the events claim, the bus owner makes that directory, and the costcrew console reads it read only.
- 100 The Bedrock door is opt-in, a gateway like the first in every hardened setting, on keys, a map, traces, a stream and a FOCUS folder of its own, and its provider key is only ever a file.
- 103 Check 8 of `security-tests.sh` does not call a `{{secret:<name>}}` vault handle a credential, and still reports a real key beside one.

### Keys, identity map and agent tokens

- 27 The gateway's declassify key is minted per cluster, comes from the `stack-keys` Secret, and travels on stdin.
- 33 Every example of a tokenfuse client key spec here splits the way tokenfuse splits it: `secret:key_id`, the key id a bare name.
- 39 The gateway's client keys and identity map come in as files, the gateway image reads them before the cluster is written, a re-run keeps them, and the gateway rolls exactly when what it reads changed.
- 50 The gateway never answers an unnamed caller: it does not start without client keys, its identity map is strict, and a deploy given no files mints a key for the console's copilot and, since invariant 102, one key per operator agent, each bound to its own agent id, and never rewrites either.
- 52 The gateway's policy-plane key is a `pep`, on a new cluster and on one installed again.
- 53 The gateway holds the provider key, from a file it mounts, and no agent-facing container holds one.
- 54 The agent token is the door credential of the default install: the gateway and the MCP broker require it, a static key is admitted only from a named list, and every door verifies the token the same way.
- 115 The MCP broker's calls at once, times the most one of them can hold, fit its memory limit.
- 117 Every agent has one risk level on the evidence this stack feeds idryx, `idryx serve` is the one writer of it on the bus, and what was not looked at is said.
- 62 A static client key is admitted at a door only when its key id is on that door's named allow-list, and every name on a list is a key this install mints and has a written reason.
- 63 wardryx verifies the agent's own token and its DPoP proof itself, and answers 403 when the asserted agent is not the token's subject.
- 74 The stack runs tokenfuse v1.43.1 by tag and digest, and each tokenfuse door accepts a proof only for its own addresses, while wardryx's agent-token door accepts the union.
- 85 The fire drills reach the MCP broker with a key of their own, every static key the broker admits is a gateway key of the same id and secret, and mockryx's broker drills pass against the broker as this repository configures it.
- 99 VOUCHRYX_ISSUER is unique per site and is the doors' and the agents' issuer, a peer site is trusted with its own agents apart, and every setting is kept until it is changed.
- 101 An agent run as a Kubernetes Job is one run under one run id, calls a model only through a door inside the cluster, holds no provider key, and carries the baseline.
- 102 A client key the launcher mints speaks for the one agent it names; a key that speaks for many is one of four process keys, marked shared and narrowed to the agents it serves; every key is held to a rate and every minted unit to a monthly budget, each a setting with a default; and the gateway the manifests pin reads a map before it is put in force.
- 104 vouchryx runs as one instance and its 1.0 settings are written out: a door polls the revocation list every 3 s, a peer site has an explicit revocation line, and operator actions leave an audit journal on the state claim.

### MCP broker, holds and approvals

- 42 A typed deploy comes up green on its own: every Secret a typed manifest reads, and is not optional about, is created here when absent and never overwritten when present.
- 51 The MCP broker blocks raw secrets and flagged tool listings, and asks the policy plane about every tool call, failing closed.
- 65 With the typed risk flag on, a brokered tool call that arrives with no risk signal is held for a person; with it off, no hold exists.
- 67 An approval names the person who gave it: the console signs the statement, wardryx verifies it, and no bearer key decides a hold unless the operator switches that on.
- 78 A read of the web by an agent passes the MCP broker in front of scopyx, which labels the run from the act, and nothing else reaches scopyx.
- 82 An agent whose error budget is spent is held for a person, on a cluster where nobody chose anything, and a hold does not keep itself alive.
- 83 A tool call of an agent nothing grants waits for a person on a cluster where nobody chose anything, model calls pass, only an explicit grant lifts the hold, and a cluster with a history stops the launcher with the list before anything is applied.
- 114 A held tool call is approved by a person who saw its arguments and then passes once, and CI walks that path on a cluster.
- 84 Chromium keeps its own sandbox on a cluster: the browser runs under a Localhost seccomp profile that is stack-single's filter in the form a node reads, every installer writes it to every node before k3s starts there, and nothing turns the sandbox off.
- 91 A person deciding a held tool call sees its arguments, sealed by wardryx to a key only the console holds: the preview key is minted once on the console's own image, read back by exec and never through a log, mounted into the console alone, and wardryx reads only its public half.

### Keyryx, the record and the seal

- 55 A Keyryx root key never reaches a process as an environment variable, a secretKeyRef or a literal; its own init container copies it into memory for its own role.
- 56 The Keyryx witness and custody share nothing but the image.
- 69 Keyryx is installed by default in every launcher: custody holds the record's signing key, the witness reads the record, wardryx signs its approvals through custody, and the record-seal signs each root through custody. `--without-keyryx` removes that wiring, which is the weaker setting.
- 70 The Keyryx witness reads the trailryx record it countersigns, and the record-seal reads the witness's attestations, through volumes the two share. Both claims are ReadWriteOnce, so the record-seal is pod-affined to the witness; the attestation read is withheld until keyryx writes the files readable.
- 71 A failed record-seal pack ends the run non-zero; only the known empty case exits zero.
- 73 The record seal is pinned to the one ES384 key custody publishes for trailryx-root, by its RFC 7638 thumbprint, and the pin is kept until the operator rotates it on purpose.
- 75 The Keyryx witness's findings reach the console and heraldyx through the witness's own claim, which they mount read only and only in part, and the witness never writes the bus it witnesses.
- 76 Turning Keyryx off leaves no record-seal Job bound to the witness, and a read of the cluster it cannot make stops it.
- 97 Keyryx custody announces every rotation and revocation into its own stream beside the bus, heraldyx reads it, and no network admin key is set anywhere.

### The events bus and its writers

- 30 Every stream file this launcher puts on the events bus, and every idryx `--load source:path`, is a pair the readers accept.
- 31 The on-box chain verifier is in the default install and keeps what it remembers on a claim that already exists.
- 59 Every stream file a Go writer appends to is created before the writer starts: on its own volume by the writer's own uid, mode 0640, and on the bus by the bus owner (invariant 89); and every pod that mounts the bus is in the bus group 10001.
- 89 No two planes that write the events bus share a uid, and no pod but the bus owner can create, rename or remove a name in the bus directory.
- 90 Every scheduled mockryx drill can start, names a log for every reaction its scenarios wait for, watches only logs its own pod can see, and does not retry.

### Checks, gates and CI

- 5 A verification check must be able to fail.
- 9 A check must be able to tell "did not fail" from "did not run", and every gate here has been made to fail on purpose to prove it can.
- 49 The teeth run is split into six CI shards, and together they run every case exactly once.
- 81 A check says what the text holds, not which of a writer and its reader finished first.
- 92 Every scenario under `features/` is bound to a check that exists, and every binding names one.
- 112 Check 11b of `security-tests.sh` reads a real ALLOW and a real DENY with the drills' key, and no answer lets its probes reach a provider.
- 110 `CLAUDE.md` carries every invariant by number and title, and the text lives in one file per invariant.


## Standing rule

An approved architecture decision is **not finished** until it is two things: a
numbered invariant in `docs/invariants/`, listed above, and a gate in a script if it can be checked
structurally. Until then it is a document, and documents do not stop code.

## Money, read this before running anything

**Every provisioning script in this repo spends real money.** `deploy.sh`, the
cloud subdirectories and anything that creates nodes, load balancers, volumes or
addresses bills by the hour from the moment it succeeds.

Never run one unattended, never run one to "check something", and never leave
one running after a test. Tell the user the expected cost before starting and
confirm the teardown afterwards. Creating infrastructure is the user's decision
every single time, in every permission mode.

## Conventions

- **No long dashes** anywhere: not in scripts, manifests, docs, commit messages,
  or PR bodies. Use a comma, a colon, parentheses, or a short hyphen.
- Do not delete or revoke keys, tokens, or certificates on your own initiative.
