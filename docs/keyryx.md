# Keyryx on the cluster (opt-in)

Keyryx (`ghcr.io/taipanbox/keyryx:v0.2.4`) is the key custody service and the
independent witness of the record. Off by default: `kubectl apply -k manifests/`
never applies it. `keyryx/up.sh` turns it on, `keyryx/down.sh` turns it off and
keeps every key and claim. v0.1.4 changes only delegated keys (at the bound of four
live keys a new key retires its owner's oldest, keyryx#27). The policy here holds
no delegated key, so custody on a cluster behaves as it did on v0.1.3.

```bash
KUBECONFIG=./kubeconfig.yaml ./keyryx/up.sh
```

What it runs, in the `agent-stack` namespace: `keyryx-custody` (port 4340, uid
20101, the signing keys) and `keyryx-witness` (port 4341, uid 20100, reads the
event streams read only and keeps its own log). Each role has its own service
account, state claim and root key Secret (`keyryx-root`, `keyryx-witness-root`),
and the root key reaches the process only through a memory volume copied by an
init container. wardryx is moved to v2.2.0 and signs its approval tokens through
custody; its bearer key is `keyryx-wardryx-client`. Only pods labelled
`keyryx-consumer: "true"` may reach custody.

**Rotating and revoking a key (keyryx v0.2.0).** Custody serves rotation and revocation only
on its admin unix socket, inside its data directory, to its own uid or root; there is no admin key
on the network, and custody refuses to start when `KEYRYX_ADMIN_KEYS` is set. On a cluster the
command runs inside custody's container, as custody's own uid:

```bash
kubectl -n agent-stack exec deploy/keyryx-custody -c keyryx -- keyryx admin rotate wardryx-approval
kubectl -n agent-stack exec deploy/keyryx-custody -c keyryx -- keyryx admin revoke <kid>
```

The `<kid>` of an ML-DSA-65 key (`mldsa65:...`) is taken from keyryx 0.2.4, which is the pin here. An older one refuses
the colon in it and changes nothing.

Each change is announced on the bus as `key_rotated` (info) or `key_revoked` (high), in
custody's own stream `keyryx-custody.ndjson` (`KEYRYX_EVENTS`, required from v0.2.0, the same
path as stack-single's). Custody writes it only into a file its own uid owns, and every file in
the bus directory belongs to the bus owner, so the stream sits in `custody/` beside the bus: the
bus-owner Job makes the directory (owner 20000, group 20101, mode 0771), custody's init makes
the file as uid 20101 in the bus group, 0640, and heraldyx reads it through a read-only
`subPath custody` mount and `HERALDYX_EVENTS` (heraldyx v0.10.0 reads it as source `keyryx`).
heraldyx mails `key_revoked`; `key_rotated` is info, below its `high` floor. Custody's signed
key statements for heraldyx's checkpoint gate (`KEYRYX_STATEMENTS_DIR`) are not set here: no
plane in this stack writes signed checkpoints yet, so heraldyx's checkpoint gate stays off.
heraldyx is the one reader of custody's stream here: it sits beside the bus, so the witness,
the chain verifier, the record seal and the console do not read it (stack-single keeps it in
its bus directory, where they do). The console shows custody's state from custody itself.

**The witness's findings reach the console and the notifier.** The witness writes
`alerts/keyryx.ndjson` on its own state claim, `keyryx-witness-state`, and mounts the
event streams read only, so it never writes the bus it witnesses. No new volume is
added. The console (`GENARYX_EVENTS_EXTRA`) and heraldyx (`HERALDYX_EVENTS`) mount only
`alerts/` of that claim (`subPath`), read only on the mount and on the claim, so they
never see the witness key beside it, and each runs on the witness's node, because the
claim is ReadWriteOnce, as the record seal does. The wiring is two patches under
`keyryx/` that the Keyryx install applies and `--without-keyryx` reverses; the default
manifests do not change. Each reader reads the file only as a regular file, never
through a link (heraldyx 0.10.0, pinned here, and the console from genaryx#134).
heraldyx renders the seven `witness_*` types and mails the high ones. The console is pinned at
`genaryx:v0.4.0`, which reads `GENARYX_EVENTS_EXTRA` and turns a high finding into an incident
(TAIPANBOX/genaryx#134, in the console image since genaryx-console v1.7.0).

Not wired yet: vouchryx and tokenfuse. The Keyryx install patches wardryx's approval
signer and the record seal (`TRAILRYX_SIGNER`), and nothing else.

On kind, kindnet enforced the policies (`evidence/keyryx-kind/run.out`, step 6).
In that kind run the witness answered 404 on its head route, with no signed head
yet after about three minutes. The projected service-account token path is not
used, because wardryx v2.2.0 reads its credential once at start and a projected
token expires within an hour.
