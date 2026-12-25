#!/usr/bin/env bash
# Fills the schema cache before CI judges anything: runs the three gates that call
# kubeconform, up to five times, so one failed download is retried here and not
# read as a red gate later. A gate that stays red fails this step with its output.
set -uo pipefail
cd "$(dirname "$0")/.."
for gate in manifests-valid typed-mode-is-honest typed-door-is-minted; do
	try=1
	until out="$("./scripts/$gate.sh" 2>&1)"; do
		if [ "$try" -ge 5 ]; then
			printf '%s\n' "$out"
			echo "FAIL: scripts/$gate.sh is still red after $try runs."
			exit 1
		fi
		printf '%s: run %d red, again in %d s: %s\n' "$gate" "$try" $((try * 5)) "$(printf '%s\n' "$out" | tail -2)"
		sleep $((try * 5))
		try=$((try + 1))
	done
	echo "$gate: schemas in place"
done
