# Status

**Proven on a live five-node cluster, 2026-07-25.** Five Hetzner CPX42 in
`fsn1`, k3s v1.36.2 with embedded etcd on three of them, Calico v3.29.1,
Longhorn v1.7.2. Every plane answered, the RWX event log bound and was shared
across nodes, the money plane survived a pod restart, the cloud controller
provisioned a real load balancer that served the console, and an agent frozen
from the browser was denied by the policy plane's PDP and stayed denied after
that plane's pod was restarted. `verify.sh --freeze`: 10 passed, 0 failed.

Then attacked, the same night: a pod that labelled itself `plane: console`
deleted a freeze with the literal bearer `devkey` and the agent resumed, while
the console still displayed FROZEN. Secrets were readable in plaintext straight
out of etcd. The kubelet API was open to the whole internet on every node. The
gateway never asked the policy plane anything, and with no upstream configured
it answered calls itself from a stub and metered the invented tokens as spend.

All of that is closed in these files now, and `security-tests.sh` re-runs each
attack as a standing check: **23 passed, 0 failed, 1 noted** (the note is the
neighbouring namespace, which no manifest here can harden - see GOTCHAS 23).

## Then the same thing on AWS and GCP

**Six clusters across three clouds, 25 to 27 July 2026.** The same manifests,
the same k3s, the same Calico and Longhorn, the same `verify.sh` and
`security-tests.sh`, so the three runs are compared on identical proofs rather
than on impressions. All of it destroyed afterwards and both cloud accounts
verified empty by direct API query. Written up in `PORTABILITY.md`, priced in
`cloud/COSTS.md`, command output in `cloud/{aws,gcp}/evidence/`.

| | Hetzner | AWS | GCP |
|---|---|---|---|
| `verify.sh --freeze` | 10 passed, 0 failed | 10 passed, 0 failed | 10 passed, 0 failed |
| `security-tests.sh` | 23 passed, 1 noted | 22 passed, 0 failed, 2 noted | 24 passed, 0 failed, 2 noted |

Four things the runs settled, each of which changed something we had written
down:

- **Exactly one line of Kubernetes configuration differs between the three
  clouds.** Calico runs `VXLANCrossSubnet` on Hetzner and AWS; a GCE VPC has no
  layer 2 at all, every packet is routed by destination, a pod address matches
  no route, and no instance flag changes that, so on GCP the encapsulation
  becomes unconditional. On AWS the equivalent fix was one Terraform line
  (`source_dest_check = false`) and the Kubernetes side stayed byte for byte
  identical to Hetzner.
- **The throughput collapse past 64 concurrent callers, recorded here on 25
  July as a design limit, was wrong.** On both dedicated-core clouds there is
  no cliff out to 256 concurrent, on two chip generations: only latency rises.
  It was a property of a shared-vCPU instance. `PORTABILITY.md` carries the
  retraction next to the claim it replaces.
- **On identical silicon the two hyperscalers are the same machine.** 2,449
  decisions/s on AWS `c6a` against 2,479 on GCP `c2d`, a difference of 1.2%,
  with p50 apart by a hundredth of a millisecond. The first comparison put AWS
  62% ahead, and that was a chip generation wearing a cloud costume.
- **Secrets encryption at rest is now verified rather than asserted.** Four
  clusters went past this check because it wanted `etcdctl` and no cloud image
  has it. Checked properly on one small node per cloud: a Secret with a unique
  marker, absent from 130 MB of raw datastore on disk, with a control step
  confirming the search reaches the datastore at all (the secret's NAME is
  found 22 times, because names are not encrypted, only values). AWS and GCP
  returned identical results. That is a property of k3s installed with the
  right flag, not of either cloud.

On 2026-11-27 the installers were run again on AWS (`eu-central-1`, five
`c7i.2xlarge`, k3s v1.36.2) with stack-k8s v1.19.0. On the Ubuntu 26.04 image of
July the deploy took 16 min 30 s; on the current Ubuntu 26.04.1 image (kernel
7.0) it first failed, on AppArmor and on an NFS directory-delegation call the
Longhorn v1.7.2 server rejects (GOTCHAS 170), and after the host setup in
`lib/host-runtime.sh` (CLAUDE.md invariant 98) every node passed: deploy 11 min,
`security-tests.sh` 28 passed, 0 failed, `verify.sh` 21 passed, 0 failed and
`verify.sh --freeze` 21 passed, 0 failed. The output is in
`cloud/aws/evidence/aws-run-2026-11-27/` and `aws-run-2026-11-27-current-image/`.

The command output behind every sentence above is in `evidence/` and
`cloud/*/evidence/`. Every trap the runs cost us is written up in
`GOTCHAS.md`, now **173 items** (52 platform, 90 ours, 19 the stack's own
contract, 12 upstream; `scripts/gotchas-classified.sh` prints the current split). Almost all are already fixed here, which is the whole
point: the next person to run this should not meet any of them. A small
number (69, 81) are recorded rather than solved, and say so plainly rather
than letting the ledger look cleaner than the deployment is. The split matters
more than the total: a ledger where everything is somebody else's fault is
marketing, so the count of our own mistakes is what makes the other three
columns worth believing.

Both rows of numbers above are what those runs reported on those days, and
`verify.sh` has grown since. A live run on 2026-08-02 found a whole section of
it printing a heading with nothing under it while the summary still said
everything passed: two of its five governance calls had been answering 401 for
as long as the section existed, because it asked the policy plane with the
money plane's admin key. That is GOTCHAS 73, and it is fixed, along with the
shape that hid it: a check now produces a verdict or fails the run. So read
"10 passed" as the suite of 25 to 27 July, not as today's.
