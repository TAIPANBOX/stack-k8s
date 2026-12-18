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
./scripts/felyx-through-the-gateway.sh # invariant 25
./scripts/typed-mode-is-honest.sh # invariants 26 and 29; needs kubeconform on PATH
./scripts/typed-door-is-minted.sh # invariant 42; GOTCHAS 126; needs kubeconform on PATH
./scripts/risk-hold-follows-the-flag.sh # invariant 65
./scripts/costcrew-ceiling-is-set.sh # invariant 66
./scripts/workflow-checkouts-are-pinned.sh # invariant 68
./scripts/console-engines-are-the-stacks.sh # invariant 79
./scripts/tool-hold-is-seeded.sh # invariant 83; needs Docker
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
./scripts/costcrew-reads-the-gateway-spend.sh # invariant 95
./scripts/vouchryx-issuer-is-the-doors.sh # invariant 99
./scripts/bedrock-door-is-hardened.sh # invariant 100
./scripts/agent-job-is-one-run.sh # invariant 101
./scripts/keys-speak-for-one-agent.sh # invariant 102
./scripts/configmap-scan-skips-vault-handles.sh # invariant 103
./scripts/vouchryx-reads-what-the-launcher-writes.sh # invariant 99; needs Docker and pulls the vouchryx image
./scripts/teeth-shards-cover-every-case.sh # invariant 49; lists the cases, runs none
./scripts/gates-have-teeth.sh     # invariant 9; needs a clean tree (CI runs it in six shards, invariant 49)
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

## Hard invariants

Each one carries how it is held today. Use `(gate: ...)`, `(test: ...)`,
`(partly gated: ...)` or `(not enforced)`, and use the weakest one that is
true. An invariant with no check, written as though it had one, is worse than
an absent invariant.

1. **Every gotcha carries a classification**, from the four-way vocabulary
   above, in the first few lines of the entry. An unlabelled entry is an
   observation, not a ledger line, and it silently improves our own record.
   *(gate: `scripts/gotchas-classified.sh`)*
2. **A gotcha is written when it is found, not when it is convenient.** The
   entry is part of the fix, in the same commit. *(not enforced)*
3. **The stack comes up closed.** Nothing in the default
   `kubectl apply -k manifests/` set publishes beyond the cluster, and the
   placeholder secrets file is never in it. A default that exposes a service is
   a security decision made on somebody else's behalf, and on a managed cloud it
   is also their money: `50-loadbalancer.yaml` is excluded precisely because a
   Hetzner lb11 bills hourly from the moment it exists.
   *(gate: `scripts/closed-by-default.sh`)*
4. **The second run is the real test.** Works twice, from empty, untouched. A
   script that succeeds once and cannot be re-run is not a deployment, it is a
   demonstration. *(not enforced)*
5. **A verification check must be able to fail.** A bring-up that reports
   healthy without a companion case proving the same check catches an unhealthy
   stack is reporting silence, not health. *(not enforced)*
6. **Never claim a cloud is validated without a run.** `PORTABILITY.md` states
   what differs per provider, and marks its GCP column apart: bold was measured
   on a live cluster, italics was established at a desk with nothing spent,
   blank means it needs the run.
   *(gate: `scripts/portability-claims.sh`, which also requires each provider
   column to carry a dated provenance line)*

7. **What runs is pinned, or built here from a checkout the deploy names.**
   Every image these manifests name is pulled from `ghcr.io/taipanbox/<name>`
   at an immutable version tag, and since 2026-09-01 that is all of them: a
   node builds nothing. Nothing may use `:latest`, `:main` or any other tag
   that moves.

   The "or built here" half of the invariant is the escape hatch and stays.
   `BUILD_FROM_SOURCE=1` on a cloud deploy, or `build.sh` locally, builds at
   `:dev` for a change that is not released yet or a cluster that cannot reach
   `ghcr.io`. Those tags are named by no manifest, so using that path also
   means editing an image line, which each script says where an operator meets
   it rather than leaving it to be discovered.

   The failure this refuses is silent by construction: a pod that comes back
   different after a restart nobody ran, and a rollback that has nowhere to go
   because there is no earlier tag. Upgrading is therefore a visible edit to a
   manifest, which is also what makes the version somebody reported reproducible
   a month later.

   Upstream images are pinned by digest too (`postgres`, `caddy`, `busybox`), and
   invariant 58 lists each one with its reason. `scripts/pinned-images.sh` still
   allows the `postgres:16-alpine` tag by name; no manifest names that tag any
   more, and the allowance stays only so its teeth case stays honest.
   *(gate: `scripts/pinned-images.sh`; verified by pointing a manifest at
   `:latest`, which fails it, and by taking every manifest out of its reach,
   which now fails it too. Until 2026-08-09 that second case PASSED: the script
   printed "OK: 0 image references, all pinned, built here, or allowed by name"
   and exited 0 when `manifests/*.yaml` matched no file. Renaming the manifests
   to `.yml` or moving them into a subdirectory is ordinary housekeeping, and
   either one turned a check on eleven images into a check on none while
   printing a sentence that asserts the opposite. Found by writing invariant
   9's harness, and this is the only real hole it has found anywhere in the
   estate.)*

9. **A check must be able to tell "did not fail" from "did not run", and every
   gate here has been made to fail on purpose to prove it can.** This is the
   repository that justifies the invariant rather than merely obeying it:
   writing the harness found `pinned-images.sh` reporting a clean run over zero
   images, which is recorded in invariant 7 above.

   Two of the other three already refuse on an absent subject and say so in
   their own words: no numbered gotcha sections, no section 3 in
   `PORTABILITY.md`, no GCP cells inspected. Those sentences were true, were
   established by hand once in the session that wrote each script, and nothing
   re-ran them.
   *(gate: `scripts/gates-have-teeth.sh`, 7 cases: three real faults, one
   non-fault, and three subjects taken away entirely. The non-fault is the one
   worth keeping: `postgres:16-alpine` is an upstream tag allowed BY NAME with
   its reason in the script header, and a gate that flagged it would be
   flagging a decision and would be edited out by whoever hit it.)*

   **What it does not cover.** It cannot test itself. It proves each gate
   catches the faults named in it, not every fault of that kind. `closed-by-
   default.sh` has no absent-subject case here: its subject is
   `manifests/kustomization.yaml`, and it already fails loudly on a missing or
   empty `resources:` block, which is checked by reading it rather than by a
   mutation.

10. **Every manifest is a document Kubernetes would accept, unknown fields
    included.** The API server does not reject an unknown field, it IGNORES it:
    `readOnlyRootFileSystem` with a capital S is dropped silently, the pod
    starts, and a container an operator believes is read-only is writable. Every
    other gate here reads a document the platform may be quietly discarding half
    of, so this one runs first in spirit even where it runs last in the list.

    `kubectl apply --dry-run=client` cannot hold this: it fetches the schema
    FROM a cluster and fails for want of one, which is not the same as a
    manifest being wrong and would make the check skip in CI.
    *(gate: `scripts/manifests-valid.sh`, kubeconform with `--strict`, which is
    the load-bearing flag: without it unknown fields are accepted exactly as the
    API server accepts them. Verified four ways in
    `scripts/gates-have-teeth.sh` and by hand: the capital-S typo, a skipped
    patch no longer listed as a patch, a patch body that grew an `apiVersion`,
    and kubeconform absent, which FAILS rather than passing quietly.)*

    Two files are skipped as patch fragments, each with its own checked reason
    rather than a shared one. The shared rule tried first, "a fragment carries
    no `apiVersion`", is WRONG about kustomize: a strategic-merge patch carries
    both `apiVersion` and `kind`, because that is how it names its target. See
    GOTCHAS 82.

11. **A node's identity is decided by the install, never by a later boot.**
    Every k3s install passes `--node-name`. Left to k3s, the name defaults to
    whatever `hostname` returns at that moment, and that value is not reliably
    stable: on 2026-08-27 a GCP node that had registered under its fully
    qualified internal name came back from a stop/start under its short one. The
    result is a SECOND node object for one machine, while the first sits
    NotReady for the rest of the cluster's life still holding the 17 pod records
    it had when it left, cleaned up by nothing, on a cluster that reports itself
    healthy the whole time.

    The honest limit: a controlled reboot afterwards did NOT reproduce it, so
    the trigger is not "any restart" and the cause is not established. This
    invariant is not holding a proven mechanism, it is removing the dependency
    on one. A name we choose cannot be re-chosen by a boot, whatever the race
    turns out to be.

    `verify.sh` carries the other half, on a running cluster: two node objects
    with the same `providerID` are one machine registered twice, which is the
    exact shape of the fault and distinguishable from a node that is merely
    down.
    *(gate: `scripts/node-name-is-pinned.sh`, which FINDS the installs rather
    than listing them, reads code rather than comments, and fails when it can
    find no install at all. Three cases in `scripts/gates-have-teeth.sh`.
    Measured evidence: `cloud/gcp/evidence/range-2026-08-27/FINDINGS.md`, F3.)*

12. **Cluster DNS runs on more than one node wherever there is more than one
    node.** Measured 2026-08-27: with `replicas=1`, stopping a single node cost
    298 seconds of name resolution for the whole cluster, which is the 300 s
    `not-ready` toleration charged in full while the sole coredns pod waited to
    be rescheduled. Nothing was broken. The configuration said one dead node
    costs five minutes of DNS, and it charged exactly that.

    The installers scale it after the nodes are Ready. k3s owns the manifest and
    re-applies it on its own version change, not on restart, so this survives a
    reboot but not a k3s upgrade.
    *(partly gated: `verify.sh` checks the replica count on a running cluster,
    which turns a revert into a failed check rather than into the next outage.
    Nothing static can hold it, because the number lives on the cluster.
    Two replicas do not keep DNS whole while a dead node is still listed;
    invariant 45 and GOTCHAS 128 say what does and does not help.)*

13. **`components.json` says what this launcher actually installs, and a CronJob
    is either a routine or a suspended template, never neither.** A launcher
    builds nothing of its own, so what it INSTALLS is the only thing it can
    declare, and estate-gates' C5 reads that declaration from outside. A
    workload nobody declared is invisible from outside by construction: it is
    not reported as missing, because nothing knows to look for it.

    The CronJob half is the part with money in it. Two shapes live here and
    only one is a routine: `schedules_routines` is governance work on a
    schedule, mapped to the name the estate uses; `manual_jobs` is a Job
    TEMPLATE, shipped suspended, run by a person with
    `kubectl create job --from=cronjob/<name>`. Calling a manual job a routine
    would put a schedule nobody keeps into the estate's record of what runs
    where, and calling a routine manual would hide a schedule that does run.

    So "manual" is checked against the object rather than accepted as a word:
    the manifest has to actually set `suspend: true`. A CronJob declared manual
    and left unsuspended runs on whatever schedule it carries, on a cluster
    whose operator was told it runs only when they say so, and `costcrew-crew`
    is the one CronJob in this namespace that spends on an account outside the
    cluster.

    **This gate existed and was called by nothing for its whole life**, which is
    why it is numbered here now rather than when it was written. See the note
    under Gates above.
    *(gate: `scripts/manifest-is-true.sh`, now in both callers. Five cases in
    `scripts/gates-have-teeth.sh`: an undeclared workload, a CronJob mapped to a
    routine the estate does not have, the manifests ceasing to declare a kind, a
    manual job that is not suspended, and a manual job with no reason.)*

14. **Every deploy path can set the one key the manifests deliberately ship
    invalid, and sets it where it sticks.** `00-base.yaml` carries
    `TRAILRYX_TRUST_DOMAIN: set-me.invalid` because there is no defensible
    default, and `kubectl apply -k` puts the placeholder back on the next run:
    apply reverts what it MANAGES and leaves what it does not, so the operator's
    hand-patch is exactly the thing that cannot survive. GOTCHAS 90.

    The two cloud wrappers grew `--trust-domain` on 2026-09-01 and this
    repository's own `deploy.sh` did not, so a Hetzner deploy had no way at all
    to set it. That asymmetry was found by a person reading, not by anything
    here.

    **The ordering is the load-bearing half.** A flag parsed and applied BEFORE
    the kustomization is indistinguishable from a correct one by reading the
    flag list, and it is silently useless, because the apply that follows
    reverts it. So the check compares line numbers, not presence.

    What it costs when it is wrong is silence, which is why it is a gate rather
    than a note: the record plane accepts an event only if its agent id begins
    `agent://<domain>/`, so with the placeholder standing every event a caller
    stamps with its own domain is refused as foreign, and a refusal that fires
    on everything reads exactly like a quiet night. (Half the picture, it
    turned out: see "What loud turned out to mean" below.)

    *(gate: `scripts/deploy-flags-agree.sh`. Subjects are FOUND by what makes
    them subjects, a script invoking `k_ "apply -k .../manifests"`, so a fourth
    cloud is covered the day it lands whatever it is called. Two narrower rules
    were tried and both were wrong: by NAME it found itself and
    `deploy-target-current.sh`; by the bare string `apply -k` it found four
    scripts that only PRINT the command as an instruction, plus the tunnel
    overlay, which carries no trust domain. Proved able to fail four ways,
    including the one that matters most: with every deploy script taken away the
    first version exited non-zero and printed NOTHING, because `set -e` killed
    it on grep's empty exit before the check could speak.)*

    **What it does not do.** It reads text. That the patch actually sticks needs
    a live cluster, which invariants 4 and 5 already say this repository cannot
    hold in a gate.

    **What "loud" turned out to mean.** Measured on GCP 2026-09-13 with the
    placeholder left standing on purpose: nothing went red, in two ways at
    once. Writers that derive their agent id from the ConfigMap (the finops
    runner, the console) sealed 9 records under `agent://set-me.invalid/...`
    with `foreign_trust_domain 0` and `trailryx-verify` said VERIFIED: a signed
    history under a domain nobody owns. Writers that carry their own id (the
    gateway stamps whatever a caller sends, the drills are `mockryx.local`)
    are refused as foreign, which is the quiet night the paragraph above
    describes. Neither is red anywhere an operator looks, so `verify.sh` now
    fails on the placeholder: a default that is not loud anywhere is a default
    that ships.

15. **No pod automounts the default ServiceAccount token.** No manifest here
    sets `automountServiceAccountToken`, and this repository ships no RBAC at
    all: no ServiceAccount, Role or RoleBinding of its own. Left at the
    default, every plane pod still gets kubelet's projected token for the
    namespace's `default` ServiceAccount, bound to nothing today. A
    compromised container holds that token anyway, and can use it for
    discovery and SelfSubjectReview against the API server; it also becomes a
    live credential the day any operator binds a Role to `default` for an
    unrelated reason, with no change to the pod that suddenly gains it.

    Confirmed by reading, not assumed: nothing under `manifests/` or `images/`
    references `kubernetes.default`, a ServiceAccount token path, or an
    in-cluster client. Nothing in this stack talks to the Kubernetes API from
    inside a pod, so there is no case where a pod needs this token, and
    `automountServiceAccountToken: false` costs it nothing.

    *(gate: `scripts/no-sa-token-by-default.sh`, which finds every Deployment,
    StatefulSet, CronJob and Job under `manifests/` by kind rather than by a
    hand-kept list, and fails on a missing field or an explicit `true`. Two
    cases in `scripts/gates-have-teeth.sh`: the field removed from a pod spec,
    and a non-pod object, which the gate correctly leaves alone.)*

16. **A tracked file shaped like an operator-only secret is a failure,
    independent of content.** Every gate above answers "is what is here
    correct": it opens a file it already expects, by name, and has nothing to
    say about one it was never told to expect. `cloud/gcp/terraform.tfvars.bak`
    was tracked and published for 76 commits (GOTCHAS 99) because of exactly
    that gap, and GOTCHAS 100 records the second time it showed up, caught
    that time by a person reading `git status` rather than by anything
    automatic.

    Matched by name, not content, folded to lower case so a differently-cased
    extension cannot slip past: terraform variables and state, an issued
    kubeconfig under this repo's own name or an operator's `KUBECONFIG_OUT`
    override, private keys, credential stores, shell history, and a backup an
    editor or a script leaves beside any of those. Not a replacement for the
    gates above; the other half of what none of them do.

    **What it does not cover**, named in the script's own header because it
    stays true regardless of what shapes get added: it reads the index, not
    the commits a push actually carries; a name too generic to denylist by
    itself, like `config`, stays invisible however sensitive its directory
    makes it; and it is a denylist, so a shape nobody has named yet still
    passes clean.
    *(gate: `scripts/no-operator-files-tracked.sh`, called from both
    `.githooks/pre-push` and `.github/workflows/gates.yml`. Cases in
    `scripts/gates-have-teeth.sh`: a tracked file at the repository root (the
    most common real placement, and the one a nested-only harness stopped
    proving), a tracked file at the nested shape of the entry 99 incident, a
    nested EXACT state-file name (fnmatch's `*` spans `/`, so a glob shape can
    still match a whole path by accident; only an exact shape proves it is the
    basename that matched, not the whole path), the same shape left untracked
    staying silent, a stale allow-list entry, an allow-list entry that matches
    no shape at all, and the index taken away entirely.)*

17. **Every installer that generates a Secret generates every key the
    manifests read from it.** Three installers each carry a copy of the block
    that generates `stack-keys`, and copies drift: `10-planes.yaml` and
    `20-console.yaml` started reading `gateway_admin` on 2026-09-07 (GOTCHAS
    97), the root `install.sh` grew the key the same day, and the two cloud
    installers did not. The first fresh cluster after that, GCP on 2026-09-13,
    came up with the gateway and the console both in
    `CreateContainerConfigError` and `deploy-gcp.sh` waited five minutes per
    rollout before its own verify went red. Same asymmetry, same three files,
    as invariant 14. GOTCHAS 101.

    A Secret nobody here generates (an operator's model key, the tunnel's
    token) is out of scope on purpose: the manifest that reads it says so
    beside the reference. The typed-answer door's two Secrets, `typryx-keys`
    and `tokenfuse-mcp-broker-keys`, were in that list until 2026-10-14; they
    are minted now by `typed/mode.sh door-secrets` and read whole through
    `envFrom`, so this gate, which reads `secretKeyRef`s against `create secret
    generic` blocks, has nothing to compare there, and invariant 42 holds them. The migration branch, "the Secret already exists,
    add only the key that is missing", is a live-cluster property and is
    proved there, not here.
    *(gate: `scripts/secret-keys-agree.sh`, in both callers. Subjects are
    found by what makes them subjects: a tracked script running
    `create secret generic <name>` with a literal name, against every
    `secretKeyRef` in `manifests/` in either YAML spelling, any field order,
    `optional: true` excluded, an unparsable reference red. Six cases in
    `scripts/gates-have-teeth.sh`: an installer dropping a key, a manifest
    reading a key nobody writes in either spelling, a key nobody reads (which
    must pass), every installer taken away, and every reference taken away.)*

18. **Every installer that brings up a k3s server reads the token the cluster
    was created with, before it installs anything, over the helper that can
    read it.** GOTCHAS 59 is the trap (a fresh token is correct exactly once);
    `install.sh` learned it in a0250b8 and `install-gcp.sh` was written with
    it; `install-aws.sh` minted a fresh token on every run. Measured on AWS
    2026-09-13, the second `deploy-aws.sh` over a healthy five-node cluster:
    the k3s install script rewrote `k3s.service.env` on the first server with
    the new token and k3s refused to start, `bootstrap data already found and
    encrypted with different token`; the other two servers kept quorum, so the
    cluster looked alive from anywhere but the kubeconfig, which points at the
    dead one. GOTCHAS 102. Third time a block copied across the three clouds
    drifted: the deploy scripts once (14), the installers twice (17, this).

    The read has to come BEFORE the first server install: a read after it reads
    the file the install just rewrote. It has to be an assignment over the
    same ssh helper as the install: the token file is root 0600, and a read
    over the login helper comes back empty. And it has to tell absent from
    failed: a failed ssh at that moment used to read as "no cluster yet" and
    mint a token.
    *(gate: `scripts/k3s-token-is-reused.sh`, in both callers. Subjects are
    tracked scripts with a non-comment `sh -s - server` line that also set
    `INSTALL_K3S_VERSION`; six cases in `scripts/gates-have-teeth.sh`: the read
    taken away, the read moved below the install, a comment naming the phrase
    (must pass), a wrapped first-server install with the read placed after it,
    the read over the wrong helper, every installer taken away. The fix was
    proved live: cluster 2's second run printed `reusing the token this cluster
    was created with`, `verify.sh` 15 passed / 0 failed / 1 noted.)*

19. **The GCP preflight carries the operator's `terraform.tfvars` through: the
    machine type, disk size, region and node counts already in the file are
    what it checks the quota against and what it writes back, and only the
    environment, set on purpose for one run, overrides them.** The script's
    header has said "written, not clobbered" since the node counts were read
    back on 2026-08-02; the machine type, disk size and region were not, so
    the file's value lost to the script's default every run. Measured
    2026-09-13, R2 of the 1.0 proving run: the file said `c2d-highcpu-8` (the
    family with a 100 vCPU ceiling in europe-west3), the preflight rewrote it
    to `c3d-highcpu-8` (capped at 24, below the 40 the cluster needs) and
    reported the quota against C3D; set back by hand before `terraform apply`.
    Had it not been, the apply would have died halfway on the family ceiling
    with a partial cluster billing, the exact failure the quota step exists to
    catch. GOTCHAS 103. Precedence is environment, then file, then default,
    the same order the counts already had.
    *(gate: `scripts/preflight-keeps-tfvars.sh`, in both callers. It runs the
    real script in a scratch directory with a stub `gcloud`, `terraform` and
    `curl` on PATH, over a seeded tfvars, twice: once with nothing in the
    environment, once with `MACHINE_TYPE` set. Three cases in
    `scripts/gates-have-teeth.sh`: the file's machine type no longer read
    back, a changed default that must pass, the preflight taken away. Red
    first: six problems on the unfixed script, `machine_type: the file said
    c2d-highcpu-8 and the preflight wrote c3d-highcpu-8` among them.)*

20. **The gateway's semantic response cache is off in every install.**
    `@decided 2026-09-24`: the launcher sets `TOKENFUSE_CACHE=off` on every
    tokenfuse gateway container explicitly, because the gateway's own shadow
    default serialises every call behind one lock and serves nothing back for
    it (tokenfuse#319).
    *(gate: `scripts/gateway-cache-is-off.sh`)*

21. **A plane that can move leaves a dead node in seconds, and drains before
    it stops.** Every Deployment here is one replica, and Kubernetes gives
    every pod a 300 s NoExecute toleration for an unreachable or not-ready
    node by default. Measured on k3d on forge, 2026-09-26, stack-k8s v1.1.10:
    `docker kill` of the node running the gateway left it refused for 360 s
    and idryx for 347 s, 47 s to NotReady plus the full 300 s. The same
    cluster's rolling upgrade from v1.1.7 refused 3 gateway probes in 0.8 s,
    the old pod stopping while its endpoint was still in the Service. Same
    shape as invariant 12: nothing broken, a default charged in full.

    So every Deployment AND StatefulSet tolerates both taints for at most 60 s
    (30 s is what ships), and every container that serves a port in a
    Deployment that ROLLS has a `preStop` sleep (5 s ships, the native sleep
    action, no shell needed).

    The first version excluded the Recreate Deployments and the StatefulSet,
    the ReadWriteOnce holders, on the premise that evicting them early cannot
    move their volume. That premise was ours and it was wrong on Longhorn:
    measured on GCP 2026-09-26, policy-db's VM stopped, the policy store stayed
    down until the VM returned, and with invariant 22's Longhorn setting and
    these tolerations it failed over in about 150 s. It is right only on
    storage that cannot move a volume (k3d's local-path), where the early
    eviction costs nothing: the replacement waits Pending for the node, as it
    would have anyway. GOTCHAS 109.

    "Every" means every manifest, not every manifest the kustomization
    includes. Until 2026-10-05 the gate read its subjects from
    `kustomization.yaml`, so the eight opt-in workloads (applied by a flag or
    by `hub/up.sh` on their own) carried no tolerations and were never judged.
    Measured on a GCP hub that day: the node carrying hub-ingress stopped, the
    entry waited the full 300 s, about 4.5 minutes of a 7.3-minute outage at
    the site. GOTCHAS 119.

    **What it does not cover.** One replica still means an outage for as long
    as the new pod takes to start; this shortens the wait, it does not add a
    replica. A network partition, as opposed to a node that is gone, was not
    measured.
    *(gate: `scripts/planes-leave-a-dead-node.sh`, five cases in
    `scripts/gates-have-teeth.sh`; scenarios in
    `features/planes-leave-a-dead-node.feature`)*

22. **Every installer that installs Longhorn tells it to release a dead
    node's volumes.** Longhorn ships `node-down-pod-deletion-policy:
    do-nothing`: an evicted pod sits Terminating on the dead node, and neither
    a StatefulSet nor a Recreate Deployment starts its replacement until the
    old pod is confirmed gone, which a dead node never confirms. Measured on
    GCP 2026-09-26 (N2/G1): policy-db's VM stopped, the policy store down until
    the VM returned; with `delete-both-statefulset-and-deployment-pod` about
    400 s; with that and invariant 21's tolerations about 150 s. The three
    installers set it right after Longhorn is ready and stop if they cannot.
    The shape of the risk: a block copied into three installers, the drift
    behind GOTCHAS 90, 101 and 102.
    *(gate: `scripts/longhorn-releases-a-dead-node.sh`, four cases in
    `scripts/gates-have-teeth.sh`; GOTCHAS 109)*

23. **The hub's one public entry for a remote site routes exactly the eight paths a gateway
    needs, and nothing else.** `manifests/53-hub-entry.yaml` is opt-in, applied by `hub/up.sh`,
    never by the default `apply -k`: unlike every other gate in this list, its whole job is to
    publish something on purpose (`@decided 2026-09-26`: customers will not install a VPN to use
    this stack), so nothing above catches a route that widens, a missing catch-all, or a
    capability added beyond `NET_BIND_SERVICE` - all three would still be valid YAML, still pass
    kubeconform, still keep `automountServiceAccountToken` false. Only reading the Caddyfile's own
    route list, embedded in the manifest's ConfigMap, catches a route that grew.

    @measured 2026-09-26 on GCP (N2/G2): 17 of 17 outcomes locally (Caddy plus the manifest's own
    security context against two stub planes, no cloud) and 12 of 12 from the public internet
    against a live entry (the three polls and decide 200, no key 401, the console and every
    non-routed path 404, plain HTTP 308 to HTTPS). The container's capabilities trap is GOTCHAS
    110; the LoadBalancer existing outside Terraform's own bookkeeping is GOTCHAS 111, and
    `hub/down.sh` deletes the Service first for the reason that entry states.

    The eighth path is `GET /v1/run-spend` on the cloud host, `@decided 2026-10-05`: a site's
    gateway reads it at startup to seed its runs' spend (tokenfuse invariant 75), and the Cloud
    answers it only to a key bound to a site, only about that site's runs, with run id, spend and
    killed. `GET /v1/runs`, which lists the whole org, stays closed. @measured 2026-10-05 on a GCP
    hub (go-to-market-2026-09 evidence `forge-gcp-migration-2026-10-05`): without a seed route a
    restarted site gateway counted only the spend it had seen itself, and a call its run's budget
    should have refused was admitted. A Cloud older than the route answers it 404 and the gateway
    falls back to the old behaviour, so the route is safe to ship ahead of the tokenfuse pin.
    *(gate: `scripts/hub-entry-is-narrow.sh`, eight cases in `scripts/gates-have-teeth.sh`;
    scenarios in `features/a-site-reaches-the-hub-over-one-narrow-door.feature`)*

24. **The delegation plane, vouchryx, is in the default install and runs agents-only. An upstream identity provider is trusted only by an opt-in step that names it in advance.** `@decided 2026-10-19` (paraphrased, decision D8 for this launcher): the agent token is the door credential of the default install (invariant 54), so the service that issues it is part of that install. Trusting an identity provider is a different decision and stays opt-in. `@claude 2026-10-19`: `manifests/54-delegation.yaml` is in `manifests/kustomization.yaml`. vouchryx refuses to start with neither an upstream issuer nor an enrolled agent (its config: `VOUCHRYX_TRUSTED_ISSUERS` is required unless `VOUCHRYX_AGENTS` enrols at least one agent), so the default install enrols one agent, the operator's own. `lib/vouchryx-mint.sh` mints the Secret `vouchryx-keys` (the signing key and the revoke key) and the ConfigMap `vouchryx-agents` (one registry line, holding the digest of the enrolment key, which goes to a 0600 file on the deploy machine), each only when absent. `VOUCHRYX_TRUSTED_ISSUERS`, the workload issuers and their JWKS are optional. The IdP path is `delegation/up.sh`, which refuses before it applies anything unless it is given an issuer, an audience and a JWKS file; the console's revoke wiring is opt-in as well. `@claude 2026-12-10`: vouchryx v0.11.0 (its invariant 35) keeps the enrolled agents in `revocations.ndjson.enrolled` beside the revocation store on `vouchryx-state`, written by rename in that directory, which uid 20002 can write (its `precreate-streams` init creates the store there as that uid); a start revokes every agent the record names and the registry no longer enrols, so a registry edit by `agent-tokens/up.sh`, which restarts vouchryx, ends a removed agent's tokens. The registry still arrives as `VOUCHRYX_AGENTS`, which vouchryx refuses empty; the file form and an empty registry are stack-k8s#287. *(gate: `scripts/vouchryx-runs-agents-only.sh`, with its teeth in `scripts/gates-have-teeth.sh`.)*

25. **Felyx, the console's copilot, reaches its model through this stack's own
    gateway, by default.** `@decided 2026-09-27`: the launchers route Felyx
    through the stack's gateway by default, with its agent id in the trust
    domain. `manifests/20-console.yaml` points it at
    `http://tokenfuse-gateway:4100` by Service name, allow-lists that one name
    for its residency check (`GENARYX_COPILOT_LOCAL_HOSTNAMES`, genaryx
    invariant 14: resolved on every connection, cluster addresses only), and
    names it `agent://$(TRAILRYX_TRUST_DOMAIN)/genaryx/felyx`, so its calls are
    priced, budgeted and policy-checked like any agent's. No key ships: the
    `stack-copilot` Secret is optional, and without it Felyx reports itself not
    configured. Nothing in `manifests/` sets `GENARYX_COPILOT_ALLOW_REMOTE`,
    which would skip the residency check and go around the meter (and on a
    cluster enforcing `30-network-policy.yaml` could not reach the internet
    anyway: the gateway is the only pod allowed out). Measured on forge
    2026-09-27 with console v1.1.17: with a dummy key Felyx reported
    `endpoint http://tokenfuse-gateway:4100, local: true` and its question came
    back as the provider's 401 through the gateway; with the allow-list removed
    it refused the endpoint; with no Secret it said the key is not set.
    *(gate: `scripts/felyx-through-the-gateway.sh`; four cases in
    `gates-have-teeth.sh`; `features/felyx-goes-through-the-gateway.feature`)*

26. **The typed-answer data mode is chosen on purpose, and what a mode renders is
    what it says.** `@decided 2026-09-30`: a customer picks one of three data
    modes for typed answers (Jev, where named fields leave for TypeSafe's hosted
    API; their own model on their own hardware; or off), and the launchers ask.
    The default stays off, and `--with-typed` alone keeps the free stub backend
    exactly as before, because choosing Jev is a bill and a data-egress decision
    nobody should get by default.

    `typed/mode.sh` is the one copy of the validation and the rendering; the
    three launchers (`deploy.sh`, `cloud/gcp/deploy-gcp.sh`,
    `cloud/aws/deploy-aws.sh`) only parse `--typed-mode`, `--typed-jev-key-file`,
    `--typed-model-url`, `--typed-model-name`, `--typed-model-key-file` and
    `--typed-model-cidr` and hand them over, the shape GOTCHAS 90, 101 and 102
    record drifting when a block is copied. They run `typed/mode.sh check`
    BEFORE the install, so a missing key file is refused in a second rather than
    after a build. The Jev key is a file the operator names: it becomes a Secret
    built on stdin, is mounted as a file, and `TYPRYX_JEV_KEY_FILE` points at it.
    It is never an environment value, never in a ConfigMap, never an argument,
    never printed, and `typed/mode.sh secrets` refuses a terminal. Each mode
    also renders a NetworkPolicy, `typryx-egress-model`, because
    `30-network-policy.yaml` is default-deny and typryx otherwise cannot reach
    its backend. Modes are rendered whole rather than patched, for invariant
    24's reason: `kubectl patch` leaves the last-applied annotation alone, so a
    later apply of the stub would leave the patched backend in place.

    **The training log is opt-in and adds no disk.** `@decided 2026-09-30`: a
    customer can fine-tune and calibrate a model of their own on their own data,
    and typryx v0.3.0's `TYPRYX_TRAINING_DIR` is what gives them the data;
    `--typed-training` (off by default, any mode but off) sets it, on all three
    launchers through `typed/mode.sh`. Off, every mode renders exactly what it
    did before the flag existed. On, a mode gains that one variable and its
    comment and nothing else: the directory is `/var/lib/typryx/training`, on the
    `typryx-state` claim typryx already had for its ledger, because a
    PersistentVolumeClaim is a billed disk from creation (`00-base.yaml`, GOTCHAS
    81) and so a spending decision the operator makes, never a flag's side
    effect. It is not on `stack-events`, the shared bus other planes read, since
    it holds question text, and it lives as long as the `typryx-state` claim. The
    pin is v0.4.0 everywhere (v0.3.0 first read the variable; v0.4.0 is the first
    release with the `wardryx-proxy` subcommand invariant 29 runs), because an
    older image ignores the variable and writes nothing while the render says
    otherwise.

    **What it does not cover.** No cluster was involved: that the pod starts
    with the mounted Secret, and that the egress rule reaches a real model, need
    a live run, which invariants 4 and 5 already say this repository cannot hold
    in a gate. Switching back to the stub leaves `typryx-egress-model` and the
    key Secrets behind (`apply` does not prune, and keys are not deleted on this
    repository's own initiative); `--typed-mode off` does not remove a typryx an
    earlier run installed.
    *(gate: `scripts/typed-mode-is-honest.sh`, run in both callers after
    kubeconform is installed. Twenty-three cases in `scripts/gates-have-teeth.sh`: a
    missing key file accepted, a blank one accepted, the key as an environment
    value, the committed default leaving the stub, a ConfigMap in a render,
    manifests/51 drifting from the three lines the modes rewrite, a launcher
    losing a flag, a launcher not checking before it installs, a launcher
    applying manifests/51 around the mode, a harmless comment (must pass), and
    the subject taken away; then for the training log: it on without the flag,
    another object riding in with it, a real PersistentVolumeClaim riding in with
    it, a directory under no mount, a directory on the shared bus, the flag
    accepted with no typryx, a launcher losing it, a launcher not forwarding it,
    the pin going back to v0.2.0, a second tag in a document, the pin subject
    gone, and a harmless comment (must pass). The pin check reads every tracked
    file except `GOTCHAS.md`, the dated ledger, which keeps the tag that was
    current when each entry was written, and the two scripts that plant a stale
    tag as text to prove the check fails on it. Scenarios in
    `features/typed-answers-choose-where-your-data-goes.feature`.)*

27. **The gateway's declassify key is minted per cluster, comes from the
    `stack-keys` Secret, and travels on stdin.** `@decided 2026-10-04` (estate
    audit, wave 1): the tokenfuse gateway's `POST /v1/fuse/declassify` lifts a
    run's taint label, the release valve for its agent firewall. It is not
    behind `TOKENFUSE_ADMIN_KEYS`; its own credential, `TOKENFUSE_DECLASSIFY_KEY`
    (presented as `x-fuse-declassify-key`), is optional in the gateway, and with
    it unset anything that can reach port 4100 can clear a run, recorded only as
    `authenticated: false`. No manifest set it. Now the gateway container in
    `10-planes.yaml` reads it from `stack-keys`, key `declassify_key`, never a
    literal and never `optional`, and all three installers (`install.sh`,
    `cloud/gcp/install-gcp.sh`, `cloud/aws/install-aws.sh`) mint it with 24 random
    bytes: on a fresh cluster in the `create secret generic stack-keys` block, on
    a cluster whose Secret already exists by a read-before-write patch, as
    gateway_admin's migration does. Unlike every other key in that Secret, this
    one never rides the ssh command line: the create block is fed by a pipe and
    carries `--from-file=declassify_key=/dev/stdin`, the patch uses `--patch-file
    /dev/stdin`, so neither `--from-literal` nor `patch -p` ever holds it (the
    audit found `--from-literal` values on ssh argv; the other keys still ride
    it, and moving them is not done here). The installers say where the key lives
    and that clearing a run needs it, and print only the command to read it.
    Nothing in this estate calls the endpoint, so minting a key closes it by
    default and breaks nothing. The reader is tokenfuse's `declassify.rs`,
    declared in its `components.json`. An existing cluster applied with
    `kubectl apply -k` and no installer run has no `declassify_key`, so its
    gateway pod sits in `CreateContainerConfigError` until an installer is run
    (same shape as GOTCHAS 97, and deliberate: `optional` would leave the
    endpoint open silently).
    *(gate: `scripts/declassify-is-keyed.sh`, subjects found like invariant 20's
    (gateway containers by image and command) plus the tracked scripts that run
    `create secret generic stack-keys`; that every installer creates the key at
    all is invariant 17's `secret-keys-agree.sh`, which reads this manifest
    reference like any other; teeth in `scripts/gates-have-teeth.sh`; scenarios
    in `features/the-declassify-key-is-minted.feature`. Not covered: a running
    gateway refusing a call with no key, which needs a live cluster, and that
    `kubectl create --from-file=.../dev/stdin` and `patch --patch-file
    /dev/stdin` behave over ssh on a real k3s, which was checked only with a
    local `kubectl --dry-run=client`.)*

28. **Every gateway container sets the operator's ceiling on a run's budget, and
    the figure is one the gateway can start on.** tokenfuse v1.5.0 (its
    invariant 73): a run's budget came from `x-fuse-budget-usd`, the header the
    AGENT sends, and the next call of an open run could widen it, so in a
    deployment with no client keys, no identity map and no unit caps the per-run
    ceiling was whatever the agent said. `TOKENFUSE_MAX_RUN_BUDGET_USD` lowers a
    budget that came from the caller header, a policy default or the built-in
    default to that figure on every call; a caller may always ask for less, and
    a clamped call's answer carries `x-fuse-budget-clamped`. Unset, the gateway
    has no ceiling, which is what a launcher that forgot the variable ships
    with nothing reporting it.

    `10-planes.yaml` sets it to `5.00` as a literal on the gateway container
    (the `focus-export` sidecar and the MCP broker run the same image with a
    subcommand and are not gateways). `@claude 2026-10-04`: default 5.00 equals
    tokenfuse's own DEFAULT_RUN_BUDGET, so an ordinary run is unchanged and only
    a caller-declared larger budget is clamped. It is NOT set on
    `tokenfuse-cloud` and does not lower a budget the Cloud sets (tokenfuse does
    not clamp those), and it bounds each run, not an agent's total spend: an
    agent that opens a new run id gets a new ceiling's worth.

    `--run-budget-ceiling USD` (env `RUN_BUDGET_CEILING`) on all three deploy
    scripts changes it. It is checked by `budget/ceiling.sh`, the one copy of the
    validation (the gateway's own grammar: digits and up to six decimals, above
    zero, no sign or exponent), BEFORE anything is installed, and applied AFTER
    the last `apply -k` with `kubectl set env`, because `apply -k` puts the
    declared `5.00` back over anything set before it or by hand (invariant 14's
    trap, GOTCHAS 90). `set env` changes the pod template, so the gateway rolls
    to the figure by itself, which a ConfigMap patch would not do for a variable
    read at start. The price: a re-run that gives no flag rolls the gateway back
    to 5.00, and one that gives it rolls the gateway twice (apply, then the
    figure). `@claude 2026-10-04`.
    *(gate: `scripts/run-budget-ceiling-is-set.sh` for the manifest and
    `budget/ceiling.sh`, and `scripts/deploy-flags-agree.sh` for the flag, its
    ordering and its check before the install; 13 and 3 cases in
    `scripts/gates-have-teeth.sh`; scenarios in
    `features/the-run-budget-ceiling-is-set.feature`. Not covered: a running
    gateway clamping a call, which is tokenfuse's own test; and nothing was run
    on a cluster.)*

29. **The typed risk signal is off unless asked, and when on it is one stateless
    proxy that only the MCP broker reaches.** `@decided 2026-10-04` (estate
    audit, wave 1, J2): a typed risk signal may turn a call into a hold for a
    person and never into a deny, its first consumer is wardryx (v1.2.0, rule
    `hold_if_signal`), and the signal is recorded so a replay reproduces the
    decision. `--typed-risk-signal` on the three launchers (through
    `typed/mode.sh`, like the other typed flags) renders
    `manifests/56-typryx-wardryx-proxy.yaml`: typryx v0.4.0's `wardryx-proxy`
    subcommand as its own Deployment, which forwards every request to wardryx and,
    for a `POST /v1/decide` carrying a pending tool call, adds typryx's answer to
    the question "what risk class is this call" as a `signals` entry.

    Off by default, and refused when the typed mode is off (nothing to ask).
    Without the flag every render is byte for byte what it was. With it: the proxy
    answers from the SAME backend the mode chose for typryx (the same three lines
    rewritten, the same key Secret mounted, `typryx-egress-model` widened to
    select both pods and no wider) and holds NO state of its own: no claim, no
    journal, no ledger, no training log, not the shared bus (a second writer on
    typryx's hash-chained journal would fork it, and the training log holds
    question text while the proxy asks about tool-call arguments). Only the
    broker's `TOKENFUSE_WARDRYX_URL` points at it, with the pep key and fail
    closed; the LLM gateway keeps asking wardryx directly, so a typed answer never
    sits on the model path (J2-DESIGN: a model's median latency would miss the
    gateway's 250 ms and, fail-closed, refuse calls). The one hold rule is seeded
    by this flag and no other, as invariant 65 says; the README has an example
    of another rule. The broker, which asked wardryx nothing
    before, now asks about EVERY tool call.

    `@claude 2026-10-04`, choices the spec did not decide: the proxy runs with
    `TYPRYX_ALLOW_OPEN_BIND=1` because it must bind the pod address and the broker
    can send only an `Authorization` header, never `X-Typryx-Key`, so its door is
    the one NetworkPolicy that admits the broker alone (four edges: broker ->
    proxy -> wardryx, one peer and one port each); the proxy's ask deadline is 3000
    ms (typryx accepts at most 5000) and the broker's wait 7000 ms, the figures
    stack-single uses (stack-single#88), not the proxy's default 150: Jev's median
    is near 230 ms, and an own model on CPU measured p50 2,130 ms (qwen2.5:7b, 8
    vCPU, typryx-evalset bench, 2026-09-30), so 1000 ms would drop most own-model
    answers and leave every rule with nothing to read. The broker's wait must
    exceed the proxy's LONGEST ask (5000), not only the configured one; the
    broker fails closed.
    *(gate: `scripts/typed-mode-is-honest.sh`, sections 13 to 15, with the stub,
    jev and own-model modes each rendered with the flag, two of them with the
    training log too; 21 cases in `scripts/gates-have-teeth.sh`; scenarios in
    `features/a-typed-risk-signal-reaches-a-hold-only-through-the-broker.feature`.
    Not covered: a pod behind these policies, wardryx holding on a signal, and
    typryx answering through the proxy in a cluster; the proxy was run as a
    container against a stand-in wardryx and nothing else. The first cluster
    run, on 2026-10-05, found the proxy unable to read the key it was given:
    invariant 32, GOTCHAS 117.)*

30. **Every stream file this launcher puts on the events bus, and every idryx
    `--load source:path`, is a pair the readers accept.** heraldyx v0.3.0 and
    idryx v1.1.0 (bus layer 2) refuse an event whose `source` is not allowed for
    the file it came from: `<source>.ndjson` carries `<source>` for the fourteen
    registered sources, `tokenfuse-cloud.ndjson` and `tokenfuse-mcp.ndjson` carry
    `tokenfuse`, and anything else is declared with `HERALDYX_STREAMS` /
    `IDRYX_STREAMS`. A file named otherwise is counted, alerted once as
    `foreign_source` and dropped, so a renamed stream or a new plane with its own
    file silences that plane at the notifier without an error.
    `@claude 2026-10-04`: this launcher needed no rename and sets neither
    variable; its nine streams already match (the table is in the pull request
    that added this). The gate holds it from here. `@claude 2026-10-20`: one stream
    heraldyx reads is off the bus, the Keyryx witness's findings, `alerts/keyryx.ndjson`
    on the witness's own claim (invariant 75); `keyryx.ndjson` carries `keyryx`, a row
    heraldyx has from v0.8.0, and heraldyx reads a named stream file only as a regular
    file from v0.8.1, so the gate requires v0.8.1 or later.
    `@claude 2026-11-25`: a second Keyryx stream is off the bus since keyryx v0.2.0, custody's own `keyryx-custody.ndjson` in `custody/` (invariant 97), stamped `keyryx`; heraldyx reads that stem as `keyryx` from v0.10.0, pinned here, and the gate requires v0.10.0 for it. *(gate: `scripts/bus-names-match-the-source-rule.sh`, 7 cases in
    `scripts/gates-have-teeth.sh`. Not covered: what a producer stamps in
    `source` (each producer's own code, held across repositories by estate-gates
    C4), and the streams a tool writes by its own default that no manifest names
    (qryx, verdryx, engram, the console). The table is a third copy of the two
    the readers carry and nothing holds the three equal.)*

31. **The on-box chain verifier is in the default install and keeps what it
    remembers on a claim that already exists.** `@decided 2026-10-04` (estate
    audit, wave 1, bus layer 3): every stream on the bus is a hash chain
    (`prev_hash`) and nothing on a box checked one until agent-stack-go v1.1.0's
    `agent-conform watch-dir`, which turns a break into a `chain_broken` event
    (high) in its own stream, `agent-conform.ndjson`, on the bus, where heraldyx
    and the console already read. `40-routines-and-secrets.yaml` runs it as a
    CronJob every 15 minutes, mapped to the routine `agent-conform` in
    `components.json`.

    `@claude 2026-10-04`, the state: a CronJob is a new pod per run, so an
    emptyDir would forget between runs and a persistent break would be announced
    again every run; a claim of its own is a billed disk (a spending decision for
    the operator, GOTCHAS 81). So the state file sits beside the output on
    `stack-events`: no new disk, a second non-stream file on the bus that no
    reader opens, and the verifier holds the bus read-write, so "writes only its
    own output and state" is the tool's guarantee and not the mount's. It runs as
    uid 10002 with `fsGroup: 10001` like the other bus writers. A new break fails
    the Job on purpose (restart `Never`, `backoffLimit: 0`, so a retry cannot
    exit 0 over it) and `verify.sh` counts the failed pod as not Running until it
    ages out. heraldyx v0.3.0 has no catalog sentence for `chain_broken` and
    renders it with its generic wording ("raised an event this build does not have
    a description for"), which is neutral and true.
    *(gate: `scripts/chain-verifier-watches-the-bus.sh`, 13 cases in
    `scripts/gates-have-teeth.sh`; `manifest-is-true.sh` holds the declaration;
    scenarios in `features/the-chain-verifier-watches-the-bus.feature`. Not
    covered: a cluster; that the verifier can read every writer's file on a live
    RWX volume (the writers create 0644 files, read from their source), and what
    `prev_hash` cannot see: a writer compromised in its own uid forging its own
    stream with a valid chain, and truncation from the end. The emptyDir
    measurement is GOTCHAS 115; that heraldyx's mail does not name the broken
    stream is GOTCHAS 116.)*

32. **Every file a pod mounts from a Secret, a ConfigMap or a projected volume is
    readable by the user the pod runs as.** Kubernetes writes those files owned
    by root, with the pod's `fsGroup` as the group when it has one and root's
    otherwise, at `defaultMode` (0644 when nothing sets it). A key at 0440, the
    mode `typed/mode.sh` gives the Jev key and an own model's key, is readable by
    a non-root pod only through `fsGroup`. `typryx-wardryx-proxy` had none, so
    `--typed-mode jev --typed-risk-signal` left it in CrashLoopBackOff on
    `permission denied`, measured on k3d on forge 2026-10-05 and reproduced on
    kind the same day. GOTCHAS 117. The proxy now carries `fsGroup: 65532`, its
    own group (`@claude 2026-10-05`: not the stack group 10001 typryx carries,
    which is for appending to the bus, and the proxy never writes there).

    The rule: every mode a volume sets (its default and each item's) is
    world-readable, or group-readable with a group the pod will have (`fsGroup`,
    or gid 0 as its runAsGroup or a supplemental group), or the pod runs as uid
    0. The owner bit never helps a non-root pod, since the owner is root.
    *(gate: `scripts/mounted-keys-are-readable.sh`, in both callers, over every
    pod template in `manifests/*.yaml` (the kind-less `kubectl patch` bodies
    included, judged on their own securityContext because their target is named
    elsewhere) and every pod `typed/mode.sh` renders across stub, jev and
    own-model with and without a key, each with and without
    `--typed-risk-signal` and `--typed-training`. Red first on `0dd0011`: the
    four proxy renders that mount a key. 10 cases in
    `scripts/gates-have-teeth.sh`; scenarios in
    `features/a-mounted-key-is-readable-by-its-pod.feature`. Not covered: a
    container-level override of runAsUser or runAsGroup (the pod's values are
    judged), an image whose own user differs from what the manifest states, and
    volumes a pod declares but no container mounts (judged anyway).
    @measured `kind create cluster (v0.33); kubectl apply of the proxy
    Deployment as typed/mode.sh renders it at 0dd0011 and on this branch, jev
    and own-model with a key, beside typed/mode.sh secrets` 2026-10-05: at
    `0dd0011` both CrashLoopBackOff, `permission denied`, key `root:root 440`;
    fixed, both 1/1 Ready, key `root:65532 440`. Not run: the whole stack,
    Calico, or a real Jev or model call.)*

33. **Every example of a tokenfuse client key spec here splits the way tokenfuse
    splits it: `secret:key_id`, the key id a bare name.** `TOKENFUSE_MCP_KEYS`
    and `TOKENFUSE_CLIENT_KEYS` are both read by tokenfuse's
    `ClientKeys::from_spec`, which splits each comma-separated entry on its LAST
    colon, because a secret may itself contain colons. README.md and
    `manifests/52-tokenfuse-mcp-broker.yaml` showed the key id as an
    `agent://` URI, which tokenfuse reads as the secret `<secret>:agent` and the
    key id `//<domain>/<name>`: the broker starts, the spec counts as usable,
    and every caller presenting the secret the operator meant is refused 401.
    @measured `ClientKeys::from_spec` on the README's string, as a scratch unit
    test at tokenfuse `a99a6a7` (`cargo test -p tokenfuse-gateway --lib`)
    2026-10-05: one entry, `resolve("pick-a-different-long-secret")` None, key
    id `//acme.example/broker-caller`. Not hit on a cluster as far as any record
    shows, so there is no GOTCHAS entry; the examples were corrected to
    `broker-caller`.
    *(gate: `scripts/client-key-ids-are-bare.sh`, in both callers, over every
    tracked file but `GOTCHAS.md`, `evidence/` and the two scripts that plant
    the shape; it judges literal values in shell (`NAME=value`) and YAML (flow
    and block `name:`/`value:`) form and fails when it finds none. Six cases in
    `scripts/gates-have-teeth.sh`; scenarios in
    `features/a-client-key-example-splits-the-way-tokenfuse-splits-it.feature`.
    Not covered: a value built from a shell variable, which is not judged; a
    URI with no `//` after its last colon looks like a correct entry by text;
    and what an operator types into their own Secret.)*

34. **A public repository carries no quote of the owner.** `@decided
    2026-09-09` (paraphrased): in a public repository there is no verbatim
    quote of the owner, no provenance marker naming the owner and no sentence
    attributing a decision to the owner by name. A decision is still recorded,
    so a later reader does not re-derive it: `@decided YYYY-MM-DD` and a
    paraphrase in our own words, not edited afterwards. The verbatim words live
    in private places only. The owner's name as copyright holder or author is
    ownership, not a quote. @measured `the gate below against origin/main at
    c0b3fc7` 2026-10-08: 16 findings in 8 files (four owner markers, in
    GOTCHAS.md 96, components.json, `manifests/00-base.yaml` and a range-run
    plan; two quotes, one Ukrainian and one English that appeared twice; three
    more mentions by name in HANDOFF.md and the range findings; a Ukrainian
    file name and a probe's Ukrainian output, now translated). Each rewritten as `@decided` and a
    paraphrase, or without the name; zero after.
    *(gate: `scripts/no-owner-quotes.sh`, over every tracked text file: the
    owner's marker, any Cyrillic, any guillemet, and the owner's first name or
    surname outside a copyright, author or maintainer line; it refuses to report
    OK on no tracked text file; scenarios in
    `features/public-text-carries-no-owner-quotes.feature`; seven cases in
    `scripts/gates-have-teeth.sh`, among them a pass case for the owner as
    copyright holder. Not covered: a quote in English with no name beside it
    ("the class he asked for" was found by reading, not by the gate), and git
    history, which keeps whatever an earlier commit said.)*

35. **A container that needs a temp directory and runs with a read-only root
    has a writable, size-limited one.** SQLite writes a VACUUM's working copy,
    and a sort too big for memory, to a temp file; Go spools a large upload to
    one. With `readOnlyRootFilesystem: true` and nothing writable to put it in,
    SQLite answers `disk I/O error (6410)`, no temp path. Found by the costcrew
    v0.4.0 pin (#133, and stack-single#93 for the same image): the first start
    over a v0.3.0 store dropped the clear-text session tokens and then could
    not VACUUM their bytes out of the file, and said so only as a WARNING, so
    every gate stayed green. GOTCHAS 120. Both pods that open the costcrew store
    (the console and `costcrew-crew`, which can be the first to open it after an
    upgrade) mount a memory emptyDir at `/tmp` with `sizeLimit: 128Mi`. Memory
    on purpose: a disk emptyDir past its sizeLimit gets the pod evicted, a tmpfs
    at its limit fails one statement with "database or disk is full". The pages
    count against the container's 512Mi limit only while a temp file exists.
    @measured `stack-single scratch compose projects on Docker Desktop, the same
    image with a read-only root, v0.3.0 with a signed-in session then v0.4.0`
    2026-10-08: without a temp the warning; with a 128 MB tmpfs at /tmp no
    warning, `sessions_reset` journaled with `ended: 1`, the old cookie's bytes
    gone from app.db and its -wal. Not run on a cluster.
    *(gate: `scripts/read-only-root-has-a-temp.sh`, in both callers, over every
    container in every pod template in `manifests/*.yaml` whose image is in its
    `NEEDS_TEMP` list (costcrew today): a read-only root needs a mount at `/tmp`
    that is not readOnly, or a TMPDIR inside one, and an emptyDir there needs a
    sizeLimit; it refuses to report OK on no such container. Red first on
    `c0b3fc7`: both costcrew containers. Teeth cases in
    `scripts/gates-have-teeth.sh`; scenarios in
    `features/a-read-only-container-has-a-temp.feature`. Not covered: an image
    that needs a temp and is not in `NEEDS_TEMP`, whether 128Mi is enough for
    the store a real cluster grows, and a pod on a running cluster.)*

36. **Closing a retained reservation is off by default, and when it is on the
    gateway and the console read the same secret.** `@decided 2026-10-11`
    (paraphrased, recorded in tokenfuse): a retained reservation is closed by a
    person after a passkey assertion in the console, which mints a short-lived
    token the gateway verifies; both are keyed by one shared secret.
    `@claude 2026-10-12`: on a cluster that secret is the operator's choice.
    Neither `10-planes.yaml` nor `20-console.yaml` names
    `TOKENFUSE_CLOSURE_SECRET` or `GENARYX_CLOSURE_SECRET_FILE`, and no
    `57-closure` file is in `kustomization.yaml`. `closure/up.sh` is the only
    path that turns it on: it mints the secret once into the `closure-keys`
    Secret (64 hex characters, `--from-literal`, no trailing newline) and
    reuses it on every later run, then patches the gateway
    (`manifests/57-closure-gateway-patch.yaml`, the variable from a
    `secretKeyRef`) and the console (`manifests/57-closure-console-patch.yaml`,
    the Secret mounted read only at `/run/closure` and
    `GENARYX_CLOSURE_SECRET_FILE` naming that file). No newline matters
    because the console trims whitespace from the file and the gateway reads
    its variable as given. `closure/down.sh` reverses both with their
    `$patch: delete` counterparts, invariant 24's mechanism and for its reason,
    and keeps the Secret unless `--delete-secrets` is passed. It takes effect
    only with a tokenfuse image that serves `POST /v1/retained/close` and a
    console image with the close command: tokenfuse v1.9.0 and console v1.1.34,
    pinned here since 1.1.35, are the first that do.
    *(gate: `scripts/closure-off-by-default.sh`, in both callers, which refuses
    to report OK on a missing patch, unpatch or `up.sh`;
    `scripts/manifests-valid.sh` skips the four patch bodies by name, each with
    its own check; `scripts/mounted-keys-are-readable.sh` and
    `scripts/secret-keys-agree.sh` judge the patch and `up.sh` like any other;
    teeth in `scripts/gates-have-teeth.sh`; scenarios in
    `features/closing-a-reservation-is-opt-in.feature`. A token minted by a
    running console and verified by a running gateway: @measured
    `evidence/closure-e2e/run.sh` on Docker Compose with tokenfuse v1.9.0 and
    console v1.1.34, 2026-10-12, 29 of 29 twice (`evidence/closure-verified.md`).
    Not covered: a cluster, and `closure/up.sh` or `down.sh` run against a real
    API server.)*

37. **The agent firewall runs in enforce on every gateway this launcher starts, and one
    switch changes it.** `@decided 2026-10-13`: the launcher runs TokenFuse's agent firewall
    in `enforce` by default, shipped as its own change after a test stack, and an operator
    keeps one switch to run it in `shadow` or `off`. `@claude 2026-10-13`: an unset
    `TOKENFUSE_FIREWALL` reads as `shadow` in TokenFuse (`crates/gateway/src/firewall.rs`,
    `from_env`), which refuses nothing, so a launcher that forgets the variable ships a
    gateway that protects nothing and says nothing about it. TokenFuse also ignores a
    misspelt value without a word, so the switch is validated here and not there.

    `@claude 2026-10-13`, correction, same day: the sentence above is stale. Since TokenFuse
    v1.11.1 an unrecognised `TOKENFUSE_FIREWALL` exits 2 before the listener binds (invariant 94
    of that repository), so TokenFuse no longer starts in shadow on a typo. The launcher still
    validates the word first, so the mistake is found before the install and not at pod start.

    The literal `{ name: TOKENFUSE_FIREWALL, value: "enforce" }` is on the gateway container
    in `manifests/10-planes.yaml`. `--firewall enforce|shadow|off` on `deploy.sh`,
    `cloud/gcp/deploy-gcp.sh` and `cloud/aws/deploy-aws.sh` changes it: `firewall/mode.sh`
    refuses any other word before anything is installed, and the value is set with
    `kubectl set env` AFTER the kustomization, the only position where it sticks (invariant
    14's trap, the rule of invariant 28). A re-run without the flag returns the gateway to
    enforce. The MCP broker and the `focus-export` sidecar are not gateway starts and carry no
    switch: the broker asks the gateway before it forwards a call, and the serve path is the
    only one that reads the firewall.

    What enforce changes: a request is never refused for the text of a tool it declares
    (invariant 93 of TokenFuse: a finding labels the run, it does not decide). The starter
    rule then refuses a later exec, write or egress call by a run that read untrusted input,
    or that a declared tool has labelled. Shadow records the same decisions and lets them
    through.
    *(gate: `scripts/firewall-is-enforce-by-default.sh`, which finds every gateway start under
    `manifests/` by the definition invariant 20 uses and fails on a missing, duplicated,
    non-literal or non-enforce value, on a validator that accepts or refuses the wrong word,
    and on a deploy path that checks the mode after its first apply; `deploy-flags-agree.sh`
    holds the flag's ordering; twelve teeth cases in `scripts/gates-have-teeth.sh`; scenarios
    in `features/the-agent-firewall-is-enforce-by-default.feature`. Not covered: that a running
    gateway refuses a call, which needs a cluster; how a rolling update behaves when the mode
    changes; and the TokenFuse side of the rule, which is that repository's own test suite.)*

38. **The PII scanners run in shadow on every gateway and every MCP broker this launcher starts, and one switch changes them.** `@decided 2026-10-13` (paraphrased): the launcher runs TokenFuse's personal-data scanners in shadow by default, so personal data in prompts and tool arguments is reported and the call still goes through, and an operator keeps one switch to run them in mask or block, or in off. `@claude 2026-10-13`: an unset `TOKENFUSE_DLP_PII` reads as off in TokenFuse, and so does any misspelt value, without a word. The MCP broker reads `TOKENFUSE_MCP_DLP_PII` the same way and does not trim a space around the word, so the switch is validated here and not there. `@claude 2026-10-13`, correction, same day: that is stale. Since TokenFuse v1.12.0 a misspelt value of either variable exits 2 at start (invariant 98 of that repository), and both accept their words in any case with surrounding spaces ignored. An unset variable still reads as off. The launcher's check also refuses a padded word, a stricter rule than TokenFuse's, so the manifest and the flag say the same thing.

    The literal `{ name: TOKENFUSE_DLP_PII, value: "shadow" }` is on the gateway container in `manifests/10-planes.yaml`, and `{ name: TOKENFUSE_MCP_DLP_PII, value: "shadow" }` on the broker container in `manifests/52-tokenfuse-mcp-broker.yaml`. `--pii-mode off|shadow|mask|block` on `deploy.sh`, `cloud/gcp/deploy-gcp.sh` and `cloud/aws/deploy-aws.sh` changes both. `pii/mode.sh` refuses any other word before anything is installed. The value is set with `kubectl set env` after the kustomization and after the typed render, the only position where it sticks, and the broker is set only when the typed plane applies its file. A re-run without the flag returns both to shadow.

    What shadow does, as TokenFuse `33512db` does it (measured by another worker on that checkout, `@claude 2026-10-13`, not re-run here): the gateway forwards the prompt unchanged and adds an `x-fuse-dlp` header to its answer, carrying the count and kinds and never the values, and logs nothing; the broker forwards tool arguments unchanged, logs a warning, and marks `_tokenfuse.dlp_pii` on tool responses. Neither writes an event on the bus or a trace row, and the personal data still reaches the provider. Shadow never writes the matched text.
    *(gate: `scripts/pii-is-shadow-by-default.sh`, which finds every gateway start and every MCP broker start under `manifests/` by the definitions invariants 20 and 37 use, and fails on a missing, duplicated, non-literal or non-shadow value, on a validator that accepts or refuses the wrong word, and on a deploy path that checks the mode after its first apply; `scripts/deploy-flags-agree.sh` holds the ordering of the flag for both variables; teeth in `scripts/gates-have-teeth.sh`; scenarios in `features/the-pii-switch-is-shadow-by-default.feature`, bound to teeth cases by eye, as invariant 37's are. Not covered: that a running gateway or broker records a finding, which needs a cluster; what TokenFuse writes beyond the count and kinds, which is that repository's own test suite; and whether shadow is the right trade for a given workload.)*

39. **The gateway's client keys and identity map come in as files, the gateway image reads them before the cluster is written, a re-run keeps them, and the gateway rolls exactly when what it reads changed.** `@decided 2026-10-13` (paraphrased): the cluster launcher takes the client keys and the identity map as files, as stack-single's installer does (stack-single invariant 29): the keys become a Secret, the map a ConfigMap mounted read only into the gateway, a changed map rolls the gateway because a ConfigMap change restarts nothing by itself, and the same two checks run before anything is applied, the shell grammar first and then the pinned gateway image reading the pair in a throwaway container with no network, refusing a map that configures nothing, a map key id with no secret and a client key with no binding.

    `@claude 2026-10-13`, the choices the decision left open. `identity/up.sh` is its own opt-in script for an installed stack, like `closure/up.sh`, and not a deploy flag: the two objects are not in any manifest, so every deploy and every `kubectl apply -k` leaves them alone, and an onboarding change does not need a deploy. The image check runs with `docker` on the operator's machine, with the image the running gateway Deployment names, so nothing reaches the cluster before the gateway's own parser has read the files; the container is the pod as `10-planes.yaml` runs it (its command as the entrypoint, uid `10001:10001`, a read-only root, no capabilities, `--network none`), and the keys reach it through the environment, never its command line. The keys are written from stdin as a JSON body to `kubectl create -f -` or `kubectl patch --patch-file /dev/stdin`, never an argument and never `kubectl apply`, whose last-applied annotation would keep a second copy on the Secret. The map's PATH is a key of the map's own ConfigMap (`map_path`), read as `TOKENFUSE_IDENTITY_MAP` through an optional `configMapKeyRef`, because the gateway refuses to start on a path that names no file: a literal path would stop every cluster that has no map. The volume projects only `identity.json`, at 0444. The gateway rolls because `up.sh` writes the map's sha256 and the Secret's resourceVersion onto its pod template (`taipanbox.dev/identity-map-sha256`, `taipanbox.dev/client-keys-version`, `off` when absent) with `kubectl patch`, which `apply -k` leaves alone (GOTCHAS 113): the same content writes nothing and rolls nothing, a run cut short after a write is repaired by the next, and an object edited by another hand is found by `verify.sh` and rolled by the next run after the image has read it. After a roll, `up.sh` reads the start-up lines of the pod carrying those annotations and fails when it reports other keys than it was given. `verify.sh` compares both annotations with the objects and, while keys are on, requires a call with no key and a call with an unknown key to be refused 401 with the gateway's own `x-fuse: unauthorized`, so a provider's 401 behind a gateway that took no keys cannot pass. Felyx and the drills send no `x-fuse-key` and are refused 401 while keys are on, as on stack-single. Turning either off is the operator's delete of its object and a run with no file; the script deletes nothing. `@claude 2026-10-17`: invariant 50 makes the keys required and mints them when no file is given, so the keys can no longer be turned off and the references above read `optional` for the map alone; Felyx now sends the minted key from `felyx-client-key`, and the drills still send none. `@claude 2026-12-10`: the MCP broker is the one container beside a gateway that reads the map, read only and never the keys, because tokenfuse invariant 159 holds a static key to its agents at the broker too (invariant 102); the gate names it and refuses it the keys or a writable mount.
    *(gate: `scripts/identity-files-are-checked.sh`, in both callers, which reads every gateway start in `manifests/` by invariant 20's definition, runs `up.sh --check-only` against about thirty hostile files with stand-in tools that only record being run, runs the gateway image the manifest pins through a docker that records its arguments, and runs `up.sh` against a stub `kubectl` that keeps the objects in a file; it refuses to report OK with no gateway start, no `identity/up.sh`, no Docker or no image. 36 cases in `scripts/gates-have-teeth.sh`; scenarios in `features/client-keys-and-the-identity-map.feature`, bound to the cases by name, checked both ways by hand. @measured `evidence/identity-kind/run.sh` 2026-10-13 on kind v0.33.0 (Kubernetes v1.37.0) with tokenfuse v1.11.0, from empty: 46 of 46, twice (`evidence/identity-verified.md`). Not covered: a unit refused at its monthly cap; the whole stack with Calico, Longhorn and wardryx; a cloud cluster; an operator whose machine has no Docker, or whose Docker daemon is remote and cannot see the staged map, who cannot use `up.sh` at all (it refuses, it does not pass).)*

40. **The AWS deploy script takes every flag the GCP deploy script takes.** `@claude 2026-10-14`: the two launchers are one launcher for two clouds, and a flag that lands in one alone is invisible from the side that lacks it. `--copilot-key-file` (Felyx on a cloud model, invariant 25) was the first such flag, and it was ported with the same semantics: the key is read from the file, sent to the node on stdin, written under umask 077 and shredded there, and never passed as an argument.
    *(gate: `scripts/aws-takes-every-gcp-flag.sh`, which compares the case arms of the two option parsers. It fails on a GCP flag the AWS parser does not take, on an allow-list entry that names no GCP flag or a flag AWS now takes, and on either parser not found. Seven teeth cases in `scripts/gates-have-teeth.sh`. Not covered: whether two arms assign the same variable or consume the same number of arguments, which is read by hand; and a missing key file, which both launchers refuse only after the cluster is installed.)*

41. **A secret is minted from a bounded read, by one generator, so minting one ends on its own whatever SIGPIPE is set to.** `@claude 2026-10-14`, ported from stack-single (its invariant 31), where a pre-push hook hung on a Mac. The three deploy scripts generated the operator password with `( set +o pipefail; LC_ALL=C tr -dc 'A-Za-z0-9' </dev/urandom | head -c 28 )`, GOTCHAS 25's fix, which holds only while SIGPIPE is at its default: with SIGPIPE ignored, as git runs a hook, macOS's `tr` never exits and GNU `tr` prints a write error (GOTCHAS 125). @measured `perl -e '$SIG{PIPE}="IGNORE"; alarm 5; exec @ARGV' bash -c` over deploy.sh's line, macOS 27.0.1, bash 3.2.57, 2026-10-14: killed by the alarm at 5 s (exit 142); `gen 28` the same way printed 28 characters at once. Nothing here runs a deploy under a hook, so nothing hung. `lib/gen.sh` is the one copy: it reads `head -c 4096 /dev/urandom`, keeps the 62 characters with `tr` and cuts to N in bash, so nothing closes a pipe early; its length check returns 1 with a sentence on stderr, and each caller's `|| die` names the step. The three deploy scripts source it once the checkout is known.
    *(gate: `scripts/gen-is-bounded.sh`, in both callers. Subjects are every tracked `*.sh` and `.githooks/*` but itself and the teeth harness: (A) every read of `/dev/urandom` in code is `head -c <count> /dev/urandom`; (B) a control runs the unbounded line with SIGPIPE ignored and a 3 s bound and requires it not to end or to write to stderr, so the harness is known to reproduce the fault; (C) every `gen()` defined is run 20 times for each N any file asks for, SIGPIPE ignored, 10 s bound, and must end, exit 0, print exactly N of A-Za-z0-9 with nothing on stderr and no value twice, and once more with a `head` that returns nothing, when it must fail, print nothing and say why; (D) `gen()` is defined only in `lib/gen.sh`, and a file asking it for a value sources `lib/gen.sh` above its first ask. It refuses to report OK on no subject, no read, no `gen` or no length. Eleven cases in `scripts/gates-have-teeth.sh`; scenarios in `features/a-secret-is-minted-whatever-sigpipe-is.feature`, bound to the cases by name, by eye. Not covered: a generator not named `gen`, a length asked for through a variable, and a deploy script run end to end.)*

42. **A typed deploy comes up green on its own: every Secret a typed manifest reads, and is not optional about, is created here when absent and never overwritten when present.** `@decided 2026-10-14` (paraphrased): the deploy scripts mint the typed-answer door's two Secrets when they are absent and never overwrite one, as stack-single's installer already does. typryx reads `typryx-keys` (`TYPRYX_KEYS`) and tokenfuse's MCP broker reads `tokenfuse-mcp-broker-keys` (`TOKENFUSE_MCP_KEYS`, and `TOKENFUSE_MCP_SECRETS`, whose `typryx_key` has to be typryx's own bearer), both through a non-optional `envFrom`, so without them each container waits in CreateContainerConfigError. Both were documented as made by hand, and no launcher made them. @measured `cloud/gcp/deploy-gcp.sh --with-typed --typed-risk-signal` on a GCP test cluster, 2026-10-14: both pods Pending, each rollout timed out after 300 s, verify 15 passed / 1 failed / 3 noted; with both made by hand, 16 / 0 / 3. GOTCHAS 126.

    `typed/mode.sh door-secrets` is the one copy of the decision (invariant 26's file), and each launcher calls it in its typed branch before the render, from the names `kubectl get secret ... --ignore-not-found -o name` prints and, on stdin, the existing `TYPRYX_KEYS`. Both present: both kept, nothing created. Neither: both minted, two fresh 40-character bearers from `lib/gen.sh` (invariant 41), typryx's identity `agent://<--trust-domain>/typed-broker` (`set-me.invalid` without the flag), the broker's key id the bare `broker-caller` (invariant 33). Only `typryx-keys`: the broker's minted, its vault carrying the bearer read from the cluster. Only the broker's: the deploy stops and says why, since a new typryx key would not be the one the broker's vault holds. The documents go to `kubectl create -f -` on stdin: `create` refuses an existing Secret where `apply` would replace it, and `apply` would also keep a second copy of every value in its last-applied annotation. It prints the commands that read a value back and never a value. `@claude 2026-10-14`: a trust domain set after the first typed deploy does not move the identity of a `typryx-keys` already minted, because it is never overwritten; delete it and re-run to mint a new one.
    *(gate: `scripts/typed-door-is-minted.sh`, in both callers, after kubeconform. (A) every Secret named by an `envFrom` `secretRef`, a `secretKeyRef` or a secret volume in manifests/51, 52 and 56 and in every mode's render with and without the risk signal, not optional, is minted by `door-secrets`, emitted by `typed/mode.sh secrets` for the same flags, created by a tracked installer, or named in the gate's `OPERATOR_MADE` list with its reason (empty); (B) every launcher, found as invariant 26's gate finds them, calls `door-secrets` with `--have` inside its typed branch above the render, sends the output to `create -f -` and never to `apply`; (C) `door-secrets` run in every state: the two documents schema-valid, the bearers distinct, fresh and at least 32 characters, the vault carrying typryx's bearer, the key id bare, the identity in the trust domain, no value on stderr; refusals with no document on the broker's Secret alone, an unreadable bearer, a bad domain, garbage in `--have`, no `--have`, typed off and `--have` given to another verb; (E) each launcher's door block lifted and run with a stand-in `k_` over a stand-in cluster from all four starting states, a Secret that existed byte for byte unchanged and no value on a `k_` command line. It refuses to report OK on no typed manifest, no reference, no launcher or no door block. Teeth in `scripts/gates-have-teeth.sh`; scenarios in `features/the-typed-door-is-minted.feature`, bound to the cases by name, by eye. Not covered: a real API server (the stand-in cluster answers exactly the three commands the block sends), `kubectl create -f -` over ssh with sudo on a real k3s node, and a pod that starts with the minted keys and answers through the broker, which needs a cluster run.)*

43. **The policy store's volume is on the `stack-policy` class, which keeps a readable replica on the store's own node, keeps the revision counter on, keeps a failed replica for 48 hours and retains its data; no installer turns Longhorn's automatic salvage off.** `@claude 2026-10-14`, from GCP stack-k8s v1.1.44 (GOTCHAS 129): a two-minute cut of the node holding the engine left every replica in error, the kubelet tried to format the device, and Postgres then refused its own checkpoint. Longhorn's default class (`longhorn`, `dataLocality: disabled`, `disableRevisionCounter: "true"`, `staleReplicaTimeout: "30"`, `reclaimPolicy: Delete`, as shipped in v1.7.2) was the class the store had. `manifests/15-policy-store.yaml` names `stack-policy` in its claim template, and the three Longhorn installers create that class in a heredoc, not the default one. **Changing the claim of an existing StatefulSet is refused by the API server** (`@measured kind node image kindest/node@sha256:a1ed56cf..., apply a StatefulSet whose claim names standard, then apply it with stack-policy in that claim, 2026-10-14`: `spec.volumeClaimTemplates: Invalid value ... StorageClassName: stack-policy`, apply exit 1), so an existing cluster keeps its `longhorn` volume until a planned migration (GOTCHAS 129). **Before any deploy applies the manifests, it refuses a cluster whose policy-db is on another class, with one sentence that names the migration in GOTCHAS 129.** The check is `lib/policy-store.sh`, called by `deploy.sh`, `cloud/gcp/deploy-gcp.sh` and `cloud/aws/deploy-aws.sh` before their first `apply -k`. There is no opt-out flag, because an opt-out would only reproduce the refusal in the middle of the apply. `@claude`: whether the class prevents the format on its own is not shown; it lowers the chance that the engine has no readable copy, and that is what stops the format. Not measured: the write-latency cost of the revision counter, and whether a partitioned engine keeps serving through the local replica. That needs the live partition rerun.
    *(gate: `scripts/policy-store-survives-a-partition.sh`, in both callers. (A) `manifests/15-policy-store.yaml`'s policy-db claim template names `stack-policy`; (B) every tracked installer that applies Longhorn's `deploy/longhorn.yaml` writes a `stack-policy` StorageClass in a heredoc, applies it, has `provisioner driver.longhorn.io` and `reclaimPolicy Retain`, carries `numberOfReplicas "3"`, `dataLocality "best-effort"`, `disableRevisionCounter "false"`, `staleReplicaTimeout "2880"` and `fsType "ext4"`, sets no key twice, and does not mark the class default; (C) no installer patches `auto-salvage` to false. It refuses to report OK on no manifest, no Longhorn installer or no claim template. Eleven cases in `scripts/gates-have-teeth.sh` for that gate, and nine more for the refusal (`scripts/policy-store-refuses-an-old-claim.sh`: six scenarios under a fake kubectl, then placement in every deploy script, before its first apply); scenarios in `features/the-policy-store-keeps-a-readable-replica.feature`, bound to the cases by name, by eye. Not covered: whether Longhorn schedules a replica on the workload's node, whether a partitioned engine keeps serving, and an existing cluster's volume, which no gate can see.)*
44. **A cost report never under-reports: a running machine type with no published rate makes `cloud/aws/cost-live.sh` and `cloud/gcp/cost-live.sh` exit non-zero and name the type, and no total prints.** `@claude 2026-10-14`, my reading of a measured under-report: the AWS script counted an unknown instance type as zero, so a run on 2026-10-14 printed a total of 0.0902 USD/hour for a cluster that costs about 1.30 USD/hour, as reported in that run. The fix adds the m7i.xlarge rate and makes the two scripts refuse an unknown type instead of pricing it at zero. *(gate: `scripts/cost-live-refuses-unknown-rates.sh`, which runs both scripts with a stub cloud CLI on PATH; teeth cases in `scripts/gates-have-teeth.sh`.)*
45. **Cluster DNS keeps a replica through a drain, and the installers change k3s's coredns only in ways k3s's own reconcile leaves alone.** `@claude 2026-10-14`. k3s v1.36.2 ships coredns as a plain manifest (`manifests/coredns.yaml` in k3s, not a HelmChart, so a HelmChartConfig cannot reach it): no replica count, a topology spread over host names (`DoNotSchedule`) and zones (`ScheduleAnyway`), no PodDisruptionBudget. The installers scale it to two, or to three from five nodes (invariant 12), and, when there are two replicas or more, apply a PodDisruptionBudget of their own (`kube-system/coredns`, `minAvailable: 1`, selecting `k8s-app: kube-dns`), so a drain of two nodes at once cannot take every replica. A budget is an object k3s never manages. k3s's docs say its packaged manifests should not be altered and are re-written on every start; a patch to k3s's coredns Deployment is therefore not made, and `scale` is the one change, because that manifest sets no replica count (read from k3s v1.36.2 `manifests/coredns.yaml`, `@claude`, not yet seen on a cluster). `verify.sh` fails a multi-node cluster with no budget. What this does not hold, and GOTCHAS 128 has the table: a node that DIES keeps its replica's address in the kube-dns Service until it is NotReady (50 s by Kubernetes' default), and a share of lookups fails or waits until then. @measured `scratchpad/dns/run2.sh` on local kind v0.33.0, 2026-10-14, one run each: as shipped, last bad lookup 53 s after the kill; three replicas 43 s; client `timeout:1 attempts:3` 51 s; `node-monitor-grace-period` 20 s 16 s, which is not taken because Kubernetes asks for more than 45 s (its HTTP/2 health check) and a shorter grace marks live nodes NotReady when an API server goes away.
    *(gate: `scripts/cluster-dns-has-a-budget.sh`, in both callers, over every tracked script that installs a k3s server (found as invariant 18's gate finds them): the replica policy (two, three from five nodes, one alone) as the same three lines in every installer, before the scale; the budget applied after the scale, only inside `if [ "$DNS_WANT" -ge 2 ]`, the same document in every installer, no code line patching, editing, setting or applying k3s's coredns Deployment, and `verify.sh` checking it; it refuses to report OK on no installer. Eleven teeth cases in `scripts/gates-have-teeth.sh`; scenarios in `features/cluster-dns-keeps-a-replica-through-a-drain.feature`, bound to the cases by name, by eye. Not covered: a drain on a real cluster, which was not run; the window a crashed node costs, which stays.)*
46. **A node that is shut down stops its pods before its network, and verify.sh does not count the pods that stop left behind.** `@claude 2026-10-14`. k3s's unit stops with `KillMode=process`, so on a reboot the containers outlive the kubelet and systemd brings the network down under a pod still writing to the RWX (NFS) volume (GCP, 2026-10-14: a reboot hung 7 minutes, 8m19s in all). The installers give every k3s node two settings, written before k3s starts: a KubeletConfiguration drop-in in the directory k3s always passes to the kubelet as `--config-dir` (`<DataDir>/agent/etc/kubelet.conf.d`), with `shutdownGracePeriod: 60s` and `shutdownGracePeriodCriticalPods: 15s`, and a systemd-logind drop-in with `InhibitDelayMaxSec=180`, because systemd waits only 5 s for the kubelet's inhibitor by default. The installer restarts systemd-logind so the drop-in is read now. Priority bands (Longhorn's managers before the workloads) are not used: GOTCHAS 130 names that as not done. A node that stops its pods this way shows them as Failed with reason Terminated, and `verify.sh` notes them by name and does not count them, while a crash loop is still counted. What this does not hold: a live shutdown measured with the setting in place, which is the supervisor's scheduled check.
    *(gate: `scripts/nodes-stop-their-pods-first.sh`, over every tracked installer: the same kubelet document and the same logind drop-in in each, the critical period below the total, the total at most 120 s, our workloads' window at least the slowest pod stop a manifest allows plus 5 s, the two files written onto each node just above its k3s install, no install passing `--kubelet-arg=config-dir`, the inhibitor asked of every node after the last install, and `verify.sh`'s pod count run over a stand-in kubectl; it refuses to report OK on no installer. Teeth cases in `scripts/gates-have-teeth.sh`; scenarios in `features/a-node-stops-its-pods-before-its-network.feature`, bound by name, by eye.)*
47. **Every shell script in this repository parses under the bash a Mac ships, and a node check reads only the lines its own probe printed.** `@claude 2026-10-14`. macOS still ships bash 3.2.57 as `/bin/bash`, and CI runs bash 5, so a script can pass every gate in CI and still not parse for an operator. `security-tests.sh` did not parse at all (GOTCHAS 131): sections 10 and later never ran. Its node checks over `ssh` also read whatever the login shell printed, so an Ubuntu banner read as the etcd answer. Every tracked `*.sh` and `.githooks/*` must parse under `/bin/bash` and under the `bash` on PATH when those differ, and must not use a construct only bash 4 has (`declare -A`, `mapfile`, `&>>`, case-changing expansions, and similar, in code and not comments). Every node probe runs through `node_probe`, which runs `ssh` quietly and keeps only lines the remote side prefixed `SECCHK:`.
    *(gate: `scripts/shell-scripts-parse.sh`, over every tracked shell script, and `scripts/node-checks-read-their-own-answer.sh`, which checks that `security-tests.sh` runs `ssh` only inside `node_probe` and that a stand-in `ssh` printing a banner yields the command's answer alone; both in both callers, and both refuse to report OK on nothing. Teeth cases in `scripts/gates-have-teeth.sh` (five here); scenarios in `features/` are not added for this, the gate names are the record. Not covered: a live `security-tests.sh --nodes` run from a Mac, which was not run here.)*
48. **Every k3s server an installer starts is started with `--secrets-encryption`, and the suite that checks it expects encryption.** `@claude 2026-10-14`. k3s does not encrypt Secrets at rest unless a server is started with the flag, and it is an install-time decision: retrofitting it on a running cluster is what cost one cluster its Secrets (GOTCHAS 18). The three installers already pass it on the first server and on every joining server, and this gate holds that: each `sh -s - server` invocation carries the flag on a line of code, not in a comment. `security-tests.sh` section 7 reports a plaintext canary as a failure that names the flag. On an existing cluster the flag is not added by this gate; GOTCHAS 131 has the k3s steps, which are not run here.
    *(gate: `scripts/servers-encrypt-secrets.sh`, in both callers, over every tracked script that installs a k3s server (found as invariant 18's gate finds them): every server invocation through its `get.k3s.io` line carries `--secrets-encryption` in code; section 7 keeps its plaintext failure and its OK. Five teeth cases in `scripts/gates-have-teeth.sh`. Red-first: the installers already carry the flag on `main` (six invocations), so the gate is green there; its red is the teeth cases, each one a removal of the flag or of the section 7 expectation. Not covered: whether a running cluster encrypts, which the gate cannot see; GOTCHAS 131.)*

49. **The teeth run is split into six CI shards, and together they run every case exactly once.** `@claude 2026-10-14`: the teeth step is the slowest step of the gates check, so its cases are divided by position between parallel jobs (four at first, six since 2026-10-28). `TEETH_SHARD=i/N` runs one shard, `TEETH_LIST=1` prints the case names without running any, and a shard that owns no case fails with "measured nothing". A case in no shard would never run and a case in two would run twice; neither changes an exit code, so the split is judged by comparing the listings, not by a run. The shard count is read from `.github/workflows/gates.yml`, so the number checked is the number CI runs, and the required check `gates` passes only when the fast job and all six shards passed. Measured on `main`, run 38623885212 (2026-10-14): the teeth step took 5 min 22 s, against the 30 to 60 min the plan assumed. `@claude 2026-10-28`: six because the cases are 733 and about 705 s in all, and by position the slowest shard is 6 % over an even split at six shards (7 % at four), so more shards shorten the run without rebalancing by case time; the per-case times were read from the timestamps of the teeth logs of run 40283711030 (2026-10-26). The same change restores kubeconform from a cache keyed on its version and the Go version instead of compiling it in every job. Cancelling a pull request's superseded run was tried and left out: it delayed the replacement run by 109 s (GOTCHAS 157). `@measured gh api repos/TAIPANBOX/stack-k8s/actions/runs/<id>/attempts/<n>/jobs, created_at/started_at/completed_at per job, 2026-10-28`, one idle pool, the same hour: run 40739414968 attempt 2 (four shards, main at cf9d108) took 4 min 18 s with its longest job 246 s; run 40758465781 (six shards, kubeconform restored) took 3 min 11 s cold (attempt 1), 2 min 59 s warm (attempt 2) and 3 min 09 s (attempt 3), longest job 184, 172 and 182 s. The runner time summed over all jobs did not grow (1020 s before, 994 s warm after). Not measured: a pool with a queue, where each extra job waits for a runner of its own (GOTCHAS 157).
    *(gate: `scripts/teeth-shards-cover-every-case.sh`, in the fast job and in `.githooks/pre-push`; three planted cases and one pass case in `scripts/gates-have-teeth.sh`, named `teeth-shards-cover-every-case: ...` (the matrix case plants the last shard dropped from the six); scenarios in `features/the-teeth-run-is-sharded.feature`, bound by name, by eye. Not covered: the wall time of a PR's shards, which is read from its CI run, and a shard that fails for a reason of its own, which that shard's own log reports.)*

50. **The gateway never answers an unnamed caller: it does not start without client keys, its identity map is strict, and a deploy given no files mints a key for the console's copilot and, since invariant 102, one key per operator agent, each bound to its own agent id, and never rewrites either.** `@decided 2026-10-17` (paraphrased): close the agent-security findings of the 2026-10-17 review, starting with the defaults; here finding F-001's cluster half, the design stack-single's installer already carries (its invariant 35). `@claude 2026-10-17`: with `TOKENFUSE_CLIENT_KEYS` unset the gateway admits every caller the NetworkPolicy lets in and takes `x-fuse-agent-id` as written, and this launcher read the keys through an OPTIONAL reference and shipped no object, so a default cluster ran keyless. Now `manifests/10-planes.yaml` reads `TOKENFUSE_CLIENT_KEYS` from `gateway-client-keys`/`client_keys` with no `optional`, so a gateway with no keys waits in CreateContainerConfigError rather than starting open (the declassify key's shape, invariant 27), and sets `TOKENFUSE_IDENTITY_STRICT: enforce` as a literal. The map's reference stays optional, so an operator's keys with no map still start, as on stack-single. The only built-in caller of the gateway that can present a key is Felyx (genaryx invariant 24, console v1.1.45 on): `20-console.yaml` hands the console `GENARYX_COPILOT_FUSE_KEY` from the Secret `felyx-client-key`, the one object it reads, so the console never holds the gateway's spec. The drills (mockryx v0.2.1) cannot send a key, and are refused 401 until mockryx can (named, not fixed here). `lib/identity-mint.sh` is the one copy of the mint, sourced by the three deploy scripts and by `identity/mint.sh` (a cluster applied by hand) and run after `apply -k` and the trust-domain patch: on a cluster with no keys it mints `felyx` (bound to exactly `agent://<td>/genaryx/felyx`, unit `console`) and `agents` (bound to `agent://<td>/agents/*`, unit `agents`) with `lib/gen.sh`, creates the Secret labelled `taipanbox.dev/identity=minted`, `felyx-client-key` and the map's ConfigMap, all on stdin through `kubectl create -f -`, and writes the agents' key to `$ROOT/agent-key` (0600, gitignored, an operator-file shape), whose path the deploy prints with the ids and the headers, never the key. `<td>` is `TRAILRYX_TRUST_DOMAIN` as `stack-wiring` holds it after the patch. On a minted cluster a re-run writes nothing; a deleted `felyx-client-key` or key file comes back with the same secret, and a deleted map is made again; a moved trust domain rewrites the map alone. The operator's own Secret (no label) is left alone; a map with no keys, a minted Secret edited by hand and a domain that is not a name are refused before anything is written. Then the gateway's pod template carries the map's sha256 and the Secret's resourceVersion (invariant 39's annotations) and the console's carries `felyx-client-key`'s, so each rolls exactly when what it reads changed. `identity/up.sh` now refuses a run that would leave no keys, and on a minted cluster accepts the two files only together and takes the label off, so the keys are the operator's from then on. `verify.sh` fails a cluster with no keys, or a minted one whose map is gone. Breaking, on purpose: every agent must send `x-fuse-key` with an id under `agents/` after the first deploy of this release, and `kubectl apply -k` with no deploy leaves the gateway waiting for its keys until `identity/mint.sh` or `identity/up.sh` runs. `@claude 2026-10-18`: the mint writes five keys, `felyx`, `agents`, `drills`, `broker` and `costcrew`, not two. `broker` is the MCP broker's own gateway key (invariant 54), kept in the Secret `broker-taint-key` and bound to `agent://<td>/*`; `costcrew` is the CostCrew crew's client key, kept in `costcrew-client-key` and bound to `agent://<td>/costcrew/*` (invariant 53); the gate below checks all five, and its deletion case covers `broker-taint-key` and `costcrew-client-key`. `@claude 2026-11-08`: seven since invariant 85, `drills-broker` (kept in `drills-broker-key`) and `broker-caller`, the MCP broker's two static callers. `@claude 2026-12-10`: since invariant 102 the shared `agents` key is not minted; each agent named in `AGENT_KEYS` gets `agent-<name>`, bound to exactly its own id and written to `agent-keys/<name>`, the four process keys that speak for many agents are marked shared and narrowed (`broker` to `agent://<td>/agents/*`), every unit carries a monthly budget, and the map is loaded by the pinned gateway before it is put in force. *(gate: `scripts/metered-doors-require-keys.sh`, in both callers: (A) every gateway container's keys reference and strict literal, the console's Felyx key, and no other container naming `felyx-client-key`; (B) the block lifted and run against a stand-in cluster that answers exactly its kubectl calls, from empty, re-run, a deleted Secret and key file, a moved domain, the operator's Secret, and the three refusals, with no secret on any kubectl command line or in anything printed; (C) the minted pair read by the pinned gateway image through `identity/up.sh --check-only`; (D) the order in the three deploy scripts and `identity/mint.sh`, and the key file ignored and denylisted; refuses OK on no gateway, no block or no Docker; `features/the-metered-doors-need-a-key.feature`; teeth in `scripts/gates-have-teeth.sh`. @measured `./evidence/identity-kind/mint.sh` 2026-10-17, twice from empty on kind v0.33.0 with tokenfuse v1.14.0 (`evidence/identity-mint-verified.md`): 20 of 20 each time: the gateway waits in CreateContainerConfigError with no keys, `identity/mint.sh` mints, the gateway reports two keys and the map strict, a console stand-in holds Felyx's key, no key 401, each key as its own id past identity, each as the other's 403 `identity_mismatch`, a re-run changes no object, and verify.sh's section passes (GOTCHAS 133 is what a harness with no control plane meets). Not covered: kubectl over ssh with sudo on k3s, Calico, Longhorn and a full deploy script run, a console that sends Felyx's key to a live gateway, one key for all of the operator's agents (an agent holding it can speak as any id under `agents/`), and rotation, which is not built: deleting `gateway-client-keys` and the map's ConfigMap and deploying again mints a new agents' key, and keeps Felyx's from `felyx-client-key`.)*

51. **The MCP broker blocks raw secrets and flagged tool listings, and asks the policy plane about every tool call, failing closed.** `@decided 2026-10-17` (paraphrased, as invariant 50); here finding F-009's cluster half, stack-single's invariant 36. `@claude 2026-10-17`: unset, tokenfuse's broker runs `TOKENFUSE_MCP_DLP` shadow (it forwards a raw secret it found in tool arguments) and `TOKENFUSE_MCP_SCAN` warn (it passes a tool listing its scanner flags), and this launcher gave it no wardryx hook unless the typed risk signal was on, so a tool the policy denied was called. `manifests/52-tokenfuse-mcp-broker.yaml` now sets DLP and the scan to `block`, `TOKENFUSE_WARDRYX_MODE` enforce against `http://wardryx:8090`, `TOKENFUSE_WARDRYX_FAILMODE` closed, the gateway's viewer key (`stack-keys`/`wardryx_gateway`, required), a 1000 ms tool-path wait, and the egress NetworkPolicy `broker-egress-wardryx` (wardryx already admits `plane: money`). `typed/mode.sh` with `--typed-risk-signal` moves only the URL to typryx's wardryx-proxy and the wait to 7000 ms. Every `tools/call` therefore carries `x-fuse-agent-id`, and the policy judges tool calls. `TOKENFUSE_MCP_LOCK` stays unset: pinning tool definitions needs a lock file somebody approved. *(gate: `scripts/broker-blocks-raw-secrets.sh`, in both callers: (A) 52 and all six typed renders, with and without the risk signal, and the two NetworkPolicy halves; (B) the image 52 pins, run with 52's four switches, no network and a policy plane that is not there, which must refuse a raw AWS example key id `-32002` and a harmless call `-32004` closed; refuses OK on no 52, no render, no Docker or an image that never answered; `features/the-mcp-broker-blocks-raw-secrets.feature`; teeth in `scripts/gates-have-teeth.sh`. The same settings were measured end to end on stack-single's compose environment 2026-10-17 (its invariant 36), not on a cluster. Not covered: a broker pod on a cluster reaching wardryx through the NetworkPolicy, the scan's block mode against a poisoned listing in the running image, tool pinning, and a real typed backend.)*

52. **The gateway's policy-plane key is a `pep`, on a new cluster and on one installed again.** `@decided 2026-10-18` (paraphrased, from the wardryx 2.0.0 release that closes the policy-plane findings of the 2026-10-17 review): an enforcement point asks for decisions and does not rewrite policy, so the release refuses a viewer key on `POST /v1/decide` and `POST /v1/filter-tools`. `@claude 2026-10-18`: the gateway, the MCP broker and scopyx present this one key on every governed call, and with failmode closed a refused decision refuses the call, so a viewer key would refuse every governed call the moment wardryx took the new image. The three installers mint the entry as `:default:pep`, and the hub gives each site's gateway a pep. A stack-keys Secret minted before this release keeps `viewer` and a re-run never rewrites a Secret, so each installer reads the Secret's `wardryx_keys` and `wardryx_gateway` and rewrites that one entry, role only, through `wardryx_gateway_role_keys` (the `# wardryx-role:` block, identical in the three installers), with the spec on stdin and the patch on `--patch-file /dev/stdin`, before its `apply -k`. The hub migrates every viewer entry it holds, since its only writer of one is `add-site.sh`. The manifests pin wardryx v2.0.0, tokenfuse v1.15.0, costcrew v0.7.0 and vouchryx v0.3.0.
    *(gate: `scripts/wardryx-gateway-key-is-pep.sh`: the fresh lines in the three installers and the hub; the block identical across the three installers; the transform, run on the gateway's own entry, another viewer, an agent list, a key that only begins with the secret and a pep entry; each installer runs the migration before its first non-comment `apply -k manifests/`, writes with `--patch-file /dev/stdin`, and puts no key on a `k_` command line; the hub's migration runs before its append and reads stdin; the pins. The order of the migration against the planes' apply is read from install.sh, not planted (a planted move needs a quoted block and is left to review). Scenarios in `features/the-gateway-key-is-a-pep-on-a-cluster.feature`; nine teeth cases in `scripts/gates-have-teeth.sh`. Not covered: that wardryx 2.0.0 answers `pep` on `/v1/decide` on a cluster, that the rollout keeps the old pods until the new key is read, and an existing hub with sites whose operator never runs `add-site.sh` again (its entries stay viewer until that run; this is a known gap, not a migration).)*

53. **The gateway holds the provider key, from a file it mounts, and no agent-facing container holds one.** `@decided 2026-10-18` (paraphrased, from the agent-security review of 2026-10-17): the gateway is the one place a provider key lives, so a caller's own key is refused and an agent never sees the key that pays. `@claude 2026-10-18`: the gateway reads `TOKENFUSE_UPSTREAM_KEY_FILE` (tokenfuse v1.16.0, which refuses a caller's provider credential when the file is set) from the Secret `gateway-upstream-key`, mounted read only into the gateway alone, not optional, mode 0440 with `fsGroup` 10001. The Secret is made by the deploy from `--anthropic-key-file` (`lib/upstream-key.sh`), on stdin, once; a re-run keeps it. The console no longer reads a provider key from `stack-copilot` and sends Felyx's gateway client key instead; `55-copilot-cloud.yaml` is a model switch with no key. A container other than a gateway start may not read a provider Secret, nor take a provider-shaped variable (ANTHROPIC, OPENAI, OPENROUTER, COPILOT_KEY, JEV_KEY) from a Secret that is not a client key. `@claude 2026-10-18`: no named exception remains. The scheduled CostCrew run (costcrew v0.8.0) sends the analyst's own agent id, `agent://<domain>/costcrew/<name>`, and the identity map binds `agent://<td>/costcrew/*` to the crew's own client key `costcrew-client-key` (unit `costcrew`, invariant 50); the crew routes its Anthropic calls through the gateway (`-gateway`), holds no provider key, and reads no Secret but that client key. `costcrew-engine` stays in the provider set, so a container that reads it goes red. Typed-answer backends (typryx's Jev and own-model keys) are file mounts under invariant 26 and are outside this gate, which covers the manifests in `manifests/`, not the typed renders. Breaking, on purpose: a deployment that sets the key file refuses a caller that still sends its own provider key (401 `provider_credential_refused`); the migration is the TokenFuse key in `x-fuse-key`, or in `x-api-key` or `Authorization: Bearer`. *(gate: `scripts/no-provider-key-outside-the-gateway.sh`, nine teeth cases in `scripts/gates-have-teeth.sh`, both callers; scenarios in `features/the-provider-key-is-held-by-the-gateway.feature`. Not covered: that a running gateway refuses a caller's key and uses its own, which needs a cluster and a published v1.16.0 image; the value of the Secret, which no manifest holds; and whether the key file is readable by the pod on a live cluster, which the mounted-keys gate reads from the manifest only.)*

54. **The agent token is the door credential of the default install: the gateway and the MCP broker require it, a static key is admitted only from a named list, and every door verifies the token the same way.** `@decided 2026-10-19` (paraphrased, decision D8 for this launcher, step 2 of the two-step plan: `require`, with the static keys named): an agent holds a short-lived token bound to a proof key, issued by vouchryx from its registry entry, and a ban on that entry stops it at every door. `@claude 2026-10-19`: the switch is no longer an opt-in patch. `manifests/10-planes.yaml` sets `TOKENFUSE_AGENT_TOKENS=require` and the delegation verifier on the gateway, and `manifests/52-tokenfuse-mcp-broker.yaml` does the same on the broker, both under `TOKENFUSE_PROFILE=governed`, which is set explicitly so the profile changes nothing a deploy did not choose (tokenfuse v1.19.0, Upgrade item 1). The gateway's key set is fetched from vouchryx's own `/.well-known/jwks.json` by an init container at start, and the broker's the same way. The audience is the one https identifier `https://vouchryx.agent-stack.invalid` (tokenfuse refuses a non-https audience, its invariant 126): the gateway, the broker, vouchryx's `VOUCHRYX_ALLOWED_AUDIENCES` and wardryx (invariant 63) name the same value. The revocation list fails closed and is at most 60 s old; a ban reaches every door within one 12 s poll while vouchryx answers. The agent-pod network (`manifests/58-agent-tokens-network.yaml`) is in the default set and lets an agent pod reach vouchryx and the gateway and nothing else. The same file names the MCP broker as the one other caller of the gateway, on TCP 4100 and nothing else (`gateway-ingress-mcp-broker`), so the broker's tool-call check does not depend on `30-network-policy.yaml`; `@claude 2026-10-19`, measured on kind (`evidence/require-agent-tokens-kind/`, the run before and after the rule). The stack's own static-key allow-list is in invariant 62, and `wardryx` verifies the token and the proof itself (invariant 63).

    **The keys on the list, and why each cannot sign a DPoP proof:** felyx (the console's copilot), agents (the operator's own agents, as they stood before this release: the upgrade keeps them working, and each should move to an agent token and come off the list; `@claude 2026-12-10`: retired by invariant 102, replaced by one `agent-<name>` key per agent, listed through `gateway-identity-settings`), drills (the scheduled mockryx drills), costcrew (the CostCrew analysts' calls through the gateway), broker (the MCP broker's own key for its tool-call check against the gateway). The broker's own list holds `broker-caller`, the key the typed-answer door mints, and since invariant 85 `drills-broker`, the drills' key for the broker; each must be in `TOKENFUSE_MCP_KEYS` or the broker refuses to start, and each is a gateway key of the same id on the gateway's list too (drills-broker and broker-caller, which the broker relays to the gateway's tool-call check).

    `@claude 2026-10-19`, measured on kind (`evidence/require-agent-tokens-kind/`, run 6): the gateway admits an agent's token and proof, refuses a stranger's proof, a token beside a static key and a header naming another agent, and admits only the listed static key. The broker's second door admits the agent's token and proof and its tool call reaches the MCP upstream (HTTP 200), and a stranger's proof is refused 401 (`evidence/require-agent-tokens-kind/output-v1.19.0.txt`, `RUN_EXIT=0`). Before the `gateway-ingress-mcp-broker` rule the tool call was refused closed (`-32004`) because the broker's tool-call check could not reach the gateway on TCP 4100, not because wardryx refused the proof (`output-v1.19.0-before-broker-door.txt`).

    **What the gate does not hold.** The gate reads text: that a running gateway refuses an unlisted static key, that a ban lands, and that the init container's fetch survives a vouchryx restart are measured on a cluster (`evidence/require-agent-tokens-kind/`), not here. *(gate: `scripts/agent-tokens-are-required.sh`, with its teeth in `scripts/gates-have-teeth.sh`. Scenarios: `features/agent-tokens-at-the-door.feature`.)*

55. **A Keyryx root key never reaches a process as an environment variable, a
    secretKeyRef or a literal; its own init container copies it into memory for
    its own role.** `@decided 2026-10-18` (paraphrased, the hybrid architecture
    of the 2026-10-17 agent-security review): key custody and the record witness
    run as Keyryx, off every request path, and each holds its own root key. `@claude
    2026-10-18`: `keyryx/manifests/59-keyryx.yaml` mounts the Secret `keyryx-root`
    (or `keyryx-witness-root`) in the init container `root-key-copy` only. That
    container runs as the role's uid, copies the key to a memory-backed volume and
    sets it 0400, because keyryx refuses any key file a group or other user can
    read and a Secret volume cannot be owned by the role's uid. The copy is done by
    a busybox image pinned by digest, since the distroless keyryx image has no shell.
    *(gate: `scripts/keyryx-root-is-not-in-env.sh`; six cases in
    `scripts/gates-have-teeth.sh`, one a pass case; scenarios in
    `features/keyryx-custody-and-witness.feature`. Not covered: whether the copy
    succeeds on a live cluster, which `evidence/keyryx-kind/` shows for kind only.)*

56. **The Keyryx witness and custody share nothing but the image.** `@decided
    2026-10-18` (paraphrased): the witness exists to disagree with custody after a
    compromise, so it must not share custody's identity, state or keys. `@claude
    2026-10-18`: the two Deployments name different ServiceAccounts, run as
    different uids (20101 custody, 20100 witness), mount different state claims and
    different root key Secrets, and the witness mounts the event streams
    `stack-events` read only and writes its alerts to its own volume, not into the
    event directory. From 2026-10-19 (invariant 70) it also mounts the trailryx record read only, the one claim it adds. The witness therefore reads the record without being able to
    write it. `@claude 2026-10-20`: its findings stay on its own state claim, in `alerts/`, which the console and
    heraldyx mount read only through `subPath` (invariant 75) and custody never mounts. `@claude 2026-11-25`: from keyryx v0.2.0 custody writes one thing on the events claim, its own stream, and only in `custody/` beside the bus (subPath custody, invariant 97), never `streams/`, the bus the witness reads; its `bus-ready` init reads the claim's root read only. Custody therefore still cannot write what the witness reads. Until 2026-10-20 no caller ran this gate, nor those of invariants 55 and 57: they were listed above
    and enforced nothing; both callers run all three now.
    *(gate: `scripts/witness-is-separate.sh`; eight cases in
    `scripts/gates-have-teeth.sh`, one a pass case; scenarios in
    `features/keyryx-custody-and-witness.feature`. Not covered: the uid separation
    on a live cluster with the real event producers, and what the witness reports
    when the stream directory is missing.)*

57. **Only consumers labelled `keyryx-consumer: "true"` reach custody on 4340, only
    `keyryx-witness-client: "true"` reaches the witness on 4341, and neither
    Keyryx role has an egress rule.** `@decided 2026-10-18` (paraphrased): custody
    signs with keys it holds, so reachability is the first control and the policy
    file is the second. `@claude 2026-10-18`: the NetworkPolicies
    `keyryx-custody-ingress` and `keyryx-witness-ingress` in `59-keyryx.yaml` admit
    labelled pods only and declare `egress: []`; the label is set only on the
    wardryx pod by `keyryx/wardryx-patch.yaml` and, from 2026-10-19 (invariant 69), on the record-seal pod by
    `keyryx/record-seal-patch.yaml`, the second consumer the same rule admits. `@measured 2026-10-18`, kind
    v1.37.0 (kindnet), `evidence/keyryx-kind/run.sh` step 6: a pod with no label
    reached neither role, a `keyryx-consumer` pod reached custody (200) and not the
    witness, a `keyryx-witness-client` pod reached the witness and not custody, so
    this CNI enforces the policies. The production CNI of the launchers is not run.
    *(gate: `scripts/keyryx-reaches-only-consumers.sh`; five cases in
    `scripts/gates-have-teeth.sh`, one a pass case; scenarios in
    `features/keyryx-custody-and-witness.feature`. Not covered: that a pod without
    the label is refused on the launchers' own CNI (kind's was measured).)*

58. **The stack's namespace admits only images whose signature verifies through the Sigstore policy-controller, and every image the stack names is pinned by digest.** `@decided 2026-10-18` (paraphrased): the cluster admits only images whose signature verifies, through the Sigstore policy-controller. `@claude 2026-10-19`: every image in `manifests/`, `keyryx/`, `security-tests.sh` and the typed renders is `name:tag@sha256:digest`; upstream postgres, caddy and busybox are pinned too. `policy/` is on for the stack's namespace in the default install: `deploy.sh` and both cloud launchers run `policy/up.sh --enforce` on their first node after the apply (`@claude 2026-10-19`, my reading of the task that started this change; no decision of the owner is quoted here; the cloud launchers' step was added in 1.4.0). The controller is pinned by `policy/PIN`, and there is one keyless ClusterImagePolicy per TAIPANBOX repository, each naming that repository's own `release.yml` (or stack-k8s's `tunnel-images.yml`; until 1.19.0 also `console-image.yml`, replaced then by genaryx's own `release.yml` for `ghcr.io/taipanbox/genaryx`, whose legacy `.sig` tag was read on the registry 2026-11-25) on a version tag as its only signer, so one repository's signature admits only its own images. `@claude 2026-11-26`: a release that renames an image (the console, 1.19.0) is refused by its own apply on a cluster that already enforces, so each launcher runs `policy/refresh.sh` before its apply (this tree's policies, only where the controller's CRD exists; it removes nothing), and `policy/up.sh` removes a policy the tree dropped (`taipanbox-console`) after the apply. **Blocked until the signatures were in the legacy format, measured 2026-10-19 on kind (history):** the release workflows sign with cosign v3.1.3, which writes the signature only at the OCI fallback tag `sha256-<digest>`, and policy-controller v0.15.1 reads only the legacy `.sig` tag for image signatures (its `signatureFormat: bundle` is not implemented for images), so with agent-stack opted in every TAIPANBOX image is refused, signed or not. `@decided 2026-10-19` (paraphrased): image signatures are written in the legacy format (cosign v3.1.3 with `--new-bundle-format=false --use-signing-config=false`, on stack-k8s's image workflows here and on the twelve TAIPANBOX repositories' image sign lines), until the controller reads bundles. Measured on kind for v1.2.0 (`evidence/verified-images-kind/admission-v120-output.txt`): every digest the manifests pin is admitted, 19 of 19 with the upstream ones; an unsigned image and a bundle-only signature are refused; a TAIPANBOX image signed only by another repository's identity is refused. `policy/README.md` says what admits what. Unsigned upstream images are trusted only by digest and only where listed with a reason. *(gate: `scripts/verified-images-are-enforced.sh`, in both callers: the controller against its pin, the keyless identity expression run against registry identities and against identities it must refuse, every static allow by digest with a reason, the order of `policy/up.sh`, every image reference in the tracked manifests and scripts by digest, and the default apply set not naming `policy/`; 21 teeth cases in `scripts/gates-have-teeth.sh`; scenarios in `features/the-cluster-admits-only-verified-images.feature`. @measured `evidence/verified-images-kind/admission-v120.sh` 2026-10-19 on kind v0.33.0 with policy-controller v0.15.1: the default install's `policy/up.sh --enforce`, then 19 of 19 pinned digests admitted, the unsigned and the bundle-only images refused, an unlisted upstream image refused, a TAIPANBOX image refused under another repository's identity and admitted under its own, and the unsigned image admitted again after `policy/down.sh`. Signer identities for all sixteen TAIPANBOX digests: `evidence/verified-images-kind/identity-per-repo-v120.txt` (cosign v3.1.3). @measured `evidence/verified-images-kind/run.sh` 2026-10-19 on kind v0.33.0 (Kubernetes v1.37.0): the unsigned and the signed TAIPANBOX images both refused, an unlisted upstream image refused, a listed digest admitted, an unopted namespace admitted, a keyless signature by a third party admitted under a test policy. Not covered: the release workflows' signatures being discoverable (blocked, above); a cluster without egress to Sigstore's roots and transparency log (the decision is to fail closed; not measured); the cloud controllers in kube-system and the tunnel, which are not opted in.)*

59. **Every stream file a Go writer appends to is created before the writer starts: on its own volume by the writer's own uid, mode 0640, and on the bus by the bus owner (invariant 89); and every pod that mounts the bus is in the bus group 10001.** `@claude 2026-11-11`: since invariant 89 the bus streams are not made by each writer's init any more, because nothing but the owner may create a name in `streams/`; the table of `scripts/stream-files-are-precreated.sh` holds the files on a writer's own claim (heraldyx's journal, scopyx's, vouchryx's revocation list as uid 20002, the witness's findings), and its three exceptions (costcrew, costcrew-crew, vouchryx) are gone, since a writer has to enter `streams/`, which only the bus group may. The history below is the layout before that. `@claude 2026-10-19`: agent-stack-go v2 creates a missing stream only in a directory its own uid owns, and the volume roots belong to root, so a writer with no file yet exits at start (GOTCHAS 135). Each writer's pod carries an init container `precreate-streams` (busybox by digest, the writer's uid, never root, `umask 027`, creates the file only when it is absent). The readers, idryx, the identity sweep and heraldyx, carry `supplementalGroups: [10001]`. Since 2026-10-19 the gate FINDS every pod that mounts the `stack-events` claim, and requires each in group 10001 or in its named exceptions (costcrew, costcrew-crew and vouchryx, which write only their own precreated stream; `@claude 2026-10-19`, not checked against their code). Pod Security `restricted` admits this without root, which is why it is not stack-single's root init service. heraldyx is a writer on its own volume: it opens its dispatch journal, `sent.ndjson`, on `heraldyx-state` with the same writer, so it carries the same init for that file (GOTCHAS 136). The keyryx witness is in the table since invariant 75: its findings, `alerts/keyryx.ndjson` on its own state claim, are read by the console and heraldyx through a `subPath` mount of `alerts/`, so its init makes the directory (0750) and the file before either can mount them; its init mounts the claim's root, an ancestor of the file's directory, which the gate accepts only with a `mkdir -p` of that directory. `@claude 2026-11-25`: Keyryx custody is in the table since keyryx v0.2.0 (invariant 97): its init makes `keyryx-custody.ndjson` in `custody/` on the events claim as uid 20101 in the bus group, 0640, because keyryx announces only into a file its own uid owns.
    The gateway (tokenfuse, a Rust binary, not a Go writer) is the twelfth entry: idryx loads `tokenfuse.ndjson` at start, and the gateway creates that file only on its first call, so idryx restarted on a quiet cluster until traffic arrived. Its init is the same shape, as the gateway's own uid 10001 (GOTCHAS 150).
   *(gate: `scripts/stream-files-are-precreated.sh`, in both callers: twelve writer entries, and every pod that mounts `stack-events` (16 at 2026-10-19, found by discovery, three named exceptions); twenty-three cases in `scripts/gates-have-teeth.sh` (four of them for discovery and the exceptions: a new pod outside the group, the same pod in it, a stale exception naming no pod, a stale exception that now complies), red first on the unfixed manifests (13 problems) before the manifests were edited. @measured `evidence/stream-precreate-kind/run.sh` 2026-10-19 on kind v0.33.0 (Kubernetes v1.37.0), `evidence/stream-precreate-kind/output.txt`: the unfixed wardryx v2.2.1 exits 1 and the unfixed agent-conform v2.0.1 exits 2, both refused for want of a file; fixed, wardryx is Ready and agent-conform exits 1 with one `chain_broken` alert written. Not covered: a Longhorn RWX volume (kind used local-path), the drills image run as uid 65532 (taken from the mockryx Dockerfile, not run), writers outside agent-stack-go v2 (tokenfuse and record-seal are not in the table), and the pins, which this change does not move.)*

60. **No secret value is on a command line, in any tracked shell script.** `@decided 2026-10-17` (paraphrased, the agent-security review's wave on the cluster launchers, finding F-015): a secret is not an argument to a process. `@claude 2026-10-19`: an argument is readable in the process table of both ends of an ssh, for as long as the command runs. The Secret manifests the installers build go in on stdin through `secret_doc` (`lib/secret-doc.sh`: each value base64 in a manifest, and the function's own arguments reach no process); the k3s cluster token and the Hetzner token are the first line of stdin, read by the far shell with `IFS= read -r` and exported; a bearer reaches curl with `--config -` or a process substitution; the console's clone reads its token through a git credential helper, with the URL bare; the IMDSv2 session token is read by curl from stdin. A value passed as the argument of `--from-literal`, a flag such as `--token`, a `Bearer` header, a URL's user info, or an `NAME=` prefix on a remote command, is refused. `@claude 2026-10-19`: `secret_doc` lines are exempt from the rules that judge what a process is given, because no process receives their values. *(gate: `scripts/no-secret-on-argv.sh`, which runs over every tracked `*.sh` outside `scripts/`, joins backslash continuations, and refuses to report OK on no subject; teeth in `scripts/gates-have-teeth.sh`; scenarios in `features/secrets-never-on-argv.feature`. Red first on the unfixed tree: 77 findings in 59 scripts, listed in the report. Not covered: a secret read from a file that a command then names by path (a path is not a value); what a process writes to its own environment or its log; and the node-to-node `StrictHostKeyChecking=no` that builds the images on a node (`deploy.sh`, `cloud/*/deploy-*.sh`), which is a separate trust question, not an argv one.)*

61. **A cloud node's SSH host key is verified before the first connection, and a launcher never accepts one on first use.** `@decided 2026-10-17` (paraphrased, the same review, finding F-029): the first connection to a node may not establish its key. `@claude 2026-10-19`: `lib/hostkeys.sh` fills a per-run known_hosts file before the first connection, from a channel that is not the network the connection crosses: GCE's guest attributes through the authenticated API (`gcloud compute instances get-guest-attributes ... --query-path=hostkeys/`), or, on AWS, the fingerprints cloud-init prints to the console, checked against a keyscan of the node (a mismatch is refused at once; a missing console block or keyscan is retried until a deadline, then refused with the reason). The four cloud launchers then connect with `StrictHostKeyChecking=yes` against that file alone. The image distribution between nodes (the builder pushes each image to its peers) is held to the same keys: the builder reads a peer file the launcher writes over its verified connection before the builder's first ssh to a peer, naming every node by its public and its private address with the same verified key, and every such ssh is `StrictHostKeyChecking=yes` against that file. No tracked script carries the option that turns host key checking off. `install.sh` and `deploy.sh` (bring-your-own servers) take `SSH_KNOWN_HOSTS=<file>`, which makes every connection strict; without it they keep `accept-new` and print each accepted key with the line that pins it, so no existing invocation is refused. `ssh-keygen -R` on the recycled addresses stays (GOTCHAS 68 and 139). *(gate: `scripts/hostkeys-are-verified.sh`, which runs `lib/hostkeys.sh` and `install.sh` with `aws`, `gcloud`, `ssh-keyscan` and `ssh` replaced on PATH by stubs that answer from fixtures, and a stub `ssh` that refuses a host whose presented key is not in the file it was given under strict checking; teeth in `scripts/gates-have-teeth.sh`; scenarios in `features/hostkeys-are-verified.feature`. Not covered: the real `get-guest-attributes` format on a live instance (written from the documented fields); the AWS console format was read live on 2026-10-19 and its syslog prefix broke the first parser (GOTCHAS 145, cases D2 and D3), and whether a live peer answers at its private address with the key the file names (the gate proves the file is written first and that the ssh is strict against it, not that the peer agrees).)*

62. **A static client key is admitted at a door only when its key id is on that door's named allow-list, and every name on a list is a key this install mints and has a written reason.** `@decided 2026-10-19` (paraphrased, decision D8): static keys stop being the default credential. They stay admitted for the clients that cannot sign a DPoP proof, named one by one. `@claude 2026-10-19`: the gateway's list is the stack's own list in `manifests/10-planes.yaml` (`STACK_STATIC_KEY_IDS`, each id with a `# static key <id>: <reason>` line) followed by the operator's additions from the ConfigMap `gateway-static-keys`, key `operator_key_ids`. That ConfigMap is created empty by `lib/static-keys.sh`, is in no manifest (so `apply -k` cannot revert an edit, invariant 14), and is read without `optional`. The gateway reads its list at start, so an edit takes effect on a rollout. The broker's list is `broker-caller` and `drills-broker` (invariant 85). `@claude 2026-12-10`: since invariant 102 the gateway's list has three parts, `$(STACK_STATIC_KEY_IDS)$(MINTED_AGENT_KEY_IDS)$(OPERATOR_STATIC_KEY_IDS)`: the stack's own ids (no `agents`), then one `agent-<name>` per agent a deploy minted a key for, read from `gateway-identity-settings` key `agent_key_ids` without `optional`, then the operator's. No other manifest names a list. *(gate: `scripts/static-keys-are-named.sh`, with its teeth in `scripts/gates-have-teeth.sh`. Scenarios: `features/static-keys-are-named.feature`.)*

63. **wardryx verifies the agent's own token and its DPoP proof itself, and answers 403 when the asserted agent is not the token's subject.** `@decided 2026-10-19` (paraphrased, decision D3(b), step 2): the enforcement point (the gateway or the broker) is not the one who says which agent is calling. `@claude 2026-10-19`: `manifests/10-planes.yaml` sets the five `WARDRYX_AGENT_TOKEN_*` settings together (issuer, audiences, the JWKS URL and the revocation URL on vouchryx, and the door origins: the gateway and the broker, as the agents address them). The proof is required (the default; `WARDRYX_AGENT_TOKEN_REQUIRE_PROOF=0` would turn it off, and the gate refuses that). The image is wardryx v2.3.0 or later, the first release that checks. `manifests/54-delegation.yaml` gives wardryx its own egress rule to vouchryx and admits wardryx to vouchryx's ingress. A partial set refuses to start in wardryx, as its own release notes say. *(gate: `scripts/wardryx-verifies-agent-tokens.sh`, with its teeth in `scripts/gates-have-teeth.sh`. Scenarios: `features/wardryx-verifies-agent-tokens.feature`.)*

64. **A command fed on stdin over ssh gets that stdin once, and an agent that never registers stops the deploy.** `@claude 2026-10-19`: the installers send the k3s token and the install script on the stdin of `... | su_ NODE "sh -c ..."`, and the agent loop's command string carried `--node-name '$(node_name_of "$n")'`. node_name_of runs its own ssh, which bash starts while the pipeline is set up; it inherits the pipe and reads the token and the script, so the agent's `read` and `sh -s` get nothing and the install exits 0 having installed nothing. @measured on GCP 2026-10-19 (stack-k8s v1.5.0, 1 server and 2 agents): neither agent joined, the deploy printed no error and waited on Longhorn with fewer than three nodes; the same pipeline run by hand on a node, with nothing else reading its stdin, installed the agent. The three installers (`install.sh`, `cloud/gcp/install-gcp.sh`, `cloud/aws/install-aws.sh`) read the node name into a variable before the pipeline, as the server-join loop already did, and wait for each agent by that name, stopping with "did not register with the cluster" after 200 s. GOTCHAS 149. *(gate: `scripts/stdin-is-read-once.sh`, in both callers, over every installer and deploy script: no logical line that pipes into `su_`, `sh_` or `ssh` runs `$(node_name_of`, `$(sh_`, `$(su_`, `$(ssh` or `$(k_` after the pipe, and every script that joins a k3s agent stops on one that does not register; it refuses to report OK on no script or no such pipeline. Red first on `origin/main` at 686f6fc: six problems, one of each kind in each installer. Teeth in `scripts/gates-have-teeth.sh`; scenarios in `features/stdin-is-read-once.feature`. Not covered: a substitution through a helper with another name, and a cluster run of the fixed installers, which is the live run's next step.)*

65. **With the typed risk flag on, a brokered tool call that arrives with no risk signal is held for a person; with it off, no hold exists.** `@decided 2026-10-19` (paraphrased, from the wave that closes the live-run defects): where a document described a protection the product did not give by default, the product gives it, and a signal that never arrives must not read as a harmless call. `@claude 2026-10-19`: the rule is written by `typed/mode.sh hold` alone, and only with `--typed-risk-signal`, into the optional ConfigMap `wardryx-typed-hold`, which the policy volume projects into wardryx's policy directory. wardryx (v2.3.0) reads that directory once, at start, so each launcher restarts the policy plane after it applies the rule, and clears the ConfigMap and restarts the plane when the flag is off, and only then. The rule targets `agent://*`, names `action.risk_class`, holds on `destructive`, `external_send` and `financial` at 0.8 or more, and sets `when_absent: hold`. It never denies. `@decided 2026-12-09` (paraphrased, the plan for agent runs through AWS and Jev): choosing Jev as the typed backend turns the risk signal on, with the seeded `when_absent: hold` rule, unless the same run turns it off. `@claude 2026-12-09`: `typed/mode.sh` reads `--typed-risk-signal` and `--no-typed-risk-signal` (both together are refused); with neither, the signal is on for `--typed-mode jev` and off for every other mode, and the `risk` verb prints the effective 1 or 0. Each launcher parses `--no-typed-risk-signal`, hands either flag on, and takes `TYPED_RISK_SIGNAL` back from `typed/mode.sh risk` before its hold guard, so a Jev run applies the hold its render needs, and a run that turned it off clears it. *(gate: `scripts/risk-hold-follows-the-flag.sh` section 6, and check 13 of `scripts/typed-mode-is-honest.sh`; four teeth cases `risk-hold: jev ...`, `... --no-typed-risk-signal is parsed and ignored`, `... stops taking the risk signal back ...`, `... stops forwarding --no-typed-risk-signal`.)*

    `@claude 2026-10-19`, the choices the decision did not make: the scope is every agent, because only the broker sends a tool call to `/v1/decide` (tokenfuse's LLM paths send none, `crates/gateway/src/proxy.rs`, and its test `the_llm_paths_decide_body_has_no_tool_call_even_with_tools_offered` holds it); a restart is an outage of the policy plane at deploy time, and fail-closed means brokered calls are refused during it; the stub backend's signals are noise, so the hold acts on that noise too, and the `check` notice says so; a mockryx drill's tool calls are held for a person, so a drill run with the flag waits for approval.

    *(gate: `scripts/risk-hold-follows-the-flag.sh`, in both callers. It runs `typed/mode.sh hold` with and without the flag, reads the policy volume and the three launchers, and refuses a rule that holds on read_only, denies, or is not scoped to `agent://*`. Twelve teeth cases in `scripts/gates-have-teeth.sh`: eleven that must fail, among them the hold dropped from the volume, the hold made required, the directory read as one file, a read-only class added, a deny key added, the hold printed without the flag, the verb removed, deploy.sh's apply renamed, the AWS restart pointed at another plane, the GCP clear renamed, and a launcher header saying again that the flag seeds no policy; and one pass case. Since 2026-11-23 it also reads the prose beside the flag (the three launcher headers, manifests/56 and the README), which said the flag seeds no policy for a month after the hold existed, and a reader who believed it would expect a call with no signal to go through. Scenarios: `features/a-missing-typed-signal-holds-a-tool-call.feature`. Not covered: that wardryx v2.3.0 loads the rendered rule on a cluster, which the pinned binary has not been run against here; that the ConfigMap has reached the kubelet's cache before the restarted pod mounts it (a window the rule's optional source hides, so a pod that starts too early runs with no hold); and that a held call reaches a person in the console.)*

66. **The CostCrew run ceiling is a figure a person chose, validated before anything is installed and written after the last apply; the crew runs on its schedule, and cadence and that ceiling bound what it spends.** `@decided 2026-09-03` (paraphrased): the crew CronJob runs on its schedule, and cadence decides whether a run does any work at all. `@decided 2026-10-19` (paraphrased): every run has a ceiling somebody chose, and the launchers take it as a flag. `@claude 2026-10-19`: `budget/costcrew-ceiling.sh` is the one copy of the validation (dollars, at most two decimals, above zero, the crew's own money grammar); the three launchers parse `--costcrew-ceiling`, validate it before the install, and write `COSTCREW_CEILING` to stack-wiring after the last `apply -k`; the crew reads the key without `optional`, so a pod with no figure does not start. The crew CronJob is `suspend: false` and stays a routine in components.json.

    *(gate: `scripts/costcrew-ceiling-is-set.sh`, in both callers; it holds the ceiling, the schedule's state, and the launchers' and README's text about the schedule. `scripts/deploy-flags-agree.sh` holds the ordering of the flag. Teeth cases in `scripts/gates-have-teeth.sh`: a three-decimal figure accepted, zero accepted, a launcher that never writes the figure, the crew reading the key optionally, the crew suspended, a launcher or README that says the crew sits suspended, and a deploy launcher that stops parsing the flag; one pass case. Not covered: a live crew run under a ceiling, and the console's own cadence ceiling, which is the other half of the guard.)*

67. **An approval names the person who gave it: the console signs the statement, wardryx verifies it, and no bearer key decides a hold unless the operator switches that on.** `@decided 2026-10-19` (paraphrased, from the approval finding of the 2026-10-17 review). `@claude 2026-10-19`: `lib/approver-mint.sh` makes the console's P-256 key (PKCS#8) and wardryx's public JWK set once, creates both on stdin, never rewrites them, and refuses a half pair. The console reads the key from a read-only mount at mode 0440 (`GENARYX_APPROVER_KEY_FILE`). wardryx v2.4.0, pinned by digest, reads the JWK set only when `WARDRYX_APPROVER_JWKS` is set. `WARDRYX_ALLOW_KEY_APPROVALS` is set nowhere.

    **Staged in two releases.** `@claude 2026-10-19`: v1.6.0 kept the mint and the console's mount and left wardryx unwired, because wardryx v2.4.0 requires no approval statement while `WARDRYX_APPROVER_JWKS` is unset (`cmd/wardryx/approvers.go`), so no approval was refused. v1.6.1 sets the variable, mounts the JWK set read only and not optional, and pins `genaryx-console:v1.6.0` by digest, the image the stack-k8s tag push builds from genaryx at 03c6c88 and signs under the tag identity. The gate names which state the tree is in (`STATE v1.6.0` or `STATE v1.6.1`) and fails a mixed one. Until v1.6.1 an approval was not bound to a person by a console signature; from v1.6.1 it is.

    **Breakage, named:** with `WARDRYX_APPROVER_JWKS` set, a console older than v1.6.0 sends no statement, so every grant and denial it makes would be refused by wardryx (403 `approver_statement_required`) and the hold would stay pending. The gate fails that combination.

    *(gate: `scripts/approver-key-is-minted.sh`, in both callers. Its static half reads the library, the three deploy paths, both manifests and every live file for the override; its behavioural half runs the mint against a stub kubectl over three starting states. Sixteen teeth cases in `scripts/gates-have-teeth.sh`, fourteen that must fail and two pass, among them an apply over the key, a SEC1 key, a non-P-256 curve, an optional console Secret, a cloud launcher that never mints, the override set, wardryx pinned before the statements, a JWK set with no mount or an optional volume (a half state), a JWK set read from another file, the JWK set live while the console is v1.1.48, a TODO left after the wiring, and a mint that rewrites a kept pair. Scenarios: `features/the-approver-key-is-minted-once.feature`. Not covered: that wardryx v2.4.0's signature verifies (cosign is not installed here and installs are not allowed; the legacy `.sig` tag is present); that a live approval through the console is refused without a statement and granted with one; and that tokenfuse sends a fresh DPoP proof per decide, which v2.4.0 now requires.)*

68. **A workflow that checks out another repository names the commit it builds, as a full 40-hex SHA, read from one env block per workflow; never a branch, a tag, or no ref.** `@decided 2026-10-19` (paraphrased, the supply-chain finding on the console image): a published image is built from the commit its tag names, not from whatever another repository's main held when the tag was pushed. `@claude 2026-10-19`: `console-image.yml` holds the five commits in its top-level `env:` block (qryx v1.1.1, mockryx v0.5.0 (v0.4.0 until 2026-11-08, v0.3.1 until 2026-11-04), verdryx v0.3.0 (v0.2.0 until 2026-11-07, v0.1.0 until 2026-11-04) and engram v3.1.0 (v3.0.0 until 2026-11-04) as their peeled tag commits; genaryx at the merge commit of its #152 (#151 and before it #147 until 2026-11-07), since it has no release tags), and each checkout reads its `ref:` from there. `@claude 2026-11-25`: `console-image.yml` is gone in 1.19.0 (the console is genaryx's own release, invariant 79), so no workflow here checks out another repository today; the rule stays as a guard on the next one that does, and the gate's subject is every checkout step, so none at all is "measured nothing" while checkouts of this repository alone are counted and reported. *(gate: `scripts/workflow-checkouts-are-pinned.sh`, in both callers; six teeth cases in `scripts/gates-have-teeth.sh`, each planting a checkout into `tunnel-images.yml`.)*

69. **Keyryx is installed by default in every launcher: custody holds the record's signing key, the witness reads the record, wardryx signs its approvals through custody, and the record-seal signs each root through custody. `--without-keyryx` removes that wiring, which is the weaker setting.** `@decided 2026-10-19` (paraphrased, the widening of the hybrid architecture): custody and the witness are part of every install, not an opt-in. `@claude 2026-10-19`: `lib/keyryx-install.sh` mints the two root keys and the two consumer bearers once, applies the policy (keys `trailryx-root` and `wardryx-approval`; consumers `wardryx` and `trailryx-node`, each by digest) and `keyryx/manifests/59` and `60`, patches wardryx and the record-seal after the last apply, and rolls them out. The wardryx patches pin the manifest's wardryx image, so a patch never rolls wardryx back. The record-seal sets `TRAILRYX_SIGNER=keyryx`, the custody URL, the consumer credential file, its trailryx pin (invariant 73) and the attestation mount (invariant 70). The witness reads the shared stream directory through `KEYRYX_WITNESS_EVENTS`, the name keyryx's source reads. From v1.6.1 the policy declares `trailryx-root` as ES384, the one algorithm trailryx-node takes.

    *(gate: `scripts/keyryx-is-default.sh`, in both callers; eleven teeth cases and one pass case in `scripts/gates-have-teeth.sh`. Not covered: a Keyryx install on a live cluster, the record-seal's first signed seal, the CNI's enforcement of the consumer egress, and wardryx v2.4.0 running with the Keyryx approval signer, which its release notes do not cover.)*

70. **The Keyryx witness reads the trailryx record it countersigns, and the record-seal reads the witness's attestations, through volumes the two share. Both claims are ReadWriteOnce, so the record-seal is pod-affined to the witness; the attestation read is withheld until keyryx writes the files readable.** `@claude 2026-10-19`: the witness has `KEYRYX_WITNESS_RECORDS="acme|/var/lib/stack/records"` (keyryx v0.1.1, `internal/wconfig/wconfig.go`) and the record mounted read only from `trailryx-records`; the witness writes `KEYRYX_WITNESS_DATA/attestations/<tenant>/<root>.json` (`internal/witness/witness.go`); the record-seal runs `read --pack` for tenant `acme` (the default in trailryx v1.4.0's `main.rs`), and reads attestations through `TRAILRYX_WITNESS_ATTESTATIONS`. The record-seal is pod-affined to the witness (`kubernetes.io/hostname`), and it mounts the witness state through `subPath: data/attestations` only, read only, so the witness key stays out of its reach.

    **Resolved in v1.6.1 (`@claude 2026-10-19`).** keyryx v0.1.1 wrote each attestation mode 0600 under the witness's uid, so the record-seal could not read it and the attestation read was withheld. keyryx v0.1.2 writes attestations 0640 in 0750 directories, and the witness now runs as group 10001, the record plane's group, so the record-seal reads them. `TRAILRYX_WITNESS_ATTESTATIONS` points at the read-only mount. Before this, the record-seal's own fallback exited 0 on every failed pack (invariant 71 removed it), so a read that failed now ends the run non-zero and says why.

    *(gate: `scripts/keyryx-witness-shares-the-record.sh`, in both callers; `scripts/witness-is-separate.sh` holds the one claim the witness adds, read only, and that custody adds none. Thirteen teeth cases in `scripts/gates-have-teeth.sh`: twelve that must fail, among them the record unread, the record writable, the record claim writable, the witness Deployment not Recreate, the attestation directory not made, the record-seal not pod-affined, the whole witness state mounted, the record-seal not pointed at its attestations, the witness outside group 10001 (its pod and its init), the affinity kept on the opt-out, and a tenant passed explicitly; one pass case. Not covered: that the pod affinity holds on a live cluster, the RWO attach behaviour of Longhorn under a Recreate rollout, whether the record reads cleanly while the sealer writes it on the same node, and the attestation read on a live cluster, which waits for one.)*

71. **A failed record-seal pack ends the run non-zero; only the known empty case exits zero.** `@claude 2026-10-19`: the record-seal's command ran `trailryx-node read --pack` and, on any failure, printed "nothing sealed here to pack yet" and exited 0, so every failure read as a run with nothing to seal (GOTCHAS 151). The command now keeps trailryx-node's output and status. Only the line trailryx-node prints for an empty ledger exits 0, and that run does not verify. Any other failure exits with trailryx-node's own status and prints its reason. Single event files that fail to import are still counted and skipped, by design, as the manifest's comment says.
    *(gate: `scripts/record-seal-fails-closed.sh`, which reads the record-seal script from the manifest and runs it under stand-in `trailryx-node` and `trailryx-verify` in four cases: a pack that succeeds, the empty case, a failure whose message also contains the word "nothing", and an absent subject. Five cases in `scripts/gates-have-teeth.sh`, four that must fail and one pass. Red first: on the unfixed manifest the gate failed twice, "a failed pack exits 0" and "a failed pack prints the known empty line". Not covered: a real trailryx-node image run against an empty data directory and a failing one; the empty-case line is trailryx-node v1.4.0's wording, read from its tag, so a release that changes it makes the job fail until the gate says the new line.)*

72. **The Keyryx custody and witness run one keyryx release, and the record seal runs one trailryx-node release, each pinned by tag and digest.** `@claude 2026-10-19`: `keyryx/manifests/59-keyryx.yaml` names `keyryx:v0.2.1` by its index digest for both custody and the witness (v0.1.5 from 2026-11-07 until 1.19.0, when v0.2.0 moved rotation and revocation to the admin socket and required custody's own stream, invariant 97; v0.1.3 from 2026-10-26, when it shipped the Go 1.27.3 fix for GO-2026-6809, until 2026-11-07, when v0.1.4 made a new key at the bound retire its owner's oldest, keyryx#27; v0.1.2 before that), and `manifests/40-routines-and-secrets.yaml` names `trailryx-node:v1.8.0` by its index digest for the record seal (`sha256:e4b4306d5fb2576e3227313b9bc374f377fc7cae4ccadb966b6530dbff31e8b4`, cosign v3.1.3 against release.yml@refs/tags/v1.8.0 on forge, 2026-12-10; v1.7.0 before, v1.6.0 before 1.18.0). Both digests carry a legacy `.sig` signature tag on ghcr.io (a registry read, 2026-10-19 for trailryx-node and 2026-11-07 for keyryx v0.1.4, whose signature cosign v3.1.3 also verified on forge that day; admission by the policy controller is measured separately, invariant 58). A tag and its digest move together, and the two Keyryx images are the same image.
    *(gate: `scripts/keyryx-release-pins.sh`, which holds the release pins and refuses any image that is not one of them, or an absent subject; five cases in `scripts/gates-have-teeth.sh`, four that must fail and one pass. Red first: on the v1.6.0 manifests the gate failed on the three images it names. Not covered: whether the pinned images run on a cluster; the signature check is a registry read, not a verification.)*

73. **The record seal is pinned to the one ES384 key custody publishes for trailryx-root, by its RFC 7638 thumbprint, and the pin is kept until the operator rotates it on purpose.** `@claude 2026-10-19`: trailryx-node v1.5.0 refuses to start with `TRAILRYX_SIGNER=keyryx` and no `TRAILRYX_KEYRYX_KID`, and reads only the P-384 key whose thumbprint is the pin (its release notes, `docs/releases/v1.5.0.md`, and `crates/trailryx-node/src/keyryx.rs`). `keyryx/policy.json.tmpl` declares trailryx-root as ES384; v1.6.0 declared ES256, which the node cannot use. `lib/keyryx-install.sh` (`keyryx_pin_trailryx_kid`) reads custody's trailryx-root key set through a one-shot probe pod with the consumer label, and writes the kid of its one ES384 key into the `stack-wiring` ConfigMap, which the record-seal reads as a non-optional `configMapKeyRef`. It refuses a set with no ES384 key, a first install with more than one, a pin the set no longer holds, and a rotation to a kid the set does not hold. A re-run keeps the pin. **Rotation, on purpose:** when custody publishes a successor ES384 key, re-run the launcher with `KEYRYX_ROTATE_KID=<the successor's kid>`, read from `GET /v1/jwks/trailryx-root`; the pin moves to it and nothing else does. The kid is public, and nothing about the key but its kid is printed.
    *(gate: `scripts/keyryx-kid-is-pinned.sh`, which holds the policy, the library's order and the probe's labels, and runs the pin function against a stub kubectl over nine key-set states, with a coordinate-leak check in each; eight cases in `scripts/gates-have-teeth.sh`, seven that must fail and one pass. Red first: on v1.6.0 the gate failed on the policy, the missing function and the TODO. Not covered: that custody's kid equals the RFC 7638 thumbprint of its key, which the node checks at its own start; whether a live custody answers the probe; and a rotation on a live cluster.)*

74. **The stack runs tokenfuse v1.33.0 by tag and digest, and each tokenfuse door accepts a proof only for its own addresses, while wardryx's agent-token door accepts the union.** `@claude 2026-10-26`: the gateway, the broker, the `focus-export` sidecar and the control plane pin `tokenfuse:v1.27.1` and `tokenfuse-control-plane:v1.27.1`, each by its index digest (amd64 and arm64). `@claude 2026-12-16`: v1.33.0 (gateway `sha256:16495658f920d7f63caf0a46d5a9fa3897d0bd12ba82057cb96f52744e24da69`, control plane `sha256:8a686209d294fab71ffb918a1bee8ce48f54987b919f60231af21c4d42fd224d`, index digests read from ghcr.io with `docker buildx imagetools inspect`) moves the stack past v1.31.0, which names AWS as seller on Bedrock rows and adds `TOKENFUSE_UPSTREAM_PROVIDER` (optional; unset, the seller is read from the host of `TOKENFUSE_UPSTREAM`), and whose loop detector in v1.33.0 stops a loop and leaves a working agent alone. No setting, route or key changes meaning; an operator who matches the text of `error.reason` in a `402 loop_detected` meets a changed wording (the identical-call reason ends ", with no new result"; a new reason starts "no new tool call:"). Rollback is the previous tag and digest. `@claude 2026-12-10`: v1.30.0 (gateway `sha256:93fe7c8883588ce6ec93b8ea3686e4412abc3c52c031289030aaa9622b05a3fa`, control plane `sha256:feb30de02d9728bf835279b67da66f9df39e3edbc2a4e4d8bb4cea12123c6f1e`, read anonymously from ghcr.io, both verified with cosign v3.1.3 against tokenfuse release.yml@refs/tags/v1.30.0) is the release that refuses a client key that may speak for more than one agent unless its map entry says shared (its invariant 159, CLAUDE.md invariant 102), and whose broker reads the same identity map as the gateway. `@claude 2026-11-27`: v1.27.1 (gateway `sha256:3a3cf0c6abc52ccb8bdc0daf513dbbc4ac20931ac0839bdd6e0a2f7557e6cb71`, control plane `sha256:61d95eeb6c82eaf7e3585e769f15c803f9ed1ae729fe4478d1229db37f81f773`, read anonymously from ghcr.io) changes only the published contract, which caps `ReplayEvent.on_behalf_of` at 32 entries (agent-passport SPEC 5.1). Both have a legacy `.sig` tag on ghcr.io (read 2026-11-08 with `docker buildx imagetools inspect`: `sha256-3a81dbcd116557eff54aae29e7d68104af8fc788265d58e71adf3f96fea03317.sig` and `sha256-e7d4160649128c6dc7d91d295a9a31e107e3bb7241d5483b5b193158a94dba58.sig`). The tokenfuse release run that built v1.24.0 succeeded (run 42476191036, tag v1.24.0). The run that built v1.23.0 succeeded too (run 42386539590, tag v1.23.0). The run that built v1.22.0 succeeded too (run 42150694498, tag v1.22.0). The run that built v1.21.0 succeeded too (run 41913550840, tag v1.21.0). The run that built v1.20.3 succeeded too (run 40778845692, tag v1.20.3). The run that built v1.20.2 succeeded too (run 40768809275, tag v1.20.2, commit 157bbed). The v1.20.1 gateway's provenance named commit 27a0a2f at `refs/tags/v1.20.1`. The pins moved from v1.20.0, whose origin lists this invariant was written for (run 39332232972), to v1.20.1, whose MCP broker refuses a JSON-RPC batch (tokenfuse invariant 142), and from v1.20.1 to v1.20.2, which prices `gpt-6.1-terra` and carries a recorded, expiring zstd exception, and from v1.20.2 to v1.20.3, which reports an unknown or missing client key in agent-token require mode on the event bus, with the key's fingerprint, and from v1.20.3 to v1.21.0, which takes a run's taint label from the act an enforcement point saw (opt-in per upstream, `TOKENFUSE_MCP_UPSTREAM_LABELS`) and folds a failing provider into one Cloud incident, and from v1.21.0 to v1.22.0, whose broker follows no redirect and tells a classified upstream the run in `x-fuse-run-id`, which scopyx v1.3.0 reads, and from v1.22.0 to v1.23.0, whose broker says why it held a tool call and cleans every refusal text before a model reads it, and whose detector fires on Unicode tag characters and bidi isolates, and from v1.23.0 to v1.24.0, whose broker leaves out of an agent's `tools/list` the tools wardryx refuses that agent outright (`deny_tool`, or outside an `allow_tool` list) under `TOKENFUSE_WARDRYX_MODE=enforce`, with no new setting (invariant 85 moved the pins with the drills' broker key). `TOKENFUSE_DELEGATION_ORIGINS` on the gateway names the gateway's own two origins, its Service name and its cluster-internal name. The broker's `TOKENFUSE_DELEGATION_ORIGINS` and `TOKENFUSE_MCP_PROOF_ORIGINS` name the broker's own two. Each list holds only the addresses its door is reached at (tokenfuse invariant 141), so a proof minted for one door is refused at the other, and each door keeps its audience binding. `WARDRYX_AGENT_TOKEN_DOOR_ORIGINS` names all four, since wardryx verifies the proof of an agent calling either service. Each single origin, `TOKENFUSE_DELEGATION_URL`, stays beside its list and is one of its door's entries. `TOKENFUSE_MCP_PROOF_ORIGINS` alone does not open the MCP proof door, which also needs `TOKENFUSE_MCP_CLIENT_IDS`; the stack does not set that. The tokenfuse-dashboard image has a v1.20.1 tag, and no manifest runs it, so nothing pins it here.

    *(gate: `scripts/tokenfuse-door-origins.sh`, which holds the release pins, each door's own two origins, and wardryx's union; it checks that each tokenfuse list names exactly its own service's origins, that wardryx's list is exactly the union, that every entry is an origin, and that each single origin is one of its door's entries; eleven cases in `scripts/gates-have-teeth.sh`, ten that must fail and one pass, among them a broker origin on the gateway list, a gateway origin on each broker list, wardryx missing one origin, and a non-origin entry. Red first: on the widened lists of e50ee67 the gate failed on the gateway list and on both broker lists. Not covered: a gateway or broker serving a proof addressed to another door on a live cluster, and the MCP proof door with clients configured, which the stack does not run.)*

75. **The Keyryx witness's findings reach the console and heraldyx through the witness's own claim, which they mount read only and only in part, and the witness never writes the bus it witnesses.** `@decided 2026-10-20` (paraphrased): readers are given read-only access to the witness's own findings file, and the witness is never given write access to the bus it witnesses, because a witness that could write the record could add to what it vouches for. `@decided 2026-10-20` (paraphrased, the cluster shape): the findings travel on the witness's own claim, mounted by each reader read only through a `subPath`, with each reader placed on the witness's node; no new volume is added. `@claude 2026-10-20`: the witness writes `KEYRYX_WITNESS_ALERTS=/var/lib/keyryx-witness/alerts/keyryx.ndjson` on `keyryx-witness-state`, whose `data/` holds its key; its init `precreate-streams` makes `alerts/` 0750 and the file 0640, as uid 20100 in group 10001 (invariant 59); the kubelet's `fsGroup` can make the file 0660 on a later start, which the read-only readers cannot use. It still mounts `stack-events` read only, on the claim (`readOnly: true` on the volume) as well as on the mount, so a container added later that mounts that volume cannot write the bus. Keyryx is optional, so the readers' wiring follows the record seal (invariant 70): `keyryx/console-findings-patch.yaml` and `keyryx/heraldyx-findings-patch.yaml`, strategic merges applied by `lib/keyryx-install.sh` after the apply (and by each deploy script right after it applies heraldyx, which is opt-in and applied after the Keyryx settle), each with an unpatch that `keyryx_remove_settle` applies; `keyryx/down.sh` runs `keyryx_remove_settle` itself, so every object the install patched (wardryx, the record-seal, the console, heraldyx) is unpatched before it deletes anything. Until 2026-10-20 `down.sh` reversed only wardryx and left the record-seal pod-affined to a deleted witness and signing through a deleted custody. An unpatch deletes a volume mount by `mountPath`, the list's merge key: one keyed by `name` is refused by the API server and reverts nothing, which is how the wardryx and record-seal unpatches stood until 2026-10-20 (`--without-keyryx` reverted neither, and `keyryx/down.sh` stopped at its first step). A refused unpatch now stops the opt-out (`keyryx_unpatch` dies) instead of reporting the wiring removed. Each patch mounts the claim at `/var/lib/keyryx-findings` with `subPath: alerts`, read only on the mount and on the claim, pod-affines the reader, required, by host name, to `app: keyryx-witness` (the claim is ReadWriteOnce), and names the file itself in `GENARYX_EVENTS_EXTRA` or `HERALDYX_EVENTS`, never its directory and no other entry under the mount. The read-only claim matters twice: the reader cannot write the witness's state, and the kubelet does not apply the reader's `fsGroup` to the witness's files. The reading container is in group 10001, by its own or the pod's `runAsGroup` or the pod's `supplementalGroups`. The default manifests do not mount the witness's claim, so an install without Keyryx is unchanged. The witness owns `alerts/`, so it could put another file there; what holds is the readers: the console pins each extra stream to its stem and reads it only as a regular file (genaryx#134), and heraldyx v0.8.1, pinned here and required by `scripts/bus-names-match-the-source-rule.sh`, reads a named stream file only as a regular file and opens every stream without following a link or waiting on a FIFO (heraldyx#123). The console is pinned at `genaryx-console:v1.14.0`. Its v1.7.0 image, which stack-k8s v1.7.0 built from genaryx#134, reads `GENARYX_EVENTS_EXTRA`, so both readers read the findings. *(gate: `scripts/keyryx-alerts-reach-readers.sh`, in both callers: no claim `keyryx-alerts`; the witness's findings path under its own claim, in a directory of its own outside `KEYRYX_WITNESS_DATA`, and its bus mount; each patch's claim and mount read only, its `subPath`, its affinity and its exact-file setting; the reading container's group; each unpatch; who applies and reverses them; and no default manifest mounting the witness's claim; every unpatch under `keyryx/` deleting mounts by `mountPath`; and that a refused unpatch stops the opt-out; every object a `keyryx/*-patch.yaml` names reversed by `keyryx_unpatch` with its kind, or for a Deployment only by `keyryx_unpatch_reader`, and a patch whose one kind and one `metadata.name` it cannot read failing it rather than skipped (until 2026-10-20 a name not indented exactly two spaces was skipped without a word, and the kind was optional); it refuses to report OK with no witness, no patch or no deploy script; `scripts/keyryx-patches-round-trip.sh` runs each of the four patch and unpatch pairs (wardryx, record-seal, the console, heraldyx) through `kubectl patch --local` against the object the default install renders and requires the round trip to restore it, empty maps and lists aside; `scripts/stream-files-are-precreated.sh` holds the precreate, `scripts/bus-names-match-the-source-rule.sh` the stem and the heraldyx pin; teeth in `scripts/gates-have-teeth.sh`, cases "keyryx-alerts" and two each for the other two gates; scenarios in `features/the-witness-findings-reach-their-readers.feature`, bound to the cases by name, by eye. Not covered: a cluster, so no finding has been mailed or shown from these manifests and no patch was applied to a running Deployment; that Longhorn mounts a ReadWriteOnce volume read only into a second pod on the same node while the witness holds it read-write (the record seal relies on the same and has not been run either); that a reader's `subPath` mount starts when `alerts/` does not exist yet (the witness's init makes it, and the install patches the readers only after the witness has rolled out); a reader that cannot be scheduled while the witness is down; a witness rescheduled to another node, which waits on Multi-Attach because the readers keep its ReadWriteOnce volume attached to their node until they restart and follow it; the chain verifier and the record seal, which read the bus only and neither verify nor seal the findings file.)*

76. **Turning Keyryx off leaves no record-seal Job bound to the witness, and a read of the cluster it cannot make stops it.** `@claude 2026-10-20`, from a review of v1.7.0: a Job keeps the pod template it was made from, so a record-seal Job made before `record-seal-unpatch.yaml` keeps the required pod affinity to `app: keyryx-witness`. Once `keyryx/down.sh` deletes the witness, a pod of that Job waits Pending, and the CronJob's `concurrencyPolicy: Forbid` holds back every later seal (GOTCHAS 155). `keyryx_remove_settle`, which `keyryx/down.sh` and `--without-keyryx` both run, calls `keyryx_release_seal` right after the record-seal unpatch: a record-seal Job (owned by the CronJob `record-seal`) that has not finished and carries that affinity or `TRAILRYX_SIGNER=keyryx` is let finish while one of its pods runs, for `KEYRYX_SEAL_WAIT` seconds (300 by default, polled every `KEYRYX_SEAL_POLL`, 5); then each such Job is deleted with `--cascade=foreground --wait=true`, and the Jobs and pods are read again, so a Job still bound, or a Pending pod with the affinity, stops the run before anything of Keyryx is deleted. A read of a Deployment in `keyryx/down.sh` and in `keyryx_patch_reader` goes into a variable with `--ignore-not-found -o name`, and a failed read stops the run: inside `[ -n "$(...)" ]` it read as "not installed" and skipped the rollout wait and the findings patch (GOTCHAS 156). The opt-out's last line no longer says custody and the witness stay, since `keyryx/down.sh` deletes them next.
    *(gate: `scripts/keyryx-off-leaves-nothing-bound.sh`, in both callers, which runs the real `keyryx/down.sh`, `keyryx_remove_settle` and `keyryx_patch_reader` against a stand-in kubectl that keeps the cluster in a file, over twelve cases: a bound seal not started, one running, one running past the wait, a finished and an unbound seal and another CronJob's Job that carries the whole Keyryx wiring, a seal that signs through custody with no affinity, a bound Job still there after the delete, an unreadable listing, an unreadable Deployment in `down.sh`, the opt-out, and a reader that cannot be read, is absent or is present; it refuses to report OK on an absent subject or a planted failure never reached. Twelve cases in `scripts/gates-have-teeth.sh`, eleven that must fail and one pass, among them the owner check and the signer check each taken out of `keyryx_seal_bound`. Red first: on `8f774d4` the gate failed thirteen times; the two checks' cases were added after review, when the gate still passed with either check removed. Scenarios in `features/turning-keyryx-off-leaves-nothing-bound.feature`, bound to the cases by name, by eye. Not covered: a cluster, so no Job was deleted on a real API server; how long a real seal runs and whether 300 s covers it; a record-seal Job the CronJob controller makes from a stale template after the second read, which the next run of the opt-out or `down.sh` releases.)*

## Decisions that have no gate yet

This list is debt, and it is here to stay visible rather than to be tidy.

**Held by this file alone: invariants 2, 4 and 5.**

Invariants 4 and 5 both need a real cluster and therefore real money, so they
stay disciplines rather than gates, and the honest place for their results is
`GOTCHAS.md`. Invariant 2, writing the entry in the same commit as the fix, is
not checkable at all: nothing can tell a commit that should have carried a
gotcha from one that should not.

Invariant 6 is now `scripts/portability-claims.sh`, and the document turned out
to have the discipline already. It says so itself: bold was measured on a live
cluster, italics was established at a desk with nothing spent, blank needs the
run. All 37 GCP claims obey it, the Hetzner column is the baseline, and the AWS
column carries a run date and an evidence file.

What was missing is anything keeping that true. A row added as plain text reads
as measured to everyone who skims, and skimming is what a comparison sheet is
for. A formatting convention nothing enforces is a number in a document with
fewer characters.

Header rows are found exactly, as the row above the `|---|` delimiter, not
guessed. The first draft guessed by looking for provider names and reported the
silicon-comparison header as an unmarked claim, because its cells name machine
types.

77. **The NetworkPolicy says which side of the line it sits on, and what it says is the label, the ports and the files the cluster has.** `@claude 2026-11-04`, from the task that closed estate-gates' gap G2.3 (it records no decision of the owner, and none is quoted here): every NetworkPolicy in `manifests/` is in `agent-stack`, which holds the stack's own planes and no agent workload, so the policies govern the stack and not the agents a customer runs outside it. The header of `manifests/30-network-policy.yaml` and the README's section "What the NetworkPolicy confines, and where your agents run" say so, and they name the one policy written for an agent pod: `manifests/58-agent-tokens-network.yaml`, which selects `taipanbox.dev/agent-token=true` and leaves DNS, vouchryx on 4310 and the gateway on 4100. `agent-tokens/confined-agent` is the optional overlay that puts an agent there (in no default apply and in no launcher), and `agent-tokens/confine-check.sh` proves the confinement on a live cluster with three probes: the overlay's pod, a pod with no label in the same namespace, and a pod in a scratch namespace that no policy covers, which is the control that shows the network is up and what an unconfined agent can do. A policy that is missing, too wide, too narrow or not enforced makes it exit 1, and a probe that did not run makes it exit 2, never 0. `@claude 2026-11-04`, what the policies are, as measured: `allow-dns` selects every pod of the namespace for egress, so a pod is egress-isolated even where `default-deny` is stripped of its Egress type; DNS is open to every pod, and a labelled pod resolved a name outside the cluster; the label is the pod's own claim (GOTCHAS 20), so who may create pods in `agent-stack` is part of the boundary. The old header called the file "the governance story told at the network layer ... enforced per packet" (GOTCHAS 158).
    *(gate: `scripts/network-policy-names-its-boundary.sh`, in both callers: the label and the egress paths read from 58; the header of 30 stating the boundary, naming that label and the overlay and the proof script, and carrying neither old phrase; the README section stating the same, with the same label, the apps and ports 58 opens, and every repository path it names existing; the pods that carry the label (the overlay's, the example's) carrying exactly it in the namespace the policies apply to; the overlay in no default apply and in no launcher; the proof script probing as open exactly what 58 opens; and both recorded runs ending RUN_EXIT=0. It refuses to report OK on a missing subject. Twenty-one teeth cases in `scripts/gates-have-teeth.sh`, among them a renamed label in each of six places, a third path opened that the proof does not probe, the section or the header paragraph removed, the old claim back, the overlay in the default set, and three pass cases; scenarios in `features/the-network-policy-says-which-side-of-the-line-it-sits-on.feature`, bound by name, by eye. Red first: the gate run on `origin/main` at `dfea159` with only the script added reported 18 findings. @measured `evidence/agent-confinement-k3d/run.sh` 2026-11-04 on forge, k3d v5.9.0, k3s v1.35.5 (its embedded policy controller), the shipped policies of the default apply set and `agent-tokens/confine-check.sh --external 1.1.1.1:443`: 28 of 28 rows as expected, twice from the same cluster (runs 1 and 7); red on the widened policy (3 rows), on the egress isolation stripped out, on the policy without its gateway rule (1 row) and on the missing policy; green with `default-deny` stripped alone; and, with `NO_ENFORCE=1` (k3s `--disable-network-policy`), 24 of 28 rows red, which is what a cluster that enforces nothing looks like. Outputs: `output-enforcing.txt` and `output-not-enforcing.txt`. The stack's own pods in those runs are stand-ins with the real labels and container ports, generated from the rendered manifests (`standins.py`); the real stack images did not run there. The runs were on one node, over IPv4, on k3s's embedded controller.)*

78. **A read of the web by an agent passes the MCP broker in front of scopyx, which labels the run from the act, and nothing else reaches scopyx.** `@claude 2026-11-04`, from the G2.1 entry of the estate gap list and the task that asked for the wiring: until tokenfuse v1.21.0 the `web` label of a run came from a tool name the agent reported. From v1.21.0 the broker reports the act (`POST /v1/fuse/observed-act`, tokenfuse invariant 143), which only holds if the read cannot go round the broker. So `manifests/52-tokenfuse-mcp-broker.yaml` names scopyx as an upstream (`scopyx=http://scopyx:4300`), classifies it `scopyx=web` (`TOKENFUSE_MCP_UPSTREAM_LABELS`; the taint gateway it needs is always set here), and reaches it through `broker-egress-scopyx`. `47-scopyx.yaml` and `48-scopyx-browser.yaml` take the key in `params._meta` (`SCOPYX_ACCEPT_KEY_IN_META`), and `scopyx-ingress` admits the broker and nothing else: not the money plane as a whole, not the console. `58-agent-tokens-network.yaml` lets an agent-token pod reach the broker on 4200 (`broker-ingress-agent-token-pods` is the other half). One scopyx key per agent is in the broker's vault as `scopyx_key_<agent>`, scoped to `agents:<id>;tools:browse|fetch_url`, and in `scopyx-keys` as `<key>=<id>`; the agent holds the handle `{{secret:scopyx_key_<agent>}}` and never the key. The scope rules moved from the Deployment's env into the Secret `tokenfuse-mcp-broker-keys` (`TOKENFUSE_MCP_SECRET_SCOPES`, minted with the typryx rule by `typed/mode.sh door-secrets`): an env value shadows `envFrom`, and a rule for scopyx names an agent, which is the operator's. `TOKENFUSE_MCP_REQUIRE_SECRET_SCOPES` is 1, so a vault entry with no rule stops the broker at start rather than being resolvable by any agent for any tool. Breaking, on purpose: a `tokenfuse-mcp-broker-keys` made before this change has no rules and the broker waits on it until the key is added (the patch is in the header of `52`, and `door-secrets` says so when it keeps the Secret); a pod other than the broker that called scopyx is refused. scopyx is still applied by hand, as the header of `47` says.
    *(gate: `scripts/scopyx-reads-go-through-the-broker.sh`, in both callers: the broker's upstream, classification, taint gateway, required scopes and the absence of an env value for the scopes; its egress rule to scopyx on 4300 alone; the key in `_meta` on both scopyx Deployments; `scopyx-ingress` admitting the broker alone; the agent-token pod's egress to the broker and the broker's ingress from it; and no other NetworkPolicy of the 42 under `manifests/` letting a pod reach scopyx. `scripts/typed-door-is-minted.sh` holds the scope key in the minted Secret and a kept Secret byte for byte. Scenarios in `features/a-read-of-the-web-passes-the-broker.feature`; teeth in `scripts/gates-have-teeth.sh`, the cases named "scopyx-broker".)*

79. **The console carries the two engines its proofs run, and each is the stack's own, digest for digest, or a lag written down with its reason.** `@claude 2026-11-04`, from the task that wired genaryx's policy and budget proofs into the images (it records no decision of the owner): the console proves a candidate policy by running `wardryx replay` over the decisions already recorded and a candidate budget by running `tokenfuse backtest` over the calls already recorded (genaryx invariants 40 and 41), and a proof is only as good as its engine. `@claude 2026-11-25`, stack-k8s 1.19.0: the console image is genaryx's own release, `ghcr.io/taipanbox/genaryx:v0.1.0@sha256:4030bc81...`, built, smoke-tested and signed by genaryx's release workflow, which copies both engines in by digest and names each in a `dev.taipanbox.engine.<name>` label; this repository no longer builds a console (`console-image.yml` and `images/console.Dockerfile` are gone, and with them the build-time half of this invariant and invariant 93). What is held here is what the pinned image carries: `images/console-engines.json` records the image and the two labels as read from the registry, every console reference in `manifests/` and `security-tests.sh` must be that image, and each engine must be the reference the manifests run for that plane or stand in `lag` with its reason, which the gate prints on every run rather than hiding. Today wardryx is v2.8.0 in both; tokenfuse is v1.25.0 in the console and v1.27.1 in the gateway, the same lag the genaryx-console v1.14.0 pin had since 1.18.0 moved the gateway (the old gate read the Dockerfile, not the pinned image, so it never saw that), closed by a genaryx release built with tokenfuse v1.27.0. The console pod joins wardryx's own group (`supplementalGroups: [65532]`) to read the policy archive: from v2.5.1 wardryx writes its directory 0750 and its files 0640, owner and owner's group only, so the console can open an archive file and cannot write one or add or remove an entry in the directory; that is a mode and not a mount, since the console also mounts the bus (subPath `streams` since invariant 89) read-write, so it could still remove the archive directory as a whole (a read-only subPath would close that and is left out until a live cluster can show kubelet does not create the directory as root); a file written before v2.5.1 is 0600 and reads as "not archived", which the proof reports as that. *(gate: `scripts/console-engines-are-the-stacks.sh`, in both callers: the console references against the file, each engine against the manifests or a lag with a reason, a stale lag refused, and, live, the image's labels read from the registry for every platform it publishes (`GATE_OFFLINE=1` checks the file alone and says so); nine teeth cases in `scripts/gates-have-teeth.sh`, "console-engines: ...", eight that must fail and one pass.)*
    *(gate: `scripts/console-engines-are-the-stacks.sh`, in both callers: both engine stages present, the binary copied out of each, each reference the one the manifests name (and the manifests naming one), the label saying the same, and both smoke loops running both engines; nine teeth cases in `scripts/gates-have-teeth.sh`, among them an engine moved without the manifests, a stage no copy looks for, a smoke loop that stops running wardryx or runs `tokenfuse` with no argument, and a Dockerfile with no engine stage, which must say it measured nothing. Not held: that the supplementary group is the group wardryx's files carry, which is a property of the wardryx pod's `runAsGroup` and the volume, read in this file and not proved by a gate; that the engine binaries run on the node's architecture beyond what the build's smoke test shows.)*
80. **Every image this repository builds from is pinned whole, so a rebuild of one tag reads the same inputs.** `@claude 2026-11-05`, from G3.9 in the estate register (it records no decision of the owner): invariant 58 holds what a manifest names, which is the OUTPUT of a build, and nothing held what a build reads. `images/caddy.Dockerfile` compiled from `caddy:2-builder-alpine` with the DNS plugin at its latest and no Go named anywhere. Every `FROM` in `images/*Dockerfile*`, every `# syntax=` line and any `--from=` naming an image is `name:tag@sha256:<digest>`, written out rather than behind an `ARG`, and one `name:tag` is one digest in every file. A digest outranks the tag beside it, so `golang:1.27.4-alpine@sha256:<old>` builds the OLD Go under the new name, in silence, and an `ARG GO_VERSION` is the line a hand bump edits: so the first instruction of each golang stage is `RUN test "$(go env GOVERSION)" = go<version>`, and every golang base names the same Go, moved together. `stack-caddy` compiles on that same Go with `xcaddy` rather than on caddy's own builder image, which carries whichever Go it was cut with, so a Go advisory would wait on its release; `go install`, Caddy and the DNS plugin each name a version, `XCADDY_SETCAP=1` keeps the `cap_net_bind_service` the published binary carries, and the `caddy:<version>-alpine` runtime base agrees with the Caddy it receives. Dependabot's `docker` entry on `/images` is the mover, because a digest nobody moves stops taking a base's security fixes: a tag's own new digest and a patch release, never a Rust, Node or Python minor or major, and a golang or caddy patch PR is red until its assertion or its `xcaddy build` line moves with it. On 2026-11-05 `caddy:2.11.9-builder-alpine` had no linux/amd64 entry and `caddy:2.11.9-alpine` no arm64 one, both still being published, so the pin is 2.11.8, the newest complete on both.
    *(gate: `scripts/base-images-are-pinned.sh`, in both callers, finding its Dockerfiles by discovery; twenty-one teeth cases in `scripts/gates-have-teeth.sh`, among them a new Dockerfile on a moving tag, a lower-case `from`, a `COPY --from` an image no stage names, the build frontend floating, a tag moved with its digest left behind, one image moved to another Go alone, and every Dockerfile gone, which must say it measured nothing; `features/a-base-image-is-pinned-whole.feature`. Not held: what `apt-get` and `apk` install on top of a pinned base, which take the distribution's current packages at build time, and that is what a security update wants of them.)*
81. **A check says what the text holds, not which of a writer and its reader finished first.** `@claude 2026-11-06`, from stack-k8s#225, a pull request of release notes that failed `teeth (4)` on a healthy tree with `does not parse --costcrew-ceiling`. `printf ... | grep -q` under `set -o pipefail` reports the writer as well as the reader: grep -q leaves at its first match, a writer with more to write takes SIGPIPE, the pipeline returns 141, and `if ! ...` says a line that is there is missing. Text of one write cannot fail and text over one buffer can, so the rate follows the load on the machine. @measured forge, 4 cores, bash 5.2, GNU grep 3.11, 2026-11-06, each gate in a loop beside six busy loops: stack-k8s's `scripts/costcrew-ceiling-is-set.sh` at `f3eb0fd` failed 181 of 300 runs, and the fixed tree 0 of 300. Thirty runs of each gate that carried the construct failed 16 of 180 in stack-k8s and 17 of 720 in stack-single at `6ee1655`, and 0 of 180 and 0 of 720 once fixed. Every pipe into `grep -q`, `--quiet`, `--silent`, `-m`, `--max-count`, `-l` or `-L` in live shell code here moved, 69 in 24 files: to a here-string, `grep -q x <<<"$text"`, and in `agent-tokens/up.sh` and `hub/add-site.sh`, where the text is key material, to a pipe into `grep -c x >/dev/null`, which reads to the end and stays in the pipe, since bash before 5.1 backs a here-string with a file. A command handed to another shell (`sh -c "..."`, `su_ "$n" "..."`) keeps its pipe: pipefail is off there.
    *(gate: `scripts/no-reader-leaves-a-pipe-early.sh`, in both callers. (A) A control: 2.7 MB into grep -q under pipefail must fail five times of five, and pass five of five with pipefail off, through a here-string and into grep -c. (B) Lines with a known answer go through the reader before any file does, because a reader that has stopped matching reports what a clean tree reports. (C) Every tracked `*.sh`, `.githooks/*`, bash-shebang file and workflow `run:` step is masked down to live code and read: comments, quoted text and here-documents go, a `$(...)` inside double quotes stays. No exception by file, since a library inherits pipefail from what sources it. It refuses to report OK on no shell file, no pipe, no workflow step, or a file it lost its place in. Nineteen cases in `scripts/gates-have-teeth.sh`; scenarios in `features/a-check-does-not-depend-on-which-process-finished-first.feature`, bound to the cases by name, by eye; GOTCHAS 160. It reads grep: every `| head` here takes a few lines from a writer of a few lines, which is one write.)*
82. **An agent whose error budget is spent is held for a person, on a cluster where nobody chose anything, and a hold does not keep itself alive.** `@decided 2026-11-07` (paraphrased): both stacks connect the signal, the shared event file and the policy, so that a spent budget actually puts an agent's calls to a person. `@claude 2026-11-07`, the shape, under delegated authority and open to reversal, the mirror of stack-single's invariant 66: `verdryx-slo` is a container of the gateway's pod, because the traces are that pod's emptyDir and nothing outside it can read them, the reason `focus-export` is one. It runs the console's image with its entrypoint replaced, at the console's own pin, every six hours over a 28-day window, and appends to `verdryx.ndjson` on `stack-events` under uid 20020, which nothing else runs as. One key of stack-wiring, `WARDRYX_SIGNAL_EVENTS`, names the file to the writer and to wardryx, so they cannot name different files. The starter policy carries `slo-burn-hold` on `agent://*`, with no `when_absent`: a file that cannot be believed holds nobody, because the signal can only add a hold. It passes `--holds-spend-no-budget` (verdryx invariant 16), or a hold would spend the budget that caused it. It swallows no failure, since a file with no lines reads as `none`. The sidecar makes the file empty at start under its own uid, because wardryx reads an empty file as sound and a missing one as `unreadable`. The first measurement waits an interval, which also keeps a rollout's two pods off one chain. What differed from stack-single until invariant 89, that another plane could remove the file, no longer does: the bus owner makes it in group 20020, which the sidecar alone carries, and no plane can write, truncate, rename or remove it (`@claude 2026-11-11`). Were it gone, wardryx would report `unreadable` and hold nobody, and `/readyz` would say so. The traces are an emptyDir, so a gateway restart empties what the next measurement can see, and a budget is measured over the pod's life or the window, whichever is shorter. A rule on `agent://*` covers rehearsal identities too, and a spent budget also holds model calls, because a present signal holds any decision and only an absent one needs a tool call. *(gate: `scripts/slo-signal-is-wired.sh`; twelve teeth cases `slo-signal-is-wired: ...`; `features/the-budget-holds-the-agent.feature`.)*

    Where it says nothing: in this launcher the gateway's traces are a pod-local `emptyDir` (`10-planes.yaml`), which no other pod can mount, so on a cluster the console's budget proof answers that its trace directory is not configured. Giving the traces a claim is a disk somebody pays for, so it is a spending decision, and it is not made here.
83. **A tool call of an agent nothing grants waits for a person on a cluster where nobody chose anything, model calls pass, only an explicit grant lifts the hold, and a cluster with a history stops the launcher with the list before anything is applied.** `@decided 2026-11-07` (paraphrased): a tool call nothing grants is held for a person on a default install, a model call passes, only an explicit grant lifts the hold, and an existing install stops the upgrade with a list and changes nothing; here the floor is a ConfigMap of its own, because a launcher applies `wardryx-policy` on every run. `@claude 2026-11-07`, the shape, stack-single's invariant 70 for a cluster. `lib/tool-hold.sh`, one copy for the three launchers, writes the ConfigMap `wardryx-tool-hold` (key `tool-hold.yaml`), which `10-planes.yaml` projects, optional, into wardryx's policy directory: the floor (`target: "*"`, `when_no_grant: hold`, wardryx 2.6.0) and the seeds, `grant-drills` for `agent://mockryx.local/*`, `grant-install-check` for `ask`, and `grant-operator-web` for `fetch_url` and `browse` when a scopyx runs and the trust domain is set, or the block already carries it. The body is stack-single's, rule for rule and name for name, and estate-gates compares the two, which is why `grant-install-check` is here although nothing in this repository calls as that identity: `verify.sh` and `security-tests.sh` call nothing through the broker, and their probes of wardryx carry no `tool_call`, which rule 15 does not judge. Felyx and costcrew get nothing. No manifest carries the floor, so `kubectl apply -k` by hand leaves the hold off: a floor nobody was asked about is the thing this refuses. `TOOL_HOLD` or `--tool-hold`: empty is on, unless this cluster said 0; `0` applies the same ConfigMap with no key, which projects no file and is how the next run knows, since a launcher here has no `.env`; `1` turns it on over whatever the question found. The question: `tool_hold_guard`, right after `policy_store_guard` and before the first `apply -k`, runs on a cluster with a wardryx and no block. It runs `wardryx replay -policy /candidate -format json` as a Job of the image `10-planes.yaml` pins, read from the manifest and never written twice, because the wardryx the cluster runs may be older than the question. The candidate is this tree's starter policy, the block, and the store, read through `tool-hold/wardryx.py`; a store that did not answer is left out, which errs toward listing more. The Job mounts `stack-events` read only, carries no token, and it and its ConfigMap are deleted before the guard returns or stops. Rows, or any unexamined decision, or a Job that left no report, stop the run. `tool_hold_settle`, after the kustomization and the typed hold, writes the block and restarts wardryx only when it changed. `tool-hold/agents.sh` has stack-single's three verbs: the request runs in the console's pod (`kubectl exec -i`, the program on stdin), which holds `WARDRYX_ADMIN_KEY` from `stack-keys` already, so the key leaves no pod and is on no command line, and a policy's id in the store is the same `grant-<slug>-<sha8>` stack-single derives.
    *(gate: `scripts/tool-hold-is-seeded.sh`, in both callers: the wiring in the three launchers by line order, the block line for line, the stop on a stub kubectl fed replay reports, the binding of `features/a-tool-call-nothing-grants-waits-for-a-person.feature` to its cases both ways, and the pinned image serving the block, with `agents.sh` through a real PUT under a shim logging every argument and the Job's own arguments replayed for real; forty-seven cases in `scripts/gates-have-teeth.sh`, forty-six that must fail and one pass. Run end to end on kind by `evidence/tool-hold-kind/run.sh`: a cluster on wardryx 2.5.1 with a real history stopped with the list, moved with the hold off, took the schema change, was granted, and held.)*

84. **Chromium keeps its own sandbox on a cluster: the browser runs under a Localhost seccomp profile that is stack-single's filter in the form a node reads, every installer writes it to every node before k3s starts there, and nothing turns the sandbox off.** `@claude 2026-11-08`, from the task that took the browser half of estate-gates' second hardening wave (it records no decision of the owner). Until then `manifests/48-scopyx-browser.yaml` set `SCOPYX_CHROMIUM_NO_SANDBOX=1`: the runtime's default filter refuses the user namespace Chromium's renderer sandbox needs (GOTCHAS 83) and `restricted` refuses Unconfined (GOTCHAS 84). Now the browser container alone names `seccompProfile: { type: Localhost, localhostProfile: taipanbox/chromium-v1.json }`; the pod and its init container keep RuntimeDefault. The file is `seccomp/chromium-v1.json`, which `seccomp/resolve.py` prints from `seccomp/chromium-v1.docker.json`, stack-single's `seccomp/chromium-v1.json` byte for byte: Docker's default plus `chroot`, `clone` into a user, pid and net namespace and no other, and `unshare` into a user namespace alone. Resolved, never copied: containerd reads the OCI format and drops Docker's `includes`, `excludes` and `archMap` without a word, and the copy would allow mount, setns and unshare of every namespace to a container with no capability (GOTCHAS 161). It is resolved for no capability and for amd64 and arm64 in one file. `lib/browser-seccomp.sh`, sourced by `install.sh`, `cloud/gcp/install-gcp.sh` and `cloud/aws/install-aws.sh`, writes it to `/var/lib/kubelet/seccomp/taipanbox/chromium-v1.json` on every node through a temporary name, just above each k3s install, and the installer stops when it cannot. The installer and not a component in the cluster, because it already holds root on every node and writes files there (invariant 46): no DaemonSet in a privileged namespace with a hostPath runs for the life of the cluster, and no operator is added. A cluster no installer here built has the file put on its nodes by hand, and the header of 48 says where. A node without the file never runs the browser without it: containerd refuses to create the container (`CreateContainerError`, `cannot load seccomp profile` and the path), the pod starts by itself once the file is there, and `verify.sh` names the file. AppArmor stays at the runtime's default and is set nowhere: on an Ubuntu node the browser's processes run under Ubuntu's own `chromium` profile stacked with the runtime's, which lets the user namespace through, and a Localhost AppArmor profile changes nothing (GOTCHAS 162). A changed profile is a new name, so the gate pins both files' digests. @measured `.github/workflows/browser-sandbox.yml` run 42454848068 (`evidence/browser-sandbox-k3s/run.sh` on k3s v1.36.2+k3s1 installed on GitHub's `ubuntu-26.04` and `ubuntu-26.04-arm` runners, AppArmor on, `apparmor_restrict_unprivileged_userns` 1) 2026-11-08, 21 of 21 on each: 48 unchanged admitted under restricted, the filter containerd built is the node file rule for rule, a real page rendered with the renderer in a PID and a user namespace of its own under two seccomp filters, the 48 of `b6a98e6` goes red on the same checks, RuntimeDefault refuses with `No usable sandbox!`, a missing profile stops the container, and each of chroot, clone and unshare taken out stops the render (`evidence/browser-sandbox-k3s/output-ubuntu-26.04-amd64.txt`, `output-ubuntu-26.04-arm64.txt`).
    *(gate: `scripts/browser-keeps-its-sandbox.sh`, in both callers: no tracked YAML sets the switch; every manifest running the browser image gives that container the Localhost profile the installers write and nothing Unconfined; the source is stack-single's by digest, the node file is what `resolve.py` prints and carries its pinned digest, has none of Docker's keys, allows no CAP_SYS_ADMIN-only call without a condition, and holds clone and unshare to their measured masks; every installer sources the library and writes the file above each k3s install, stopping on a failure; the function sends the file's exact bytes and moves them into place; the feature's binding both ways; and each recorded run ends RUN_EXIT=0, one per architecture. It refuses to report OK on no browser manifest, no profile, no installer, no feature or no recorded run. Seventeen teeth cases in `scripts/gates-have-teeth.sh`, sixteen that must fail and one pass; scenarios in `features/the-browser-keeps-its-sandbox.feature`. The live half is the workflow, which runs when these files change and is in neither caller.)*

85. **The fire drills reach the MCP broker with a key of their own, every static key the broker admits is a gateway key of the same id and secret, and mockryx's broker drills pass against the broker as this repository configures it.** `@decided 2026-11-08` (paraphrased): the drills get a key of their own for the TokenFuse MCP broker and the scheduled drill job carries it; the tokenfuse images move to v1.24.0 and mockryx to v0.5.0; this repository's CI shows mockryx's broker drills (`/scenarios/mcp` in its image) running against the broker as configured here and passing. `@claude 2026-11-08`, what the run found and the shape chosen under that authority: the broker asks the gateway's tool-call check (`TOKENFUSE_MCP_TAINT_GATEWAY`, fail closed) about every tool call, and for a static key it asks with the CALLER's own key (tokenfuse invariant 118, `mcpbroker.rs` `ask_gateway`), so a key the broker admits and the gateway does not hold is refused there with 401 and the broker answers `-32004 blocked: the taint gate answered 401`. @measured `scripts/broker-drills-pass.sh` on forge 2026-11-08, tokenfuse v1.23.0, wardryx v2.6.1, mockryx v0.5.0, the broker on 52's settings: with the drills' broker key known to the broker alone, `mcp-secret-in-arguments` passed and `mcp-pii-in-arguments` and both steps of `mcp-ungranted-tool-held` failed on that refusal; with the same secret a gateway key on the gateway's static list, secret and tool-hold passed and PII read `skipped_not_configured` (52 runs PII in shadow). @measured `scripts/broker-drills-pass.sh` on forge 2026-11-08 again after the pins moved to tokenfuse v1.25.0 (`sha256:3a81e4b6...`, its legacy cosign signature verified against `release.yml@refs/tags/v1.24.0`): the same three results, exit 0, and both controls failing as they must. @measured `scripts/broker-drills-pass.sh` on forge 2026-11-08 with the cluster's own tool-hold drill, tokenfuse v1.25.0: the job as shipped with no MCP server, `mcp-secret-in-arguments` and `mcp-ungranted-tool-held-on-this-cluster` passed and PII `skipped_not_configured`; mockryx's original set against the stand-in server, its own `mcp-ungranted-tool-held` passed; red first on `0e010bd`, where the CronJob mounted no copy. The typed door's own `broker-caller` was refused the same way on every call that named its run, and on every call that did not (`the taint gate needs x-fuse-run-id`), since invariant 54 set the taint gateway: a defect nothing had caught, red first on `fa4597f` (`blocked: the taint gate answered 401`). So both keys the broker admits, `broker-caller` and `drills-broker`, are one secret under one id at both doors: `lib/identity-mint.sh` mints them into `gateway-client-keys` with the other five (`drills-broker` bound to `agent://mockryx.local/*` in unit `drills` and kept in the Secret `drills-broker-key`, data key `broker_key`; `broker-caller` bound to exactly `agent://<td>/typed-broker` in unit `broker`, the narrowest binding the image check accepts, so the typed door's key can speak at the gateway as one id only), and a minted cluster from before them keeps its five and takes either secret from `drills-broker-key` or from the broker's door Secret before minting one, so nothing that holds one is refused. `10-planes.yaml` lists both on `STACK_STATIC_KEY_IDS` and `52` on `TOKENFUSE_MCP_AGENT_TOKENS_STATIC_KEYS`, each with its reason. `typed/mode.sh door-secrets` copies both from the gateway's keys (a second line on its stdin) into a broker Secret it mints, and the new verb `door-callers` keeps a kept broker Secret in step: an entry it lacks is appended through `patch --patch-file /dev/stdin`, every entry it had stays byte for byte, and an entry whose secret is not the gateway's stops the deploy, since rewriting either side would refuse whoever holds it now (invariant 42's one copy, invariant 60 for the values). `identity_mint_guard`, before each launcher's first apply, stops a run whose `gateway-client-keys` are the operator's and lack either id, because a gateway whose static list names a key it does not hold refuses to start (tokenfuse v1.19.0, Upgrade item 6); the release notes' Upgrade item 1 has the commands. The drills run as their own suspended CronJob, `drills-broker`, beside the broker in `52` (so it exists exactly where the broker does: mockryx refuses a run whose broker does not answer, exit 2, and a container in the gateway drills' pod would fail that Job on every cluster without the typed door, and a Job retries), with `backoffLimit: 0`, the pinned mockryx on `/scenarios/mcp`, `MOCKRYX_MCP_BROKER` the broker's `/mcp` and `MOCKRYX_MCP_BROKER_KEY_FILE` the 0440 mount of `drills-broker-key` (root:10001 through `fsGroup`, which mockryx's owner rule accepts), labelled `role: drills-broker`; `drills-broker-egress` and `broker-ingress-drills` open that pod to the broker on 4200 and nothing else, and the gateway drills' pod (`role: drills`, holding the gateway's client key) is not admitted. `@claude 2026-11-08`, the tool-hold drill on a cluster, mirroring stack-single's: mockryx's own `mcp-ungranted-tool-held` asks its second call for a result, which needs an MCP server behind the broker that answers `search_notes`, and none in this stack does (the broker's default upstream is typryx), so it would be red on every cluster, and a drill that is red by design teaches its reader to skip red. So the CronJob mounts the cluster's own copy, the ConfigMap `drills-broker-scenarios`, read only with `subPath` over the image's `/scenarios/mcp/mcp-ungranted-tool-held.yaml`: the name `mcp-ungranted-tool-held-on-this-cluster`, the same first step (an id under `ungranted.invalid`, held, `-32004` naming `when_no_grant`), and a second step as `agent://mockryx.local/rehearsal/tool-hold`, both calls carrying the vault handle `{{secret:typryx_key}}`. tokenfuse's broker runs the taint gate, then wardryx, then resolves secrets (`mcpbroker.rs`), so `grant-drills` lets the second call past the hold and the vault refuses the handle for a tool outside its rule (`typryx_key=tools:ask|ask_freeform|list_questions`, which `typed/mode.sh` mints and `REQUIRE_SECRET_SCOPES` makes the broker require): `-32008 ... not scoped to agent`, nothing forwarded, no server needed. A broker that held everybody answers the second call `-32004`, a Finding. The other two broker drills run as the image ships them. *(gate: `scripts/broker-drills-pass.sh`, in both callers: (A) the two lists, the mint, the door's copy and `door-callers`, the guard before the first apply and `door-callers` before the render in each launcher, the CronJob's image, arguments, broker URL, key path against the mount, mode, label and `fsGroup`, the two NetworkPolicies exactly and no other naming the pod, and `features/the-drills-reach-the-broker-with-a-key-of-their-own.feature` bound to its cases both ways; (B) on two docker networks with no route out, the stack's and the drill's, the pinned wardryx serving the starter policy and the block `lib/tool-hold.sh` writes, the pinned gateway on `10-planes.yaml`'s literal settings and a key set in the mint's shape and map, the pinned broker on `52`'s literal settings and the Secret `door-secrets` mints from those keys, a stand-in for vouchryx's key set and revocation list, and the CronJob's mockryx with its own arguments, environment and overlay and NO MCP server: exit 0, the secret drill and the cluster's tool-hold drill passed, PII as `52`'s mode makes it, mockryx's own tool-hold drill not run, and an agent's call with `broker-caller` judged by wardryx past the check; then mockryx's original set without the overlay against a stand-in MCP server answering `search_notes` (a test fixture, in no manifest), where its own `mcp-ungranted-tool-held` passes too; (A2) the overlay mount, the ConfigMap, the copy's name, `requires`, steps, identities, handles and expected codes, and a `typryx_key` rule in `typed/mode.sh`, the README and `52` that keeps `search_notes` out; (C) controls: `drills-broker` out of the gateway's keys fails on the taint gate, and a key the broker does not hold fails at its door. It refuses OK on no `52`, no CronJob, no Docker, an image that never answered or a report naming no scenario. `scripts/metered-doors-require-keys.sh`, `scripts/typed-door-is-minted.sh` and `scripts/static-keys-are-named.sh` hold the mint, the door and the lists; teeth in `scripts/gates-have-teeth.sh`, the cases named "broker-drills-pass" and the invariant-85 cases of those three. The two NetworkPolicies are read in (A) and stood in for in (B) by the two networks.)*

86. **No tracked file is a compiled executable.** `@decided 2026-11-11` (paraphrased, the supply-chain hygiene change): the repository carries source, not binaries. `@claude 2026-11-11`: `images/uapi-proxy/uapi-proxy`, a 7.3 MB Mach-O arm64 file built on a Mac, was committed by mistake and nothing used it (the `wg` image builds its own from `images/uapi-proxy/*.go`). It is removed and its path is in `.gitignore`. The gate reads the first bytes of every tracked file, never the name: ELF, the Mach-O magics (thin and universal) and a PE file (`MZ` with a `PE\0\0` signature at the header offset, so a text file that begins with `MZ` is not one). It says it measured nothing when `git ls-files` cannot be read or lists nothing. @measured `./scripts/no-binary-is-tracked.sh` on the tree before the removal 2026-11-11: `images/uapi-proxy/uapi-proxy is a tracked Mach-O executable (7325954 bytes)`, exit 1; after: OK over 496 files. *(gate: `scripts/no-binary-is-tracked.sh`, in both callers; seven teeth cases in `scripts/gates-have-teeth.sh`: a Mach-O, an ELF under a text name, a universal Mach-O, a PE, a text file that begins with `MZ` (must pass), a plain text file (must pass), and the index taken away. Not covered: a binary inside an archive or a base64 blob, formats not listed, and history, which keeps the old file.)*

87. **Nothing another project publishes is applied or run by an installer before its sha256 is checked.** `@decided 2026-11-11` (paraphrased, the supply-chain hygiene change): remote manifests and the k3s install script are fetched once on the operator's machine, checked against a hash pinned beside the version, and only then used. `@claude 2026-11-11`: until then `install.sh` and the two cloud installers ran `kubectl apply -f https://...` for Longhorn (and `create`/`replace` for Calico's operator, and `apply` for Hetzner's `ccm-networks.yaml`, in `install.sh`) so each node pulled whatever the URL answered, and piped `curl https://get.k3s.io` into a shell on every node, a script that is whatever the k3s project last published. `lib/verified-fetch.sh` is the one copy: `vf_file` and `vf_cat` download with curl over https, compare the file's sha256 with the table row `<VAR>@<version>` (or with `<VAR>` when the operator sets it: `LONGHORN_SHA256`, `CALICO_SHA256`, `HCLOUD_CCM_SHA256`, `K3S_INSTALL_SHA256`), print nothing and cache nothing on a mismatch and name the URL, the expected hash and the received one, refuse a version with no row and no given hash by naming the variable (never a silent skip), and refuse on a machine with neither `sha256sum` nor `shasum`. Each installer fetches all of them before it touches a node, so a wrong hash stops the run before a single install, and applies the verified bytes over stdin (`vf_cat ... | k_ "apply -f -"`; Calico's `create` then `replace` read the cached verified file twice). The k3s script is taken from the release's own tag (`https://raw.githubusercontent.com/k3s-io/k3s/<version, + as %2B>/install.sh`), not from `get.k3s.io`, and the verified file feeds the three install lines (`cat "$K3S_INSTALL_FILE"`). Calico's operator is covered too, though the change that asked for this named only Longhorn, the CCM and k3s: it was the same shape three more times. @measured `curl -fsSL <url> | sha256sum` on the Mac and on forge 2026-11-11, both machines the same: Longhorn v1.7.2 `4fe30e43...`, hcloud CCM v1.21.0 `d9617a1c...`, k3s v1.36.2+k3s1 install.sh `46177d4c...`, Calico v3.29.1 tigera-operator `1edc2f2b...` (full values in `lib/verified-fetch.sh`; `get.k3s.io` served a different script, `c2a2643d...`, the same day). *(gate: `scripts/remote-fetches-are-verified.sh`, in both callers: (A) no tracked shell script outside `scripts/` and `evidence/` applies a remote manifest by URL, names `get.k3s.io` or pipes a download into a shell or ssh session; (B) every installer sources the library, fetches the k3s script before its first install, and has a pinned row for the default version of everything it fetches; (C) the library run against a stand-in curl: a match is printed byte for byte, a mismatch prints nothing and names URL and both hashes, an unpinned version and a failed download and a machine with no hash tool are refused. It refuses to report OK with no library or no installer. Thirteen teeth cases in `scripts/gates-have-teeth.sh`; scenarios in `features/installers-check-what-they-download.feature`, bound by name, by eye. Not covered: what the pinned hashes are the hashes of beyond the two downloads above, `.github/workflows/browser-sandbox.yml`, which still fetches `get.k3s.io` for a CI run and is not an installer, `deploy.sh`'s fetch of this repository's own tarball by `REF`, and a run of an installer against a cluster.)*

88. **A deploy whose own proof failed ends red.** `@decided 2026-11-11` (paraphrased, the supply-chain hygiene change): the README says a deploy without a trust domain ends red, so it must. `@claude 2026-11-11`: `deploy.sh`, `cloud/aws/deploy-aws.sh` and `cloud/gcp/deploy-gcp.sh` ran `verify.sh` and `security-tests.sh` with `|| true`, went on, printed "Done." and exited 0. Now each run keeps its exit code (`VERIFY_RC`, `SECTEST_RC`), everything after still runs (an operator needs the way in to fix what failed), and the closing text says which check failed in place of "Done." and the script exits 1 once it has printed the way in, the re-check commands and the key note. With both proofs green the text and the exit are what they were. *(gate: `scripts/deploy-ends-red-when-its-proof-fails.sh`, in both callers: no `|| true` or `|| :` after either run, each code kept and set to 0 first, no literal "Done." headline, nothing that exits between the proofs and the summary, and the two lifted fragments (the summary and the closing check) run for the exit codes 0/0, 1/0, 0/2 and 3/4: green is the plain Done. and exit 0, each red names exactly the proofs that failed and exits non-zero. Nine teeth cases in `scripts/gates-have-teeth.sh`; scenarios in `features/a-deploy-ends-red-when-its-proof-fails.feature`, bound by name, by eye. Not covered: a deploy run end to end, which needs a cluster and money.)*

89. **No two planes that write the events bus share a uid, and no pod but the bus owner can create, rename or remove a name in the bus directory.** `@decided 2026-11-11` (paraphrased, the estate security review's finding G3.16): the separation stack-single holds with a root init (its invariant 41) holds here too, under Pod Security `restricted`, and a live cluster's streams may be made again for it; the change is a breaking one and the release notes say so. `@measured evidence/bus-per-producer-longhorn/run.sh 2026-11-11` on k3s v1.36.2+k3s1 and Longhorn v1.7.2 in a guest on the build machine (`output-stack-rwx.txt`, `output-local-path.txt`): the root of a Longhorn RWX volume is `root:root 0777` and kubelet applies no `fsGroup` to it (`fsGroupPolicy: ReadWriteOnceWithFSType`), so in the shape before this change a pod as costcrew appended to `wardryx.ndjson` and a pod as typryx renamed the gateway's stream away, wrote its own in its place and removed the original. `@claude 2026-11-11`: the Job `bus-owner` (`manifests/11-bus.yaml`), uid 20000, which no plane runs as, is the only pod that mounts the claim's root read-write. It makes `streams/` `20000:10001 2750`, every stream in it `20000:<producer gid> 0664`, wardryx's policy archive `20000:20001 0775`, and `conform/` `20000:10002 2770` beside the bus for the chain verifier's memory, then writes `streams/.layout`. Every other pod mounts `streams/` by subPath at `/var/lib/stack/events`, and waits first in an init container `bus-ready` that mounts the root read only, because kubelet makes a subPath that does not exist yet itself, as `root 0777` (measured). Each producer has its own uid and group, numbered as stack-single numbers them where it has one: wardryx 20001, vouchryx 20002, typryx 20005, gateway 20010, MCP broker 20012, control plane 20013, verdryx-slo 20020, console 20030, drills 20040, chain verifier 10002, costcrew 10003; a producer appends through its group and no other producer carries it. The owner is in twelve groups; NFS with AUTH_SYS honours sixteen (measured: the seventeenth is refused). `@claude 2026-11-25`: thirteen since 1.19.0, with Keyryx custody's 20101: the owner makes `custody/` `20000:20101 0771` beside the bus, where custody makes its own stream (invariant 97), because keyryx v0.2.0 writes only into a file its own uid owns and every file in `streams/` is the owner's; custody's group is no producer's on the bus, and no plane but custody mounts `custody/` read-write. Every file the owner writes is written in `streams/` and moved into place with `mv -T`, because the archive and `conform/` are writable by a producer's group and a link planted there would turn the owner's write or chgrp onto another stream (GOTCHAS 164, measured by `owner-symlink.sh`). A stream of the old layout at the claim's root is copied in once, so a chain continues; the planes' own state claims keep their `fsGroup`, so a file an earlier uid wrote stays writable to the new uid through the group (README, "Upgrading the bus layout"). *(gate: `scripts/bus-writers-are-separate.sh`, in both callers: it finds every pod that mounts the claim, in tracked YAML and in the YAML a tracked script writes, and requires subPath `streams` (or `conform` for the verifier alone), a root mount only read only in `bus-ready` or read-write in the owner, each writer its producer's uid with its producer's group and no other, `bus-ready` first, the owner's uid, groups and table, its writes inside `streams/` and its moves with `mv -T`, and nobody else at uid 20000; red first on the unfixed tree, 60 problems, `evidence/bus-per-producer-longhorn/gate-red-on-34f669e.txt`; cases "bus-writers: ..." in `scripts/gates-have-teeth.sh`. `security-tests.sh` asks the live cluster the same question: a pod in one plane's identity cannot append to another plane's stream or rename a name in the bus.)*

90. **Every scheduled mockryx drill can start, names a log for every reaction its scenarios wait for, watches only logs its own pod can see, and does not retry.** `@claude 2026-11-12`, a tail the G3.16 change found: mockryx v0.5.0 refuses to run (exit 2, before a single request) when a loaded scenario declares `expect.event` and no `--watch-events` / `MOCKRYX_WATCH_EVENTS` names a log (mockryx `cmd/mockryx/main.go`), and `/scenarios` in that image has three such files, so the CronJob `drills` failed on every run on main. A watched path that is not there is no error to mockryx: it polls until the step's `within` runs out and reports a Finding, so a path outside the pod's mounts is a false gap. And `drills` had the default `backoffLimit` (6): a drill that found a gap ran its hostile scenarios again, spending real budget each time. Now `drills` watches the three logs those scenarios need that are on the bus it already mounts (`tokenfuse.ndjson` for `taint_block`, `wardryx.ndjson` for `policy_deny`, `verdryx.ndjson` for `quality_drift`) and has `backoffLimit: 0`, as `drills-broker` had. heraldyx's `alert_sent` (the second step of `reaction-chain-reaches-heraldyx`) is only in `sent.ndjson` on heraldyx's own ReadWriteOnce volume, and heraldyx is not in the default set (45-heraldyx.yaml). `@decided 2026-11-12` (paraphrased): estate-gates GAPS G3.20 is closed with a drill of its own beside heraldyx. `@claude 2026-11-12`: the gateway drills run this cluster's copy of that scenario with its first step alone (the ConfigMap `drills-scenarios`, mounted by subPath over the image's file of that name, as `drills-broker` does), and the whole chain runs in `drills-heraldyx`, a suspended CronJob in `45-heraldyx.yaml`: a required podAffinity to `app: heraldyx` on `kubernetes.io/hostname`, `heraldyx-state` read only on the volume and on the mount, `supplementalGroups: [65532]` to read the journal, `activeDeadlineSeconds: 900` so a drill with no heraldyx to sit beside ends instead of staying Pending, `backoffLimit: 0`, and `MOCKRYX_WATCH_EVENTS` naming `/var/lib/stack/heraldyx/sent.ndjson`. Its copy is one step, not the original's two: mockryx v0.5.0 counts a reaction only from the second its own step's request went out, and heraldyx mails once per run id, so the original's second step could refuse heraldyx's line about the first step's denial, a false Finding (found in review). `@claude 2026-11-12`: mockryx v0.5.1 fixed its own file the same way (mockryx#96) and ships the first step as `reaction-chain-reaches-wardryx`; with the pin at v0.5.1 the gateway drills keep the copy over the heraldyx file, because mockryx loads a whole directory and cannot leave one out, so a run checks wardryx's record twice, once under each name. wardryx's record, the hop between, is the gateway drills' step, and heraldyx reads nothing else. Each run sends one real mail, which is the reaction it proves. Red first on `31410ef`: five problems in `drills`, `drills-broker` clean; the heraldyx rules red first on `0e80406`, four problems in `drills` (`evidence/drills-heraldyx/gate-red-on-0e80406.txt`). `@measured evidence/drills-heraldyx/parse.sh 2026-11-12` on the build machine, no network and no gateway (`output-parse.txt`): the pinned mockryx v0.5.0 loads each ConfigMap copy and starts with the watch list its CronJob sets, and refuses the heraldyx copy with none (exit 2). *(gate: `scripts/drills-can-start.sh`, in both callers: every CronJob in `manifests/` that runs `ghcr.io/taipanbox/mockryx`, read with `scripts/lib/miniyaml.py`, and the scenarios its directory holds as the pod sees it: the image's files for that tag and directory from a table (a pin or directory with no row is MEASURED NOTHING, so a new pin means reading its scenarios), a file mounted over one of them read from its ConfigMap (a mounted file the image has no file of that name for adds a scenario, and is a problem), or a ConfigMap mounted as the directory; `MOCKRYX_WATCH_EVENTS` naming `<source>.ndjson` on the bus for every source, and for heraldyx its journal, with the drill in `45-heraldyx.yaml`, the pod in heraldyx's group 65532, the claim read only on the volume and the mount and not by subPath, the podAffinity and an `activeDeadlineSeconds`; a drill in `45-heraldyx.yaml` that waits for no heraldyx event, or no drill that waits for one, is a problem; every drill suspended; a drill whose scenarios send to the gateway carries the pod labels `drills-egress-gateway` and `gateway-ingress-drills` select; every watched path under a mount of that container, every bus path a stream the bus owner makes, and `backoffLimit: 0`. It says it measured nothing with no manifests, no stream table or no mockryx CronJob. Twenty-four teeth cases in `scripts/gates-have-teeth.sh`, "drills-can-start: ...".)*

91. **A person deciding a held tool call sees its arguments, sealed by wardryx to a key only the console holds: the preview key is minted once on the console's own image, read back by exec and never through a log, mounted into the console alone, and wardryx reads only its public half.** `@decided 2026-11-12` (paraphrased): the approval card shows the call's arguments taken from the enforcement point and never from model text, sealed so only the console reads them; a decision made without seeing them is allowed and recorded as unseen. `@claude 2026-11-12`, the shape. wardryx v2.7.0 and later seal each held call's preview with HPKE to `WARDRYX_PREVIEW_RECIPIENT` (wardryx invariant 51); the console opens it with `GENARYX_PREVIEW_KEY_FILE` (genaryx invariant 48). `lib/preview-mint.sh`, called by every launcher after its last `apply -k`, makes the pair when the cluster holds neither: the key is X-Wing (ML-KEM-768 with X25519), which openssl does not make and the distroless wardryx image cannot, so a one-off pod runs `genaryx-web preview-key` on the console's image under the restricted security context, with no service account token and a memory-backed `/work`; the key is read back with `kubectl exec ... cat`, a stream that reaches no container log, both values are checked as one line of base64url, and the Secret `console-preview-key` and the ConfigMap `wardryx-preview-recipient` are created together on stdin. Then wardryx is restarted once, because it reads the recipient at start. A pair is kept and never rewritten; a half pair stops the deploy; with no console nothing is minted and wardryx records each preview as off; a console that prints no recipient is refused and its pod deleted. The Secret is mounted at 0440 with the pod's fsGroup, the narrowest a Secret volume allows (its files are root's, so 0400 would leave uid 20030 unable to read it), not optional, into the console alone; wardryx reads the ConfigMap through an optional reference. Named limits: with the recipient set, a console older than v1.12.0 cannot decide a sealed hold at all, so the console pin moves with this wiring; the key is not rotated, because a preview sealed to an old key could not be opened; the private key crosses the operator's ssh session once, as the approver key does. *(gate: `scripts/preview-key-is-minted.sh`, in both callers; fourteen teeth cases in `scripts/gates-have-teeth.sh`; scenarios: `features/the-preview-key-is-minted-once.feature`)*

92. **Every scenario under `features/` is bound to a check that exists, and every binding names one.** `@decided 2026-11-23` (paraphrased, the stack revision wave): every repository whose scenarios a person reads instead of the code has a gate that holds the binding both ways, as the other repositories of the estate do. `@claude 2026-11-23`: the bindings here had grown five shapes (`# -> gates-have-teeth.sh "<case>"`, bare `-> <case>`, `# @teeth: <case>`, several cases on one line, and bindings to a check inside another gate or to a recorded run), and two pointed at teeth cases that had been renamed ("an installer turns automatic salvage off" for the case named "auto-salvage", and "xcaddy loses Caddy's version" for a case whose name carried a literal `\x27`). Every binding to a teeth case now has the one shape `# -> gates-have-teeth.sh "<case>"`, one per line. The gate resolves each shape against what it names: a teeth case by its `run_case` name, `<gate>.sh check "<n>"` and `checks "..."` by the quoted text in that script, `<gate>.sh case <X>` by a `# ---- <X>:` header, `security-tests.sh "<name>"` by the quoted text, `evidence/<path>` by a tracked file, and `measured live on <where> <date>: <path>`, a run recorded outside this repository, is counted and named in the OK line, never passed in silence. Any other shape is a problem. Red first on `9da3530`: 126 problems. *(gate: `scripts/features-are-bound.sh`, in both callers; it says it measured nothing with no feature file, no scenario, no binding or no teeth harness; eight teeth cases in `scripts/gates-have-teeth.sh`, "features-are-bound: ...", seven that must fail and one pass; scenarios in `features/scenarios-are-bound-to-checks.feature`.)*

93. **Retired in 1.19.0: no image this repository builds installs JavaScript packages.** `@decided 2026-11-23` (paraphrased): the console image is built from its lockfile only, with no fallback to another package manager, and pnpm is pinned by version. `@claude 2026-11-25`: the rule stands and moved with the build. The console image is genaryx's own release now (invariant 79), and genaryx's root `Dockerfile` at v0.1.0 copies `apps/web/pnpm-lock.yaml` by name, activates the pnpm its `packageManager` names through corepack and runs `pnpm install --frozen-lockfile` alone. `images/console.Dockerfile`, `scripts/console-install-is-locked.sh` (which would now report that it measured nothing) and `features/the-console-installs-only-from-its-lockfile.feature` are removed with the build; GOTCHAS 165 keeps the history.

94. **A piped deploy runs only a release tree whose signed bundle cosign verified for this repository's release workflow at exactly that tag; main only when asked, unsigned and said so.** `@decided 2026-11-23` (paraphrased, the stack revision wave): `curl | bash` installs the latest release tag, the fetched tree is verified with a cosign-signed bundle, and main is taken only by an explicit flag. `@claude 2026-11-23`: the shape is the stack-single installer's design, repeated here. Until then `deploy.sh` piped from raw main fetched `tarball/$REF` with `REF=main` and ran it. Now `.github/workflows/release.yml`, on a pushed `v*` tag, archives the tag (`git archive --prefix=stack-k8s/`, with `stack-k8s/RELEASE` holding the tag, `gzip -n`), signs it keyless with `cosign sign-blob --bundle`, verifies its own signature for the identity a deploy asks for, and attaches `stack-k8s.tar.gz`, `stack-k8s.tar.gz.sigstore.json`, `stack-k8s.tar.gz.sha256` and `deploy.sh` to the tag's release (a draft it creates from `docs/releases/<tag>.md` when there is none; a person publishes it). Piped, `deploy.sh` is a bootstrap, the `# tree-bootstrap:` block: it reads the latest tag from the redirect of `releases/latest` (or `STACK_TAG=vX.Y.Z`), refuses anything but `vMAJOR.MINOR.PATCH`, fetches cosign v3.1.3 checked against its pinned SHA-256 for darwin and linux on amd64 and arm64, fetches the tree and its bundle, and runs `cosign verify-blob` with `--certificate-identity https://github.com/TAIPANBOX/stack-k8s/.github/workflows/release.yml@refs/tags/<tag>` and `--certificate-oidc-issuer https://token.actions.githubusercontent.com`. Only then does it read the listing (every member under `stack-k8s/`, none climbing out, no link), extract with `--no-same-owner`, require `RELEASE` to be the tag, and `exec` the verified tree's own `deploy.sh` with the original arguments and `STACK_TREE_VERIFIED=<tag>`. `INSTALL_FROM_MAIN=1` takes main from the API tarball, prints UNSIGNED, runs main's own `deploy.sh` (with `STACK_TREE_UNSIGNED=main`, so an older release launcher never drives a newer tree), and is refused together with `STACK_TAG`; `REF` is refused, not ignored; any failure stops with nothing changed and nothing falls back. A run counts as a checkout only when `BASH_SOURCE[0]` is a file on disk with `manifests/` beside it: piped, it is empty and `dirname` would be the current directory, so a piped run from inside a stale clone would otherwise have run that clone unverified (found by the T3 review of this change, before merge). A fetched tree's `deploy.sh` never enters the bootstrap again, and both execs read stdin from `/dev/null`. The workflow signs only a tag on main's history (`git merge-base --is-ancestor`). Its `build` job also runs on a pull request that edits the workflow, archiving the pull request's tree under the placeholder tag `v0.0.0`, and its `publish` job (cosign, the release) runs only on a tag (`if: startsWith(github.ref, 'refs/tags/')`), as estate-gates C17 requires of every tag workflow. `STACK_RELEASES` changes where the bytes come from, never the identity, and nothing overrides the signer or the cosign hash. A clone runs as before. Named limits: the piped `deploy.sh` itself is unverified bytes from the release (it verifies what runs, not itself); a release published before its workflow attached the assets is refused until it has them; the boundary is who may push a `v*` tag, which is the repository's tag rules and not this code. *(gate: `scripts/piped-tree-is-verified.sh`, in both callers: the block and its place in section 0, the exact signer and issuer and no regexp identity, verify before extraction and the RELEASE check before the exec, no tracked text that pipes raw main, and the release workflow's trigger, signing, self-verification and assets; then the block lifted and run with a stub curl and a stub cosign over a release fixture, fourteen behaviours, the release archive built by release.yml's own `git archive` line in a scratch repository: the latest signed release runs with the arguments under the exact identity, and a refused bundle, a missing bundle, a cosign that is not the pinned one, a tree of another tag, a member outside the tree, a link, a bad tag, `REF`, and `INSTALL_FROM_MAIN` with `STACK_TAG` are each refused, `INSTALL_FROM_MAIN=1` runs main's own deploy.sh unsigned, `STACK_TAG` never asks `/latest`, a fetched tree never re-enters the bootstrap, and a piped run from a directory holding `manifests/` still fetches the signed tree; it says it measured nothing with no block; fifteen teeth cases in `scripts/gates-have-teeth.sh`, "piped-tree: ...", fourteen that must fail and one pass; scenarios in `features/a-piped-deploy-runs-a-signed-release.feature`. The workflow first runs on the next tag a person pushes. GOTCHAS 166 is the archive's own trap, found by building the archive the workflow's way before any tag.)*

95. **The gateway's spend reaches the FinOps console: focus-export writes one whole FOCUS CSV into `focus/gateway` on the events claim, the bus owner makes that directory, and the costcrew console reads it read only.** `@decided 2026-11-23` (paraphrased, the stack revision wave): CostCrew gets real data from TokenFuse first. `@claude 2026-11-23`: the folder names and the console's flags are stack-single's (its invariant 80), so an operator meets the same paths on both. Until then the gateway pod's `focus-export` wrote a timestamped CSV every hour into an emptyDir of its own, after waiting an hour first, and swallowed every failure as "nothing to export"; the costcrew console set no `-focus-dir`, so beside a gateway that had priced real agents its AI pages showed the generated estate it starts with, and nothing anywhere was red. Now the bus owner (invariant 89) makes `focus/` (`20000:10003 2751`) and `focus/gateway/` (`20000:20010 2775`) beside `streams/`, before its marker, and writes nothing below them, so a link planted there cannot turn its hand (GOTCHAS 164). No new disk. `focus-export` mounts the claim at subPath `focus/gateway`, runs `tokenfuse focus-export` (the binary the gateway container runs; the old script called `tokenfuse-gateway`, which the image does not ship, and read the failure as a quiet window for three months, GOTCHAS 167), exports first and then every `FOCUS_EXPORT_INTERVAL` (900 seconds; a value that is not a whole number reads as 900, below 60 as 60), writes `.focus-gateway.partial`, sets it 0644 and renames it over `focus-gateway.csv` (one file, the whole trace, never half of one), keeps the last good file on a window that exports nothing and prints the tool's own words. The console mounts subPath `focus` read only and starts with `-focus-dir /var/lib/stack/focus/gateway -focus-replace-generated`; it enters `focus/` through its group 10003, reads the CSV through "other", and must never carry the gateway's group 20010, with which it could append to `tokenfuse.ndjson`. No `-focus-dir-openai`: this launcher runs one gateway door. Both pods' bus-ready waits for `focus/gateway` to be `20000:20010:2775`, because kubelet makes a missing subPath itself, as root, and because the owner's `mkdir` comes before its `chgrp`. A finished `bus-owner` Job stays ten minutes and `apply` leaves an unchanged Job alone, so the three launchers delete it before their first apply; an operator applying by hand runs the README's delete first. The traces are an emptyDir, so after a gateway restart the file holds only the calls since; costcrew removes an imported call only when a newer file carries the same call, so what it read before stays. @measured `evidence/costcrew-focus-kind/run.sh` 2026-11-23 on kind v0.33.0 (Kubernetes v1.37.0) in an Incus VM on the build machine, with tokenfuse v1.25.0 on its built-in stub upstream (no provider, no money) and costcrew v0.10.2, every object built from these manifests (the stand-ins are named in the script's header): from an empty cluster (`output-from-empty.txt`) and over the cluster of an earlier run (`output-upgrade-in-place.txt`), RUN_EXIT=0 both times, each applying twice; the owner's directories `20000:10003 2751` and `20000:20010 2775`; one call by `agent://acme.example/agents/focus-proof` in `focus-gateway.csv` within a window; a pod of costcrew's identity refused a write there; no partial file; costcrew logged `imported the gateway's export: Read 1 file, ... 1 row, 1 distinct agent, 0.01 total BilledCost`. The first run (`output-red-binary-name.txt`) is GOTCHAS 167. Named limits: costcrew is opt-in here, so where nobody applied `49-costcrew.yaml` the export is written and read by nobody; costcrew v0.10.2 refused an import from a folder with no CSV yet, and wiped its generated estate on its first import even when every call in it was blocked (stack-single's review found both); `@claude 2026-12-09`: costcrew v0.11.0 (costcrew#183, its invariant 114), pinned here since, reads a folder with no CSV as no export yet, nothing to import, and replaces the generated estate only for real spend; a call reaches the AI pages within about one export interval plus the console's own 15-minute reread. *(gate: `scripts/costcrew-reads-the-gateway-spend.sh`, in both callers: the owner's two directories, modes and order and no write below them; the sidecar's mount, its `out`, no `focus` emptyDir and the gateway pod's wait; the sidecar's script lifted and run against a stub `tokenfuse-gateway` over a window with calls, an idle one and a failing one (exports first, one whole file at 0644 under a umask of 077, the last good file kept, the failure printed, no partial left); the binary it calls being the gateway container's; its uid and gid 20010; the console's mount, `-focus-dir`, `-focus-replace-generated`, no `-focus-dir-openai`, its groups, its wait, its image floor (v0.7.0) and no focus mount on the crew; each launcher deleting the finished `bus-owner` Job before its first apply; it says it measured nothing with no exporter, no owner or no console. `scripts/bus-writers-are-separate.sh` admits subPath `focus/gateway` for focus-export alone and `focus` read only for the console alone. Seventeen teeth cases in `scripts/gates-have-teeth.sh`, sixteen "costcrew-reads-spend: ..." (fifteen that must fail, one pass) and one "bus-writers: ..."; scenarios in `features/the-gateway-spend-reaches-the-finops-console.feature`.)*

96. **Every container that reads the whole events bus has a memory limit of at least 1Gi.** `@claude 2026-11-25`: the bus is never rotated, so what a reader of every stream holds grows with the cluster's age. @measured on forge (stack-single) 2026-11-25 upgrading 1.12.0 to 1.14.0: the keyryx witness was killed at its 256 MiB ceiling (exit 137) in a loop while it re-hashed the bus, and the install's checks failed. Here the witness had 512Mi, agent-conform 256Mi, heraldyx 128Mi, the record seal (trailryx) and idryx-rescan 512Mi; each now has `limits: { memory: 1Gi }`, requests unchanged, so nothing is reserved that was not before. *(gate: `scripts/bus-readers-have-room.sh`, which finds each container by name and refuses one below 1Gi, or absent; teeth `bus-readers: ...` in `scripts/gates-have-teeth.sh`; `features/every-bus-reader-has-room.feature`. Not covered: what a reader really holds on a large bus, which no run here measured.)*

97. **Keyryx custody announces every rotation and revocation into its own stream beside the bus, heraldyx reads it, and no network admin key is set anywhere.** `@decided 2026-11-23` (paraphrased): rotation and revocation of Keyryx keys are a CLI over custody's unix socket only, with no network admin key, and the console shows that state read only. `@claude 2026-11-25`, keyryx v0.2.0: custody refuses to start without `KEYRYX_EVENTS` or with `KEYRYX_ADMIN_KEYS` set, serves `keyryx admin rotate` and `keyryx admin revoke` on `KEYRYX_DATA/admin.sock` to root and its own uid (SO_PEERCRED), and announces each change as `key_rotated` (info) or `key_revoked` (high) only into a regular file with one link that its own uid owns, opened without following a link (keyryx `internal/announce/bus.go`). Every file in `streams/` belongs to the bus owner (invariant 89) and Pod Security `restricted` forbids the root `chown` stack-single's init uses, so the file cannot sit in the bus: the owner makes `custody/` `20000:20101 0771` beside it; custody mounts it by subPath at `/var/lib/stack/events` (so `KEYRYX_EVENTS=/var/lib/stack/events/keyryx-custody.ndjson` is stack-single's string) and runs as uid 20101 in group 10001, with group 20101 from its `fsGroup`; its `precreate-streams` init makes the file 20101:10001 0640 (invariant 59); its `bus-ready` init waits for the owner's marker and for `custody/` as the owner leaves it, because kubelet would make a missing subPath as root and the owner then refuses it on every run. heraldyx reads the file through `keyryx/heraldyx-findings-patch.yaml` (subPath custody, read only, named in `HERALDYX_EVENTS`; v0.10.0 reads it as source `keyryx`; `key_revoked` clears its `high` floor, `key_rotated` does not), and the unpatch takes both away. The operator rotates with `kubectl -n agent-stack exec deploy/keyryx-custody -c keyryx -- keyryx admin rotate <name>`, as custody's own uid, which the socket serves. `KEYRYX_STATEMENTS_DIR` and heraldyx's checkpoint gate are not set: no plane here writes signed checkpoints yet, so the gate would have nothing to verify. heraldyx is the one reader of the stream: beside the bus, it is outside what the witness, the chain verifier and the record seal read (stack-single keeps it in its bus directory, where they do), and the console shows custody's state from custody, not from the stream. The heraldyx patch carries heraldyx's pin, because heraldyx is applied only on a run that names a recipient and an older heraldyx drops the stem as foreign. *(gate: `scripts/keyryx-custody-announces.sh`, in both callers: custody's `KEYRYX_EVENTS`, outside `KEYRYX_DATA`, on `custody/` read-write; its uid, group and `bus-ready` wait; no tracked file setting `KEYRYX_ADMIN_KEYS`; heraldyx's patch and unpatch; the README's two commands. `scripts/bus-writers-are-separate.sh` holds the owner's `custody/`, its group and who may mount it; `scripts/stream-files-are-precreated.sh` the init; `scripts/witness-is-separate.sh` that custody mounts nothing of the bus but `custody/`; `scripts/bus-names-match-the-source-rule.sh` the stem and heraldyx's version. Teeth cases "custody-announces: ..." and the 97 cases of those four in `scripts/gates-have-teeth.sh`; scenarios in `features/keyryx-custody-announces-into-its-own-stream.feature`. @measured `evidence/keyryx-custody-k3s/run.sh` 2026-11-26 on k3s v1.36.2+k3s1 and Longhorn v1.7.2 RWX (`fsGroupPolicy=ReadWriteOnceWithFSType`) in a throwaway VM on the build machine, the second run over one cluster, 23 of 23: `evidence/keyryx-custody-k3s/output.txt`; the two new gates red on the tree before it, `gate-red-on-fd2b096.txt`.)*

98. **Every node a k3s installer prepares gets containerd's own AppArmor profile with the stacked peer of containerd#14487, and an NFS client that asks for no directory delegations, before its k3s starts; a node that would still deny a container process a signal to its own child stops the install.** `@claude 2026-11-27`, from the AWS run of that day (GOTCHAS 169, 170): on the Ubuntu 26.04.1 image (kernel `7.0.0-1018-aws`) Ubuntu's `kernel.apparmor_restrict_unprivileged_unconfined=1` turns runc's change to `cri-containerd.apparmor.d` into a stack, the container's processes carry `cri-containerd.apparmor.d//&unconfined`, and containerd's default profile allows signal and ptrace only to the literal name, so Postgres could not stop its own server and `policy-db-0` never left recovery; and a Linux 6.19+ NFS client's `GET_DIR_DELEGATION` is answered `OP_ILLEGAL` by Longhorn v1.7.2's ganesha, so the bus owner Job got EREMOTEIO on the claim's root. `lib/host-runtime.sh` is the one copy: `cri_apparmor_profile` is containerd's template as k3s v1.36.2+k3s1 embeds it (k3s-io/containerd v2.3.2-k3s2, `contrib/apparmor/template.go`) rendered as containerd renders it on these hosts, plus `signal (send,receive)` and `ptrace (trace,tracedby,read,readby)` to `peer=cri-containerd.apparmor.d//&unconfined` and nothing else; containerd loads its own only when no profile of that name is loaded (`LoadDefaultProfile`), so the host copy in `/etc/apparmor.d/stack-cri-containerd` is the one every container gets, now and after every boot. `host_runtime_script`, piped into a root shell on every node in each installer's loop over `ALL_NODES` before the first k3s install, loads the profile as containerd ships it under a probe name and signals a child from an unprivileged process in it, loads the fixed one and does the same, prints both, and exits non-zero if the fixed one still denies; it then writes `options nfsv4 directory_delegations=N` to `/etc/modprobe.d` and `N` to `/sys/module/nfsv4/parameters/directory_delegations` and stops if it does not read back `N`. Not `Unconfined` on the pods and not the sysctl: both drop confinement the upstream fix keeps. The host copy can go once a k3s release ships a containerd with #14487 (none had as of 2026-11-27); Longhorn with a fixed ganesha (v1.11.3 and later) is a change of its own. @measured `cloud/aws/deploy-aws.sh` on AWS eu-central-1 2026-11-27, `ami-0f4f39f350a940148` (Ubuntu 26.04.1, build 20261127, kernel `7.0.0-1018-aws`), no `ami_id` pin, 5 nodes: on every node the profile as shipped denied the probe and the fixed one allowed it, `directory_delegations=N`; 64 container processes ran labelled `cri-containerd.apparmor.d//&unconfined` with 0 denials under the profile, Postgres left recovery, `bus-owner` succeeded on its first pod, `security-tests.sh` 28 passed, `verify.sh` 21 passed and `--freeze` 21 passed (`cloud/aws/evidence/aws-run-2026-11-27-current-image/`). *(gate: `scripts/nodes-fit-the-current-kernel.sh`, in both callers: the profile has every rule of containerd's template, the two stacked rules and nothing wider, the upstream variant lacks exactly those two, both parse where `apparmor_parser` exists (CI), the modprobe line, the script's writes, probe and stop, and every installer sourcing the library and piping the script to every node before its first k3s install with `|| die`; it refuses to report OK with no library or no installer. Eleven teeth cases "nodes-fit-the-current-kernel: ..." in `scripts/gates-have-teeth.sh`; scenarios in `features/nodes-fit-the-current-kernel.feature`, bound by name.)*

99. **VOUCHRYX_ISSUER is unique per site and is the doors' and the agents' issuer, a peer site is trusted with its own agents apart, and every setting is kept until it is changed.** `@decided 2026-12-09` (paraphrased, the plan for agent runs across the home lab and the cloud, item Z7): sites federate through the cloud's vouchryx; each site's vouchryx issuer is unique, and it is the one issuer that site's doors accept. `@claude 2026-12-09`, the shape, revised the same day after a review. vouchryx puts `VOUCHRYX_ISSUER` on every token and checks every DPoP `htu` against it (its `internal/api/api.go`); the gateway and the MCP broker (`TOKENFUSE_DELEGATION_ISSUER`), the Bedrock door when it runs (invariant 100) and wardryx (`WARDRYX_AGENT_TOKEN_ISSUER`) accept a token only from the issuer they are given. Each reads `configMapKeyRef: { name: vouchryx-federation, key: issuer }`, once, and no manifest names an issuer; the three agent templates (`example-agent.yaml`, `confined-agent/agent.yaml`, `agent-job.yaml`) read the same `VOUCHRYX_ISSUER` beside `VOUCHRYX_URL`, the address they call, because a site whose issuer is a public URL is still reached at `http://vouchryx:4310` inside the cluster and the proof's `htu` is built from the issuer. `lib/vouchryx-federation.sh` writes that ConfigMap on every deploy, after `vouchryx_mint_settle`. Settings, from the environment: `VOUCHRYX_ISSUER`; `VOUCHRYX_PEER_ISSUER` with `VOUCHRYX_PEER_JWKS_FILE`, written as the workload line `<peer>|<own issuer>|/etc/vouchryx/peer/jwks.json|peer` (vouchryx invariant 34; the key set goes to ConfigMap `vouchryx-peer-jwks`, mounted read only), and the peer's issuer is also added to `VOUCHRYX_ALLOWED_AUDIENCES` (there is no separate audience setting: a federation is two sites each naming the other as peer); `VOUCHRYX_PEER_AGENTS`, comma-separated `<local id>=<peer subject>` pairs, each one registry line `<local id>|peer|stack|workload:<peer>#<peer subject>`. The peer subject is the `sub` of the peer's agent token, because vouchryx finds a peer agent by `ForWorkload(iss, sub)` (`internal/agents/agents.go`); a forge agent's sub is `agent://<forge trust domain>/agents/<name>`. The local id is `agent://peer.<trust domain>/<name>` in unit `peer`: not under `agent://<td>/agents/`, which the gateway's minted map binds to unit `agents`, so a token of unit `peer` there would be refused `unit_contradicts_map` (tokenfuse `agenttoken.rs`, `contradiction`), and so peer agents never share the local agents' unit and budget. No minted gateway map names `peer.<td>`, so the gateway takes the token's unit; the Bedrock door's map names that namespace in unit `agents` and so refuses a peer token (invariant 100). Every setting is kept in `vouchryx-federation` (`issuer`, `peer_issuer`, `peer_agents_spec`, the key set in `vouchryx-peer-jwks`), and a deploy that names none keeps them, as stack-single keeps its `.env`; `VOUCHRYX_PEER_ISSUER=none` takes the peer away, and putting the issuer back to the default while a peer is kept is refused. vouchryx composes the peer half with `$(VAR)` from the cluster's own value and the peer's, so `agent-tokens/up.sh` replacing the registry or the workload line never drops it; `vouchryx-workload` is read without `optional` and the lib creates it empty when absent. A restart is owed when the sha256 of the settings (issuer, peer line, peer registry lines, audience entry, key set sha256) is not `applied_sha256` in the ConfigMap; that marker moves only after every consumer that runs (vouchryx, the gateway, wardryx, the broker, the Bedrock door) was restarted, so a run cut short restarts them again next time instead of leaving a door on the old trust anchor; on a cluster with no ConfigMap yet nothing can have started on other settings, and nothing is restarted. Refused before anything is installed or written: a peer without the site's own issuer given with it, or with the default; a peer equal to the own issuer or to the default; a malformed issuer (http or https, a host of lower-case DNS labels with no trailing dot, a port `[1-9][0-9]{0,4}` up to 65535, a path with no trailing slash, no userinfo, query, fragment, `|`, `,`, `=`, `$`, quote or whitespace); `VOUCHRYX_PEER_AUDIENCE`, now merged into the peer issuer; a peer key set that is not a key set, holds no key, or carries a private or symmetric member (`d`, `p`, `q`, `dp`, `dq`, `qi`, `k`, `oth`); a pair that is not one; a local id outside `agent://peer.<td>/`, or named twice; a peer subject that is not an agent id, or bound twice; at settle, a local id already in `vouchryx-agents`; and a door or agent template that names an issuer of its own or names it twice. A refusal names the variable and the rule, never the value, so userinfo and a private key are not echoed. Named limits: the cloud's issuer must be reachable by the other site's agents, and nothing here publishes it (README); a peer's revocations are not read here (vouchryx README); `agent-tokens/up.sh` does not know the peer agents, so a registry it writes that names one of them stops vouchryx on the duplicate; the Bedrock door admits peer agents only by a decision of its own. `@decided 2026-12-10` (paraphrased): the launcher accepts exactly what vouchryx accepts for a peer setting and nothing more, and a deploy or a status check that finds vouchryx not running on the registry it was given fails. `@claude 2026-12-10`, the shape. vouchryx refuses its whole registry, or its whole workload issuer list, on one entry it cannot read (exit 2, `vouchryx: refusing to start`), and its Deployment is Recreate, so a launcher rule wider than vouchryx's stops every agent token of the site (GOTCHAS 171). The rules mirror vouchryx v0.10.0's: a local id and a peer subject are lower-case agent ids (`^agent://[a-z0-9.-]+/[a-z0-9._/-]+$`, `internal/agents`); the peer key set is decoded as JSON (python3, which `lib/approver-mint.sh` already needs; `NaN` and `Infinity` are not JSON to Go and are refused), every key has a non-empty string `kty` and `kid` (`internal/config/keysource.go`), and `kty`, `crv`, `x`, `y`, `n`, `e`, `kid`, `use` and `alg`, in any letter case, are strings or null, because agent-stack-go decodes them into Go strings and another type refuses the whole set; a line break inside `VOUCHRYX_PEER_AGENTS` is refused, since the saved spec would read back with a space every later deploy refuses; a member named twice, or a `kid`, `kty`, `keys` or private member spelled in another letter case, is refused, because Go's JSON reader keeps the last and folds case; and the issuer rules, narrower than vouchryx's `url.Parse` already (no `%`, no empty path segment, no trailing slash), are now pinned by cases. After a restart the settle waits for vouchryx (`VXF_ROLLOUT_TIMEOUT`, 180 s) before it restarts any door, prints vouchryx's own refusal when it does not come up, and compares the agents and workload issuers vouchryx's start line counts with the ConfigMaps; any of the three failing stops the deploy. A change is written with `applied_sha256` empty before the first restart, so a run cut short and then a deploy back to the settings in force before it restart everything again rather than leave vouchryx on the ones rolled back. The key set and `vouchryx-federation` go in one apply, so a running vouchryx, which reads the key set file every 30 s, never trusts a new key set under the old peer line. A settle with nothing changed asks the same: a vouchryx that refused or counts another registry is restarted once and must then come up on the settings in place, or the deploy fails; one still starting with no refusal in its log is a note, since the deploy's own rollout wait and `verify.sh` ask again. `verify.sh` asks it too (`vouchryx_federation_loaded`), notes a pod whose log no longer holds its start line, and says it measured nothing when `lib/vouchryx-federation.sh` is not beside it; the three launchers copy `lib/vouchryx-federation.sh` and `lib/browser-seccomp.sh` to the first node with `verify.sh`. `scripts/vouchryx-issuer-is-the-doors.sh` holds the rules, the wait, the count and the `verify.sh` block against a stand-in kubectl (teeth cases `vouchryx-issuer: ...`). `scripts/vouchryx-reads-what-the-launcher-writes.sh` asks vouchryx itself: it runs the launcher's check and settle over a corpus of well-formed and hostile peer settings and starts the vouchryx image `manifests/54-delegation.yaml` pins, with no network, on what the settle wrote, composed as that manifest composes it; the launcher accepting what vouchryx refuses is a failure, a well-formed case must start and be counted as written, and a case marked refused must be refused by vouchryx (so the corpus is real) and by the launcher first. @measured `.github/workflows/vouchryx-federation.yml` run 48559285801 (`evidence/vouchryx-federation-k3s/run.sh` on k3s v1.36.2+k3s1 on a GitHub-hosted ubuntu-26.04 runner, vouchryx v0.10.0 as manifests/54 pins it, the launchers' own libraries and verify.sh's own block) 2026-12-10: a fresh deploy with a peer and two peer agents loaded 3 agents and 1 workload issuer and a second run restarted nothing; a key set with no kid, a number for x or a private member, and an upper-case peer agent, each failed the deploy with nothing written and the same vouchryx pod on its registry; a run cut short at the gateway's restart left the settings unapplied, and the deploy back restarted vouchryx and the doors onto the settings in force; a kept key set broken by hand stopped vouchryx, the status check and the deploy, and `VOUCHRYX_PEER_ISSUER=none` brought vouchryx back on the enrolled agent alone (`evidence/vouchryx-federation-k3s/output.txt`, RUN_EXIT=0). The same run deploying with the library of `adcb4f9` went red in 18 places, the deploy over the broken key set ending green while vouchryx refused (`output-old-lib-adcb4f9.txt`); the workflow requires that control to be red. *(gate: `scripts/vouchryx-reads-what-the-launcher-writes.sh`, in both callers, needs Docker and pulls the vouchryx image; teeth cases `vouchryx-reads: ...` in `scripts/gates-have-teeth.sh`; `features/the-launcher-takes-what-vouchryx-takes.feature`.)* *(gate: `scripts/vouchryx-issuer-is-the-doors.sh`: every door's and agent template's issuer is the one reference, once, and vouchryx, the gateway, the broker, the Bedrock door, wardryx and the three templates are each found; vouchryx composes the peer half; the lib run against a stand-in kubectl for nothing set, a peer site of another trust domain (the binding is the peer token's sub), a later deploy naming nothing (kept, no restart), a new key set, a run whose restarts were cut short and the next one, `none`, a changed issuer, and the refusals, each writing nothing; each launcher checks before its install and settles after the mint. Red first: 21 failures on the tree before the first version; 27 before the review's fixes. `scripts/agent-tokens-are-required.sh` and `scripts/wardryx-verifies-agent-tokens.sh` require the reference. Teeth cases `vouchryx-issuer: ...` in `scripts/gates-have-teeth.sh`; `features/the-vouchryx-issuer-is-unique-and-is-the-doors.feature`.)*

100. **The Bedrock door is opt-in, a gateway like the first in every hardened setting, on keys, a map, traces, a stream and a FOCUS folder of its own, and its provider key is only ever a file.** `@decided 2026-12-09` (paraphrased, the plan for agent runs through AWS and Bedrock, item Z3): an opt-in Bedrock door, a gateway like the first in every hardened setting, with client keys of its own, its own traces and its own FOCUS export folder, which the FinOps console reads. `@claude 2026-12-09`, the shape. `manifests/61-tokenfuse-gateway-bedrock.yaml` is not in the kustomization; `lib/bedrock-door.sh` applies it when a launcher is given `--with-bedrock`, and a run without the flag deletes its Deployment, Service and NetworkPolicies and keeps its Secrets and map. The door runs the first gateway's image by tag and digest with every hardened setting written out at the first gateway's value (firewall, PII, run-budget ceiling, DLP, run id required, mode, cache off, strict identity, governed profile, agent tokens required, wardryx enforce and closed, the delegation audience, key set and revocation settings, the admin, declassify, wardryx and cloud keys from where the first reads them, the site's one issuer, invariant 99), as uid and group 20011 with no service-account token, the first gateway's container security context and a memory limit; `--run-budget-ceiling`, `--firewall` and `--pii-mode` are moved onto it after its apply, because `apply` puts its values back. It serves `TOKENFUSE_WIRE=openai` to `https://bedrock-runtime.eu-central-1.amazonaws.com/openai/v1/chat/completions`; the README names `openai.gpt-oss-20b-1:0`, `openai.gpt-oss-120b-1:0` and `amazon.nova-2-lite-v1:0`, and no price is written, so tokenfuse charges them at its price book's fallback, which overstates. The Bedrock API key comes from `--bedrock-key-file`, read once on a cluster with no Secret `gateway-bedrock-upstream-key` and made into it on stdin; the door reads it as `TOKENFUSE_UPSTREAM_KEY_FILE` under a required read-only mount of that Secret, and it is never printed, an argument or a value in a manifest; the door's pod template carries the sha256 of the Secret's data as `taipanbox.dev/bedrock-key-sha256`, so a key replaced in the Secret restarts the door, which reads it once (one restart per run, the map's included) (`scripts/no-provider-key-outside-the-gateway.sh` knows each gateway's own Secret). Client keys and a map of its own (`gateway-bedrock-client-keys`, minted once with one key `agents`; `gateway-bedrock-identity-map`, rebuilt from the trust domain on every run, binding `agent://<td>/agents/*` in unit `agents` and naming a peer site's agents, `agent://peer.<td>/*`, in unit `agents` too, so a peer token, of unit `peer`, is refused `unit_contradicts_map` (invariant 99), the door restarted when it changed; `@claude 2026-12-10`: since invariant 102 its key `agents` speaks for one literal id no agent holds, so an agent's token alone is admitted, its unit carries the `bedrock` budget from `UNIT_BUDGETS` (100 by default), and it reads the per-key limits from `gateway-identity-settings`), because a unit's month counter lives in one gateway process; no static-key list, so an agent's token alone is admitted. Its traces are `traces/gateway-bedrock`, its stream `tokenfuse-openai.ndjson` (heraldyx's row for a second gateway on the OpenAI wire, source `tokenfuse`; the bus owner makes it for 20011), and its focus-export writes `focus/gateway-bedrock` (the bus owner makes it, `20000:20011 2775`, on every cluster). The costcrew console is given `COSTCREW_FOCUS_DIR_BEDROCK` and never the flag `-focus-dir-bedrock`: v0.11.0, the pin here, stops on a flag it does not know and ignores an environment value it does not read, and the costcrew release that reads it (its invariant 115) picks the folder up with no change here; its bus-ready waits for the folder. wardryx's agent-token door list names the door's two origins on every cluster (invariant 74), so `apply -k` does not move it and roll wardryx twice. NetworkPolicies give the door the money and policy planes, vouchryx and public 443 out, and agent pods in. Named limits: the folder is read by the console only from the costcrew release that carries the setting; the door's traces are not backtested by the console's proofs; the door is not in the Keyryx-signed record beyond its stream. *(gate: `scripts/bedrock-door-is-hardened.sh`: the manifest against the first gateway's image and hardened values, the wire, upstream, key mount, own keys, map, issuer, traces, stream, uid, security context, memory limits, focus-export and egress policy; the bus owner's file and folder; costcrew's environment twin, no flag, and its wait; the lib run against a stand-in kubectl for off with and without a door, on with no key, on with a key and the run's three settings, a re-run, a moved trust domain, a replaced key and a door with no key annotation yet, the map judged as tokenfuse judges a token's unit, and a key file without the flag, the key never printed or an argument; each launcher parses, checks before `apply -k` and settles after it; the README names the three models. `scripts/bus-writers-are-separate.sh`, `scripts/bus-names-match-the-source-rule.sh`, `scripts/tokenfuse-door-origins.sh`, `scripts/metered-doors-require-keys.sh` and `scripts/identity-files-are-checked.sh` know the door. Teeth cases `bedrock-door: ...` in `scripts/gates-have-teeth.sh`; `features/the-bedrock-door-is-opt-in-and-hardened.feature`.)*

101. **An agent run as a Kubernetes Job is one run under one run id, calls a model only through a door inside the cluster, holds no provider key, and carries the baseline.** `@decided 2026-12-09` (paraphrased, the plan for agent runs through AWS and Bedrock, item Z4): agents run as Jobs from a template that is not applied by default, each Job one run id, model calls only through the in-cluster tokenfuse door, no temperature sent for Claude Haiku 5.5, the credential through the agent-token mechanism and the baseline security context. `@claude 2026-12-09`, the shape. `agent-tokens/agent-job.yaml` beside `example-agent.yaml`: a ServiceAccount and a Job with `generateName: agent-run-`, `backoffLimit: 0` and `restartPolicy: Never`, so one Job is one pod and its run id is not reused by a retry; `FUSE_RUN_ID` holds the placeholder `REPLACE-WITH-A-RUN-ID`, put in at creation (the header shows the `sed ... | kubectl create -f -` line), and the agent sends it as `x-fuse-run-id` on every model call, so the run budget, the trace and the FOCUS export count the run once. `FUSE_GATEWAY_URL` is `http://tokenfuse-gateway:4100`, or the Bedrock door (invariant 100) when it runs; `FUSE_MODEL` is `claude-haiku-5-5` and nothing in the template names `temperature`. The credential is the agent token (invariant 54): the agent-token label that opens the doors' network, no API service-account token, the projected token for vouchryx, `VOUCHRYX_AGENT_RESOURCE`, `VOUCHRYX_URL` and the site's `VOUCHRYX_ISSUER` from `vouchryx-federation` (invariant 99), and no Secret. Non-root, RuntimeDefault seccomp, no privilege escalation, a read-only root, every capability dropped and a memory limit. No launcher and no kustomization applies it. Named limits: the template states what the agent is given; whether the agent's own code sends the header and omits the parameter is the agent image's, which this repository does not build; the ServiceAccount must be enrolled in the registry (`agent-tokens/up.sh`) like any agent's. *(gate: `scripts/agent-job-is-one-run.sh`: nothing applies the template; one pod, one `FUSE_RUN_ID` as the placeholder, the placeholder once, no other run id or `x-fuse-run-id`, and the template rendered with a run id carries it once; no `temperature` and the Haiku 5.5 model; the gateway URL one of the two doors and no provider host; no Secret and no provider-key name; the agent-token label, projected token and audience; the baseline. Red first: 8 failures on the example agent's shape as a Job. Teeth cases `agent-job: ...` in `scripts/gates-have-teeth.sh`; `features/an-agent-job-is-one-run.feature`.)*

102. **A client key the launcher mints speaks for the one agent it names; a key that speaks for many is one of four process keys, marked shared and narrowed to the agents it serves; every key is held to a rate and every minted unit to a monthly budget, each a setting with a default; and the gateway the manifests pin reads a map before it is put in force.** `@decided 2026-12-10` (paraphrased, after the cluster runs of that day found one leaked key able to speak as any agent and spend without a bound, finding K1): the launcher mints one key per agent, keeps `shared` only where tokenfuse allows it and narrows it to the agents those keys serve, refuses before deploying a map the pinned gateway would refuse, turns the per-key rate on by default with a setting to change it, and gives every minted unit a budget from settings with defaults. `@claude 2026-12-10`, the shape. `lib/identity-mint.sh` mints `felyx` (exactly `agent://<td>/genaryx/felyx`), `broker-caller` (exactly `agent://<td>/typed-broker`) and one `agent-<name>` per name in `AGENT_KEYS` (exactly `agent://<td>/agents/<name>`, unit `agents`, its secret in `agent-keys/<name>` at 0600 in a 0700 directory, an operator-file shape and gitignored); four keys carry tokenfuse's `"shared": true` (its invariant 159), each a process that speaks for many agents and none an agent: `drills` and `drills-broker` (`agent://mockryx.local/*`), `broker` (the MCP broker's key for its tool-call check, `agent://<td>/agents/*` alone, never a peer site's agents) and `costcrew` (`agent://<td>/costcrew/*`: one crew process sends each analyst's id with one key, costcrew v0.12.0 has no per-analyst key). The shared `agents` key, one key for every agent under `agents/` until this release, is no longer minted, and is retired only on `AGENT_KEYS` (a list, or `none`): a minted cluster still holding it stops the deploy at `identity_mint_guard`, before anything is applied. Every unit of the map has `budget_usd_month` (`UNIT_BUDGETS`, defaults console 50, agents 100, peer 50, drills 10, broker 25, costcrew 50 and bedrock 100 for the Bedrock door, invariant 100), and two prefixes keep an agent token's unit (`agent://<td>/agents/*` in `agents`, `agent://peer.<td>/*` in `peer`, tokenfuse's `unit_contradicts_map`). The gateway and the Bedrock door read `TOKENFUSE_KEY_RPS`, `TOKENFUSE_KEY_BURST` and `TOKENFUSE_KEY_CONCURRENCY` (defaults 2, 10 and 8) from ConfigMap `gateway-identity-settings`, not optional; tokenfuse answers a call over them 429 before it checks identity, so the probe spends nothing. The same ConfigMap lists the per-agent keys (`agent_key_ids`), which the gateway adds to its static-key list between the stack's and the operator's (invariant 62). Each setting is checked by `identity_settings_check` before the install, refused by name, and kept in the ConfigMap for the next deploy; its digest on the gateway's pod template (`taipanbox.dev/identity-settings-sha256`) rolls the gateway exactly when it changed. Before a map is put in force, and before the first apply when the cluster already holds one, `identity_map_preflight` starts the gateway image `manifests/10-planes.yaml` pins in a one-shot restricted pod with throwaway keys for the map's key ids and stops the deploy, with the gateway's own words and nothing written, when it does not listen, so the same tree works on the pin (which ignores `shared`) and on the release that requires it. The MCP broker is handed the gateway's map at strict, which tokenfuse #582 reads there too. The run id stays the caller's: tokenfuse v1.29.0 assigns none and its map binds none, so a new run id per call escapes the per-run ceiling and not the unit's monthly budget or the key's rate. *(gate: `scripts/keys-speak-for-one-agent.sh`, in both callers: the manifests and launchers; the minted map read by the library's own rule and by the gate; the library against the stand-in cluster `scripts/lib/identity-standin.py` from empty, on a re-run, with an agent dropped, with settings changed and kept, with every bad setting, over the retired key, with the preflight listening, refusing, not pulling and silent, and on the operator's own keys and map; no secret on a kubectl command line or in anything printed; the Bedrock door's map. Red first on `be990b6`: `evidence/per-agent-keys-k3s/gate-red-on-be990b6.txt`. Twenty-eight teeth cases `keys-speak-for-one-agent: ...` in `scripts/gates-have-teeth.sh`, twenty-seven that must fail and one pass; scenarios in `features/a-key-speaks-for-one-agent.feature`. `scripts/metered-doors-require-keys.sh`, `scripts/static-keys-are-named.sh` and `scripts/bedrock-door-is-hardened.sh` hold the halves invariants 50, 62 and 100 own.)* @measured `.github/workflows/per-agent-keys.yml` run 48604335336 (`evidence/per-agent-keys-k3s/run.sh` on k3s at the version install.sh pins, on a GitHub-hosted runner, the gateway at the pinned digest on tokenfuse's stub with no provider, deployed through the launchers' own libraries) 2026-12-10: the map loaded by the pinned gateway before it was put in force; an agent's own key admitted for its agent; the same key naming another agent, or Felyx, refused 403 `identity_mismatch`; eight calls in quick succession on one key refused 429 `rate_limited` past a burst of 2 while another key was admitted; the agents unit at a USD 0.003 budget refused 402 `unit_budget_exceeded` after 7 calls, each on its own run id, and the other agent of the unit with it; a re-run wrote nothing and restarted nothing; verify.sh's and security-tests.sh's blocks passed (`evidence/per-agent-keys-k3s/output.txt`, RUN_EXIT=0). The same run deploying main at `be990b6` went red in 13 places (`output-old-tree.txt`). @measured the same workflow's job `against-582`, run 48606954923, 2026-12-10, with the gateway of tokenfuse #582 built from `9ef5754` on the runner: the same run green on it (`output-582.txt`), and main's map, one key for every agent under `agents/` and not marked shared, refused by that gateway at this tree's preflight in its own words while the then pinned v1.29.0 loaded it (`output-582-old-map.txt`). `@claude 2026-12-10`: tokenfuse v1.30.0 carries #582 and is the pin now, so that job is gone and the workflow's `live` job runs everything above on the pinned gateway, with main's map refused by it at the preflight as its last step; those two outputs are the earlier runs' record, and the run on v1.30.0 is the pull request's own CI run. The MCP broker on v1.30.0 reads the same map in `scripts/broker-drills-pass.sh`: its caller probe sends the typed door's key as its one agent (it reaches the policy plane), as another agent (403) and with no agent (refused).

103. **Check 8 of `security-tests.sh` does not call a `{{secret:<name>}}` vault handle a credential, and still reports a real key beside one.** `@claude 2026-12-10`, issue #294. The cluster's own tool-hold drill carries `typryx/key: "{{secret:typryx_key}}"` on purpose (`manifests/52-tokenfuse-mcp-broker.yaml`), and the rule's word `secret:` matched inside the handle, so check 8 ended every deploy with the typed door red on `drills-broker-scenarios/mcp-ungranted-tool-held.yaml` (the AWS run on `fddd7fe`, 29 passed, 1 failed). The rule is inline in `security-tests.sh`, between the markers `# configmap-scan: begin` and `# configmap-scan: end`, because that script travels to a node alone: it cuts every `{{secret:<name>}}` (name of letters, digits, `_`, `.`, `-`) out of a value before it reads it, so a value that is exactly a handle matches nothing while a key in the same value, in another key of the same ConfigMap, between two handles or glued to a handle is reported; a value holding `REPLACE_ME` is skipped as before. *(gate: `scripts/configmap-scan-skips-vault-handles.sh`, which reads the rule out of the markers and runs it on every ConfigMap the manifests ship, the handle as the drill carries it and eleven fixtures, a real key beside a handle included, and says it measured nothing when the markers, the ConfigMaps or the drill's handle are gone. Red first on `fddd7fe`'s rule, planted back into the markers: four of its fixtures fail, the drill's own ConfigMap among them. Six teeth cases `configmap-scan: ...` in `scripts/gates-have-teeth.sh`, five that must fail and one pass.)*

## Standing rule

An approved architecture decision is **not finished** until it is two things: a
numbered invariant in this file, and a gate in a script if it can be checked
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
