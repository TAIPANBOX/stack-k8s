#!/usr/bin/env bash
# One command, bare servers to a governed agent stack.
#
#   curl -fsSL https://github.com/TAIPANBOX/stack-k8s/releases/latest/download/deploy.sh | bash -s -- \
#     --servers 1.2.3.4,1.2.3.5,1.2.3.6 --agents 1.2.3.7,1.2.3.8 --hcloud-token <token>
#
# Piped, this file is only a bootstrap (CLAUDE.md invariant 94): it fetches the latest release's
# tree (or STACK_TAG=vX.Y.Z), runs nothing from it until cosign has verified its signed bundle for
# this repository's release workflow at exactly that tag, then runs the verified tree's deploy.sh.
# INSTALL_FROM_MAIN=1 takes main instead, unsigned and said so; there is no fallback between them.
#
# or, from a clone:
#
#   ./deploy.sh --servers 1.2.3.4,1.2.3.5,1.2.3.6 --agents 1.2.3.7,1.2.3.8 --hcloud-token <token>
#
# What it does, in order, each step already documented in its own file:
#
#   1. install.sh        the cluster: a cloud firewall first, sshd keys-only,
#                        k3s with secrets encrypted at rest, Calico so
#                        NetworkPolicy is real, Longhorn with an RWX class, the
#                        cloud controller narrowed to load balancers
#   2. sources + images  clones the stack's repos onto ONE node and builds the
#                        images there, then imports them into every node's
#                        containerd. No registry, no pull secrets, no second
#                        bill
#   3. manifests         kubectl apply -k, then policy/up.sh --enforce (admission on
#                        for agent-stack, invariant 58), then waits for every rollout
#   4. verify.sh         proves the stack is running: ten checks
#   5. security-tests.sh proves it is contained: seventeen checks
#
# Nothing here needs a credential. Every repository this pulls is public and
# Apache-2.0, the Genaryx console included since 2026-07-27.
# The console is not built here: it is pulled, `ghcr.io/taipanbox/genaryx`, pinned by tag
# and digest like every other plane (stack-k8s 1.19.0). `--console-token` survives only as
# the bearer for a private fork's tree when INSTALL_FROM_MAIN=1 fetches main.
#
# `--with-bedrock` with `--bedrock-key-file <path>` runs the Bedrock door, off by default: a second tokenfuse
# gateway on the OpenAI wire in front of Amazon Bedrock (eu-central-1), every hardened setting of the first,
# client keys and a FOCUS folder of its own. The key file becomes the Secret gateway-bedrock-upstream-key once,
# on stdin; a re-run keeps it. A run without the flag removes a door an earlier run left. lib/bedrock-door.sh,
# CLAUDE.md invariant 100.
# `--anthropic-key-file <path>` gives the gateway its provider key: the one file the gateway
# reads, made into the Secret gateway-upstream-key on the cluster, on stdin, once. A re-run
# keeps it (CLAUDE.md invariant 53, lib/upstream-key.sh). Without it and without the Secret,
# the deploy stops before the rollouts.
# `--tool-hold <0|1>`, or TOOL_HOLD in the environment: an agent's tool call that nothing grants
# waits for a person, on unless you say 0, and a cluster that said 0 keeps it. A cluster with a
# history is asked first, and a call the hold would stop ends the run before anything is applied;
# 1 turns it on over that. lib/tool-hold.sh, CLAUDE.md invariant 83.
# `--firewall <enforce|shadow|off>` sets the agent firewall's mode on the gateway (TokenFuse
# invariants 25 to 27 and 93). Without it the manifest's enforce stands. Checked by
# firewall/mode.sh before anything is installed, applied after the kustomization, and the
# gateway rolls to it by itself. Give it on every run: a re-run without it returns the gateway
# to enforce.
# `--pii-mode <off|shadow|mask|block>` sets the personal-data scanners' mode on the gateway and
# on the MCP broker (TokenFuse's PII extension, CLAUDE.md invariant 38). Without it the manifests'
# shadow stands. Checked by pii/mode.sh before anything is installed, applied after the
# kustomization and after the typed render, and the gateway rolls to it by itself.
# `--pii-config <file|off>` names a JSON file of the countries whose personal numbers the gateway, the Bedrock
# door and the MCP broker look for (tokenfuse v1.42.0). A re-run keeps it, `off` ends it. lib/pii-config.sh.
# `--dlp-unread <pictures|refuse|note>` says what happens to a file no scanner reads (a PDF, an office document, an archive,
# a sound, a film). tokenfuse refuses it with 403 dlp_blocked and lets pictures go on; `note` lets all of it go on and says
# so in the answer, `refuse` stops pictures too. A re-run keeps it. lib/dlp-unread.sh, CLAUDE.md invariant 118.
# `--run-budget-ceiling <usd>` sets the most one run may be allowed to carry, as
# TOKENFUSE_MAX_RUN_BUDGET_USD on the gateway (tokenfuse v1.5.0). Without it the manifest's
# 5.00 stands, which is the gateway's own built-in run budget, so an ordinary run is
# unchanged and only a budget a CALLER declares above it is lowered. It does not lower a
# budget the Cloud sets. Checked before anything is installed, applied after the
# kustomization (the only place it survives), and the gateway rolls to it by itself.
# `--trust-domain <domain>` sets the record plane's trust domain after the
# kustomization, which is the only place it sticks. Without it the manifest's
# `set-me.invalid` stands and the record plane refuses every event the cluster
# produces, silently. The two cloud deploys have taken this flag since
# 2026-09-01; this one did not until now.
#
# `--with-typed` additionally applies typryx, the typed-answer plane: it answers a
# typed question (a choice, a score, a yes or no) with a probability, and
# scores those probabilities against truths recorded later. Off by
# default because it is a whole plane somebody may simply not want, the same
# reason `--with-finops` (the two cloud deploys) is off by default for
# costcrew. Its backend is `stub`, free and making no outbound call, unless
# `--typed-mode` (below) chooses another; see manifests/51-typryx.yaml. The
# same flag also applies tokenfuse's MCP broker in front of it
# (manifests/52-tokenfuse-mcp-broker.yaml), free and outbound to nothing but
# typryx itself. The two Secrets their doors read are minted when absent and
# kept when present (typed/mode.sh door-secrets); how to read them is printed,
# never the values.
#
# `--typed-mode jev|own-model|off` chooses where the data of a typed answer goes
# (`@decided 2026-09-30`), default off. `--with-typed` alone keeps the stub
# backend exactly as before.
#   jev        the named fields leave the cluster for TypeSafe's hosted API, a
#              paid service. `--typed-jev-key-file PATH` (required) becomes a
#              Secret mounted as a file; the key is never a value, a ConfigMap
#              or an argument. Missing or empty, this refuses before installing.
#   own-model  your own OpenAI-compatible model on your own hardware.
#              `--typed-model-url URL` (ends in /v1) and `--typed-model-name
#              NAME` are required; `--typed-model-key-file PATH` and
#              `--typed-model-cidr CIDR` (the network the egress rule admits, for
#              a model named by a host name on your LAN) are optional.
#   off        nothing is deployed for typryx.
# `--typed-training` (off by default; any mode but off) opts in to typryx's local
# training log, TYPRYX_TRAINING_DIR (`@decided 2026-09-30`): the egressed state
# of each answered question, for fine-tuning a model of your own on your own
# data. It adds one environment variable and NO disk: the log is a directory on
# the typryx-state claim typryx already has, and lives as long as that claim. A
# claim of its own would be a billed disk, which is your decision, not a flag's.
# `--typed-risk-signal` (on by default under --typed-mode jev, off otherwise; `--no-typed-risk-signal`
# turns it off; any mode but off, refused otherwise) puts typryx's
# `wardryx-proxy` between tokenfuse's MCP broker and wardryx, so the risk class of a pending
# tool call can reach a wardryx `hold_if_signal` policy (wardryx v1.2.0, typryx v0.4.0). Only
# the broker's wardryx URL moves to the proxy; the LLM gateway keeps asking wardryx directly.
# It seeds one hold rule, `typed-risk-hold` (CLAUDE.md invariant 65): a brokered tool call
# whose risk class is destructive, external_send or financial at 0.8 or more, or that arrives
# with no signal at all (`when_absent: hold`), waits for a person; nothing is denied. Other
# classes or thresholds are your own `hold_if_signal` rule (docs/running.md has an example). Each
# eligible tool call costs one typryx ask, so in the
# jev mode it is a bill, and the broker starts asking wardryx about every tool call.
# typed/mode.sh holds the validation and the rendering, one copy for all three
# launchers; see docs/running.md, "Typed answers: choose where your data goes".
set -euo pipefail

SERVERS=""; AGENTS=""; SSH_KEY="${SSH_KEY:-}"
HCLOUD_TOKEN="${HCLOUD_TOKEN:-}"
CONSOLE_TOKEN="${CONSOLE_TOKEN:-}"
# The operator tunnel, which is how anyone reaches the console afterwards. Empty
# means "ask, if there is a terminal to ask on"; 0 means the operator said no
# and will use `ssh -L` instead, which is a real way to run this.
WANT_TUNNEL="${WANT_TUNNEL:-}"
TUNNEL_DONE=0
CONSOLE_DOMAIN="${CONSOLE_DOMAIN:-}"
ENDPOINT_HOST="${ENDPOINT_HOST:-}"
# The console's own account. There is deliberately no --console-password: a
# password on a command line is visible in `ps` to every user on the machine for
# as long as the deploy runs, and stays in the shell history afterwards. Asked
# on the terminal, or generated.
CONSOLE_USER="${CONSOLE_USER:-ops}"
CONSOLE_PASSWORD=""
CONSOLE_PASSWORD_CHOSEN=0
# Notifications. Empty ALERT_TO means "ask, if there is a terminal to ask on",
# and a blank answer means no notifier is installed at all. There is
# deliberately no --smtp-password, for the same reason there is no
# --console-password: a secret on a command line is in `ps` for every user on
# the machine for as long as this runs, and in the shell history afterwards.
ALERT_TO="${ALERT_TO:-}"
ALERT_ASKED=0
SMTP_HOST="${SMTP_HOST:-}"
SMTP_FROM="${SMTP_FROM:-}"
SMTP_USER="${SMTP_USER:-}"
SMTP_PASS=""
# Mail transport security for the notifier (heraldyx 0.8.0): unset is starttls, the default.
# Set it in your environment to pass it into the heraldyx-mail Secret (below): starttls, implicit
# (port 465) or plain (a loopback relay only). Checked here, before anything is installed.
HERALDYX_SMTP_TLS="${HERALDYX_SMTP_TLS:-}"
case "$HERALDYX_SMTP_TLS" in
  ""|starttls|implicit|plain) ;;
  *) echo "!! HERALDYX_SMTP_TLS must be starttls, implicit or plain, or unset; got '$HERALDYX_SMTP_TLS'. Nothing was applied." >&2; exit 1 ;;
esac
# The record plane's trust domain. Empty leaves 00-base.yaml's `set-me.invalid`
# in place, the right default and, measured 2026-09-13, NOT loud by itself:
# verify.sh is what makes the placeholder red (GOTCHAS 90); see where it is used
# after the kustomization.
TRUST_DOMAIN="${TRUST_DOMAIN:-}"
# The ceiling on the budget one run may carry (tokenfuse v1.5.0, invariant 73; CLAUDE.md
# invariant 28). Empty leaves 10-planes.yaml's 5.00, the gateway's own built-in run budget.
# Set, it is checked by budget/ceiling.sh before anything is installed and applied AFTER
# the kustomization, the only position where it sticks (the same rule as the trust domain).
RUN_BUDGET_CEILING="${RUN_BUDGET_CEILING:-}"
# The CostCrew run ceiling, COSTCREW_CEILING in stack-wiring (CLAUDE.md invariant 66). No default ships:
# empty leaves the key as the operator set it, and the crew refuses to run until it is set.
COSTCREW_CEILING_ARG="${COSTCREW_CEILING_ARG:-}"
# Keyryx is part of every install (CLAUDE.md invariant 69). 0 turns its wiring off: the weaker setting.
KEYRYX_INSTALL="${KEYRYX_INSTALL:-1}"
# The agent firewall's mode on the gateway (TokenFuse invariants 25 to 27 and 93, CLAUDE.md
# invariant 37). Empty leaves 10-planes.yaml's enforce. Set, it is checked by firewall/mode.sh
# before anything is installed and applied AFTER the kustomization, the only position where it
# sticks (the same rule as the run-budget ceiling).
FIREWALL_MODE="${FIREWALL_MODE:-}"
# The tool hold (CLAUDE.md invariant 83). Empty is on, or what this cluster said before.
TOOL_HOLD="${TOOL_HOLD:-}"
# The provider key the gateway holds (CLAUDE.md invariant 53, lib/upstream-key.sh). A file,
# never a value: it becomes the Secret gateway-upstream-key, read by the gateway alone. Made
# once; a re-run keeps the Secret it finds. Empty on a cluster that already has the Secret.
ANTHROPIC_KEY_FILE="${ANTHROPIC_KEY_FILE:-}"
# The Bedrock door (CLAUDE.md invariant 100, lib/bedrock-door.sh), off unless 1. The key is a file, never a value.
WITH_BEDROCK="${WITH_BEDROCK:-}"
BEDROCK_KEY_FILE="${BEDROCK_KEY_FILE:-}"
# The PII scanners' mode on the gateway (TOKENFUSE_DLP_PII) and the MCP broker
# (TOKENFUSE_MCP_DLP_PII), CLAUDE.md invariant 38. Empty leaves each manifest's shadow. Set, it is
# checked by pii/mode.sh before anything is installed and applied AFTER the kustomization and the
# typed render, the only position where it sticks (the same rule as the firewall).
PII_MODE="${PII_MODE:-}"
# The file of countries (CLAUDE.md invariant 38, lib/pii-config.sh). Empty keeps what the cluster has, none until one is given.
PII_CONFIG="${PII_CONFIG:-}"
# Files no scanner reads (CLAUDE.md invariant 118, lib/dlp-unread.sh). Empty keeps what the cluster has.
TOKENFUSE_DLP_UNREAD="${TOKENFUSE_DLP_UNREAD:-}"
# The typed-answer plane, off by default. A whole plane somebody may simply not
# want; nothing it does spends money, so this is a smaller decision than
# --with-finops, but it is still a plane nobody asked for by default.
WITH_TYPED="${WITH_TYPED:-0}"
# Where the typed answers' data goes (typed/mode.sh holds the one copy of the
# validation and the rendering; `@decided 2026-09-30`). Empty means "not chosen":
# with --with-typed alone that is the stub, without it typryx is not deployed.
# A key is a FILE path and never a value on this command line.
TYPED_MODE="${TYPED_MODE:-}"
TYPED_JEV_KEY_FILE="${TYPED_JEV_KEY_FILE:-}"
TYPED_MODEL_URL="${TYPED_MODEL_URL:-}"
TYPED_MODEL_NAME="${TYPED_MODEL_NAME:-}"
TYPED_MODEL_KEY_FILE="${TYPED_MODEL_KEY_FILE:-}"
TYPED_MODEL_CIDR="${TYPED_MODEL_CIDR:-}"
# typryx's opt-in local training log; off unless asked (typed/mode.sh).
TYPED_TRAINING="${TYPED_TRAINING:-0}"
# The typed risk signal: typryx's `wardryx-proxy` between the MCP broker and wardryx, so a
# tool call's risk class can reach a `hold_if_signal` policy (wardryx v1.2.0). Off unless
# asked, and refused when the typed mode is off (typed/mode.sh holds the one copy).
TYPED_RISK_SIGNAL="${TYPED_RISK_SIGNAL:-}"
SKIP_INSTALL=0; SKIP_IMAGES=0
# Every argument as given, for the verified tree's deploy.sh when this copy is only the bootstrap.
STACK_ARGS=("$@")

while [ $# -gt 0 ]; do
  case "$1" in
    --servers)       SERVERS="$2"; shift 2 ;;
    --agents)        AGENTS="$2"; shift 2 ;;
    --ssh-key)       SSH_KEY="$2"; shift 2 ;;
    --hcloud-token)  HCLOUD_TOKEN="$2"; shift 2 ;;
    --console-token) CONSOLE_TOKEN="$2"; shift 2 ;;
    --console-domain) CONSOLE_DOMAIN="$2"; WANT_TUNNEL=1; shift 2 ;;
    --endpoint-host)  ENDPOINT_HOST="$2";  WANT_TUNNEL=1; shift 2 ;;
    --no-tunnel)      WANT_TUNNEL=0; shift ;;
    --console-user)   CONSOLE_USER="$2"; shift 2 ;;
    --alert-to)       ALERT_TO="$2"; ALERT_ASKED=1; shift 2 ;;
    --no-alerts)      ALERT_TO=""; ALERT_ASKED=1; shift ;;
    --smtp-host)      SMTP_HOST="$2"; shift 2 ;;
    --smtp-from)      SMTP_FROM="$2"; shift 2 ;;
    --smtp-user)      SMTP_USER="$2"; shift 2 ;;
    --trust-domain)  TRUST_DOMAIN="$2"; shift 2 ;;
    --run-budget-ceiling) RUN_BUDGET_CEILING="$2"; shift 2 ;;
    --costcrew-ceiling)   COSTCREW_CEILING_ARG="$2"; shift 2 ;;
    --without-keyryx)     KEYRYX_INSTALL=0; shift ;;
    --firewall) FIREWALL_MODE="$2"; shift 2 ;;
    --tool-hold) TOOL_HOLD="$2"; shift 2 ;;
    --anthropic-key-file) ANTHROPIC_KEY_FILE="$2"; shift 2 ;;
    --with-bedrock) WITH_BEDROCK=1; shift ;;
    --bedrock-key-file) BEDROCK_KEY_FILE="$2"; shift 2 ;;
    --pii-mode) PII_MODE="$2"; shift 2 ;;
    --pii-config) PII_CONFIG="$2"; shift 2 ;;
    --dlp-unread) TOKENFUSE_DLP_UNREAD="$2"; shift 2 ;;
    --with-typed)    WITH_TYPED=1; shift ;;
    --typed-mode)    TYPED_MODE="$2"; shift 2 ;;
    --typed-jev-key-file)   TYPED_JEV_KEY_FILE="$2"; shift 2 ;;
    --typed-model-url)      TYPED_MODEL_URL="$2"; shift 2 ;;
    --typed-model-name)     TYPED_MODEL_NAME="$2"; shift 2 ;;
    --typed-model-key-file) TYPED_MODEL_KEY_FILE="$2"; shift 2 ;;
    --typed-model-cidr)     TYPED_MODEL_CIDR="$2"; shift 2 ;;
    --typed-training)       TYPED_TRAINING=1; shift ;;
    --typed-risk-signal)    TYPED_RISK_SIGNAL=1; shift ;;
    --no-typed-risk-signal) TYPED_RISK_SIGNAL=0; shift ;;
    --skip-install)  SKIP_INSTALL=1; shift ;;
    --skip-images)   SKIP_IMAGES=1; shift ;;
    -h|--help)       awk 'NR>1 && /^#/ {print; next} NR>1 {exit}' "$0" | sed -E 's/^# ?//'; exit 0 ;;
    *) echo "unknown flag: $1" >&2; exit 1 ;;
  esac
done
[ -n "$SERVERS" ] || { echo "--servers is required (comma-separated public IPs)" >&2; exit 1; }

say()  { printf '\n\033[1m>> %s\033[0m\n' "$*"; }
die()  { EXPLAINED=1; printf '\n!! %s\n' "$*" >&2; exit 1; }
EXPLAINED=0

# Under `set -e` an unhandled failure ends this script wherever it happens, and
# a deploy that ends mid-sentence looks like a deploy that finished. Say which
# line died and with what, always. 141 is SIGPIPE, which `set -e` otherwise
# turns into an invisible exit.
trap 'rc=$?; { [ $rc -eq 0 ] || [ "${EXPLAINED:-0}" = 1 ]; } && exit $rc
      printf "\n!! deploy.sh stopped at line %s (exit %s)\n" "$LINENO" "$rc" >&2
      [ $rc -eq 141 ] && printf "   exit 141 is SIGPIPE: a pipeline ended early. This is a bug in the script, please report it.\n" >&2
      printf "   Re-running is safe: every step here is idempotent.\n" >&2
      exit $rc' EXIT

IFS=',' read -r -a SERVER_LIST <<< "$SERVERS"
AGENT_LIST=(); [ -n "$AGENTS" ] && IFS=',' read -r -a AGENT_LIST <<< "$AGENTS"
ALL_NODES=("${SERVER_LIST[@]}" ${AGENT_LIST[@]+"${AGENT_LIST[@]}"})
FIRST="${SERVER_LIST[0]}"
# The last node builds. On a cluster this size the builder is also a worker, and
# building where the images are needed saves shipping them over the internet.
BUILDER="${ALL_NODES[${#ALL_NODES[@]}-1]}"

# CLAUDE.md invariant 61. SSH_KNOWN_HOSTS=<file> pins the operator's own host
# keys: every connection is then strict, and a node whose key is not in that file
# is refused. Without it the first connection to each node is accepted (accept-new,
# as before), and the keys accepted are printed with the way to pin them below.
if [ -n "${SSH_KNOWN_HOSTS:-}" ]; then
  [ -s "$SSH_KNOWN_HOSTS" ] || { echo "SSH_KNOWN_HOSTS=$SSH_KNOWN_HOSTS is not a readable, non-empty file of host keys" >&2; exit 1; }
  SSH_OPTS=(-o StrictHostKeyChecking=yes -o "UserKnownHostsFile=$SSH_KNOWN_HOSTS" -o ConnectTimeout=20 -o BatchMode=yes)
else
  SSH_OPTS=(-o StrictHostKeyChecking=accept-new -o ConnectTimeout=20 -o BatchMode=yes)
  ACCEPT_FIRST_USE=1
fi
[ -n "$SSH_KEY" ] && SSH_OPTS+=(-i "$SSH_KEY")
sh_() { ssh "${SSH_OPTS[@]}" "root@$1" "${@:2}"; }
k_()  { sh_ "$FIRST" "/usr/local/bin/k3s kubectl $*"; }

# ---- 0. find this repo, whether cloned or piped from curl -------------------
# tree-bootstrap: begin (CLAUDE.md invariant 94; scripts/piped-tree-is-verified.sh runs this block)
# A piped deploy.sh is not the deploy: it fetches a release's tree, has cosign verify the tree's
# signed bundle for exactly this repository's release workflow at exactly that tag, and only then
# runs the tree's own deploy.sh. Nothing in the tree runs before the verification, and a failure at
# any step stops here with nothing changed; there is no fallback to an unsigned tree.
STACK_RELEASES="${STACK_RELEASES:-https://github.com/TAIPANBOX/stack-k8s/releases}"
STACK_MAIN_TARBALL="${STACK_MAIN_TARBALL:-https://api.github.com/repos/TAIPANBOX/stack-k8s/tarball/main}"
# The signer is not configurable: STACK_RELEASES changes where the bytes come from, never who signed.
STACK_SIGNER="https://github.com/TAIPANBOX/stack-k8s/.github/workflows/release.yml@refs/tags/"
STACK_ISSUER="https://token.actions.githubusercontent.com"
# cosign itself, by version and by the SHA-256 in that release's cosign_checksums.txt (read 2026-11-23).
COSIGN_VERSION="v3.1.3"
COSIGN_SHA256_darwin_amd64="2347488e5d5b25336644024dfeca5601b190e91197a71a917bda44744aff106c"
COSIGN_SHA256_darwin_arm64="5cf948c2f4dfe59687bdd0b8523709067383e03982cc543475c8a7dc70e92a76"
COSIGN_SHA256_linux_amd64="4629c757b7618056f8ddd7e2625ae9fdd94c0372a65049520bc7d9df9efc7f71"
COSIGN_SHA256_linux_arm64="c5d324e091826b0d7a78eb16fef316450b4eb9aaec045611c08ba06f5e73220a"
tree_sha256() { # FILE: prints its SHA-256, or fails when no tool can
  if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | awk '{print $1}'
  elif command -v shasum >/dev/null 2>&1; then shasum -a 256 "$1" | awk '{print $1}'
  else return 1; fi
}
# fetch: begin
# CLAUDE.md invariants 87 and 94. A download the deploy depends on is tried again, within a time limit, and what
# is accepted does not change: the hash or the signature is judged once, on what the last try left. curl's own
# --retry covers timeouts, 408, 429 and 5xx, waits longer each time and obeys Retry-After, and
# --retry-connrefused a refused connection. It does not cover a connection cut in the middle of a body (18, 56,
# 92), so those, and a name or TLS failure, are tried again here. --retry-all-errors is not used: it would
# repeat a 404 too. FETCH_CONFIG is curl config text (a header with a bearer), given on stdin, never on argv.
# This block is the same, byte for byte, in deploy.sh (which runs with nothing beside it) and in
# lib/verified-fetch.sh. (gate: scripts/downloads-are-retried.sh)
FETCH_LIMIT=300
fetch() { # OUT URL [CURL_OPTION ...]: what curl prints (-w) is printed once, from the try that worked
  local out="$1" url="$2" got rc try=1 end=$((SECONDS + FETCH_LIMIT))
  shift 2
  while :; do
    rc=0
    got="$(printf '%s' "${FETCH_CONFIG:-}" | curl -fsS --config - --connect-timeout 20 --speed-limit 1024 --speed-time 30 --retry 4 --retry-connrefused \
      --retry-max-time "$FETCH_LIMIT" "$@" -o "$out" "$url")" || rc=$?
    if [ "$rc" = 0 ]; then printf '%s' "$got"; return 0; fi
    case "$rc" in 6|7|16|18|28|35|52|55|56|92) ;; *) return "$rc" ;; esac
    { [ "$try" -lt 4 ] && [ "$SECONDS" -lt "$end" ]; } || return "$rc"
    sleep $((try * 2))
    try=$((try + 1))
  done
}
# fetch: end
# What cosign says when it could not finish the check. A signature by another identity is an answer, never
# retried. "no valid bundles" was seen from ghcr.io for an image that had verified minutes before.
COSIGN_TRANSIENT='no valid bundles exist in registry|tuf|trusted root|trusted_root|dial tcp|timeout|deadline exceeded|connection reset|connection refused|broken pipe|unexpected EOF|: EOF|TLS handshake|no such host|temporary failure|too many requests|toomanyrequests|internal server error|bad gateway|service unavailable'
cosign_retry() { # COSIGN ARG...: cosign's status; what it wrote is left in COSIGN_OUT
  local rc try=1 end=$((SECONDS + 120))
  while :; do
    rc=0
    COSIGN_OUT="$("$@" 2>&1 >/dev/null)" || rc=$?
    [ "$rc" != 0 ] || return 0
    if grep -qi 'no matching CertificateIdentity' <<<"$COSIGN_OUT"; then return "$rc"; fi
    grep -qiE "$COSIGN_TRANSIENT" <<<"$COSIGN_OUT" || return "$rc"
    { [ "$try" -lt 4 ] && [ "$SECONDS" -lt "$end" ]; } || return "$rc"
    printf '   cosign could not finish the check (try %s of 4), trying again\n' "$try"
    sleep $((try * 3))
    try=$((try + 1))
  done
}
tree_bootstrap() { # sets ROOT to a verified tree and runs its deploy.sh, or dies
  local work tag url plat want got
  # A tree this bootstrap already fetched never fetches another: an archive with no manifests/ would
  # otherwise download, verify and exec for ever.
  [ -z "${STACK_TREE_VERIFIED:-}${STACK_TREE_UNSIGNED:-}" ] \
    || die "the fetched tree's deploy.sh found no manifests/ beside it; nothing was changed"
  [ -z "${REF:-}" ] || die "REF is no longer read: a piped deploy takes the latest signed release, STACK_TAG=vX.Y.Z for another one, or INSTALL_FROM_MAIN=1 for main, unsigned. Nothing was changed."
  case "${INSTALL_FROM_MAIN:-0}" in 0|1) ;; *) die "INSTALL_FROM_MAIN takes 1 or nothing, not '${INSTALL_FROM_MAIN}'. Nothing was changed." ;; esac
  work="$(mktemp -d)" || die "could not make a temporary directory for the tree"
  ROOT="$work/tree"
  mkdir "$ROOT" || die "could not make $ROOT"
  if [ "${INSTALL_FROM_MAIN:-0}" = 1 ]; then
    [ -z "${STACK_TAG:-}" ] || die "INSTALL_FROM_MAIN=1 and STACK_TAG ask for two different trees; give one. Nothing was changed."
    say "fetching stack-k8s main into $ROOT: UNSIGNED, because INSTALL_FROM_MAIN=1 asked for it"
    # The bearer reaches curl on stdin (--config -), never on its command line (CLAUDE.md invariant 60).
    # To a file first: tar must not be fed a try that was cut short.
    local FETCH_CONFIG=""
    [ -z "$CONSOLE_TOKEN" ] || printf -v FETCH_CONFIG 'header = "Authorization: Bearer %s"\n' "$CONSOLE_TOKEN"
    fetch "$work/main.tar.gz" "$STACK_MAIN_TARBALL" -L \
      || die "could not fetch stack-k8s main from $STACK_MAIN_TARBALL; nothing was changed"
    FETCH_CONFIG=""
    tar -xzf "$work/main.tar.gz" --no-same-owner -C "$ROOT" --strip-components=1 \
      || die "could not unpack stack-k8s main from $STACK_MAIN_TARBALL; nothing was changed"
    [ -f "$ROOT/deploy.sh" ] || die "main's tree from $STACK_MAIN_TARBALL has no deploy.sh; nothing was changed"
    # main's own deploy.sh drives main's tree: the piped copy is a release's, and an older launcher over a
    # newer tree would skip what main added. Unsigned, and it says so again when it starts.
    exec env STACK_TREE_UNSIGNED=main bash "$ROOT/deploy.sh" ${STACK_ARGS[@]+"${STACK_ARGS[@]}"} </dev/null
  fi
  tag="${STACK_TAG:-}"
  if [ -z "$tag" ]; then
    url="$(fetch "$work/latest.headers" "$STACK_RELEASES/latest" -I -w '%{redirect_url}')" \
      || die "could not ask $STACK_RELEASES/latest which release is the latest; nothing was changed"
    tag="${url##*/}"
  fi
  grep -Eqx 'v[0-9]+\.[0-9]+\.[0-9]+' <<<"$tag" \
    || die "'$tag' is not a release tag (vMAJOR.MINOR.PATCH); nothing was changed"
  case "$(uname -s)-$(uname -m)" in
    Darwin-arm64) plat=darwin_arm64 ;; Darwin-x86_64) plat=darwin_amd64 ;;
    Linux-x86_64) plat=linux_amd64 ;; Linux-aarch64|Linux-arm64) plat=linux_arm64 ;;
    *) die "no pinned cosign for $(uname -s) $(uname -m), so the tree cannot be verified here; clone the repository at $tag and run ./deploy.sh" ;;
  esac
  want="COSIGN_SHA256_$plat"
  say "fetching cosign $COSIGN_VERSION and stack-k8s $tag"
  fetch "$work/cosign" "https://github.com/sigstore/cosign/releases/download/$COSIGN_VERSION/cosign-${plat%_*}-${plat#*_}" -L \
    || die "could not download cosign $COSIGN_VERSION; nothing was changed"
  got="$(tree_sha256 "$work/cosign")" || die "this machine has neither sha256sum nor shasum, so cosign cannot be checked"
  [ "$got" = "${!want}" ] || die "the cosign binary does not match its pinned SHA-256 (got $got); nothing was run"
  chmod 0755 "$work/cosign"
  fetch "$work/stack-k8s.tar.gz" "$STACK_RELEASES/download/$tag/stack-k8s.tar.gz" -L \
    || die "could not download the tree of $tag from $STACK_RELEASES; nothing was changed"
  fetch "$work/stack-k8s.tar.gz.sigstore.json" "$STACK_RELEASES/download/$tag/stack-k8s.tar.gz.sigstore.json" -L \
    || die "release $tag carries no signed bundle (stack-k8s.tar.gz.sigstore.json), so its tree is not run; nothing was changed"
  cosign_retry "$work/cosign" verify-blob --bundle "$work/stack-k8s.tar.gz.sigstore.json" \
      --certificate-identity "$STACK_SIGNER$tag" --certificate-oidc-issuer "$STACK_ISSUER" \
      "$work/stack-k8s.tar.gz" \
    || die "cosign refused the tree of $tag for $STACK_SIGNER$tag: $(tail -n 1 <<<"$COSIGN_OUT"). Nothing was run."
  # Verified bytes still decide where they land: every member under stack-k8s/, none climbing out,
  # and no link, so extraction cannot write outside the tree.
  tar -tzf "$work/stack-k8s.tar.gz" | awk '!/^stack-k8s\// || /(^|\/)\.\.(\/|$)/ { n++ } END { exit n > 0 }' \
    || die "the tree of $tag names a member outside stack-k8s/ or one that climbs out; nothing was extracted"
  tar -tvzf "$work/stack-k8s.tar.gz" | awk '/^[lh]/ { n++ } END { exit n > 0 }' \
    || die "the tree of $tag carries a link; nothing was extracted"
  tar -xzf "$work/stack-k8s.tar.gz" --no-same-owner -C "$ROOT" --strip-components=1 \
    || die "could not extract the tree of $tag"
  [ "$(cat "$ROOT/RELEASE" 2>/dev/null)" = "$tag" ] \
    || die "the signed tree says it is '$(cat "$ROOT/RELEASE" 2>/dev/null)', not $tag; nothing was run"
  say "verified stack-k8s $tag: signed by $STACK_SIGNER$tag"
  # stdin is /dev/null: the piped copy's stdin is the rest of the curl pipe, and a later ssh without its
  # own redirect would forward it.
  exec env STACK_TREE_VERIFIED="$tag" bash "$ROOT/deploy.sh" ${STACK_ARGS[@]+"${STACK_ARGS[@]}"} </dev/null
}
# tree-bootstrap: end
# A checkout is this file read from disk with manifests/ beside it. Piped, BASH_SOURCE[0] is empty and
# `dirname bash` is the current directory, so a piped run from inside a stale clone (or any directory
# with a manifests/) would otherwise be taken for a checkout and run unverified (found by the T3 review).
HERE=""
if [ -n "${BASH_SOURCE[0]:-}" ] && [ -f "${BASH_SOURCE[0]}" ]; then
  HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null && pwd || true)"
fi
if [ -n "$HERE" ] && [ -d "$HERE/manifests" ]; then
  ROOT="$HERE"
  if [ -n "${STACK_TREE_VERIFIED:-}" ]; then
    say "using the tree of stack-k8s $STACK_TREE_VERIFIED, verified against its signed bundle: $ROOT"
  elif [ -n "${STACK_TREE_UNSIGNED:-}" ]; then
    say "using stack-k8s $STACK_TREE_UNSIGNED, UNSIGNED, because INSTALL_FROM_MAIN=1 asked for it: $ROOT"
  else
    say "using this checkout: $ROOT"
  fi
else
  tree_bootstrap
fi
[ -d "$ROOT/manifests" ] || die "no manifests/ in $ROOT"
# The one secret generator (CLAUDE.md invariant 41): a bounded read, so it ends whatever
# SIGPIPE is set to. Sourced here, once the checkout is known, for the operator password.
. "$ROOT/lib/gen.sh" || die "no lib/gen.sh in $ROOT"
. "$ROOT/lib/policy-store.sh" || die "no lib/policy-store.sh in $ROOT"
. "$ROOT/lib/policy-kept.sh" || die "no lib/policy-kept.sh in $ROOT"
. "$ROOT/lib/identity-mint.sh" || die "no lib/identity-mint.sh in $ROOT"
. "$ROOT/lib/approver-mint.sh" || die "no lib/approver-mint.sh in $ROOT"
. "$ROOT/lib/preview-mint.sh" || die "no lib/preview-mint.sh in $ROOT"
. "$ROOT/lib/keyryx-install.sh" || die "no lib/keyryx-install.sh in $ROOT"
. "$ROOT/lib/upstream-key.sh" || die "no lib/upstream-key.sh in $ROOT"
. "$ROOT/lib/try-again.sh" || die "no lib/try-again.sh in $ROOT"
. "$ROOT/lib/restart.sh" || die "no lib/restart.sh in $ROOT"
. "$ROOT/lib/site-facts.sh" || die "no lib/site-facts.sh in $ROOT"
. "$ROOT/lib/tool-hold.sh" || die "no lib/tool-hold.sh in $ROOT"

# ---- the typed data mode, refused BEFORE anything is installed ---------------
# typed/mode.sh is the one copy of this check (CLAUDE.md invariant 26). Run here
# so a missing Jev key file is found in a second, not after fifteen minutes of
# building. It prints what leaves the cluster in the chosen mode.
TYPED_ARGS=()
[ "$WITH_TYPED" = 1 ] && TYPED_ARGS+=(--with-typed)
[ -n "$TYPED_MODE" ] && TYPED_ARGS+=(--typed-mode "$TYPED_MODE")
[ -n "$TYPED_JEV_KEY_FILE" ] && TYPED_ARGS+=(--typed-jev-key-file "$TYPED_JEV_KEY_FILE")
[ -n "$TYPED_MODEL_URL" ] && TYPED_ARGS+=(--typed-model-url "$TYPED_MODEL_URL")
[ -n "$TYPED_MODEL_NAME" ] && TYPED_ARGS+=(--typed-model-name "$TYPED_MODEL_NAME")
[ -n "$TYPED_MODEL_KEY_FILE" ] && TYPED_ARGS+=(--typed-model-key-file "$TYPED_MODEL_KEY_FILE")
[ -n "$TYPED_MODEL_CIDR" ] && TYPED_ARGS+=(--typed-model-cidr "$TYPED_MODEL_CIDR")
[ "$TYPED_TRAINING" = 1 ] && TYPED_ARGS+=(--typed-training)
[ "$TYPED_RISK_SIGNAL" = 1 ] && TYPED_ARGS+=(--typed-risk-signal)
[ "$TYPED_RISK_SIGNAL" = 0 ] && TYPED_ARGS+=(--no-typed-risk-signal)
"$ROOT/typed/mode.sh" check ${TYPED_ARGS[@]+"${TYPED_ARGS[@]}"} \
  || die "the typed-answer flags were refused, so nothing has been installed yet."
TYPED_EFFECTIVE="$("$ROOT/typed/mode.sh" mode ${TYPED_ARGS[@]+"${TYPED_ARGS[@]}"})"
# The risk signal as the mode resolves it (on under jev unless --no-typed-risk-signal), so the hold
# guard below follows what the render will hold (CLAUDE.md invariant 65).
TYPED_RISK_SIGNAL="$("$ROOT/typed/mode.sh" risk ${TYPED_ARGS[@]+"${TYPED_ARGS[@]}"})"

# ---- the site's vouchryx issuer, refused BEFORE anything is installed -------
# VOUCHRYX_ISSUER, and a peer site's vouchryx (VOUCHRYX_PEER_ISSUER, VOUCHRYX_PEER_JWKS_FILE,
# VOUCHRYX_PEER_AGENTS), from the environment, each kept in ConfigMap vouchryx-federation for the next
# deploy: lib/vouchryx-federation.sh is the one copy of the rules (CLAUDE.md invariant 99). Every door reads the issuer from one ConfigMap, so a
# federation is one setting per site, unique per site, and never a second literal in a manifest.
. "$ROOT/lib/vouchryx-federation.sh" || die "no lib/vouchryx-federation.sh in $ROOT"
vouchryx_federation_check "$ROOT"
. "$ROOT/lib/bedrock-door.sh" || die "no lib/bedrock-door.sh in $ROOT"
. "$ROOT/lib/pii-config.sh" || die "no lib/pii-config.sh in $ROOT"
. "$ROOT/lib/dlp-unread.sh" || die "no lib/dlp-unread.sh in $ROOT"
bedrock_door_check
# The client keys' settings (CLAUDE.md invariant 102): AGENT_KEYS, KEY_RPS, KEY_BURST, KEY_CONCURRENCY and
# UNIT_BUDGETS, from the environment, refused here before anything is installed; kept for the next deploy.
identity_settings_check

# ---- the run-budget ceiling, refused BEFORE anything is installed -------------
# budget/ceiling.sh is the one copy of this check (CLAUDE.md invariant 28): a figure the
# gateway would refuse to start on is found here, in a second, and not as a gateway in
# CrashLoopBackOff after the install.
if [ -n "$RUN_BUDGET_CEILING" ]; then
  "$ROOT/budget/ceiling.sh" check "$RUN_BUDGET_CEILING" \
    || die "the run-budget ceiling was refused, so nothing has been installed yet."
fi

# ---- the CostCrew run ceiling, refused BEFORE anything is installed (CLAUDE.md invariant 66) -----
if [ -n "$COSTCREW_CEILING_ARG" ]; then
  "$ROOT/budget/costcrew-ceiling.sh" check "$COSTCREW_CEILING_ARG" \
    || die "the CostCrew ceiling was refused, so nothing has been installed yet."
fi

# ---- the tool hold's switch, refused BEFORE anything is installed (CLAUDE.md invariant 83) -------
tool_hold_check "$TOOL_HOLD" || die "the tool hold's switch was refused, so nothing has been installed yet."

# ---- the agent firewall's mode, refused BEFORE anything is installed -------------
# firewall/mode.sh is the one copy of this check (CLAUDE.md invariant 37). TokenFuse reads
# TOKENFUSE_FIREWALL with an exact match, and since TokenFuse v1.11.1 any other word exits 2 at
# start, so a misspelt mode would stop the gateway rather than run it in shadow. It is found
# here, before the install.
if [ -n "$FIREWALL_MODE" ]; then
  "$ROOT/firewall/mode.sh" check "$FIREWALL_MODE" \
    || die "the agent firewall mode was refused, so nothing has been installed yet."
fi

# ---- the PII scanners' mode, refused BEFORE anything is installed ---------------
# pii/mode.sh is the one copy of this check (CLAUDE.md invariant 38). Since TokenFuse v1.12.0 a
# word it does not read exits 2 at start, so a misspelt mode would stop the scanners at start
# rather than turn them off silently.
if [ -n "$PII_MODE" ]; then
  "$ROOT/pii/mode.sh" check "$PII_MODE" \
    || die "the PII scanners' mode was refused, so nothing has been installed yet."
fi
pii_config_check
dlp_unread_check

# ---- 0b. the tunnel's two names, asked BEFORE the long part -----------------
# Asked here rather than at the end, and the ordering is the whole point: the
# answers are checked against DNS, and an operator should learn that a record is
# missing in the first ten seconds rather than after fifteen minutes of building
# images. Everything else this script needs was already on the command line.
#
# Opening /dev/tty rather than testing it: `[ -r /dev/tty ]` succeeds whenever
# the device node exists, including in a detached process, and the failure then
# lands after the question has been printed. And a plain `read` would be worse
# still under the documented `curl ... | bash` form, where this script's own
# stdin IS the script: it would consume the remaining source as the answer.
if [ -z "$WANT_TUNNEL" ]; then
  if { exec 4<>/dev/tty; } 2>/dev/null; then
    cat >&4 <<'TXT'

   The console is published nowhere: every Service is ClusterIP and
   security-tests.sh asserts it. Two ways to reach it afterwards:

     a WireGuard tunnel, which needs two names you control and two DNS
     records, and which every device you later issue goes through
     ssh -L from your own machine, which needs nothing and suits one operator

TXT
    printf '   set up the tunnel now? [Y/n] ' >&4
    IFS= read -r ans <&4 || ans=""
    case "$(printf '%s' "$ans" | tr 'A-Z' 'a-z' | tr -d '[:space:]')" in
      n|no) WANT_TUNNEL=0 ;;
      *)    WANT_TUNNEL=1 ;;
    esac
    exec 4>&-
  else
    WANT_TUNNEL=0
    echo "   no terminal to ask on: SKIPPING the tunnel. Add it later with"
    echo "   ./tunnel/configure.sh then ./tunnel/up.sh, or pass --console-domain"
    echo "   and --endpoint-host here."
  fi
fi

# ---- 0c. the console account, asked here and used at the end ---------------
# Everything the operator needs to sign in is settled in one conversation at the
# top, and travels the same SSH channel that installs the platform. It never
# crosses the internet, and the console has no registration endpoint at all: the
# account is created here, and the form the operator meets later is a sign-in.
#
# Three things this has to get right, and each of them is why it is a prompt
# rather than a flag.
#
#   No echo. A password typed in front of anyone, or left in a screenshot of a
#   terminal, is not a password.
#   Typed twice. A single typo in a value nobody can read back produces a
#   console that refuses its own operator, fifteen minutes later, with the
#   install already finished.
#   Never written down. It lives in this shell's memory until the moment it is
#   piped into set-password, and goes nowhere else: no temp file, no flag, no
#   history.
if [ -z "$CONSOLE_PASSWORD" ]; then
  if { exec 4<>/dev/tty; } 2>/dev/null; then
    cat >&4 <<'TXT'

   The console account. There is no sign-up page: this is the one account, and
   it is created here rather than on the internet. You will type it into the
   sign-in form once the tunnel is up.

   Leave the password blank to have a long one generated and printed at the end
   instead, which is the right answer if this is not the machine you will keep.

TXT
    printf '   username [%s]: ' "$CONSOLE_USER" >&4
    IFS= read -r ans <&4 || ans=""
    ans="$(printf '%s' "$ans" | tr -d '[:space:]')"
    [ -n "$ans" ] && CONSOLE_USER="$ans"

    while :; do
      printf '   password (blank = generate): ' >&4
      IFS= read -rs p1 <&4 || p1=""; printf '\n' >&4
      [ -z "$p1" ] && break
      # Eight refused, under twelve warned and accepted.
      #
      # The floor is low on purpose, and the reason is the tunnel. This form
      # cannot be reached from the internet at all: every Service is ClusterIP,
      # so seeing the sign-in page already requires a working WireGuard device.
      # There is no online guessing, and no offline guessing either, because the
      # Argon2id hash lives on a volume inside the cluster. What the password
      # actually stops is one case: somebody holding an old or leaked .conf who
      # is already inside the tunnel.
      #
      # It stops being the second barrier the day anyone applies
      # manifests/50-loadbalancer.yaml, which is a real and deliberate option in
      # this repository. Hence a warning rather than silence between 8 and 12.
      if [ "${#p1}" -lt 8 ]; then
        printf '   at least 8 characters. This one account is the whole console.\n' >&4
        continue
      fi
      if [ "${#p1}" -lt 12 ]; then
        printf '   \033[33mshort. Fine behind the tunnel, where reaching this form already\n' >&4
        printf '   needs a WireGuard device. Weak the day this console is published.\033[0m\n' >&4
      fi
      printf '   again: ' >&4
      IFS= read -rs p2 <&4 || p2=""; printf '\n' >&4
      if [ "$p1" = "$p2" ]; then CONSOLE_PASSWORD="$p1"; p1=""; p2=""; break; fi
      printf '   those did not match.\n' >&4
    done
    exec 4>&-
  fi
fi

# ---- 0d. notifications, asked here and installed at step 3b ----------------
# Third and last question in the one conversation at the top, for the same
# reason as the other two: everything the operator has to decide is decided
# before fifteen minutes of installing, not after.
#
# Blank is a real answer and the default one. A box with no address configured
# installs no notifier at all: no pod, no egress rule, nothing.
if [ "$ALERT_ASKED" = 0 ] && [ -z "$ALERT_TO" ]; then
  if { exec 4<>/dev/tty; } 2>/dev/null; then
    cat >&4 <<'TXT'

   Notifications. This box can write to you when one of your own agents
   crosses a line: a budget gone, a policy denial, a run killed, an agent
   behaving unlike itself. The mail comes from this box, it carries a link
   into this console, and it never carries a button that acts.

   Mail is the only thing in this deployment that reaches outside the
   cluster, so answering this grants exactly one pod exactly one way out,
   on the mail ports and nowhere else.

   Leave the address blank for no notifications. Nothing is installed then.

TXT
    printf '   address for alerts (blank = none): ' >&4
    IFS= read -r ans <&4 || ans=""
    ALERT_TO="$(printf '%s' "$ans" | tr -d '[:space:]')"

    if [ -n "$ALERT_TO" ]; then
      # A mail server is not guessable and a wrong one is the whole failure
      # mode this question exists to prevent, so it is asked, not defaulted.
      while [ -z "$SMTP_HOST" ]; do
        printf '   mail server as host:port (e.g. smtp.example.com:587): ' >&4
        IFS= read -r ans <&4 || ans=""
        ans="$(printf '%s' "$ans" | tr -d '[:space:]')"
        case "$ans" in
          "") printf '   without one, this box has nothing to hand the mail to.\n' >&4 ;;
          *:*) SMTP_HOST="$ans" ;;
          *) printf '   needs a port too: %s:587 for submission, :465 for implicit TLS.\n' "$ans" >&4 ;;
        esac
      done

      # Defaulted to the recipient, which is right far more often than it is
      # wrong: most operators send from the same domain they read.
      printf '   sender address [%s]: ' "$ALERT_TO" >&4
      IFS= read -r ans <&4 || ans=""
      ans="$(printf '%s' "$ans" | tr -d '[:space:]')"
      SMTP_FROM="${ans:-$ALERT_TO}"

      printf '   username (blank = server wants no authentication): ' >&4
      IFS= read -r ans <&4 || ans=""
      SMTP_USER="$(printf '%s' "$ans" | tr -d '[:space:]')"
      if [ -n "$SMTP_USER" ]; then
        # No echo, and not typed twice: unlike the console password, a wrong
        # one here is caught within the minute by the test message at step 3b,
        # which is a better check than typing it again.
        printf '   password: ' >&4
        IFS= read -rs SMTP_PASS <&4 || SMTP_PASS=""; printf '\n' >&4
      fi
    fi
    exec 4>&-
  else
    echo "   no terminal to ask on: SKIPPING notifications. Add them later with"
    echo "   kubectl apply -f manifests/45-heraldyx.yaml and a heraldyx-mail Secret,"
    echo "   or pass --alert-to and --smtp-host here."
  fi
fi

if [ "$WANT_TUNNEL" = 1 ]; then
  cfg=("$ROOT/tunnel/configure.sh")
  [ -n "$CONSOLE_DOMAIN" ] && cfg+=(--console-domain "$CONSOLE_DOMAIN")
  [ -n "$ENDPOINT_HOST" ]  && cfg+=(--endpoint-host  "$ENDPOINT_HOST")
  [ -s "$ROOT/tunnel/site.yaml" ] && cfg+=(--force)
  "${cfg[@]}" || die "the tunnel was not configured, so nothing has been installed yet.
   Re-run, or add --no-tunnel to deploy without it."
fi

# ---- 1. the cluster ---------------------------------------------------------
if [ "$SKIP_INSTALL" = 1 ]; then
  say "skipping install.sh (--skip-install)"
else
  say "step 1/5: the cluster"
  # KUBECONFIG_OUT stated rather than left to default. install.sh writes
  # `./kubeconfig.yaml` relative to the CURRENT directory, and this script never
  # cd's into $ROOT, so run from anywhere else the file lands in one place and
  # step 6 below looks in another. Naming it makes the two agree.
  # The Hetzner token goes in the environment, not on install.sh's command line
  # (CLAUDE.md invariant 60): install.sh reads HCLOUD_TOKEN from it.
  KUBECONFIG_OUT="$ROOT/kubeconfig.yaml" HCLOUD_TOKEN="$HCLOUD_TOKEN" \
  bash "$ROOT/install.sh" --servers "$SERVERS" ${AGENTS:+--agents "$AGENTS"} \
    ${SSH_KEY:+--ssh-key "$SSH_KEY"}
fi

# ---- 2. sources and images --------------------------------------------------
# Cloned because something on the node still BUILDS from it: tokenfuse, for its
# own image. The console is pulled since stack-k8s 1.19.0 (ghcr.io/taipanbox/
# genaryx, built and signed by genaryx's own release workflow), so neither its
# source nor the four tools it bundles (qryx, mockryx, verdryx, engram) are
# cloned here any more.
#
# wardryx, idryx and heraldyx are gone from this list on purpose: their images
# are pulled from ghcr.io now, so cloning their source on the node would be
# fetching something nothing reads. Their policy and config come from the
# manifests, not from their repositories.
OPEN_REPOS="tokenfuse"
if [ "$SKIP_IMAGES" = 1 ]; then
  say "skipping the image build (--skip-images)"
else
  say "step 2/5: sources and images on $BUILDER"
  sh_ "$BUILDER" 'set -e
    export DEBIAN_FRONTEND=noninteractive
    command -v docker >/dev/null || { apt-get update -qq && apt-get install -y -qq docker.io git >/dev/null; }
    command -v git >/dev/null || apt-get install -y -qq git >/dev/null
    systemctl enable --now docker >/dev/null 2>&1 || true
    mkdir -p /root/src'
  # this repo's own Dockerfiles have to be on the builder too
  tar -cz -C "$ROOT" images manifests | sh_ "$BUILDER" 'mkdir -p /root/src/stack-k8s && tar -xz -C /root/src/stack-k8s'

  for r in $OPEN_REPOS; do
    builder_source sh_ "$BUILDER" "$r"
  done


  # The five Go planes are NOT built here any more. They are published, pinned
  # by version in the manifests, and pulled by the kubelet:
  #
  #   ghcr.io/taipanbox/{wardryx,idryx,qryx,mockryx,heraldyx}
  #
  # That removes the slowest and most fragile part of a first install. Building
  # them here meant a Go toolchain on the node, a clone of five repositories,
  # and a docker save piped over ssh to every other node; two of the defects a
  # live run found on 2026-08-02 lived in that path rather than in any service.
  # What nobody builds, nobody breaks.
  #
  # What is still built is tokenfuse (Rust) and the two tiny tunnel images. The
  # console is pulled, ghcr.io/taipanbox/genaryx, pinned by digest.
  #
  # The trade is that every node now needs to reach ghcr.io. These nodes
  # already reach the internet to install k3s, Longhorn and Calico, so this
  # adds a host to that list rather than a requirement.
  say "building tokenfuse and the two tunnel images"
  sh_ "$BUILDER" "set -e
    cd /root/src
    docker build -q -f stack-k8s/images/tokenfuse.Dockerfile -t stack/tokenfuse:dev ./tokenfuse >/dev/null
    echo '   built stack/tokenfuse:dev'
    # The operator tunnel needs these two, and nothing else builds them. Left
    # out, ./tunnel/up.sh reaches a running cluster and then sits in
    # ImagePullBackOff for images that were never built anywhere, which reads
    # like a registry problem rather than a missing build. Cheap: one Go binary
    # and one xcaddy build, both tiny.
    docker build -q -f stack-k8s/images/wg.Dockerfile -t stack/wg:dev stack-k8s >/dev/null
    echo '   built stack/wg:dev'
    docker build -q -f stack-k8s/images/caddy.Dockerfile -t stack/caddy:dev stack-k8s >/dev/null
    echo '   built stack/caddy:dev'"

  say "importing images into every node's containerd"
  IMAGES="stack/tokenfuse:dev stack/wg:dev stack/caddy:dev"
  PRIVS=""
  PEER_PAIRS=()
  for n in "${ALL_NODES[@]}"; do
    p="$(sh_ "$n" "curl -sf --max-time 5 http://169.254.169.254/hetzner/v1/metadata/private-networks | awk '/^- ip:/ {print \$3; exit}'")"
    PRIVS="$PRIVS $p"
    PEER_PAIRS+=("$n" "$p")
  done
  # The builder reaches each peer at its PRIVATE address and checks the key it finds there
  # against the key this launcher verified before its first connection (CLAUDE.md invariant 61).
  # The peer file names every node by its public and its private address, with the same
  # verified key, and it is written over the verified connection before the builder's first
  # ssh to a peer. SSH_KNOWN_HOSTS (when set) is the operator's pin; otherwise the keys accept-new
  # recorded in the operator's known_hosts.
  . "$ROOT/lib/hostkeys.sh"
  PEERS_TMP="$(mktemp "${TMPDIR:-/tmp}/stack-k8s-peers.XXXXXX")" || die "could not create the peer file"
  if [ -n "${SSH_KNOWN_HOSTS:-}" ]; then PEER_SRC="$SSH_KNOWN_HOSTS"; else PEER_SRC="$HOME/.ssh/known_hosts"; fi
  hostkeys_peer_file "$PEERS_TMP" "$PEER_SRC" "${PEER_PAIRS[@]}" \
    || die "could not build the builder's peer file from the verified keys: nothing was distributed"
  sh_ "$BUILDER" 'umask 077; mkdir -p /root/.ssh && cat > /root/.ssh/stack-known-hosts && chmod 0600 /root/.ssh/stack-known-hosts' < "$PEERS_TMP" \
    || die "could not write /root/.ssh/stack-known-hosts on the builder: nothing was distributed"
  rm -f "$PEERS_TMP"
  sh_ "$BUILDER" "for img in $IMAGES; do
      docker save \$img | k3s ctr images import - >/dev/null 2>&1 && echo \"   \$img -> this node\" || echo \"   \$img -> this node FAILED\"
      for p in $PRIVS; do
        docker save \$img | ssh -o BatchMode=yes -o StrictHostKeyChecking=yes -o UserKnownHostsFile=/root/.ssh/stack-known-hosts root@\$p 'k3s ctr images import -' >/dev/null 2>&1 \
          && echo \"   \$img -> \$p\" || true
      done
    done" || echo "   (import over the private network needs node-to-node ssh; see the note at the end)"
fi

# ---- 3. the workload --------------------------------------------------------
say "step 3/5: the workload"
policy_store_guard   # CLAUDE.md invariant 43, GOTCHAS 129: refuse before anything is applied
policy_kept_guard    # CLAUDE.md invariant 106: a policy file of your own is left out of the apply
tool_hold_guard      # CLAUDE.md invariant 83: a call the hold would stop ends the run here, with the list
identity_mint_guard  # CLAUDE.md invariant 85: the operator's own client keys must hold drills-broker and broker-caller first
dlp_unread_settle before
policy_tree_tar | sh_ "$FIRST" 'mkdir -p /root/stack-k8s && tar -xz -C /root/stack-k8s'
# The bus owner runs on every apply (CLAUDE.md invariants 89 and 95), but a Job that finished less than ten
# minutes ago is still there, and apply leaves an unchanged Job alone: a new directory in its script (focus/,
# 1.17) would then never be made and the pods that wait for it would wait for ever. So the old one goes first.
k_ "-n agent-stack delete job bus-owner --ignore-not-found"
# On a cluster that already enforces admission, this release's policies go in before the manifests that name
# its images (policy/refresh.sh, CLAUDE.md invariant 58); on a new cluster it does nothing.
sh_ "$FIRST" 'cd /root/stack-k8s && KUBECTL="/usr/local/bin/k3s kubectl" bash policy/refresh.sh' \
  || die "could not bring this release's admission policies in before its manifests (policy/refresh.sh)"
k_ "apply -k /root/stack-k8s/manifests"
tool_hold_fresh_mark
policy_kept_settle   # CLAUDE.md invariant 106: wardryx reads its policy file at start only

# Admission (CLAUDE.md invariant 58): from here on the stack's namespace admits an image only when its
# signature verifies for its own repository. The controller and its webhook go in first, then the
# policies, then the namespace label; policy/up.sh does that order, run on the node with k3s's kubectl.
say "admission: the stack's namespace admits only images signed by their own repository"
sh_ "$FIRST" 'cd /root/stack-k8s && KUBECTL="/usr/local/bin/k3s kubectl" bash policy/up.sh --enforce' \
  || die "admission did not come up: the controller's webhook must answer before the namespace is labelled (policy/README.md)"

# The gateway's provider key (CLAUDE.md invariant 53). The gateway's pod waits for this
# Secret, so it is made right after the apply, from the file, on stdin. Without a file
# and without the Secret the step refuses: a gateway with no provider key cannot serve.
say "provider key: the gateway holds it, no agent does"
upstream_key_settle "$ANTHROPIC_KEY_FILE"

# The trust domain, set AFTER the kustomization and not before, which is the
# whole point of it being here. The two cloud wrappers have carried this since
# 2026-09-01 and this script did not, so a Hetzner deploy had no way to set the
# one key that must be set, and the operator's hand-patch was reverted by the
# next run of the very script they would run again.
#
# 00-base.yaml ships TRAILRYX_TRUST_DOMAIN as `set-me.invalid`, deliberately:
# there is no defensible default. `kubectl apply` reverts the fields it manages
# and leaves alone the ones it does not, so a key the operator ADDED survives
# and a key the manifest DECLARES is overwritten. Both behaviours are correct;
# together they mean the one key that must be set is the one key that cannot
# stay set by hand.
#
# What it costs is silent, which is why it is worth a flag rather than a note.
# The record plane accepts an event only if its agent id begins
# `agent://<domain>/`, so with the placeholder standing every event the cluster
# produces is refused as foreign, and a refusal that fires on everything reads
# like a quiet night rather than like a misconfiguration.
#
# Without the flag nothing is patched and the placeholder stands. It is the
# right default because there is no defensible domain to invent, and it is NOT
# loud on its own: measured 2026-09-13, the planes that take their id from the
# ConfigMap seal a history under `set-me.invalid` without one error, and the
# callers that carry their own domain are refused as foreign without one
# either. verify.sh is what makes it red (GOTCHAS 90).
if [ -n "$TRUST_DOMAIN" ]; then
  say "trust domain: $TRUST_DOMAIN (set after apply, which is what makes it stick)"
  k_ "-n agent-stack patch cm stack-wiring --type merge -p '{\"data\":{\"TRAILRYX_TRUST_DOMAIN\":\"$TRUST_DOMAIN\"}}'" >/dev/null \
    || die "could not set the trust domain on stack-wiring"
fi

# What only the operator knows: the trust domain idryx names agents under on the bus, and the console's address for a held
# call (CLAUDE.md invariant 117). After the apply and the trust domain; idryx and the broker restart only when it changed.
CONSOLE_KNOWN="$CONSOLE_DOMAIN"
if [ -z "$CONSOLE_KNOWN" ] && [ "$WANT_TUNNEL" = 1 ] && [ -s "$ROOT/tunnel/site.yaml" ]; then
  CONSOLE_KNOWN="$(awk -F'"' '/^  console_domain:/ {print $2; exit}' "$ROOT/tunnel/site.yaml")"
fi
site_facts_settle "${CONSOLE_KNOWN:+https://$CONSOLE_KNOWN}"

# The gateway's client keys (CLAUDE.md invariant 50), after the trust domain because the
# minted keys are bound to agent ids in it. The gateway's reference to the Secret is not
# optional, so on a fresh cluster its pod waits for this step. Given no files by
# identity/up.sh, lib/identity-mint.sh mints a key for Felyx, the drills, the broker and CostCrew,
# and one per agent AGENT_KEYS names, each bound to its own agent (CLAUDE.md invariant 102), and
# writes each agent's key to a 0600 file under agent-keys/ here; it sets the per-key limits and the
# units' monthly budgets, and the pinned gateway reads the map before it is put in force;
# minted keys are never rewritten and the operator's own are left alone. Every document
# goes to the cluster on stdin. Then the gateway and the console roll onto what they read.
say "client keys: the gateway answers no caller without one"
# vouchryx runs agents-only in every default install (CLAUDE.md invariants 24 and 54): its keys and its
# first enrolled agent are minted here, once, and the static-key list the gateway reads is created empty
# when absent (invariant 62). Both after the trust-domain patch, which the registry line needs.
. "$ROOT/lib/secret-doc.sh" || die "no lib/secret-doc.sh in $ROOT"
. "$ROOT/lib/vouchryx-mint.sh" || die "no lib/vouchryx-mint.sh in $ROOT"
. "$ROOT/lib/static-keys.sh" || die "no lib/static-keys.sh in $ROOT"
vouchryx_mint_settle
# The site's issuer and its peer into ConfigMap vouchryx-federation (CLAUDE.md invariant 99), after the mint,
# whose registry the peer agents are checked against.
vouchryx_federation_settle
static_keys_settle
identity_mint_settle "$ROOT/agent-keys"
# The console's approver key and wardryx's public copy (CLAUDE.md invariant 67), minted once, after the apply.
approver_mint_settle
# The console's preview key and wardryx's recipient (CLAUDE.md invariant 91), minted once, after the apply.
preview_mint_settle
# Keyryx (CLAUDE.md invariant 69): on by default. --without-keyryx removes its wiring, which is the weaker setting.
if [ "$KEYRYX_INSTALL" = 1 ]; then
  keyryx_install_settle
else
  keyryx_remove_settle
fi

# The run-budget ceiling, set AFTER the kustomization for the reason the trust domain is:
# 10-planes.yaml declares TOKENFUSE_MAX_RUN_BUDGET_USD (5.00), and `apply -k` puts the
# declared value back, so a figure set before it, or by hand, is gone on the next run. `set
# env` changes the pod template, so the gateway rolls to the new figure by itself; an
# environment variable read at start is not something a ConfigMap patch would have moved.
# Without the flag nothing is patched and the manifest's 5.00 stands. It lowers a budget a
# CALLER declares and does not touch one the Cloud sets (CLAUDE.md invariant 28).
if [ -n "$RUN_BUDGET_CEILING" ]; then
  say "run-budget ceiling: $RUN_BUDGET_CEILING USD per run (set after apply, which is what makes it stick)"
  k_ "-n agent-stack set env deploy/tokenfuse-gateway -c gateway TOKENFUSE_MAX_RUN_BUDGET_USD=$RUN_BUDGET_CEILING" >/dev/null \
    || die "could not set the run-budget ceiling on the gateway"
fi

# The CostCrew run ceiling, written to stack-wiring AFTER the kustomization (CLAUDE.md invariant 66). The
# crew CronJob reads the key when a job starts, so a new run takes the figure with no rollout. Empty leaves
# the key as the operator last set it: no default is ever written here.
if [ -n "$COSTCREW_CEILING_ARG" ]; then
  say "CostCrew ceiling: $COSTCREW_CEILING_ARG USD per crew run (written after apply, which is what makes it stick)"
  k_ "-n agent-stack patch configmap stack-wiring --type merge -p '{\"data\":{\"COSTCREW_CEILING\":\"$COSTCREW_CEILING_ARG\"}}'" >/dev/null \
    || die "could not set COSTCREW_CEILING in stack-wiring"
fi

# The agent firewall's mode, set AFTER the kustomization for the reason the run-budget ceiling
# is: 10-planes.yaml declares TOKENFUSE_FIREWALL=enforce, and `kubectl apply -k` puts the declared
# value back over anything set before it or by hand. Without the flag nothing is set and the
# manifest's enforce stands.
if [ -n "$FIREWALL_MODE" ]; then
  say "agent firewall: $FIREWALL_MODE on the gateway (set after apply, which is what makes it stick)"
  k_ "-n agent-stack set env deploy/tokenfuse-gateway -c gateway TOKENFUSE_FIREWALL=$FIREWALL_MODE" >/dev/null \
    || die "could not set the agent firewall mode on the gateway"
fi

# The typed-answer plane, applied from its own file for the same reason
# heraldyx, scopyx and costcrew are: it is not in the kustomization, so it
# arrives only when somebody asked for it. typed/mode.sh renders it for the
# mode chosen (the stub for --with-typed alone, byte for byte manifests/51 and
# 52) and, for jev or an own model with a key, the Secret the Deployment mounts,
# which is piped over stdin and never passed as an argument or written down.
#
# Its door first: typryx reads typryx-keys and the MCP broker reads
# tokenfuse-mcp-broker-keys, neither optional, so without them both pods stay
# Pending (CreateContainerConfigError) and the rollout waits out its 300 s for
# each (measured on GCP 2026-10-14). typed/mode.sh door-secrets decides, one copy for
# the three launchers (CLAUDE.md invariant 42): both there, both kept; neither,
# both minted; only typryx-keys, the broker's minted from its bearer; only the
# broker's, a stop with the reason. What it prints goes to `create -f -` on
# stdin, which never replaces a Secret that exists, and no value is printed.
if [ "$TYPED_EFFECTIVE" != off ]; then
  say "typed: applying the typryx plane (mode $TYPED_EFFECTIVE) and tokenfuse's MCP broker in front of it"
  DOOR_HAVE="$(k_ "-n agent-stack get secret typryx-keys tokenfuse-mcp-broker-keys --ignore-not-found -o name" | tr '\n' ' ')" \
    || die "could not ask the cluster whether the typed-answer door's two Secrets exist"
  # The broker's two static callers are the gateway's own keys (CLAUDE.md invariant 85), read once, base64, and
  # handed to typed/mode.sh on stdin after typryx's bearer. Never printed, never on a command line.
  DOOR_GW="$(k_ "-n agent-stack get secret gateway-client-keys -o jsonpath='{.data.client_keys}'")" \
    || die "could not read the gateway's client keys, which the typed-answer door's static callers copy"
  DOOR_DOCS="$( { k_ "-n agent-stack get secret typryx-keys --ignore-not-found -o jsonpath='{.data.TYPRYX_KEYS}'" && printf '\n%s\n' "$DOOR_GW"; } \
    | "$ROOT/typed/mode.sh" door-secrets ${TYPED_ARGS[@]+"${TYPED_ARGS[@]}"} --have "$DOOR_HAVE" ${TRUST_DOMAIN:+--trust-domain "$TRUST_DOMAIN"})" \
    || die "the typed-answer door's Secrets were not settled (the reason is above), so the typed plane has not been applied."
  if [ -n "$DOOR_DOCS" ]; then
    printf '%s\n' "$DOOR_DOCS" | k_ "-n agent-stack create -f -" >/dev/null \
      || die "could not create the typed-answer door's Secrets"
  fi
  # A broker Secret that was kept gets the static callers it lacks, and one whose caller is not the gateway's stops here.
  DOOR_DOCS="$( { k_ "-n agent-stack get secret tokenfuse-mcp-broker-keys -o jsonpath='{.data.TOKENFUSE_MCP_KEYS}'" && printf '\n%s\n' "$DOOR_GW"; } \
    | "$ROOT/typed/mode.sh" door-callers ${TYPED_ARGS[@]+"${TYPED_ARGS[@]}"})" \
    || die "the typed-answer door's static callers are not the gateway's (the reason is above), so the typed plane has not been applied."
  if [ -n "$DOOR_DOCS" ]; then
    printf '%s\n' "$DOOR_DOCS" | k_ "-n agent-stack patch secret tokenfuse-mcp-broker-keys --type merge --patch-file /dev/stdin" >/dev/null \
      || die "could not add the static callers to the typed-answer door's broker Secret"
  fi
  DOOR_GW=""
  DOOR_DOCS=""
  if [ "$("$ROOT/typed/mode.sh" has-secrets ${TYPED_ARGS[@]+"${TYPED_ARGS[@]}"})" = yes ]; then
    "$ROOT/typed/mode.sh" secrets ${TYPED_ARGS[@]+"${TYPED_ARGS[@]}"} | k_ "-n agent-stack apply -f -" >/dev/null \
      || die "could not apply the typed-answer key Secret"
  fi
  "$ROOT/typed/mode.sh" render ${TYPED_ARGS[@]+"${TYPED_ARGS[@]}"} | k_ "apply -f -"
  # The hold rule (CLAUDE.md invariant 65), with the flag only. wardryx reads its policy once, at start,
  # so the plane is restarted to load it.
  if [ "$TYPED_RISK_SIGNAL" = 1 ]; then
    "$ROOT/typed/mode.sh" hold ${TYPED_ARGS[@]+"${TYPED_ARGS[@]}"} | k_ "apply -f -" >/dev/null \
      || die "could not apply the wardryx hold rule"
    rollout_restart k_ "-n agent-stack rollout restart deployment/wardryx" >/dev/null \
      || die "could not restart wardryx to load the hold rule"
  fi
fi

# Without the flag, a hold an earlier run with the flag left behind is removed, and wardryx restarted only
# when there was one to remove (CLAUDE.md invariant 65).
if [ "$TYPED_RISK_SIGNAL" != 1 ]; then
  if [ -n "$(k_ "-n agent-stack delete configmap wardryx-typed-hold --ignore-not-found -o name")" ]; then
    rollout_restart k_ "-n agent-stack rollout restart deployment/wardryx" >/dev/null \
      || die "could not restart wardryx after removing the hold rule"
  fi
fi

# The tool hold (CLAUDE.md invariant 83), after the kustomization and after the typed hold: both are
# files wardryx reads at start, and it is restarted only when this one changed.
tool_hold_settle

# The PII scanners' mode, set AFTER the kustomization and after the typed render, for the same
# reason as the firewall: the manifests declare shadow, and `apply` puts the declared value back over
# anything set before it. The broker is set only when the typed plane was applied, because its
# Deployment exists only then.
if [ -n "$PII_MODE" ]; then
  say "PII scanners: $PII_MODE (set after apply, which is what makes it stick)"
  k_ "-n agent-stack set env deploy/tokenfuse-gateway -c gateway TOKENFUSE_DLP_PII=$PII_MODE" >/dev/null \
    || die "could not set the PII scanners' mode on the gateway"
  if [ "$TYPED_EFFECTIVE" != off ]; then
    k_ "-n agent-stack set env deploy/tokenfuse-mcp-broker -c broker TOKENFUSE_MCP_DLP_PII=$PII_MODE" >/dev/null \
      || die "could not set the PII scanners' mode on the MCP broker"
  fi
fi

# The Bedrock door (CLAUDE.md invariant 100), after the kustomization and after the run's own ceiling,
# firewall and PII mode, which it sets on the door too; a run without the flag removes a door left behind.
bedrock_door_settle "$ROOT"

# The file of countries (CLAUDE.md invariant 38), last, so a door this run made reads it too.
pii_config_settle

# What happens to files no scanner reads (CLAUDE.md invariant 118), here for a door this run made.
dlp_unread_settle after

say "waiting for rollouts"
for d in $(k_ "-n agent-stack get deploy -o name"); do
  k_ "-n agent-stack rollout status $d --timeout=300s" || true
done
k_ "-n agent-stack rollout status statefulset/policy-db --timeout=300s" || true

# ---- 3b. notifications ------------------------------------------------------
# Only if the operator gave an address at the top. No address, no notifier pod
# and no egress rule: the cluster stays exactly as closed as it was.
if [ -n "$ALERT_TO" ]; then
  say "step 3b: notifications"
  # Built here and piped over stdin, never passed as an argument. `k_`
  # interpolates what it is given into a shell command line on the node, where
  # a mail password would sit in `ps` for every process on that machine for as
  # long as the call runs. Values are base64 for a second reason: a password
  # containing a quote, a colon or a backslash breaks the YAML it travels in,
  # and it would break it at 2am on somebody else's cluster.
  b64_() { printf '%s' "$1" | base64 | tr -d '\n'; }
  {
    printf 'apiVersion: v1\nkind: Secret\nmetadata:\n  name: heraldyx-mail\n  namespace: agent-stack\ntype: Opaque\ndata:\n'
    printf '  HERALDYX_TO: %s\n'        "$(b64_ "$ALERT_TO")"
    printf '  HERALDYX_SMTP_HOST: %s\n' "$(b64_ "$SMTP_HOST")"
    printf '  HERALDYX_SMTP_FROM: %s\n' "$(b64_ "$SMTP_FROM")"
    if [ -n "$HERALDYX_SMTP_TLS" ]; then printf '  HERALDYX_SMTP_TLS: %s\n' "$(b64_ "$HERALDYX_SMTP_TLS")"; fi
    printf '  HERALDYX_BOX: %s\n'       "$(b64_ "${CONSOLE_DOMAIN:-agent stack}")"
    if [ -n "$SMTP_USER" ]; then printf '  HERALDYX_SMTP_USER: %s\n' "$(b64_ "$SMTP_USER")"; fi
    if [ -n "$SMTP_PASS" ]; then printf '  HERALDYX_SMTP_PASS: %s\n' "$(b64_ "$SMTP_PASS")"; fi
    # The deep link needs a name the operator's browser can resolve. Without a
    # tunnel there is none, and the mail says so in a sentence rather than
    # carrying a link to a cluster IP nobody can reach.
    if [ -n "$CONSOLE_DOMAIN" ]; then printf '  HERALDYX_CONSOLE_URL: %s\n' "$(b64_ "https://$CONSOLE_DOMAIN")"; fi
  } | k_ "-n agent-stack apply -f -" >/dev/null \
    || die "the stack is up; only the notification Secret failed to apply."
  # Out of this shell's memory the moment it has been delivered.
  SMTP_PASS=""

  k_ "apply -f /root/stack-k8s/manifests/45-heraldyx.yaml" >/dev/null \
    || die "the stack is up; only the notifier failed to apply."
  k_ "-n agent-stack rollout status deploy/heraldyx --timeout=180s" || true
  # heraldyx is applied after the Keyryx settle, so its findings patch goes on here (CLAUDE.md invariant 75):
  # a fresh apply of 45-heraldyx.yaml puts HERALDYX_EVENTS back to the bus alone.
  if [ "$KEYRYX_INSTALL" = 1 ]; then
    keyryx_patch_reader heraldyx heraldyx-findings-patch.yaml
  fi

  # The test message, sent from INSIDE the pod, which is the point: it proves
  # the pod's own network path, its own egress policy and its own credentials,
  # not this laptop's. A wrong mail setting found here costs a minute. Found
  # the way it is otherwise found, through an alert that never arrived, it
  # costs whatever the alert was about.
  if k_ "-n agent-stack exec deploy/heraldyx -- /usr/local/bin/service --test-mail" 2>&1 | sed 's/^/   /'; then
    echo "   if that message does not arrive, the address or the server is wrong,"
    echo "   and nothing else in this install depends on it."
  else
    echo "   the test message did NOT go out. The stack is fine and unaffected;"
    echo "   notifications are not. Check the address, the server and the"
    echo "   credentials, then:"
    echo "       kubectl -n agent-stack logs deploy/heraldyx"
    echo "       kubectl -n agent-stack exec deploy/heraldyx -- /usr/local/bin/service --test-mail"
  fi
fi

# ---- 4 and 5. proof, not vibes ---------------------------------------------
tar -cz -C "$ROOT" verify.sh security-tests.sh lib/vouchryx-federation.sh lib/browser-seccomp.sh lib/dlp-unread.sh | sh_ "$FIRST" 'tar -xz -C /root/stack-k8s'
VERIFY_RC=0
SECTEST_RC=0
say "step 4/5: is it running"
sh_ "$FIRST" 'KUBECTL="/usr/local/bin/k3s kubectl" bash /root/stack-k8s/verify.sh' || VERIFY_RC=$?
say "step 5/5: is it contained"
sh_ "$FIRST" 'KUBECTL="/usr/local/bin/k3s kubectl" bash /root/stack-k8s/security-tests.sh' || SECTEST_RC=$?

# ---- 6. the way in ---------------------------------------------------------
# Last, because it is the only step that hands the operator something to use
# rather than something to read: a config file, a QR, and an address. The two
# names it needs were asked for at the top, before any of the above, so a
# missing DNS record cannot waste the fifteen minutes in between.
if [ "$WANT_TUNNEL" = 1 ]; then
  say "step 6: your way in"
  ( cd "$ROOT" && KUBECONFIG="$ROOT/kubeconfig.yaml" ./tunnel/up.sh ) \
    || die "the stack is up and verified; only the tunnel failed.
   Fix what it printed and re-run just that part:
       cd $ROOT && KUBECONFIG=./kubeconfig.yaml ./tunnel/up.sh"
  TUNNEL_DONE=1
fi

CONSOLE_NODE="$(k_ "-n agent-stack get pod -l app=genaryx-console -o jsonpath='{.items[0].spec.nodeName}'" 2>/dev/null || true)"
CONSOLE_IP="$(k_ "-n agent-stack get svc genaryx-console -o jsonpath='{.spec.clusterIP}'" 2>/dev/null || true)"

# ---- the operator account --------------------------------------------------
# Until one exists the console refuses EVERY sign-in, and says so only in its
# own log, so an install that stops here looks broken rather than unfinished.
# Generate one, set it, and print it once. Deliberately not stored anywhere:
# not in a Secret (which every cluster-admin can read), not in a file, not in
# this script's own output beyond the line below.
if [ -n "$CONSOLE_NODE" ]; then
  if k_ "-n agent-stack exec -i deploy/genaryx-console -- test -s /var/lib/stack/.taipan/genaryx-web/operator.json" >/dev/null 2>&1 \
     && [ "$CONSOLE_PASSWORD_CHOSEN" != 1 ]; then
    # An account is already here and nobody typed a new password, so the
    # existing one stands. Named, because "an account" is not enough: an
    # operator signing in has to know WHICH name, and the default in this
    # script has not always been the name a given cluster was set up with.
    # python3, not sed: the console image has it, and a sed expression does not
    # survive the layers of quoting between this shell, ssh, and `kubectl exec`.
    # Measured, not assumed: the sed form answered `Syntax error: "(" unexpected`.
    EXISTING_USER="$(k_ "-n agent-stack exec -i deploy/genaryx-console -- python3 -c \"import json;print(json.load(open('/var/lib/stack/.taipan/genaryx-web/operator.json'))['username'])\"" 2>/dev/null | tr -d '\r\n ' || true)"
    say "operator account already exists, left as is${EXISTING_USER:+ (username: $EXISTING_USER)}"
    CONSOLE_USER="${EXISTING_USER:-$CONSOLE_USER}"
  else
    # 28 characters of A-Za-z0-9 from lib/gen.sh: long enough that the Argon2id
    # hash behind it is not the weak link, and safe to paste anywhere. gen reads
    # a bounded 4096 bytes and cuts in bash, because `tr </dev/urandom | head -c N`
    # is a trap twice: under pipefail it ends the deploy here with 141 (GOTCHAS
    # 25), and with SIGPIPE ignored it never ends at all (GOTCHAS 125).
    if [ -n "$CONSOLE_PASSWORD" ]; then
      # Chosen at the top, before any of this ran. Never echoed back here: the
      # operator knows it, and printing it would put it in the scrollback and in
      # every screenshot of a successful install.
      #
      # It is APPLIED even when an account already exists. Asking somebody for a
      # password and then discarding it is worse than not asking: they spend the
      # next ten minutes typing it into a form that was never going to take it,
      # and the line that explains why scrolled past long ago. Typing one here is
      # an instruction, and this run is when it was given.
      CONSOLE_PASSWORD_CHOSEN=1
    else
      CONSOLE_PASSWORD="$(gen 28)" || die "could not generate an operator password; /dev/urandom is not readable."
    fi
    if printf '%s\n' "$CONSOLE_PASSWORD" | k_ "-n agent-stack exec -i deploy/genaryx-console -- /usr/local/bin/genaryx-web set-password --username $CONSOLE_USER" >/dev/null 2>&1; then
      say "operator '$CONSOLE_USER' created"
      # The console resolved "do I have an operator" at startup and does not
      # look again, so without this restart the account exists on disk and the
      # sign-in page still says the box has none (GOTCHAS.md item 50).
      rollout_restart k_ "-n agent-stack rollout restart deploy/genaryx-console" >/dev/null 2>&1 || true
      k_ "-n agent-stack rollout status deploy/genaryx-console --timeout=180s" >/dev/null 2>&1 || true
    else
      CONSOLE_PASSWORD=""
      say "could not set the operator password automatically; the command is printed below"
    fi
  fi
fi

# The tunnel has to land on the node running the console pod, so resolve that
# node's real address here rather than leaving the reader to map a Kubernetes
# node name onto an ssh target.
CONSOLE_ADDR=""
if [ -n "$CONSOLE_NODE" ]; then
  CONSOLE_ADDR="$(k_ "get node $CONSOLE_NODE -o jsonpath='{.status.addresses[?(@.type==\"ExternalIP\")].address}'" 2>/dev/null || true)"
  [ -n "$CONSOLE_ADDR" ] || CONSOLE_ADDR="$(k_ "get node $CONSOLE_NODE -o jsonpath='{.status.addresses[?(@.type==\"InternalIP\")].address}'" 2>/dev/null || true)"
fi

# Built here rather than inside the final heredoc: three states, and a
# conditional that long inside `cat <<EOF` is unreadable and easy to break.
#
# printf, not `$(cat <<INNER ... INNER)`. An APOSTROPHE inside a heredoc that
# sits inside a command substitution breaks bash outright:
#
#   unexpected EOF while looking for matching `''
#
# on a file whose quoting is correct. The word "operator's" was enough. See
# GOTCHAS.md item 63.
#
# The third state is the point of all this. A password the operator TYPED is
# not repeated back: they already have it, and printing it would leave it in
# this scrollback and in every screenshot anyone takes of a successful install.
RESET_CMD="      ssh root@$FIRST \"/usr/local/bin/k3s kubectl -n agent-stack exec -i deploy/genaryx-console -- \\\\
        /usr/local/bin/genaryx-web set-password --username $CONSOLE_USER\""

if [ "$CONSOLE_PASSWORD_CHOSEN" = 1 ]; then
  printf -v SIGNIN_BLOCK '%s\n\n%s\n%s\n\n%s\n%s\n\n%s\n\n%s\n' \
    "  Your console sign-in:" \
    "      user      $CONSOLE_USER" \
    "      password  the one you typed at the start" \
    "  Not repeated here on purpose: you have it already, and printing it would" \
    "  leave it in this scrollback and in any screenshot of this run." \
    "  Change it whenever you like, and enrol a passkey once you are in:" \
    "$RESET_CMD"
elif [ -n "$CONSOLE_PASSWORD" ]; then
  printf -v SIGNIN_BLOCK '%s\n\n%s\n%s\n\n%s\n\n%s\n' \
    "  Your console sign-in, shown once and stored nowhere:" \
    "      user      $CONSOLE_USER" \
    "      password  $CONSOLE_PASSWORD" \
    "  Change it whenever you like, and enrol a passkey once you are in:" \
    "$RESET_CMD"
else
  printf -v SIGNIN_BLOCK '%s\n%s\n\n%s\n' \
    "  Set the operator password (read from stdin, stored as an Argon2id hash)." \
    "  Until one exists the console refuses every sign-in:" \
    "$RESET_CMD"
fi

# The last thing an operator reads must not contradict what they were just
# handed. Step 6 gives them a WireGuard config, a QR and an address; telling
# them in the next breath to set up an ssh -L instead is how a reader decides
# the tooling does not know what it is doing.
if [ "$TUNNEL_DONE" = 1 ]; then
  printf -v WAY_IN '%s\n%s\n' \
    "  Your way in is the tunnel above: import that .conf, connect, then open" \
    "  the console. There is no public entry point, by design."
else
  printf -v WAY_IN '%s\n%s\n%s\n\n%s\n%s\n' \
    "  Reach the console over YOUR tunnel. There is no public entry point by" \
    "  design, and the tunnel has to land on the node running the console pod" \
    "  (GOTCHAS.md item 13)${CONSOLE_NODE:+, currently $CONSOLE_NODE}:" \
    "      ssh -L 17420:${CONSOLE_IP:-<console-clusterIP>}:7420 root@${CONSOLE_ADDR:-<the address of that node>}" \
    "      open http://localhost:17420"
fi

# CLAUDE.md invariant 88: the two proofs keep their exit codes. Everything after them still runs (an
# operator needs the way in to fix what failed), but the summary names what failed and the deploy
# exits non-zero, so a red verify.sh or security-tests.sh is not a green deploy.
PROOF_FAILED_BLOCK=""
DONE_HEADLINE="Done."
if [ "$VERIFY_RC" -ne 0 ] || [ "$SECTEST_RC" -ne 0 ]; then
  DONE_HEADLINE="Finished, but this deploy ends RED: a check failed."
  PROOF_FAILED_BLOCK=$'\n'
  [ "$VERIFY_RC" -eq 0 ] || PROOF_FAILED_BLOCK="${PROOF_FAILED_BLOCK}  FAILED  verify.sh (is it running), exit $VERIFY_RC"$'\n'
  [ "$SECTEST_RC" -eq 0 ] || PROOF_FAILED_BLOCK="${PROOF_FAILED_BLOCK}  FAILED  security-tests.sh (is it contained), exit $SECTEST_RC"$'\n'
  PROOF_FAILED_BLOCK="${PROOF_FAILED_BLOCK}  Read the lines above, fix what they name, and re-run the check (command below).
  This script exits non-zero because of it.
"
fi

cat <<EOF

$(printf '\033[1m')${DONE_HEADLINE}$(printf '\033[0m')
${PROOF_FAILED_BLOCK}
${SIGNIN_BLOCK}
${WAY_IN}
  Re-check any time:

      ssh root@$FIRST 'KUBECTL="/usr/local/bin/k3s kubectl" bash /root/stack-k8s/verify.sh --freeze'
      ssh root@$FIRST 'KUBECTL="/usr/local/bin/k3s kubectl" bash /root/stack-k8s/security-tests.sh'

  A public entry point is a separate, metered decision:
  kubectl apply -f manifests/50-loadbalancer.yaml, and read its header first.
EOF
# Where the agents' key is and what an agent sends now; the key itself is not printed.
identity_mint_note "$ROOT/agent-keys"
# CLAUDE.md invariant 88: a deploy whose own proof failed ends red, after everything the operator
# needs (the way in, the re-check commands, the key note) has been printed.
if [ "$VERIFY_RC" -ne 0 ] || [ "$SECTEST_RC" -ne 0 ]; then
  EXPLAINED=1
  exit 1
fi
