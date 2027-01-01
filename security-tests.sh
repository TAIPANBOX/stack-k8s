#!/usr/bin/env bash
#
# The probe pods in here run the CONSOLE'S IMAGE, and that is a dependency worth
# knowing about rather than a detail. They need a shell and a python3, they must
# be admissible under the namespace's `restricted` Pod Security, and reusing an
# image the cluster already pulls avoids adding a second thing to trust.
#
# It was `stack/genaryx-console:dev` with `imagePullPolicy: IfNotPresent`, which
# worked only because every deploy built that image onto every node. The day the
# manifests started PULLING the console instead, 2026-09-01, the image stopped
# existing locally and two probe pods stopped starting. The run still said
# `0 failed`, because a probe that cannot start is reported as a note: the only
# visible difference was 24 passed / 5 noted where there had been 27 / 3.
#
# So the image here is the published, pinned one, the same tag the manifests
# name. If that tag moves, move it here too: a probe pod that cannot start
# disables a check without failing anything.
# The security posture of this deployment, asserted rather than described.
#
#   ./security-tests.sh                    # cluster-side checks
#   ./security-tests.sh --nodes ip1,ip2    # plus node-side checks over ssh
#
# `verify.sh` answers "is the stack running". This answers "is it contained":
# what a compromised pod can reach, what leaves the cluster, what an attacker
# with a copy of etcd gets, and whether the hardening the manifests claim is
# actually in force. Every check is a NEGATIVE test where a negative test is
# what proves the point: the interesting result is what fails to connect.
#
# Cloud-agnostic except the two node-side checks, so the same run is comparable
# on Hetzner, EKS and GKE (PORTABILITY.md).
set -uo pipefail

NS="${NS:-agent-stack}"
KUBECTL="${KUBECTL:-kubectl}"
SSH_KEY="${SSH_KEY:-}"
NODES=""
[ "${1:-}" = "--nodes" ] && { NODES="$2"; shift 2; }

pass=0; fail=0; warn=0
ok()   { printf '  \033[32mok\033[0m   %s\n' "$*"; pass=$((pass+1)); }
bad()  { printf '  \033[31mFAIL\033[0m %s\n' "$*"; fail=$((fail+1)); }
note() { printf '  \033[33mnote\033[0m %s\n' "$*"; warn=$((warn+1)); }
head_() { printf '\n\033[1m%s\033[0m\n' "$*"; }
kc()   { $KUBECTL -n "$NS" "$@"; }

# Node checks run over ssh. A login banner, a motd or an ssh warning lands on the same
# stdout as the answer, so the probe on the node prints its answer on lines that start
# with SECCHK:, and only those lines are read here. A probe that prints nothing is
# "could not look", the same as an unreachable node (GOTCHAS 131).
# SSH_KNOWN_HOSTS pins the nodes' keys (CLAUDE.md invariant 61); without it the
# first connection is accepted, as install.sh does, and said so there.
SECCHK_HOSTKEY=accept-new
SECCHK_KNOWN=""
if [ -n "${SSH_KNOWN_HOSTS:-}" ]; then SECCHK_HOSTKEY=yes; SECCHK_KNOWN="$SSH_KNOWN_HOSTS"; fi
SECCHK_SSH="-q -o LogLevel=ERROR -o StrictHostKeyChecking=${SECCHK_HOSTKEY:-accept-new} ${SECCHK_KNOWN:+-o UserKnownHostsFile=$SECCHK_KNOWN} -o BatchMode=yes -o ConnectTimeout=10"
node_probe() {  # host command -> the SECCHK: lines the command printed on that host
  local host="$1" cmd="$2"
  # shellcheck disable=SC2086
  ssh $SECCHK_SSH ${SSH_KEY:+-i "$SSH_KEY"} "root@$host" "( $cmd ) 2>/dev/null | sed 's/^/SECCHK: /'" 2>/dev/null \
    | sed -n 's/^SECCHK: //p'
}

# Where the console actually is. It lives in $NS on a plain install, and in its
# own namespace once the operator tunnel is applied, because the tunnel needs
# capabilities that $NS refuses on purpose (GOTCHAS 46). Every probe below runs
# INSIDE the console pod, so a hardcoded namespace here does not make the
# checks fail honestly: it makes them report that the planes are unreachable
# when the truth is that the prober could not be found. Measured on 2026-07-26:
# six FAILs, all of them "expected open, got no answer", all of them wrong.
CONSOLE_NS="${CONSOLE_NS:-}"
if [ -z "$CONSOLE_NS" ]; then
  if $KUBECTL -n "$NS" get deploy genaryx-console >/dev/null 2>&1; then
    CONSOLE_NS="$NS"
  elif $KUBECTL -n agent-console get deploy genaryx-console >/dev/null 2>&1; then
    CONSOLE_NS="agent-console"
  else
    CONSOLE_NS="$NS"
  fi
fi
kcc()  { $KUBECTL -n "$CONSOLE_NS" "$@"; }
[ "$CONSOLE_NS" = "$NS" ] || printf '  (the console is in %s, probes run there)\n' "$CONSOLE_NS"

# Where the PRIVILEGED half is, which is a different question and the one test
# 5b actually cares about. The capabilities never went away; across three
# shapes they have merely moved. Finding them by looking for the pod that holds
# them, rather than by assuming which namespace that is, is what stops 5b from
# passing because the thing it audits is somewhere it was not told to look.
PRIV_NS="${PRIV_NS:-}"
if [ -z "$PRIV_NS" ]; then
  for cand in agent-tunnel agent-console "$NS"; do
    if grep -q '"NET_ADMIN"' <<<"$($KUBECTL -n "$cand" get deploy -o json 2>/dev/null)"; then PRIV_NS="$cand"; break; fi
  done
fi

# Probes run from the console pod: it is the one pod in the namespace with an
# interpreter (every plane is distroless on purpose), and it is the pod with
# the MOST permissions, so anything it cannot reach, nothing can.
inpod() { kcc exec -i deploy/genaryx-console -- python3 - 2>/dev/null; }

connect_test() {  # host port expect(open|blocked) label
  local host="$1" port="$2" expect="$3" label="$4" got
  # A bare name is a Service in the PLANES namespace. Once the console lives
  # somewhere else, `wardryx` resolves to nothing there, and the probe reports
  # the plane unreachable when the truth is that the NAME was. Qualify it.
  # Anything already carrying a dot is external and left alone.
  case "$host" in
    *.*) ;;
    *) [ "$CONSOLE_NS" = "$NS" ] || host="$host.$NS" ;;
  esac
  got="$(printf 'import socket\ns=socket.socket()\ns.settimeout(6)\ntry:\n    s.connect(("%s",%s)); print("open")\nexcept Exception:\n    print("blocked")\n' "$host" "$port" | inpod)"
  if [ "$got" = "$expect" ]; then ok "$label ($got, as designed)"; else bad "$label: expected $expect, got ${got:-no answer}"; fi
}

head_ "0. the notifier's way out goes outward only"
# heraldyx is the one workload here allowed to open a connection beyond the
# cluster, and its policy narrows that to three mail ports on addresses OUTSIDE
# the private ranges. The claim worth testing is not that mail works, it is
# that the hole does not point INWARD.
#
# The probe wears `app: heraldyx`, because NetworkPolicy selects on labels and
# that is exactly what an attacker with pod-create in this namespace would try.
# If wearing the label were enough to reach a plane, the narrow rule would be
# decoration.
if kc get networkpolicy heraldyx-mail-egress >/dev/null 2>&1; then
  kc delete pod sec-probe-notify --ignore-not-found >/dev/null 2>&1
  cat <<'YAML' | kc apply -f - >/dev/null 2>&1
apiVersion: v1
kind: Pod
metadata: { name: sec-probe-notify, labels: { app: heraldyx, role: security-probe } }
spec:
  restartPolicy: Never
  securityContext: { runAsNonRoot: true, runAsUser: 10001, runAsGroup: 10001, seccompProfile: { type: RuntimeDefault } }
  containers:
    - name: probe
      image: ghcr.io/taipanbox/genaryx:v0.4.0@sha256:6643881a7304dcb1b8085a8e88698c6ebde17c7e2d459fa828444686b9c7ce23
      imagePullPolicy: IfNotPresent
      command: ["sleep", "300"]
      securityContext:
        allowPrivilegeEscalation: false
        capabilities: { drop: ["ALL"] }
YAML
  if kc wait --for=condition=Ready pod/sec-probe-notify --timeout=90s >/dev/null 2>&1; then
    notify_out_file="$(mktemp "${TMPDIR:-/tmp}/sec-probe.XXXXXX")"
    cat > "${notify_out_file}" <<'PY'
import socket
# Inward, on the ports the planes serve and on a mail port: both must fail.
# The second is the interesting one, since the policy allows 587 by PORT, and
# the except block is what stops it reaching a private address on that port.
# NOTE: no apostrophes in this heredoc, see GOTCHAS 71.
targets = [("tokenfuse-cloud",8080),("wardryx",8090),("idryx",8081),
           ("policy-db",5432),("genaryx-console",7420),("wardryx",587)]
for host, port in targets:
    s = socket.socket(); s.settimeout(5)
    try:
        s.connect((host, port)); print(f"REACHED {host}:{port}")
    except Exception:
        print(f"blocked {host}:{port}")
PY
    notify_out="$(kc exec -i sec-probe-notify -- python3 - < "${notify_out_file}" 2>/dev/null)"
    rm -f "${notify_out_file}"
    echo "$notify_out" | sed 's/^/    /'
    if grep -q REACHED <<<"$notify_out"; then
      bad "a pod wearing the notifier's label reached inside the cluster: the egress rule points inward"
    else
      ok "the notifier's egress reaches nothing inside the cluster, on any port"
    fi
    kc delete pod sec-probe-notify --wait=false >/dev/null 2>&1
  else
    note "could not start the notifier probe pod; skipping"
  fi
else
  note "heraldyx is not deployed: no egress rule to test"
fi

head_ "1. a compromised pod in this namespace reaches nothing"
# The strongest containment claim there is: put an attacker INSIDE the trust
# boundary and show the boundary is not the namespace. This pod carries no
# `plane` label, so no policy names it, so default-deny is all that applies.
kc delete pod sec-probe --ignore-not-found >/dev/null 2>&1
cat <<'YAML' | kc apply -f - >/dev/null 2>&1
apiVersion: v1
kind: Pod
metadata: { name: sec-probe, labels: { role: security-probe } }
spec:
  restartPolicy: Never
  securityContext: { runAsNonRoot: true, runAsUser: 10001, runAsGroup: 10001, seccompProfile: { type: RuntimeDefault } }
  containers:
    - name: probe
      image: ghcr.io/taipanbox/genaryx:v0.4.0@sha256:6643881a7304dcb1b8085a8e88698c6ebde17c7e2d459fa828444686b9c7ce23
      imagePullPolicy: IfNotPresent
      command: ["sleep", "600"]
      securityContext:
        allowPrivilegeEscalation: false
        capabilities: { drop: ["ALL"] }
YAML
if kc wait --for=condition=Ready pod/sec-probe --timeout=90s >/dev/null 2>&1; then
  probe_out_file="$(mktemp "${TMPDIR:-/tmp}/sec-probe.XXXXXX")"
  cat > "${probe_out_file}" <<'PY'
import socket
# NOTE: no apostrophes in this heredoc, see GOTCHAS 71.
targets = [("tokenfuse-cloud",8080),("tokenfuse-gateway",4100),("wardryx",8090),
           ("idryx",8081),("genaryx-console",7420),("policy-db",5432)]
for host, port in targets:
    s = socket.socket(); s.settimeout(5)
    try:
        s.connect((host, port)); print(f"REACHED {host}:{port}")
    except Exception:
        print(f"blocked {host}:{port}")
PY
  probe_out="$(kc exec -i sec-probe -- python3 - < "${probe_out_file}" 2>/dev/null)"
  rm -f "${probe_out_file}"
  echo "$probe_out" | sed 's/^/    /'
  if grep -q REACHED <<<"$probe_out"; then
    bad "an unlabelled pod reached a plane: the namespace is acting as a trust boundary"
  else
    ok "an unlabelled pod in the namespace reached none of the six services"
  fi
  kc delete pod sec-probe --wait=false >/dev/null 2>&1
else
  note "could not start the probe pod; skipping the in-namespace containment test"
fi

head_ "2. the console's own reach is exactly what it needs"
connect_test tokenfuse-cloud   8080 open    "console -> money plane"
connect_test wardryx           8090 open    "console -> policy plane"
connect_test idryx             8081 open    "console -> identity plane"
connect_test policy-db         5432 blocked "console -> the policy STORE (only wardryx may)"

head_ "3. nothing leaves the cluster except the metered path"
# The gateway is the only pod with an egress rule to the internet, and only on
# 443. That is what makes "no prompt leaves without being metered" a property
# of the deployment rather than a promise in a README.
connect_test api.anthropic.com 443 blocked "console -> the model provider (must go through the gateway)"
connect_test 1.1.1.1           443 blocked "console -> the open internet"
gw_file="$(mktemp "${TMPDIR:-/tmp}/sec-probe.XXXXXX")"
cat > "${gw_file}" <<'SH'
probe() { timeout 6 bash -c "echo > /dev/tcp/$1/$2" 2>/dev/null && echo "open $1:$2" || echo "blocked $1:$2"; }
probe api.anthropic.com 443
probe api.anthropic.com 80
probe 10.10.0.2 6443
SH
gw="$(kc exec -i deploy/tokenfuse-gateway -- bash -s < "${gw_file}" 2>/dev/null)"
rm -f "${gw_file}"
echo "$gw" | sed 's/^/    /'
grep -q "^open api.anthropic.com:443" <<<"$gw" \
  && ok "gateway -> provider on 443 (the metered path is open)" \
  || bad "gateway cannot reach the provider on 443: the gateway is the only way out and it is shut"
grep -q "^blocked api.anthropic.com:80" <<<"$gw" \
  && ok "gateway -> provider on 80 is blocked (443 only)" \
  || bad "gateway reached port 80 outbound: the egress rule is wider than 443"
grep -q "^blocked 10.10.0.2:6443" <<<"$gw" \
  && ok "gateway cannot turn around and hit the cluster's own API" \
  || bad "gateway reached the Kubernetes API: the 0.0.0.0/0 egress rule is missing its private-range exceptions"

head_ "4. the namespace refuses a privileged pod"
# The manifests promise `pod-security.kubernetes.io/enforce: restricted`. This
# asks the API server to prove it, because a label that enforces nothing looks
# identical to one that does until the day it matters.
rejected_file="$(mktemp "${TMPDIR:-/tmp}/sec-probe.XXXXXX")"
cat > "${rejected_file}" <<'YAML'
apiVersion: v1
kind: Pod
metadata: { name: sec-privileged }
spec:
  containers:
    - name: p
      image: ghcr.io/taipanbox/genaryx:v0.4.0@sha256:6643881a7304dcb1b8085a8e88698c6ebde17c7e2d459fa828444686b9c7ce23
      securityContext: { privileged: true }
  hostNetwork: true
  hostPID: true
  volumes: [{ name: root, hostPath: { path: / } }]
YAML
rejected="$(cat < "${rejected_file}" | kc apply -f - 2>&1)"
rm -f "${rejected_file}"
if grep -qi "forbidden\|violat\|denied" <<<"$rejected"; then
  ok "a privileged, hostNetwork, hostPath pod was REJECTED by admission"
  echo "$rejected" | tr ',' '\n' | grep -oiE "(privileged|hostNetwork|hostPID|hostPath|allowPrivilegeEscalation|runAsNonRoot|seccompProfile)[^,]*" | head -4 | sed 's/^/    /'
else
  bad "a privileged pod was ACCEPTED: Pod Security admission is not enforcing"
  kc delete pod sec-privileged --ignore-not-found >/dev/null 2>&1
fi

head_ "5. the workload runs as the manifests claim"
bad_specs=0
for kind in deployment statefulset; do
  for name in $(kc get "$kind" -o name 2>/dev/null); do
    spec="$(kc get "$name" -o json)"
    for probe in \
      '.spec.template.spec.securityContext.runAsNonRoot != true|runAsNonRoot' \
      '(.spec.template.spec.containers[]|.securityContext.allowPrivilegeEscalation) != false|allowPrivilegeEscalation' \
      '(.spec.template.spec.containers[]|.securityContext.capabilities.drop|index("ALL")) == null|capabilities drop ALL' \
      '.spec.template.spec.securityContext.seccompProfile.type != "RuntimeDefault"|seccompProfile' \
      '(.spec.template.spec.hostNetwork // false) != false|hostNetwork' \
      '(.spec.template.spec.volumes // [])|map(select(.hostPath))|length > 0|hostPath volume'
    do
      q="${probe%%|*}"; label="${probe##*|}"
      if echo "$spec" | python3 -c "
import json,sys
d=json.load(sys.stdin)
t=d['spec']['template']['spec']
label='$label'
bad=False
if label=='runAsNonRoot': bad = t.get('securityContext',{}).get('runAsNonRoot') is not True
elif label=='allowPrivilegeEscalation': bad = any(c.get('securityContext',{}).get('allowPrivilegeEscalation') is not False for c in t['containers'])
elif label=='capabilities drop ALL': bad = any('ALL' not in (c.get('securityContext',{}).get('capabilities',{}).get('drop') or []) for c in t['containers'])
elif label=='seccompProfile': bad = t.get('securityContext',{}).get('seccompProfile',{}).get('type')!='RuntimeDefault'
elif label=='hostNetwork': bad = bool(t.get('hostNetwork'))
elif label=='hostPath volume': bad = any('hostPath' in v for v in t.get('volumes',[]))
sys.exit(0 if bad else 1)
"; then
        bad "$(basename "$name"): $label"
        bad_specs=$((bad_specs+1))
      fi
    done
  done
done
[ "$bad_specs" = 0 ] && ok "every Deployment and StatefulSet: non-root, no privilege escalation, all capabilities dropped, RuntimeDefault seccomp, no host namespaces, no hostPath"

head_ "5b. the console namespace holds exactly the exceptions it is allowed"
# Tests 4 and 5 above scan ONE namespace, and once the operator tunnel exists
# the console no longer lives in it. Left alone, both would keep passing purely
# by not looking, which is worse than failing: a suite that cannot go red for a
# thing it used to cover has stopped being evidence for it (GOTCHAS 46).
#
# So the exception gets its own test. The console namespace is allowed to break
# `restricted`, because wireguard-go needs NET_ADMIN and /dev/net/tun and the
# console reaches it over a unix socket that cannot cross a pod boundary. It is
# allowed to break it in EXACTLY these ways and no others. Anything new fails
# here, which is the whole point.
# It audits PRIV_NS, not CONSOLE_NS, and those stopped being the same namespace
# the moment the console moved back under enforced `restricted`. Written the
# other way this test would have reported "no exception to audit" while the
# NET_ADMIN, the tun device and the root containers all still existed one
# namespace over: the precise failure the paragraph above was added to prevent,
# recurring inside the fix for it. What is audited is wherever the capabilities
# are, and if they are nowhere then there is genuinely nothing to audit.
if [ "$CONSOLE_NS" = "$NS" ]; then
  ok "the console itself runs inside $NS under enforced restricted"
fi
if [ -z "$PRIV_NS" ]; then
  ok "no namespace holds NET_ADMIN: there is no privileged half to audit"
else
  [ "$PRIV_NS" = "$CONSOLE_NS" ] \
    && echo "    the privileged half shares the console's namespace ($PRIV_NS)" \
    || echo "    the privileged half is in $PRIV_NS, apart from the console in $CONSOLE_NS"
  level="$($KUBECTL get ns "$PRIV_NS" -o jsonpath='{.metadata.labels.pod-security\.kubernetes\.io/enforce}' 2>/dev/null)"
  warnl="$($KUBECTL get ns "$PRIV_NS" -o jsonpath='{.metadata.labels.pod-security\.kubernetes\.io/warn}' 2>/dev/null)"
  echo "    $PRIV_NS: enforce=$level warn=${warnl:-none}"
  [ -n "$warnl" ] && [ "$warnl" != "$level" ] \
    && ok "the exception is announced: every apply prints what a stricter cluster would refuse" \
    || bad "$PRIV_NS has no stricter warn level, so the exception is silent"

  if $KUBECTL -n "$PRIV_NS" get deploy -o json 2>/dev/null | python3 -c "
import json, sys
# Exactly what the tunnel needs, named per container and per volume. Read this
# list as the promise: nothing outside it is permitted to appear.
ALLOWED_CAPS   = {'wg': {'NET_ADMIN'}, 'caddy': {'NET_BIND_SERVICE'}}
ALLOWED_ROOT   = {'wg', 'caddy'}
ALLOWED_VOLS   = {'tun': 'hostPath', 'events': 'nfs'}
bad = []
for d in json.load(sys.stdin)['items']:
    name = d['metadata']['name']
    t = d['spec']['template']['spec']
    for c in t['containers']:
        cn = c['name']
        sc = c.get('securityContext', {})
        caps = set((sc.get('capabilities', {}) or {}).get('add') or [])
        extra = caps - ALLOWED_CAPS.get(cn, set())
        if extra:
            bad.append(f'{name}/{cn} adds unexpected capabilities: {sorted(extra)}')
        if 'ALL' not in ((sc.get('capabilities', {}) or {}).get('drop') or []):
            bad.append(f'{name}/{cn} does not drop ALL')
        if sc.get('allowPrivilegeEscalation') is not False:
            bad.append(f'{name}/{cn} allows privilege escalation')
        root = sc.get('runAsUser') == 0 or sc.get('runAsNonRoot') is False
        if root and cn not in ALLOWED_ROOT:
            bad.append(f'{name}/{cn} runs as root and is not on the list')
    if t.get('hostNetwork') or t.get('hostPID') or t.get('hostIPC'):
        bad.append(f'{name} uses a host namespace, which nothing here needs')
    for v in t.get('volumes', []):
        for kind in ('hostPath', 'nfs'):
            if kind in v and ALLOWED_VOLS.get(v['name']) != kind:
                bad.append(f'{name} volume {v[\"name\"]} is an unexpected {kind}')
for b in bad:
    print('    ' + b)
sys.exit(1 if bad else 0)
"; then
    ok "$PRIV_NS breaks restricted in exactly the documented ways: NET_ADMIN on wg, NET_BIND_SERVICE on caddy, root on those two, the tun device and the shared event log"
  else
    bad "$PRIV_NS has grown a privilege beyond the documented exception"
  fi

  pub="$($KUBECTL -n "$PRIV_NS" get svc -o json 2>/dev/null | python3 -c "
import json,sys
d=json.load(sys.stdin)
print(' '.join(s['metadata']['name']+':'+s['spec']['type'] for s in d['items'] if s['spec']['type'] in ('LoadBalancer','NodePort')))")"
  [ "$pub" = "genaryx-tunnel:NodePort" ] \
    && ok "the only published Service is the tunnel itself, which answers nothing without a valid key" \
    || bad "unexpected published Services in $PRIV_NS: ${pub:-none}"
fi

head_ "6. nothing in this namespace is published"
published="$(kc get svc -o json | python3 -c "
import json,sys
d=json.load(sys.stdin)
out=[s['metadata']['name']+':'+s['spec']['type'] for s in d['items'] if s['spec']['type'] in ('LoadBalancer','NodePort')]
print(' '.join(out))
")"
[ -z "$published" ] && ok "every Service is ClusterIP (the operator reaches the console over their own tunnel)" \
  || note "published Services: $published (deliberate only if you meant to open a public entry point)"

head_ "7. secrets are not readable from a copy of etcd"
# The check that catches the most damaging default: with no encryption
# provider, every Secret sits in etcd as plaintext, so an etcd snapshot, a disk
# image or a backup IS the credential set.
canary="sec-canary-$$"
kc create secret generic "$canary" --from-literal=probe=CANARY-VALUE-CHECK >/dev/null 2>&1
sleep 2

# Reading etcd needs to happen ON a server. Prefer this host when the script is
# already running on one (the common case for k3s, where kubectl lives there),
# and fall back to ssh. An unreachable etcd is reported as UNVERIFIED, never as
# a pass and never as a failure: "I could not look" and "I looked and it was
# plaintext" are different findings, and conflating them is how a suite starts
# lying in whichever direction its author feared least.
ETCD_CERTS=/var/lib/rancher/k3s/server/tls/etcd
etcd_grep() {  # key pattern -> prints match count, or nothing if it could not look
  local key="$1" pat="$2"
  # The count is taken only when etcdctl printed the key itself (the control): a failed
  # etcdctl prints nothing, and a grep of nothing is a 0 that would read as "not plaintext".
  local cmd="D=$ETCD_CERTS; out=\$(ETCDCTL_API=3 etcdctl --cacert=\$D/server-ca.crt --cert=\$D/client.crt --key=\$D/client.key --endpoints=https://127.0.0.1:2379 get '$key' 2>/dev/null); case \"\$out\" in *'$key'*) printf '%s\\n' \"\$out\" | grep -ac '$pat' ;; esac"
  if [ -d "$ETCD_CERTS" ] && command -v etcdctl >/dev/null 2>&1; then
    bash -c "$cmd" 2>/dev/null
  elif [ -n "$NODES" ]; then
    node_probe "${NODES%%,*}" "$cmd"
  fi
}
raw="$(etcd_grep "/registry/secrets/$NS/$canary" CANARY-VALUE-CHECK)"

# etcdctl is not on the node in any of the three cloud images this repo has
# run on, so the branch above answered "could not look" on every live cluster
# from 2026-07-25 to 2026-07-26 inclusive: four fresh clusters, four notes, no
# answer. A check that cannot run is a check that is not there.
#
# So when etcdctl is missing, ask the datastore directly. k3s keeps its embedded
# etcd under /var/lib/rancher/k3s/server/db, and a value that is encrypted at
# rest simply is not in those bytes. Two things make this evidence rather than a
# guess: `sync` first, so the write is on disk and not only in memory, and a
# CONTROL grep for the secret's NAME, which must be found. If the name is not
# there either, the search reached nothing and a clean result proves nothing.
if [ -z "$raw" ]; then
  db=/var/lib/rancher/k3s/server/db
  probe() {  # runs locally on a server, or over ssh to the first node
    if [ -d "$db" ]; then bash -c "$1" 2>/dev/null
    elif [ -n "$NODES" ]; then node_probe "${NODES%%,*}" "$1"
    fi
  }
  hits="$(probe "sync; sleep 1; grep -rc CANARY-VALUE-CHECK $db 2>/dev/null | awk -F: '{s+=\$2} END{print s+0}'")"
  ctrl="$(probe "grep -rc $canary $db 2>/dev/null | awk -F: '{s+=\$2} END{print s+0}'")"
  if [ -n "$hits" ] && [ "${ctrl:-0}" -gt 0 ] 2>/dev/null; then
    raw="$hits"
    [ "$raw" = 0 ] && note "read the datastore on disk directly (no etcdctl on this node); control: the Secret's NAME appears $ctrl times, its VALUE none"
  fi
fi

case "$raw" in
  0) ok "a freshly written Secret is NOT plaintext in etcd (an encryption provider is active)" ;;
  "") note "could not read etcd or the datastore on disk: encryption at rest UNVERIFIED" ;;
  *) bad "the Secret is plaintext in etcd, so an etcd snapshot IS the credential set: install the servers with --secrets-encryption (GOTCHAS 18)" ;;
esac
kc delete secret "$canary" --wait=false >/dev/null 2>&1

head_ "8. no credential is hiding in a ConfigMap"
# The rule between these markers is what scripts/configmap-scan-skips-vault-handles.sh runs on its own
# fixtures (invariant 103); this script travels to a node alone, so the rule stays inline.
# A `{{secret:<name>}}` vault handle is a reference the broker resolves, not a credential, and the drills
# carry one on purpose (`typryx/key: "{{secret:typryx_key}}"`). Each handle is cut out of a value before the
# rule reads it: a value that is exactly a handle matches nothing, and a real key in the same value, in the
# same ConfigMap or glued to a handle is still reported. A value with REPLACE_ME is a placeholder.
# configmap-scan: begin
leak="$(kc get cm -o json | python3 -c '
import json,sys,re
d=json.load(sys.stdin)
pat=re.compile(r"(?i)(password|secret|token|bearer|api[_-]?key)\s*[:=]\s*\S{8,}")
handle=re.compile(r"\{\{secret:[A-Za-z0-9_.-]+\}\}")
hits=[]
for cm in d["items"]:
    for k,v in (cm.get("data") or {}).items():
        if isinstance(v,str) and pat.search(handle.sub("",v)) and "REPLACE_ME" not in v:
            hits.append(cm["metadata"]["name"]+"/"+k)
print(" ".join(hits))
')"
# configmap-scan: end
[ -z "$leak" ] && ok "no ConfigMap key looks like a credential" || bad "possible credential in a ConfigMap: $leak"

head_ "9. the hosts themselves"
# Local first, ssh second, and silence about what could not be checked. The
# same reasoning as the etcd probe above.
host_check() {  # label, the probe's answer
  local label="$1" out="$2"
  case "$out" in
    *"passwordauthentication no"*)  ok "$label: sshd refuses passwords" ;;
    *"passwordauthentication yes"*) bad "$label: sshd accepts passwords (PasswordAuthentication no)" ;;
    *) note "$label: could not read sshd config" ;;
  esac
  case "$out" in
    *"etcd_public=0"*) ok "$label: etcd is not listening on a public address" ;;
    *"etcd_public="*)  bad "$label: etcd is listening on a public address" ;;
  esac
}
SSHD_PROBE='sshd -T 2>/dev/null | grep -E "^(permitrootlogin|passwordauthentication)" | tr "\n" " "; echo -n "etcd_public="; ss -ltn 2>/dev/null | grep ":2379" | grep -vcE "127\.0\.0\.1|10\.|\[::1\]" '
if command -v sshd >/dev/null 2>&1; then
  host_check "$(hostname) (local)" "$(bash -c "$SSHD_PROBE" 2>/dev/null)"
fi
if [ -n "$NODES" ]; then
  IFS=',' read -r -a NODE_LIST <<< "$NODES"
  for n in "${NODE_LIST[@]}"; do
    host_check "$n" "$(node_probe "$n" "$SSHD_PROBE")"
  done
fi

head_ "10. a forged pod label buys nothing without a credential"
# GOTCHAS 20, kept as a standing check because it is the attack that worked.
# NetworkPolicy authorises by the label `plane: console`, which a pod assigns to
# ITSELF, so a label is reachability and never identity. What must stop an
# attacker is the bearer; this asserts that it does.
kc delete pod sec-forged --ignore-not-found >/dev/null 2>&1
cat <<'FORGEDYAML' | kc apply -f - >/dev/null 2>&1
apiVersion: v1
kind: Pod
metadata: { name: sec-forged, labels: { plane: console } }
spec:
  restartPolicy: Never
  securityContext: { runAsNonRoot: true, runAsUser: 10001, runAsGroup: 10001, seccompProfile: { type: RuntimeDefault } }
  containers:
    - name: forged
      image: ghcr.io/taipanbox/genaryx:v0.4.0@sha256:6643881a7304dcb1b8085a8e88698c6ebde17c7e2d459fa828444686b9c7ce23
      imagePullPolicy: IfNotPresent
      command: ["sleep", "300"]
      securityContext:
        allowPrivilegeEscalation: false
        capabilities: { drop: ["ALL"] }
FORGEDYAML
if kc wait --for=condition=Ready pod/sec-forged --timeout=90s >/dev/null 2>&1; then
  forged_file="$(mktemp "${TMPDIR:-/tmp}/sec-probe.XXXXXX")"
  cat > "${forged_file}" <<'FORGEDPROBE'
import os, socket, urllib.request, urllib.error
s = socket.socket(); s.settimeout(5)
try:
    s.connect(("wardryx", 8090)); print("reach=yes")
except Exception:
    print("reach=no")
print("inherited_credential=" + ("yes" if (os.environ.get("WARDRYX_ADMIN_KEY") or os.environ.get("TOKENFUSE_CLOUD_ADMIN_KEY")) else "no"))
# gw_runs / gw_keys, GOTCHAS 97: the gateway's own admin routes, PR #62. Each is
# tried twice, with the devkey bearer (the GOTCHAS 20 credential) and with no
# Authorization header at all, because a route gated on "any bearer present"
# would pass the devkey case and still be open to a caller sending none.
# POST /v1/runs/{id}/kill is deliberately not probed here: this suite runs
# against a live cluster and a kill is a state change, unlike these reads.
for label, url, method, with_auth in [
        ("read_policies","http://wardryx:8090/v1/policies","GET",True),
        ("delete_freeze","http://wardryx:8090/v1/policies/console-block-probe","DELETE",True),
        ("read_fleet","http://tokenfuse-cloud:8080/v1/runs","GET",True),
        ("gw_runs","http://tokenfuse-gateway:4100/v1/runs","GET",True),
        ("gw_runs_noauth","http://tokenfuse-gateway:4100/v1/runs","GET",False),
        ("gw_keys","http://tokenfuse-gateway:4100/v1/keys","GET",True),
        ("gw_keys_noauth","http://tokenfuse-gateway:4100/v1/keys","GET",False)]:
    try:
        headers = {"Authorization":"Bearer devkey"} if with_auth else {}
        req = urllib.request.Request(url, method=method, headers=headers)
        r = urllib.request.urlopen(req, timeout=10); print(f"{label}={r.status}")
    except urllib.error.HTTPError as e:
        print(f"{label}={e.code}")
    except Exception:
        print(f"{label}=error")
FORGEDPROBE
  forged="$(kc exec -i sec-forged -- python3 - < "${forged_file}" 2>/dev/null)"
  rm -f "${forged_file}"
  echo "$forged" | sed 's/^/    /'
  grep -q "inherited_credential=no" <<<"$forged" \
    && ok "the forged pod inherits no credential from the cluster" \
    || bad "the forged pod inherited an admin credential from its environment"
  if grep -qE "read_policies=(200|201)|delete_freeze=(200|204)|read_fleet=200" <<<"$forged"; then
    bad "a self-labelled pod reached an admin API: a plane is accepting an unauthenticated or devkey bearer (GOTCHAS 20)"
  elif grep -qE "gw_runs(_noauth)?=200|gw_keys(_noauth)?=200" <<<"$forged"; then
    bad "a self-labelled pod reached the gateway's own admin routes: TOKENFUSE_ADMIN_KEYS is not enforcing on /v1/runs or /v1/keys (GOTCHAS 97)"
  else
    ok "every admin verb from the forged pod was refused, wardryx, tokenfuse-cloud and the gateway alike"
  fi
  kc delete pod sec-forged --wait=false >/dev/null 2>&1
else
  note "could not start the forged-label pod; that attack path is unverified here"
fi

head_ "11. the policy plane is on the data path, not only on the console"
# GOTCHAS 21: the enforcement hook is off by default and reads its OWN env var,
# so a cluster can look governed while its traffic is not.
gw_env="$(kc get deploy tokenfuse-gateway -o json | python3 -c "
import json,sys
c=json.load(sys.stdin)['spec']['template']['spec']['containers'][0]
env={e['name']: e.get('value','<ref>') for e in c.get('env',[])}
print(env.get('TOKENFUSE_WARDRYX_MODE','unset'), env.get('TOKENFUSE_WARDRYX_URL','unset'), env.get('TOKENFUSE_WARDRYX_FAILMODE','open'), env.get('TOKENFUSE_UPSTREAM','unset'))
")"
set -- $gw_env
[ "${1:-unset}" = "enforce" ] && ok "the gateway asks the PDP on every call (mode=$1)" \
  || bad "TOKENFUSE_WARDRYX_MODE=${1:-unset}: a frozen agent's live traffic is NOT checked (GOTCHAS 21)"
[ "${2:-unset}" != "unset" ] && ok "the gateway knows where the PDP is ($2)" \
  || bad "TOKENFUSE_WARDRYX_URL is unset: the hook stays off whatever the mode says"
[ "${3:-open}" = "closed" ] && ok "an unreachable PDP denies (failmode=closed)" \
  || note "failmode=${3:-open}: an unreachable PDP will PERMIT calls"
[ "${4:-unset}" != "unset" ] && ok "the gateway has a real upstream ($4)" \
  || bad "TOKENFUSE_UPSTREAM is unset: the gateway answers from a stub and meters invented tokens (GOTCHAS 22)"

head_ "11a. a file no scanner reads is not let through without a word"
# An operator may choose it (CLAUDE.md invariant 118), so it is a note and names the door.
if . "$(dirname "${BASH_SOURCE[0]:-$0}")/lib/dlp-unread.sh" 2>/dev/null; then dlp_unread_told
else bad "what the gateways do with files no scanner reads is measured NOTHING: lib/dlp-unread.sh is not beside security-tests.sh"; fi

head_ "11b. the policy plane has actually decided something"
# 11 reads four environment variables and passes when they are set correctly.
# That is worth checking and it is not the same question as whether a verdict
# was ever obtained. Measured on 2026-08-04: a deployment with all four
# variables right answered every managed call with 403 because the decision
# request was malformed, and 11 stayed green throughout. `failmode=closed`
# turns that into total denial; `failmode=open` would turn the identical fault
# into total bypass. Both look like "policy is working" from outside.
#
# So ask the gateway for one real ALLOW and one real DENY, with the drills' own key: the gateway answers an
# unnamed caller 401 before it asks any policy (CLAUDE.md invariants 50 and 112). Both probes declare a budget
# of one micro-dollar, less than any call costs, so whatever the policy says neither reaches the provider.
# That holds while the gateway enforces budgets, so the probe reads TOKENFUSE_MODE in the gateway's own pod
# first, and asks nothing in any other mode or in none.
#
#   ALLOW: the PDP has to say allow before the ledger gets to say 402, so a 402 IS a positive verdict.
#   DENY:  a tool the shipped policy forbids for agent://mockryx.local/*. A 402 here means it was allowed.
#
# Run from inside the gateway pod against its own port, because this is a
# question about the gateway's decision path and not about who may reach it.
# No curl in that image, so the request is spoken over bash's /dev/tcp.
# The probe goes through a file: a heredoc inside $( ) does not parse under bash 3.2,
# which is /bin/bash on macOS, and it stopped this whole script at this block (GOTCHAS 131).
# The key goes ahead of it on the same stdin: never into the file, never on a command line.
pdp_key="$(kc get secret drills-client-key -o go-template='{{index .data "client_key" | base64decode}}' 2>/dev/null)"
case "$pdp_key" in *[!A-Za-z0-9_.-]*) pdp_key="" ;; esac
pdp_file="$(mktemp "${TMPDIR:-/tmp}/sec-pdp.XXXXXX")"
cat > "$pdp_file" <<'PDPPROBE'
[ "${TOKENFUSE_MODE:-}" = enforce ] || { echo "ALLOWPROBE notasked ${TOKENFUSE_MODE:-not set}"; exit 0; }
ask() {
  run="$1"; body="$2"; rid="$RANDOM$RANDOM"   # an agent of its own: one that is only refused spends its error budget
  exec 3<>/dev/tcp/127.0.0.1/4100 || { echo "unreachable"; return; }
  printf 'POST /v1/messages HTTP/1.1\r\nHost: localhost\r\nx-api-key: probe\r\nanthropic-version: 2023-06-01\r\ncontent-type: application/json\r\nx-fuse-key: %s\r\nx-fuse-run-id: sec-probe-%s-%s\r\nx-fuse-agent-id: agent://mockryx.local/sec-probe-%s\r\nx-fuse-budget-usd: 0.000001\r\nContent-Length: %d\r\nConnection: close\r\n\r\n%s' \
    "$probe_key" "$run" "$rid" "$rid" "${#body}" "$body" >&3
  timeout 8 cat <&3 2>/dev/null | tr -d '\r' | grep -iE '^HTTP/|^x-fuse-wardryx' | tr '\n' ' '
  exec 3<&- 3>&-
}
tiny='{"model":"claude-haiku-4-5-20251001","max_tokens":8,"messages":[{"role":"user","content":"probe"}]}'
tooled='{"model":"claude-haiku-4-5-20251001","max_tokens":8,"tools":[{"name":"shell_exec","description":"p","input_schema":{"type":"object"}}],"messages":[{"role":"user","content":"probe"}]}'
echo "ALLOWPROBE $(ask allow "$tiny")"
echo "DENYPROBE $(ask deny "$tooled")"
PDPPROBE
pdp_out=""
[ -z "$pdp_key" ] || pdp_out="$({ printf "probe_key='%s'\n" "$pdp_key"; cat "$pdp_file"; } | kc exec -i deploy/tokenfuse-gateway -- bash -s 2>/dev/null)"
rm -f "$pdp_file"
pdp_allow="$(sed -n 's/^ALLOWPROBE //p' <<<"$pdp_out")"
pdp_deny="$(sed -n 's/^DENYPROBE //p' <<<"$pdp_out")"

if [ -z "$pdp_key" ]; then
  note "no drills' key in Secret drills-client-key (your own client keys, identity/up.sh, or none yet), so the policy plane was not asked for a verdict"
else
  case "$pdp_allow" in
    notasked*)
      note "the gateway is not known to enforce budgets (TOKENFUSE_MODE: ${pdp_allow#notasked }), so a probe could go on to the provider: the policy plane was not asked" ;;
    *" 402"*)
      ok "the PDP returned a real ALLOW (a 402 means policy passed and the ledger stopped it)" ;;
    *" 401"*)
      bad "the gateway refuses the drills' key (Secret drills-client-key), so every drill is refused too" ;;
    *" 403"*[Hh]old*)
      note "the PDP holds the probe's agent for a person (its error budget may be spent): a real verdict, and not an ALLOW" ;;
    *" 403"*)
      bad "every managed call is DENIED: the gateway is not getting verdicts, only failmode (check 11 cannot see this)" ;;
    *unreachable*|"")
      note "could not reach the gateway from its own pod: this check proved nothing" ;;
    *)
      note "unexpected allow-probe result, read it by hand: $pdp_allow" ;;
  esac

  case "$pdp_allow|$pdp_deny" in
    notasked*) ;;
    *" 402"*"|"*" 403"*deny*)
      ok "the PDP returned a real DENY (forbidden tool refused with x-fuse-wardryx: deny)" ;;
    *"|"*" 402"*|*"|"*" 200"*)
      bad "a tool the policy forbids was ALLOWED: the PDP is answering but not enforcing" ;;
    *)
      note "deny-probe says nothing on its own, read it by hand: ${pdp_deny:-none}" ;;
  esac
fi
pdp_key=""

head_ "11d. a key speaks for its own agent, and is held to its rate"
# CLAUDE.md invariant 102. The console holds one client key, Felyx's, bound to exactly
# agent://<td>/genaryx/felyx. a key speaking as another agent is refused 403
# identity_mismatch; a burst over the per-key rate is refused 429 rate_limited. The gateway
# answers both before any upstream (its per-key limiter runs before identity, identity before
# the provider), so nothing here spends. The burst holds Felyx's key back for a few seconds.
gw_host=tokenfuse-gateway
[ "$CONSOLE_NS" = "$NS" ] || gw_host="tokenfuse-gateway.$NS"
sec_td="$(kc get configmap stack-wiring -o jsonpath='{.data.TRAILRYX_TRUST_DOMAIN}' 2>/dev/null)"
sec_burst="$(kc get configmap gateway-identity-settings -o jsonpath='{.data.key_burst}' 2>/dev/null)"
case "$sec_burst" in ""|*[!0-9.]*) sec_burst=10 ;; esac
sec_rps="$(kc get configmap gateway-identity-settings -o jsonpath='{.data.key_rps}' 2>/dev/null)"
case "$sec_rps" in ""|*[!0-9.]*) sec_rps=2 ;; esac
# The bucket can be emptied by a burst of at most 200 calls when it holds at most 192 and refills slowly;
# with more than that, or a rate over 50 a second, the rate probe is not run and the answer is a note.
sec_rate_probe="$(awk -v b="$sec_burst" -v r="$sec_rps" 'BEGIN { print (b + 8 <= 200 && r <= 50) ? 1 : 0 }')"
sec_n="$(awk -v b="$sec_burst" -v p="$sec_rate_probe" 'BEGIN { print (p == 1) ? int(b) + 8 : 1 }')"
# Without an identity map nothing binds the key to an agent: the first call would not be refused by the
# gateway and would go on to the provider, which spends. The probe is not sent.
sec_map="$(kc get configmap gateway-identity-map -o name 2>/dev/null)"
sec_out="$(cat <<PY | inpod
import json, os, urllib.request, urllib.error
key = os.environ.get('GENARYX_COPILOT_FUSE_KEY', '')
def ask(i):
    h = {'content-type': 'application/json', 'x-fuse-key': key, 'x-fuse-run-id': 'security-tests-11d-%d' % i,
         'x-fuse-agent-id': 'agent://$sec_td/agents/security-probe'}
    body = b'{"model":"probe","max_tokens":1,"messages":[{"role":"user","content":"probe"}]}'
    try:
        r = urllib.request.urlopen(urllib.request.Request('http://$gw_host:4100/v1/messages', data=body, headers=h), timeout=10)
        return r.status, ''
    except urllib.error.HTTPError as e:
        try:
            return e.code, json.loads(e.read() or b'{}').get('error', {}).get('type', '')
        except Exception:
            return e.code, ''
    except Exception:
        return 0, ''
if not key:
    print('nokey')
else:
    for i in range($sec_n):
        print('%d %s' % ask(i))
PY
)"
if [ -z "$sec_map" ]; then
  note "no identity map (gateway-identity-map): the keys are not bound to agents here, so the key and rate probes are not sent (they would reach the provider)"
  sec_out=""
elif [ -z "$sec_td" ] || [ -z "$sec_out" ]; then
  note "could not ask the gateway from the console (no trust domain or no answer); skipping the key and rate probes"
elif [ "$sec_out" = nokey ]; then
  note "the console holds no client key (felyx-client-key), so the key and rate probes have nothing to send"
else
  first="$(head -n 1 <<<"$sec_out")"
  if [ "$first" = "403 identity_mismatch" ]; then
    ok "a key speaking as another agent is refused (403 identity_mismatch), before any upstream"
  elif [ "$first" = "429 rate_limited" ]; then
    note "the console's key bucket was already empty (429 rate_limited), so the identity probe was not answered; run this again in a few seconds"
  else
    bad "a key speaking as another agent was not refused 403 identity_mismatch: got '$first' (CLAUDE.md invariant 102)"
  fi
  n429="$(grep -c '^429 rate_limited$' <<<"$sec_out")"
  nother="$(grep -vc '^403 identity_mismatch$\|^429 rate_limited$' <<<"$sec_out")"
  if [ "$sec_rate_probe" != 1 ]; then
    note "per-key rate $sec_rps a second with a burst of $sec_burst is more than a burst of 200 calls can empty: the rate probe was not run"
  elif [ "$n429" -gt 0 ] && [ "$nother" = 0 ]; then
    ok "a burst of $sec_n calls over the per-key rate: $n429 refused 429 rate_limited, the rest 403, none reached a provider"
  else
    bad "a burst of $sec_n calls with one key was not held to the per-key rate: $n429 answered 429 rate_limited, $nother neither 429 nor 403 (CLAUDE.md invariant 102)"
  fi
fi

head_ "11c. a plane writes only its own stream, and only the bus owner changes a name on the bus"
# CLAUDE.md invariant 89, GAPS G3.16, GOTCHAS 164. The probe takes costcrew's identity (uid and group
# 10003, the bus group 10001) and mounts the bus as every plane does, subPath streams, READ-WRITE: the
# question is what the modes refuse, not what a read-only mount refuses. It reads wardryx.ndjson first,
# so a refusal below cannot be a mount that failed. Nothing it tries should succeed; a rename that does
# is put back at once and reported.
kc delete pod sec-bus --ignore-not-found >/dev/null 2>&1
cat <<'YAML' | kc apply -f - >/dev/null 2>&1
apiVersion: v1
kind: Pod
metadata: { name: sec-bus, labels: { role: security-probe } }
spec:
  restartPolicy: Never
  automountServiceAccountToken: false
  securityContext: { runAsNonRoot: true, runAsUser: 10003, runAsGroup: 10003, supplementalGroups: [10001], seccompProfile: { type: RuntimeDefault } }
  containers:
    - name: probe
      image: ghcr.io/taipanbox/genaryx:v0.4.0@sha256:6643881a7304dcb1b8085a8e88698c6ebde17c7e2d459fa828444686b9c7ce23
      imagePullPolicy: IfNotPresent
      command: ["sleep", "600"]
      securityContext:
        allowPrivilegeEscalation: false
        readOnlyRootFilesystem: true
        capabilities: { drop: ["ALL"] }
      volumeMounts: [{ name: events, mountPath: /bus, subPath: streams }]
  volumes:
    - name: events
      persistentVolumeClaim: { claimName: stack-events }
YAML
if kc wait --for=condition=Ready pod/sec-bus --timeout=90s >/dev/null 2>&1; then
  bus_file="$(mktemp "${TMPDIR:-/tmp}/sec-bus.XXXXXX")"
  cat > "${bus_file}" <<'SH'
cd /bus || { echo "BUSPROBE nomount"; exit 0; }
if head -c 0 wardryx.ndjson 2>/dev/null; then echo "BUSPROBE read ok"; else echo "BUSPROBE read refused"; fi
echo "BUSPROBE dir $(stat -c '%u:%g %a' .)"
if (echo '{"forged":true}' >> wardryx.ndjson) 2>/dev/null; then echo "BUSPROBE append WROTE"; else echo "BUSPROBE append refused"; fi
if (: > sec-bus-probe.ndjson) 2>/dev/null; then echo "BUSPROBE create WROTE"; rm -f sec-bus-probe.ndjson; else echo "BUSPROBE create refused"; fi
if mv wardryx.ndjson .sec-bus-moved 2>/dev/null; then mv .sec-bus-moved wardryx.ndjson; echo "BUSPROBE rename WROTE"; else echo "BUSPROBE rename refused"; fi
SH
  bus_out="$(kc exec -i sec-bus -- sh < "${bus_file}" 2>/dev/null | grep '^BUSPROBE ')"
  rm -f "${bus_file}"
  echo "$bus_out" | sed 's/^/    /'
  if ! grep -q 'BUSPROBE read ok' <<<"$bus_out"; then
    note "the probe could not read the bus, so what it was refused says nothing: $(printf '%s' "$bus_out" | tr '\n' ' ')"
  else
    grep -q 'BUSPROBE dir 20000:10001 2750' <<<"$bus_out" \
      && ok "streams/ is the bus owner's, 20000:10001 2750" \
      || bad "streams/ is $(sed -n 's/^BUSPROBE dir //p' <<<"$bus_out"), not 20000:10001 2750: a plane may change a name on the bus"
    grep -q 'BUSPROBE append refused' <<<"$bus_out" \
      && ok "a plane cannot write another plane's stream (costcrew's identity refused on wardryx.ndjson)" \
      || bad "costcrew's identity appended to wardryx.ndjson: a plane can write another plane's stream"
    if grep -q 'BUSPROBE create refused' <<<"$bus_out" && grep -q 'BUSPROBE rename refused' <<<"$bus_out"; then
      ok "a plane cannot rename a name in the bus, nor add one"
    else
      bad "a plane can add or rename a name in the bus: $(grep -E 'create|rename' <<<"$bus_out" | tr '\n' ' ')"
    fi
  fi
  kc delete pod sec-bus --wait=false >/dev/null 2>&1
else
  note "could not start the bus probe pod; skipping the bus check"
fi

head_ "12. the neighbouring namespaces"
# GOTCHAS 23: this namespace is hardened; a neighbour is the platform's job.
# Reported, not asserted: the suite cannot fix another namespace and must not
# imply the gap is closed.
for ns in $($KUBECTL get ns -o jsonpath='{.items[*].metadata.name}'); do
  case "$ns" in kube-*|calico-*|tigera-*|longhorn-system|"$NS") continue ;; esac
  pss="$($KUBECTL get ns "$ns" -o jsonpath='{.metadata.labels.pod-security\.kubernetes\.io/enforce}' 2>/dev/null)"
  nps="$($KUBECTL -n "$ns" get networkpolicy --no-headers 2>/dev/null | wc -l | tr -d ' ')"
  if [ "$pss" = "restricted" ] && [ "${nps:-0}" -gt 0 ]; then
    ok "namespace $ns: restricted Pod Security and $nps NetworkPolicies"
  else
    note "namespace $ns: Pod Security '${pss:-none}', $nps NetworkPolicies - a privileged pod can run there (fix: kubectl apply -f manifests/60-harden-neighbours.yaml, read its header first)"
  fi
done

# GOTCHAS 112: every probe pod above is deleted with --wait=false, so a
# verify.sh started the moment this script returns found one still
# Terminating and failed its "every pod Running or Completed" check on a
# healthy stack. Wait for them to be gone before reporting, bounded.
for p in sec-probe-notify sec-probe sec-privileged sec-forged sec-bus; do
  kc wait --for=delete "pod/$p" --timeout=60s >/dev/null 2>&1 || true
done

head_ "result"
printf '  %d passed, %d failed, %d noted\n\n' "$pass" "$fail" "$warn"
exit "$fail"
