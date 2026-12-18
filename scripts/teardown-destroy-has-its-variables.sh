#!/usr/bin/env bash
# teardown.sh must give `terraform destroy` every variable without a default (stack-k8s#295).
# Runs teardown.sh against a fake aws and a fake terraform that, like the real one,
# stops on a missing `operator_cidr`; no cloud, no cost.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
[ -f "$ROOT/cloud/aws/teardown.sh" ] || { echo "cloud/aws/teardown.sh is missing: measured NOTHING"; exit 1; }
work="$(mktemp -d)"; trap 'rm -rf "$work"' EXIT
mkdir "$work/bin" "$work/run"
cat > "$work/bin/aws" <<'AWS'
#!/usr/bin/env bash
case "$*" in *get-caller-identity*) echo 111111111111;; esac
exit 0
AWS
cat > "$work/bin/terraform" <<'TF'
#!/usr/bin/env bash
[ "$1" = output ] && exit 1
[ "$1" = destroy ] || exit 0
case " $* " in *" -var operator_cidr="*) exit 0;; esac
[ -n "${TF_VAR_operator_cidr:-}" ] && exit 0
grep -qE '^[[:space:]]*operator_cidr[[:space:]]*=' terraform.tfvars 2>/dev/null && exit 0
echo "Error: No value for required variable operator_cidr" >&2; exit 1
TF
chmod +x "$work/bin/"*
run() { ( cd "$work/run" && PATH="$work/bin:$PATH" bash "$ROOT/cloud/aws/teardown.sh" --yes >"$work/out" 2>&1 ); }
mkdir -p "$work/run/.terraform"
rm -f "$work/run/terraform.tfvars"
run || { echo "FAIL: teardown's destroy stops without terraform.tfvars:"; tail -5 "$work/out"; exit 1; }
printf 'operator_cidr = "203.0.113.7/32"\n' > "$work/run/terraform.tfvars"
run || { echo "FAIL: teardown's destroy fails with terraform.tfvars:"; tail -5 "$work/out"; exit 1; }
echo "teardown destroy: runs with and without terraform.tfvars"
