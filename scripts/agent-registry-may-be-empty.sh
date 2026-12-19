#!/usr/bin/env bash
# agent-tokens/up.sh accepts a registry of no agents, which is how the last agent is quarantined
# (vouchryx invariant 35, stack-k8s#287), and still refuses a malformed line. Runs up.sh --check-only
# against a fake kubectl; nothing is written anywhere.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
[ -f "$ROOT/agent-tokens/up.sh" ] || { echo "agent-tokens/up.sh is missing: measured NOTHING"; exit 1; }
work="$(mktemp -d)"; trap 'rm -rf "$work"' EXIT
mkdir "$work/bin"
cat > "$work/bin/kubectl" <<'K'
#!/usr/bin/env bash
case "$*" in
  *"get --raw /.well-known/openid-configuration"*) echo '{"issuer":"https://issuer.example"}' ;;
  *"get --raw /openid/v1/jwks"*) echo '{"keys":[{"kid":"k"}]}' ;;
  *jsonpath*) printf 'YTpicm9rZXI=' ;;
esac
exit 0
K
chmod +x "$work/bin/kubectl"
up() { PATH="$work/bin:$PATH" bash "$ROOT/agent-tokens/up.sh" --registry "$1" --check-only >"$work/out" 2>&1; }
: > "$work/empty"
up "$work/empty" || { echo "FAIL: an empty registry (no agents) was refused:"; tail -3 "$work/out"; exit 1; }
printf 'not an agent line\n' > "$work/bad"
if up "$work/bad"; then echo "FAIL: a malformed registry line was accepted"; exit 1; fi
up "$work/missing" && { echo "FAIL: a missing registry file was accepted"; exit 1; }
# An agent outside agents/ has its tool calls refused at the gateway's tool-call check (README), so enrolling it
# is warned about at enrol time, which is cheaper than a refusal at work time (issue 290). A warning stops nothing.
printf 'agent://acme.example/agents/a|agents|stack|sha256:%064d\n' 0 > "$work/inside"
up "$work/inside" || { echo "FAIL: a registry of agents under agents/ was refused:"; tail -3 "$work/out"; exit 1; }
if grep -qi 'warning' "$work/out"; then echo "FAIL: an agent under agents/ was warned about:"; cat "$work/out"; exit 1; fi
printf 'agent://acme.example/agents/a|agents|stack|sha256:%064d\nagent://acme.example/other/b|agents|stack|sha256:%064d\n' 0 0 > "$work/outside"
up "$work/outside" || { echo "FAIL: a registry holding an agent outside agents/ was refused (a warning must not stop it):"; tail -3 "$work/out"; exit 1; }
grep -qi 'warning.*agent://acme.example/other/b' "$work/out" \
  || { echo "FAIL: an agent outside agents/ was enrolled with no warning that its tool calls will be refused:"; cat "$work/out"; exit 1; }
if grep -qi 'warning.*agent://acme.example/agents/a' "$work/out"; then echo "FAIL: the agent under agents/ was warned about as well:"; cat "$work/out"; exit 1; fi
echo "agent registry: empty accepted, malformed and missing refused, an agent outside agents/ warned about"
