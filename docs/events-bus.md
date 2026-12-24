# Upgrading the bus layout

This is a breaking change for a cluster that already runs: every writing plane's uid changes, and the bus
moves into `streams/`. The owner copies each stream of the old layout at the claim's root into `streams/`
once, with the policy archive and the verifier's memory, so the hash chains continue; the old files stay
where they are, and nothing reads them after the change. The planes' own state claims keep their `fsGroup`,
so a file an earlier uid wrote stays writable to the new one through the group.

Lines a plane writes between the copy and its own restart land in the old file and are not copied, so stop
the writers first, apply, and let the owner run before they start again:

```sh
kubectl -n agent-stack scale deploy --all --replicas=0
kubectl -n agent-stack delete job bus-owner --ignore-not-found
kubectl apply -k manifests/
kubectl -n agent-stack wait --for=condition=complete job/bus-owner --timeout=300s
```

`kubectl apply -k` puts every Deployment back at its declared replicas, and each plane's `bus-ready` waits for
the owner's marker before it starts. A cluster you would rather start clean needs only a new `stack-events`
claim: the owner makes every stream empty.
