#!/usr/bin/env bash
# One command, bare GCE instances to a governed agent stack.
#
#   ./deploy-gcp.sh --servers 1.2.3.4,1.2.3.5,1.2.3.6 --agents 1.2.3.7,1.2.3.8
#
# The GCP counterpart of ../aws/deploy-aws.sh and ../../deploy.sh. Same five
# steps, same proofs:
#
#   1. install-gcp.sh    the cluster: k3s with secrets encrypted at rest,
#                        Calico so NetworkPolicy is real, Longhorn with an RWX
#                        class, the cloud controller narrowed to load balancers
#   2. sources + images  clones the stack's repos onto ONE node and builds them
#                        THERE, then distributes over the private network
#   3. manifests         kubectl apply -k, then waits for every rollout
#   4. verify.sh         proves the stack is running
#   5. security-tests.sh proves it is contained
#
# Step 2 is why the machine running this script stays light: no Docker here, no
# source tree here, no large checkout.
#
# The stack needs NO credentials: every image it runs is public, pinned by tag and
# digest and pulled by the kubelet, the Genaryx console included
# (ghcr.io/taipanbox/genaryx since stack-k8s 1.19.0, built and signed by genaryx's own
# release workflow). Nothing builds the console here any more.
#
# `--with-bedrock` with `--bedrock-key-file <path>` runs the Bedrock door, off by default: a second tokenfuse
# gateway on the OpenAI wire in front of Amazon Bedrock (eu-central-1), every hardened setting of the first,
# client keys and a FOCUS folder of its own. The key file becomes the Secret gateway-bedrock-upstream-key once,
# on stdin; a re-run keeps it. A run without the flag removes a door an earlier run left. lib/bedrock-door.sh,
# CLAUDE.md invariant 100.
# `--anthropic-key-file <path>` gives the gateway its provider key: the one file the
# gateway reads, made into the Secret gateway-upstream-key on the node, on stdin, once. The
# console and the agents never hold a provider key (CLAUDE.md invariant 53). Given with it,
# the console keeps its configured model (claude-haiku-4-5) through the same gateway. A larger model is applied by hand (manifests/55-copilot-cloud.yaml); it is
# METERED on that key's account. `--copilot-key-file`
# is the same flag under its older name.
#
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
# manifests are applied, which is the only place it survives: `apply -k`
# reverts the keys the manifest declares and leaves the ones an operator
# added, so a domain patched by hand goes back to the placeholder on the
# next run and every event the cluster writes is then refused as foreign.
#
# `--with-finops` additionally builds and applies CostCrew, the finops plane:
# the bill, worked by a crew of agents. It is off by default because it is a
# whole plane somebody may not want, not because it is dangerous. The half of
# it that CAN spend on a model account runs on its schedule, bounded by
# --costcrew-ceiling and the console's cadence switch; see manifests/49-costcrew.yaml.
#
# `--with-typed` additionally applies typryx, the typed-answer plane: it answers a
# typed question (a choice, a score, a yes or no) with a probability, and
# scores those probabilities against truths recorded later. Off by
# default for the same reason `--with-finops` is: a whole plane somebody may
# simply not want. Nothing it does spends money by default (its backend is `stub`,
# free and making no outbound call, unless `--typed-mode` below chooses another);
# see manifests/51-typryx.yaml for its door key. The same flag also applies
# tokenfuse's MCP broker in front of it (manifests/52-tokenfuse-mcp-broker.yaml).
# The two Secrets their doors read are minted when absent and kept when present
# (typed/mode.sh door-secrets); how to read them is printed, never the values.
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

SERVERS=""; AGENTS=""
SSH_KEY="${SSH_KEY:-$HOME/.ssh/stack-k8s-gcp}"
SSH_USER="${SSH_USER:-ubuntu}"
# The provider key the gateway holds (CLAUDE.md invariant 53); a file, never a value.
ANTHROPIC_KEY_FILE="${ANTHROPIC_KEY_FILE:-}"
# The Bedrock door (CLAUDE.md invariant 100, lib/bedrock-door.sh), off unless 1. The key is a file, never a value.
WITH_BEDROCK="${WITH_BEDROCK:-}"
BEDROCK_KEY_FILE="${BEDROCK_KEY_FILE:-}"
# Notifications, the same three questions the other two deploy scripts ask.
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
# Where the operator opens their own console. The link in the mail goes here
# and nowhere else, and the default is what this script's own closing screen
# tells them to run.
ALERT_CONSOLE_DEFAULT="http://localhost:17420"
ALERT_CONSOLE_URL="${ALERT_CONSOLE_URL:-}"
# The finops plane, off by default. It is a whole plane somebody may simply not
# want, and the half of it that can spend money runs only once cadence is on and a
# ceiling is set (--costcrew-ceiling), so the flag carries the plane and the spending
# stays off until then. See manifests/49-costcrew.yaml.
WITH_FINOPS="${WITH_FINOPS:-0}"
# The typed-answer plane, off by default: a whole plane somebody may simply
# not want. Unlike WITH_FINOPS nothing behind it can spend money.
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
# The record plane's trust domain. Empty leaves 00-base.yaml's `set-me.invalid`
# in place, the right default and, measured 2026-09-13, NOT loud by itself:
# verify.sh is what makes the placeholder red (GOTCHAS 90); see where it is used.
TRUST_DOMAIN="${TRUST_DOMAIN:-}"
# The ceiling on the budget one run may carry (tokenfuse v1.5.0, invariant 73; CLAUDE.md
# invariant 28). Empty leaves 10-planes.yaml's 5.00, the gateway's own built-in run budget.
# Set, it is checked by budget/ceiling.sh before anything is installed and applied AFTER
# the kustomization, the only position where it sticks (the same rule as the trust domain).
RUN_BUDGET_CEILING="${RUN_BUDGET_CEILING:-}"
# The CostCrew run ceiling, COSTCREW_CEILING in stack-wiring (CLAUDE.md invariant 66). No default ships.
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
# The PII scanners' mode on the gateway (TOKENFUSE_DLP_PII) and the MCP broker
# (TOKENFUSE_MCP_DLP_PII), CLAUDE.md invariant 38. Empty leaves each manifest's shadow. Set, it is
# checked by pii/mode.sh before anything is installed and applied AFTER the kustomization and the
# typed render, the only position where it sticks (the same rule as the firewall).
PII_MODE="${PII_MODE:-}"
# The file of countries (CLAUDE.md invariant 38, lib/pii-config.sh). Empty keeps what the cluster has, none until one is given.
PII_CONFIG="${PII_CONFIG:-}"
# Files no scanner reads (CLAUDE.md invariant 118, lib/dlp-unread.sh). Empty keeps what the cluster has.
TOKENFUSE_DLP_UNREAD="${TOKENFUSE_DLP_UNREAD:-}"
# Build tokenfuse, trailryx and costcrew on a node instead of pulling them.
#
# Off, since 2026-09-01, because all three are published and pinned in the
# manifests. It exists for the two cases a registry does not serve, which are
# the same two BUILD_PLANES names in ../../build.sh: testing a change that is
# not released yet, and a cluster whose nodes cannot reach ghcr.io. It builds
# them at :dev, which the manifests no longer reference, so using it also
# means editing an image line or patching the deployment.
BUILD_FROM_SOURCE="${BUILD_FROM_SOURCE:-0}"
SKIP_INSTALL=0; SKIP_IMAGES=0

while [ $# -gt 0 ]; do
  case "$1" in
    --servers)       SERVERS="$2"; shift 2 ;;
    --agents)        AGENTS="$2"; shift 2 ;;
    --ssh-key)       SSH_KEY="$2"; shift 2 ;;
    --anthropic-key-file) ANTHROPIC_KEY_FILE="$2"; shift 2 ;;
    --with-bedrock) WITH_BEDROCK=1; shift ;;
    --bedrock-key-file) BEDROCK_KEY_FILE="$2"; shift 2 ;;
    --copilot-key-file) ANTHROPIC_KEY_FILE="$2"; shift 2 ;;
    --alert-to)      ALERT_TO="$2"; ALERT_ASKED=1; shift 2 ;;
    --no-alerts)     ALERT_TO=""; ALERT_ASKED=1; shift ;;
    --smtp-host)     SMTP_HOST="$2"; shift 2 ;;
    --smtp-from)     SMTP_FROM="$2"; shift 2 ;;
    --smtp-user)     SMTP_USER="$2"; shift 2 ;;
    --console-url)   ALERT_CONSOLE_URL="$2"; shift 2 ;;
    --with-finops)   WITH_FINOPS=1; shift ;;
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
    --trust-domain)  TRUST_DOMAIN="$2"; shift 2 ;;
    --run-budget-ceiling) RUN_BUDGET_CEILING="$2"; shift 2 ;;
    --costcrew-ceiling)   COSTCREW_CEILING_ARG="$2"; shift 2 ;;
    --without-keyryx)     KEYRYX_INSTALL=0; shift ;;
    --firewall) FIREWALL_MODE="$2"; shift 2 ;;
    --tool-hold) TOOL_HOLD="$2"; shift 2 ;;
    --pii-mode) PII_MODE="$2"; shift 2 ;;
    --pii-config) PII_CONFIG="$2"; shift 2 ;;
    --dlp-unread) TOKENFUSE_DLP_UNREAD="$2"; shift 2 ;;
    --skip-install)  SKIP_INSTALL=1; shift ;;
    --skip-images)   SKIP_IMAGES=1; shift ;;
    # The header block, found rather than counted.
    #
    # It was a hardcoded line range twice, and drifted twice: first past
    # --copilot-key-file, then past --trust-domain, each time leaving a
    # real flag documented in a comment nobody prints. A range that has to
    # be updated whenever the header grows is a range that will not be.
    -h|--help)
      end=$(grep -n '^set -euo pipefail' "$0" | head -1 | cut -d: -f1)
      sed -n "2,$((end - 1))p" "$0" | sed -E 's/^# ?//'; exit 0 ;;
    *) echo "unknown flag: $1" >&2; exit 1 ;;
  esac
done
[ -n "$SERVERS" ] || { echo "--servers is required (comma-separated public IPs)" >&2; exit 1; }

ask_alerts() {
  # Asked before anything is built, for the reason the Hetzner script gives:
  # everything an operator must decide is decided before fifteen minutes of
  # installing, not after. Blank is a real answer and the default one.
  [ "$ALERT_ASKED" = 0 ] && [ -z "$ALERT_TO" ] || return 0
  { exec 4<>/dev/tty; } 2>/dev/null || {
    echo "   no terminal to ask on: SKIPPING notifications. Pass --alert-to and"
    echo "   --smtp-host, or apply manifests/45-heraldyx.yaml yourself later."
    return 0
  }
  cat >&4 <<'TXT'

   Notifications. This box can write to you when one of your own agents
   crosses a line: a budget gone, a policy denial, a run killed, an agent
   behaving unlike itself. The mail comes from this box, and it carries a
   link into this console, never a button that acts.

   Mail is the only thing in this deployment that reaches outside the
   cluster, so answering this grants exactly one pod exactly one way out,
   on the mail ports and nowhere else.

   Leave the address blank for no notifications. Nothing is installed then.

TXT
  printf '   address for alerts, several separated by commas (blank = none): ' >&4
  IFS= read -r ans <&4 || ans=""
  ALERT_TO="$(printf '%s' "$ans" | tr -d '[:space:]')"
  if [ -n "$ALERT_TO" ]; then
    while [ -z "$SMTP_HOST" ]; do
      printf '   mail server as host:port (e.g. smtp.example.com:587): ' >&4
      IFS= read -r ans <&4 || ans=""
      ans="$(printf '%s' "$ans" | tr -d '[:space:]')"
      case "$ans" in
        "")  printf '   without one, this box has nothing to hand the mail to.\n' >&4 ;;
        *:*) SMTP_HOST="$ans" ;;
        *)   printf '   needs a port too: %s:587 for submission, :465 for implicit TLS.\n' "$ans" >&4 ;;
      esac
    done
    printf '   sender address [%s]: ' "$ALERT_TO" >&4
    IFS= read -r ans <&4 || ans=""
    ans="$(printf '%s' "$ans" | tr -d '[:space:]')"
    SMTP_FROM="${ans:-$ALERT_TO}"
    printf '   username (blank = server wants no authentication): ' >&4
    IFS= read -r ans <&4 || ans=""
    SMTP_USER="$(printf '%s' "$ans" | tr -d '[:space:]')"
    if [ -n "$SMTP_USER" ]; then
      printf '   password: ' >&4
      IFS= read -rs SMTP_PASS <&4 || SMTP_PASS=""; printf '\n' >&4
    fi
    cat >&4 <<'TXT'

   Last one. Where do YOU open this console? The mail carries a link there
   and nowhere else, so the answer has to be the entry point you actually
   use: this cluster has none that is public, by design.

   That privacy is the point rather than a limitation. A link that only
   resolves once you are on your own tunnel is worth nothing to anyone else
   who reads, forwards or intercepts the message.

   This install hands you an SSH tunnel that lands the console on
   http://localhost:17420. If you reach the cluster over WireGuard or your
   own VPN instead, give that address.

TXT
    printf '   console address [%s]: ' "${ALERT_CONSOLE_URL:-$ALERT_CONSOLE_DEFAULT}" >&4
    IFS= read -r ans <&4 || ans=""
    ans="$(printf '%s' "$ans" | tr -d '[:space:]')"
    ALERT_CONSOLE_URL="${ans:-${ALERT_CONSOLE_URL:-$ALERT_CONSOLE_DEFAULT}}"
  fi
  exec 4>&-
}

install_alerts() {
  [ -n "$ALERT_TO" ] || return 0
  say "notifications"
  # Piped over stdin, never passed as an argument: `k_` interpolates what it is
  # given into a shell command line on the node, where a mail password would sit
  # in `ps`. Base64 for a second reason: a password with a quote or a colon in it
  # breaks the YAML it travels in.
  b64_() { printf '%s' "$1" | base64 | tr -d '\n'; }
  {
    printf 'apiVersion: v1\nkind: Secret\nmetadata:\n  name: heraldyx-mail\n  namespace: agent-stack\ntype: Opaque\ndata:\n'
    printf '  HERALDYX_TO: %s\n'        "$(b64_ "$ALERT_TO")"
    printf '  HERALDYX_SMTP_HOST: %s\n' "$(b64_ "$SMTP_HOST")"
    printf '  HERALDYX_SMTP_FROM: %s\n' "$(b64_ "$SMTP_FROM")"
    if [ -n "$HERALDYX_SMTP_TLS" ]; then printf '  HERALDYX_SMTP_TLS: %s\n' "$(b64_ "$HERALDYX_SMTP_TLS")"; fi
    printf '  HERALDYX_BOX: %s\n'       "$(b64_ "gcp")"
    if [ -n "$SMTP_USER" ]; then printf '  HERALDYX_SMTP_USER: %s\n' "$(b64_ "$SMTP_USER")"; fi
    if [ -n "$SMTP_PASS" ]; then printf '  HERALDYX_SMTP_PASS: %s\n' "$(b64_ "$SMTP_PASS")"; fi
    # The operator's own entry point, asked for rather than guessed. This used
    # to be omitted on the cloud paths, on the reasoning that a cluster with no
    # tunnel plane has no name a browser could resolve. It was wrong twice: the
    # install hands out an SSH tunnel two screens further down, and an operator
    # on WireGuard or a corporate VPN has a name we could never have derived.
    # An alert with no coordinate is the feature missing its point.
    if [ -n "$ALERT_CONSOLE_URL" ]; then printf '  HERALDYX_CONSOLE_URL: %s\n' "$(b64_ "$ALERT_CONSOLE_URL")"; fi
  } | k_ "-n agent-stack apply -f -" >/dev/null \
    || die "the stack is up; only the notification Secret failed to apply."
  SMTP_PASS=""

  k_ "apply -f /root/stack-k8s/manifests/45-heraldyx.yaml" >/dev/null \
    || die "the stack is up; only the notifier failed to apply."
  k_ "-n agent-stack rollout status deploy/heraldyx --timeout=180s" || true
  # heraldyx is applied after the Keyryx settle, so its findings patch goes on here (CLAUDE.md invariant 75):
  # a fresh apply of 45-heraldyx.yaml puts HERALDYX_EVENTS back to the bus alone.
  if [ "$KEYRYX_INSTALL" = 1 ]; then
    keyryx_patch_reader heraldyx heraldyx-findings-patch.yaml
  fi

  if k_ "-n agent-stack exec deploy/heraldyx -- /usr/local/bin/service --test-mail" 2>&1 | sed 's/^/   /'; then
    echo "   if that message does not arrive, the address or the server is wrong,"
    echo "   and nothing else in this install depends on it."
  else
    echo "   the test message did NOT go out. The stack is fine and unaffected."
    echo "       kubectl -n agent-stack logs deploy/heraldyx"
  fi
}

say() { printf '\n\033[1m>> %s\033[0m\n' "$*"; }
die() { EXPLAINED=1; printf '\n!! %s\n' "$*" >&2; exit 1; }
EXPLAINED=0

trap 'rc=$?; { [ $rc -eq 0 ] || [ "${EXPLAINED:-0}" = 1 ]; } && exit $rc
      printf "\n!! deploy-gcp.sh stopped at line %s (exit %s)\n" "$LINENO" "$rc" >&2
      [ $rc -eq 141 ] && printf "   exit 141 is SIGPIPE: a pipeline ended early. This is a bug in the script, please report it.\n" >&2
      printf "   Re-running is safe: every step here is idempotent.\n" >&2
      printf "   The cluster bills while you debug: ./cost-live.sh, and ./teardown.sh stops it.\n" >&2
      exit $rc' EXIT

IFS=',' read -r -a SERVER_LIST <<< "$SERVERS"
AGENT_LIST=(); [ -n "$AGENTS" ] && IFS=',' read -r -a AGENT_LIST <<< "$AGENTS"
ALL_NODES=("${SERVER_LIST[@]}" ${AGENT_LIST[@]+"${AGENT_LIST[@]}"})
FIRST="${SERVER_LIST[0]}"
BUILDER="${ALL_NODES[${#ALL_NODES[@]}-1]}"

# Replaced below, once the host keys are known (CLAUDE.md invariant 61).
SSH_OPTS=(-o StrictHostKeyChecking=yes -o BatchMode=yes -o ConnectTimeout=20)
[ -n "$SSH_KEY" ] && SSH_OPTS+=(-i "$SSH_KEY")
sh_() { ssh "${SSH_OPTS[@]}" "$SSH_USER@$1" "${@:2}"; }
su_() { ssh "${SSH_OPTS[@]}" "$SSH_USER@$1" "sudo ${*:2}"; }
k_()  { su_ "$FIRST" "/usr/local/bin/k3s kubectl $*"; }

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")/../.." && pwd)"
[ -d "$ROOT/manifests" ] || die "no manifests/ above this script. Run it from a checkout of stack-k8s."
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
say "using this checkout: $ROOT"

# Same reason as install-gcp.sh section 0: a rebuilt cluster is very likely to be
# handed the previous one's public addresses, and ssh refuses an address whose
# host key changed. Done here too because this script ssh's directly, and with
# --skip-install it never reaches the other one.
for n in "${ALL_NODES[@]}"; do
  ssh-keygen -R "$n" >/dev/null 2>&1 || true
done

# CLAUDE.md invariant 61: the host keys come from the GCE guest attribute API, before the first
# connection, and every connection from here is strict against that file.
# accept-new is not used: it would accept whatever the first connection offered.
. ""$ROOT"/lib/hostkeys.sh"
KNOWN_HOSTS_RUN="$(mktemp "${TMPDIR:-/tmp}/stack-k8s-known-hosts.XXXXXX")" || die "could not create a known_hosts file"
hostkeys_populate_gcp "$KNOWN_HOSTS_RUN" "${ALL_NODES[@]}" \
  || die "could not verify the SSH host keys of every node, so no node was connected to. The line above says which one and why."
SSH_OPTS=(-o StrictHostKeyChecking=yes -o "UserKnownHostsFile=$KNOWN_HOSTS_RUN" -o ConnectTimeout=20 -o BatchMode=yes)
[ -n "$SSH_KEY" ] && SSH_OPTS+=(-i "$SSH_KEY")
echo "   $(wc -l < "$KNOWN_HOSTS_RUN" | tr -d ' ') host key line(s) for ${#ALL_NODES[@]} node(s), in $KNOWN_HOSTS_RUN"

# Asked before anything is created or built.
ask_alerts

# ---- 1. the cluster ---------------------------------------------------------
if [ "$SKIP_INSTALL" = 1 ]; then
  say "skipping install-gcp.sh (--skip-install)"
else
  say "step 1/5: the cluster"
  bash "$(dirname "${BASH_SOURCE[0]:-$0}")/install-gcp.sh" \
    --servers "$SERVERS" ${AGENTS:+--agents "$AGENTS"} --ssh-key "$SSH_KEY"
fi

# ---- 2. sources and images --------------------------------------------------
# Cloned only with BUILD_FROM_SOURCE=1, because something on the node then
# BUILDS from them: tokenfuse for its own image, costcrew with --with-finops.
# The console is pulled since stack-k8s 1.19.0 (ghcr.io/taipanbox/genaryx, built
# and signed by genaryx's own release workflow), so neither its source nor the
# four tools it bundles are cloned here any more.
#
# wardryx, idryx and heraldyx are gone from this list on purpose: their images
# are pulled from ghcr.io now, so cloning their source on the node would be
# fetching something nothing reads. Their policy and config come from the
# manifests, not from their repositories.
# trailryx is on this list from 2026-09-01, and its absence was not cosmetic.
# 40-routines-and-secrets.yaml applies the record-seal CronJob on every cloud,
# and until the manifests pinned the published trailryx-node image, that CronJob
# ran `stack/trailryx:dev`, which nothing here ever built. So on GCP and AWS the
# record plane could never seal anything: the image did not exist on any node. The Hetzner deploy.sh had it and these two did not, which
# is why it went unnoticed. Measured on a live GCP cluster, the seal job came up
# `image can't be pulled`, and it only ever fires at 05:27, so the first symptom
# an operator would get is an empty record and no alert about it.
#
# It is BUILT here, as deploy.sh builds it, from the checkout. The manifests now
# pull the published trailryx-node image, which carries both sealing binaries,
# so this build is not what the CronJob runs (images/trailryx.Dockerfile).
#
# costcrew joins the list only with --with-finops, for the same reason its
# manifest is not in the kustomization: a deployment that clones and builds a
# plane nobody applied is paying for it in build minutes and node disk to leave
# it sitting there.
# tokenfuse, trailryx and costcrew left this list on 2026-09-01, when the
# manifests started pulling them from ghcr.io by pinned tag. Cloning source
# nothing builds is fetching something nothing reads.
OPEN_REPOS=""
[ "$BUILD_FROM_SOURCE" = 1 ] && OPEN_REPOS="tokenfuse"
[ "$BUILD_FROM_SOURCE" = 1 ] && [ "$WITH_FINOPS" = 1 ] && OPEN_REPOS="$OPEN_REPOS costcrew"
# Nothing is built here any more, and this whole step is the one that took the
# time. Every image the manifests name is published and pinned, so the kubelet
# pulls them and this machine does not clone, build, save, stream or import
# anything at all.
#
# Measured on a live GCP cluster 2026-09-01: with only the console still built
# here, a deploy took 17m16s and almost all of it was that build. What is left
# once it is pulled too is k3s, the manifests and the two test suites.
#
# BUILD_FROM_SOURCE=1 brings the whole step back, for the two cases a registry
# does not serve: a change that is not released yet, and a cluster whose nodes
# cannot reach ghcr.io. It builds at :dev, which the manifests no longer name,
# so using it also means editing an image line or patching the deployment.
if [ "$SKIP_IMAGES" = 1 ] || [ "$BUILD_FROM_SOURCE" != 1 ]; then
  if [ "$SKIP_IMAGES" = 1 ]; then
    say "skipping the image build (--skip-images)"
  else
    say "step 2/5: nothing to build, every image is published and pinned"
    echo "   set BUILD_FROM_SOURCE=1 to build on a node instead"
  fi
else
  say "step 2/5: sources and images on $BUILDER"
  su_ "$BUILDER" 'sh -c "set -e
    export DEBIAN_FRONTEND=noninteractive
    command -v docker >/dev/null || { apt-get update -qq && apt-get install -y -qq docker.io git >/dev/null; }
    command -v git >/dev/null || apt-get install -y -qq git >/dev/null
    systemctl enable --now docker >/dev/null 2>&1 || true
    mkdir -p /root/src"'

  tar -cz -C "$ROOT" images manifests | su_ "$BUILDER" 'sh -c "mkdir -p /root/src/stack-k8s && tar -xz -C /root/src/stack-k8s"'

  for r in $OPEN_REPOS; do
    builder_source su_ "$BUILDER" "$r"
  done


  # The five Go planes are NOT built here any more: they are published, pinned
  # by version in the manifests, and pulled by the kubelet from
  # ghcr.io/taipanbox/{wardryx,idryx,qryx,mockryx,heraldyx}. That removes the
  # slowest and most fragile part of a first install, and two of the defects a
  # live run found on 2026-08-02 lived in that build path rather than in any
  # service. What nobody builds, nobody breaks.
  #
  # This step runs only because BUILD_FROM_SOURCE=1 was asked for. Everything
  # built below is published and pinned; the reason to build it anyway is a
  # change that is not released yet, or nodes that cannot reach ghcr.io.
  #
  # The trade is that every node needs to reach ghcr.io. These nodes already
  # reach the internet for k3s, Longhorn and Calico, so this adds a host to
  # that list rather than a requirement.
  say "building from source at :dev"
  su_ "$BUILDER" "sh -c \"set -e
    cd /root/src
    if [ '$BUILD_FROM_SOURCE' = '1' ]; then
      docker build -q -f stack-k8s/images/tokenfuse.Dockerfile -t stack/tokenfuse:dev ./tokenfuse >/dev/null
      echo '   built stack/tokenfuse:dev'
    fi
    if [ '$WITH_FINOPS' = '1' ] && [ '$BUILD_FROM_SOURCE' = '1' ]; then
      docker build -q -f costcrew/Dockerfile -t stack/costcrew:dev ./costcrew >/dev/null
      echo '   built stack/costcrew:dev'
    fi\""

  # ---- distributing the images -------------------------------------------
  # Over the PRIVATE network, for the same reason as on AWS: pulling 1.5 GB of
  # images down to the operator's laptop and pushing them back would leave the
  # cloud and re-enter it, and egress from GCP to western Europe is USD
  # 0.12/GiB with no free allowance at all. AWS at least gives 100 GB a month.
  #
  # A throwaway keypair is generated ON the builder, its public half is added to
  # the other nodes by this script, the images move over the private network,
  # and the key is removed at the end.
  say "distributing images over the private network"
  DIST_PUB="$(su_ "$BUILDER" 'sh -c "test -f /root/.ssh/stack-distribute || ssh-keygen -t ed25519 -N \"\" -q -f /root/.ssh/stack-distribute; cat /root/.ssh/stack-distribute.pub"')"
  [ -n "$DIST_PUB" ] || die "could not prepare the distribution key on the builder"

  PRIVS=""
  PEER_PAIRS=()
  for n in "${ALL_NODES[@]}"; do
    [ "$n" = "$BUILDER" ] && continue
    p="$(su_ "$n" "curl -sf -H 'Metadata-Flavor: Google' --max-time 5 http://metadata.google.internal/computeMetadata/v1/instance/network-interfaces/0/ip")"
    [ -n "$p" ] || die "could not read the private address of $n"
    PRIVS="$PRIVS $p"
    PEER_PAIRS+=("$n" "$p")
    sh_ "$n" "mkdir -p ~/.ssh && chmod 700 ~/.ssh && grep -qF '$DIST_PUB' ~/.ssh/authorized_keys 2>/dev/null || printf '%s\n' '$DIST_PUB' >> ~/.ssh/authorized_keys"
  done

  # The builder reaches each peer at its PRIVATE address and checks the key it finds there
  # against the key this script verified before its first connection (CLAUDE.md invariant 61).
  # The peer file names every node by its public and its private address, with the same
  # verified key, and it is written over the verified connection before the builder's first
  # ssh to a peer. A node the builder cannot be checked against is refused here, not later.
  . "$ROOT/lib/hostkeys.sh"
  PEERS_TMP="$(mktemp "${TMPDIR:-/tmp}/stack-k8s-peers.XXXXXX")" || die "could not create the peer file"
  hostkeys_peer_file "$PEERS_TMP" "$KNOWN_HOSTS_RUN" ${PEER_PAIRS[@]+"${PEER_PAIRS[@]}"} \
    || die "could not build the builder's peer file from the verified keys: nothing was distributed"
  su_ "$BUILDER" 'sh -c "umask 077; mkdir -p /root/.ssh && cat > /root/.ssh/stack-known-hosts && chmod 0600 /root/.ssh/stack-known-hosts"' < "$PEERS_TMP" \
    || die "could not write /root/.ssh/stack-known-hosts on the builder: nothing was distributed"
  rm -f "$PEERS_TMP"

  # Only what was actually built here goes over the private network. The
  # pulled ones are the kubelet's business and never touch this path, which
  # is the whole saving: this used to distribute every image on every
  # install, and only what BUILD_FROM_SOURCE=1 built is left.
  IMAGES=""
  [ "$BUILD_FROM_SOURCE" = 1 ] && IMAGES="stack/tokenfuse:dev"
  [ "$BUILD_FROM_SOURCE" = 1 ] && [ "$WITH_FINOPS" = 1 ] && IMAGES="$IMAGES stack/costcrew:dev"
  su_ "$BUILDER" "sh -c \"for img in $IMAGES; do
      docker save \\\$img | k3s ctr images import - >/dev/null 2>&1 && echo '   '\\\$img' -> builder' || echo '   '\\\$img' -> builder FAILED'
      for p in $PRIVS; do
        docker save \\\$img | ssh -i /root/.ssh/stack-distribute -o BatchMode=yes -o StrictHostKeyChecking=yes -o UserKnownHostsFile=/root/.ssh/stack-known-hosts $SSH_USER@\\\$p 'sudo k3s ctr images import -' >/dev/null 2>&1 \
          && echo '   '\\\$img' -> '\\\$p || echo '   '\\\$img' -> '\\\$p' FAILED'
      done
    done\""

  # Rewritten THROUGH the file rather than over it, and never with nothing.
  #
  # `> new && mv new authorized_keys` replaces the inode, so the operator's key
  # file comes back with whatever mode and owner the shell's umask handed the
  # temporary. sshd is strict about that file by design and answers a bad mode
  # with `Permission denied (publickey)`: a completed handshake, a rejected key,
  # and no hint that the file it just refused is one this script wrote.
  #
  # On 2026-08-27 the operator lost ssh to exactly the nodes this loop touches,
  # and kept it on the builder, which the loop skips. The cluster stayed green
  # throughout, so nothing alerted; the deploy failed four steps later on a
  # connection it had broken itself. A reboot restored access, which fits: the
  # GCE guest agent rebuilds this file from instance metadata at boot.
  # See cloud/gcp/evidence/range-2026-08-27/FINDINGS.md, F1.
  #
  # `cat tmp > ak` keeps the original file, its mode and its owner. The `-s`
  # test is the other half and matters more: if the filter ever produced an
  # empty result, writing it would remove the operator's own key and lock
  # everyone out of a running cluster permanently. Doing nothing is always the
  # better failure here.
  say "removing the distribution key"
  for n in "${ALL_NODES[@]}"; do
    [ "$n" = "$BUILDER" ] && continue
    sh_ "$n" "grep -vF '$DIST_PUB' ~/.ssh/authorized_keys > ~/.ssh/authorized_keys.new 2>/dev/null; if [ -s ~/.ssh/authorized_keys.new ]; then cat ~/.ssh/authorized_keys.new > ~/.ssh/authorized_keys; fi; rm -f ~/.ssh/authorized_keys.new" || true
  done

  # And then prove it, because the failure above was silent for four steps.
  # This is the cheapest possible check and it is the one that was missing.
  for n in "${ALL_NODES[@]}"; do
    sh_ "$n" true >/dev/null 2>&1 || die "the operator can no longer ssh to $n, and this step is what touched its keys.
   A reboot of that node restores access (the guest agent rebuilds
   authorized_keys from instance metadata), and the deploy can be re-run:
   every step here is idempotent. See FINDINGS.md F1 for the measured case."
  done
  su_ "$BUILDER" "rm -f /root/.ssh/stack-distribute /root/.ssh/stack-distribute.pub"
  echo "   done, the nodes are back to the operator's key only"
fi

# The local port of the operator's ssh tunnel. It is not a free choice: the
# console checks the WebAuthn origin of every passkey ceremony against
# http://localhost:<its own bind port>, which is 7420 inside the pod. A tunnel
# on any other local port therefore enrolls nothing, and the console answers
#
#   webauthn: origin mismatch
#
# which names neither the port nor the tunnel. Measured on the first live GCP
# console, 2026-07-26, while enrolling a passkey called gcp-k8s.
#
# 17420 is kept, because 7420 is often already taken by a console running on the
# operator's own machine, and the origin is told to match instead.
TUNNEL_PORT="${TUNNEL_PORT:-17420}"

# ---- 3. the workload --------------------------------------------------------
say "step 3/5: the workload"
policy_store_guard   # CLAUDE.md invariant 43, GOTCHAS 129: refuse before anything is applied
policy_kept_guard    # CLAUDE.md invariant 106: a policy file of your own is left out of the apply
tool_hold_guard      # CLAUDE.md invariant 83: a call the hold would stop ends the run here, with the list
identity_mint_guard  # CLAUDE.md invariant 85: the operator's own client keys must hold drills-broker and broker-caller first
dlp_unread_settle before
policy_tree_tar | su_ "$FIRST" 'sh -c "mkdir -p /root/stack-k8s && tar -xz -C /root/stack-k8s"'
# The bus owner runs on every apply (CLAUDE.md invariants 89 and 95), but a Job that finished less than ten
# minutes ago is still there, and apply leaves an unchanged Job alone: a new directory in its script (focus/,
# 1.17) would then never be made and the pods that wait for it would wait for ever. So the old one goes first.
k_ "-n agent-stack delete job bus-owner --ignore-not-found"
# On a cluster that already enforces admission, this release's policies go in before the manifests that name
# its images (policy/refresh.sh, CLAUDE.md invariant 58); on a new cluster it does nothing.
su_ "$FIRST" 'KUBECTL="/usr/local/bin/k3s kubectl" bash /root/stack-k8s/policy/refresh.sh' \
  || die "could not bring this release's admission policies in before its manifests (policy/refresh.sh)"
k_ "apply -k /root/stack-k8s/manifests"
tool_hold_fresh_mark
policy_kept_settle   # CLAUDE.md invariant 106: wardryx reads its policy file at start only

# Admission (CLAUDE.md invariant 58), the step deploy.sh runs after its apply: from here on
# the stack's namespace admits an image only when its signature verifies for its own
# repository. The controller and its webhook go in first, then the policies, then the
# namespace label; policy/up.sh does that order, run on the node with k3s's kubectl.
say "admission: the stack's namespace admits only images signed by their own repository"
su_ "$FIRST" 'KUBECTL="/usr/local/bin/k3s kubectl" bash /root/stack-k8s/policy/up.sh --enforce' \
  || die "admission did not come up: the controller's webhook must answer before the namespace is labelled (policy/README.md)"

# The gateway's provider key (CLAUDE.md invariant 53): the gateway's pod waits for this Secret,
# so it is made here, right after the apply and before any rollout is waited on.
say "provider key: the gateway holds it, no agent does"
upstream_key_settle "$ANTHROPIC_KEY_FILE"

# The trust domain, set AFTER the kustomization and not before, which is the
# whole point of it being here.
#
# 00-base.yaml ships TRAILRYX_TRUST_DOMAIN as `set-me.invalid`, deliberately:
# there is no defensible default. An operator therefore patches it by hand, and
# measured on a live GCP cluster 2026-09-01, the NEXT run of this script put the
# placeholder back. `kubectl apply` reverts the fields it manages and leaves
# alone the ones it does not, so a key the operator ADDED survives and a key the
# manifest DECLARES is overwritten. Both behaviours are correct; together they
# are a trap.
#
# What it costs is silent. The record plane accepts an event only if its agent
# id begins `agent://<domain>/`, so every event from the whole cluster is then
# refused as foreign, and a refusal that fires on everything reads like a quiet
# night rather than like a misconfiguration.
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
site_facts_settle "$ALERT_CONSOLE_URL"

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
# crew CronJob reads the key when a job starts. Empty leaves the key as the operator last set it.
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

# The finops plane, applied from its own file for the same reason heraldyx and
# scopyx are: it is not in the kustomization, so it arrives only when somebody
# asked for it. Its crew CronJob runs on its schedule, and each run does nothing until
# cadence is on, so this applies a plane and starts no spending.
if [ "$WITH_FINOPS" = 1 ]; then
  say "finops: applying the CostCrew plane (its crew runs on its schedule, bounded by --costcrew-ceiling)"
  k_ "apply -f /root/stack-k8s/manifests/49-costcrew.yaml"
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

# Tell the console which origin its operator will actually arrive from, before
# anything asks it to verify a passkey. See the comment on TUNNEL_PORT.
k_ "-n agent-stack set env deploy/genaryx-console \
    GENARYX_WEB_ORIGIN=http://localhost:$TUNNEL_PORT GENARYX_WEB_RP_ID=localhost" >/dev/null 2>&1 || true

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

install_alerts

# ---- Felyx keeps its configured model, if a provider key was handed over ---
# The provider key itself went to the gateway right after the apply (upstream_key_settle):
# the gateway holds it, and this console never does. The model is not switched here: Felyx
# keeps the model the console is configured with (claude-haiku-4-5, the launchers' default).
# manifests/55-copilot-cloud.yaml, the larger model, is applied by hand if an operator wants it.
if [ -n "$ANTHROPIC_KEY_FILE" ]; then
  echo "   Felyx keeps its configured model (claude-haiku-4-5 by default); the provider key is the gateway's"
fi

# ---- 4 and 5. proof, not vibes ---------------------------------------------
tar -cz -C "$ROOT" verify.sh security-tests.sh lib/vouchryx-federation.sh lib/browser-seccomp.sh lib/dlp-unread.sh | su_ "$FIRST" 'tar -xz -C /root/stack-k8s'
VERIFY_RC=0
SECTEST_RC=0
say "step 4/5: is it running"
su_ "$FIRST" 'KUBECTL="/usr/local/bin/k3s kubectl" bash /root/stack-k8s/verify.sh' || VERIFY_RC=$?
say "step 5/5: is it contained"
su_ "$FIRST" 'KUBECTL="/usr/local/bin/k3s kubectl" bash /root/stack-k8s/security-tests.sh' || SECTEST_RC=$?

CONSOLE_NODE="$(k_ "-n agent-stack get pod -l app=genaryx-console -o jsonpath='{.items[0].spec.nodeName}'" 2>/dev/null || true)"
CONSOLE_IP="$(k_ "-n agent-stack get svc genaryx-console -o jsonpath='{.spec.clusterIP}'" 2>/dev/null || true)"

# ---- the operator account --------------------------------------------------
CONSOLE_USER="${CONSOLE_USER:-ops}"
CONSOLE_PASSWORD=""
if [ -n "$CONSOLE_NODE" ]; then
  if k_ "-n agent-stack exec -i deploy/genaryx-console -- test -s /var/lib/stack/.taipan/genaryx-web/operator.json" >/dev/null 2>&1; then
    say "operator account already exists, left as is"
  else
    # lib/gen.sh reads a bounded 4096 bytes and cuts in bash, because `tr
    # </dev/urandom | head -c N` is a trap twice: under pipefail it ends the
    # script here with 141 (GOTCHAS 25), with the cluster up and no operator
    # account, and with SIGPIPE ignored it never ends at all (GOTCHAS 125).
    CONSOLE_PASSWORD="$(gen 28)" || die "could not generate an operator password; /dev/urandom is not readable."
    if printf '%s\n' "$CONSOLE_PASSWORD" | k_ "-n agent-stack exec -i deploy/genaryx-console -- /usr/local/bin/genaryx-web set-password --username $CONSOLE_USER" >/dev/null 2>&1; then
      say "operator '$CONSOLE_USER' created"
      # The console resolved "do I have an operator" at startup and does not
      # look again (GOTCHAS.md item 50).
      rollout_restart k_ "-n agent-stack rollout restart deploy/genaryx-console" >/dev/null 2>&1 || true
      k_ "-n agent-stack rollout status deploy/genaryx-console --timeout=180s" >/dev/null 2>&1 || true
    else
      CONSOLE_PASSWORD=""
      say "could not set the operator password automatically; the command is printed below"
    fi
  fi
fi

# Which address does the operator ssh to? Not the Node object's: k3s is told
# --node-ip <private> on purpose, so a GCE Node carries an InternalIP and NO
# ExternalIP at all, and a tunnel command built from it points at 10.10.0.x,
# which is unreachable from the operator's laptop. The first run printed exactly
# that and looked right.
#
# The public addresses are the ones this script was CALLED with, so the mapping
# is: read each node's private address from the metadata service, find the one
# that matches the console node's InternalIP, and use its public partner.
CONSOLE_ADDR=""
if [ -n "$CONSOLE_NODE" ]; then
  CONSOLE_PRIV="$(k_ "get node $CONSOLE_NODE -o jsonpath='{.status.addresses[?(@.type==\"InternalIP\")].address}'" 2>/dev/null || true)"
  for n in "${ALL_NODES[@]}"; do
    p="$(su_ "$n" "curl -sf -H 'Metadata-Flavor: Google' --max-time 5 http://metadata.google.internal/computeMetadata/v1/instance/network-interfaces/0/ip" 2>/dev/null || true)"
    [ -n "$p" ] && [ "$p" = "$CONSOLE_PRIV" ] && { CONSOLE_ADDR="$n"; break; }
  done
  [ -n "$CONSOLE_ADDR" ] || CONSOLE_ADDR="$CONSOLE_PRIV"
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
${CONSOLE_PASSWORD:+  Your console sign-in, shown once and stored nowhere:

      user      $CONSOLE_USER
      password  $CONSOLE_PASSWORD

}  Reach the console over YOUR tunnel. There is no public entry point by
  design, and the tunnel has to land on the node running the console pod
  (GOTCHAS.md item 13)${CONSOLE_NODE:+, currently $CONSOLE_NODE}:

      ssh -i $SSH_KEY -L $TUNNEL_PORT:${CONSOLE_IP:-<console-clusterIP>}:7420 $SSH_USER@${CONSOLE_ADDR:-<the address of that node>}
      open http://localhost:$TUNNEL_PORT

  Re-check any time:

      ssh -i $SSH_KEY $SSH_USER@$FIRST 'sudo KUBECTL="/usr/local/bin/k3s kubectl" bash /root/stack-k8s/verify.sh --freeze'
      ssh -i $SSH_KEY $SSH_USER@$FIRST 'sudo KUBECTL="/usr/local/bin/k3s kubectl" bash /root/stack-k8s/security-tests.sh'

  What it is costing right now:

      ./cost-live.sh

  $(printf '\033[1m')When finished: ./teardown.sh$(printf '\033[0m')
EOF
# Where the agents' key is and what an agent sends now; the key itself is not printed.
identity_mint_note "$ROOT/agent-keys"
# CLAUDE.md invariant 88: a deploy whose own proof failed ends red, after everything the operator
# needs (the way in, the re-check commands, the key note) has been printed.
if [ "$VERIFY_RC" -ne 0 ] || [ "$SECTEST_RC" -ne 0 ]; then
  EXPLAINED=1
  exit 1
fi
