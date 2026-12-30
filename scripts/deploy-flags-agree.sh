#!/usr/bin/env bash
#
# Every deploy path can set the one key that must be set, and sets it in the
# only place where it sticks.
#
# WHY THIS EXISTS
#
# `00-base.yaml` ships `TRAILRYX_TRUST_DOMAIN: set-me.invalid` deliberately,
# because there is no defensible default. An operator sets it by hand, and
# `kubectl apply -k` puts the placeholder straight back: apply reverts the
# fields it MANAGES and leaves alone the ones it does not, so a key the operator
# added survives and a key the manifest declares is overwritten. Both behaviours
# are correct. Together they mean the one key that must be set is the one key
# that cannot stay set by hand. GOTCHAS 90.
#
# The two cloud wrappers grew a `--trust-domain` flag on 2026-09-01 and the
# ROOT script did not, which was found by a reader rather than by anything here:
# a Hetzner deploy had no way at all to set it, and this file is what stops that
# asymmetry coming back.
#
# WHAT IT COSTS WHEN IT IS WRONG, AND WHY THAT IS THE POINT
#
# The record plane accepts an event only if its agent id begins
# `agent://<domain>/`. With the placeholder standing, every event the cluster
# produces is refused as foreign, and a refusal that fires on EVERYTHING reads
# exactly like a quiet night. Nothing errors, nothing is missing, and the plane
# whose entire job is evidence has none.
#
# WHAT IT CHECKS, AND THE SECOND HALF IS THE LOAD-BEARING ONE
#
#   1. every deploy script parses `--trust-domain`
#   2. every one of them applies it AFTER its `apply -k`
#
# THE SECOND FLAG, `--run-budget-ceiling` (CLAUDE.md invariant 28), HAS THE SAME
# SHAPE AND SO THE SAME TWO CHECKS. 10-planes.yaml declares
# TOKENFUSE_MAX_RUN_BUDGET_USD on the gateway, so `apply -k` puts the declared
# figure back over anything set before it or by hand, exactly as it does for the
# trust domain. The only difference is the verb: a ConfigMap key is patched, a
# Deployment's environment is `set env`, which also rolls the gateway to the new
# figure by itself. Same rule, one more row in the table below, so the two cannot
# drift apart in this file the way the three deploy scripts did. `--firewall` (CLAUDE.md
# invariant 37) is the third flag of the same shape, and is one more row for the same reason.
# `--pii-mode` (CLAUDE.md invariant 38) is the fourth, with one row for the gateway and one for
# the MCP broker, which carries its own variable. `--pii-config`, the file of countries of the same invariant, is
# patched onto the doors by lib/pii-config.sh, so its row names that call.
#
# The second is the whole reason the flag works. Patching before the
# kustomization is indistinguishable from patching after it by reading the flag
# list, and it is silently useless: the apply that follows reverts it. A check
# that only counted the flag would pass a script that had moved the patch up.
#
# THE THIRD CHECK: NOTHING ELSE APPLIES manifests/ AFTER THEM (CLAUDE.md invariant 107)
#
# Until 2026-12-22 this gate counted only the launchers' own `k_ "apply -k"`, and
# `deploy.sh` ended by running `tunnel/up.sh`, whose kustomization was built on
# `../manifests`: a second apply of the whole stack, after every flag above, by a
# script this gate had looked at and set aside because it "carries no trust
# domain". It carried all of them. So no other tracked script outside scripts/ and
# evidence/ may run an apply of manifests/, and no other kustomization may be built
# on it. scripts/tunnel-applies-only-its-own.sh runs the tunnel and reads what it
# applied.
#
# WHAT IT DOES NOT DO
#
# It reads text. It cannot tell that the patch names the right ConfigMap key, or
# that the value is a domain rather than a typo, and it does not run anything.
# What proves the flag actually sticks is a live cluster, which invariants 4 and
# 5 already say this repository cannot hold in a gate.
#
# SUBJECTS ARE FOUND BY WHAT MAKES THEM SUBJECTS, NEVER LISTED AND NEVER BY NAME
#
# A deploy path is a script that APPLIES THE MANIFESTS TO A CLUSTER IT IS
# TALKING TO, which in this repository means invoking `k_ "apply -k .../manifests"`.
# That helper is how a script drives the cluster it just built.
#
# Two narrower rules were tried first and both were wrong in an instructive way.
# Searching for files NAMED `deploy*` found this gate and
# `deploy-target-current.sh`, neither of which deploys anything, and reported a
# failure inside a gate. Searching for the STRING `apply -k` in code then found
# `build.sh`, `install.sh` and both tunnel scripts, where it sits inside a
# printed instruction telling the operator what to type next, plus `tunnel/up.sh`
# where it genuinely runs, against the tunnel's own objects. A mention is not an
# invocation and an invocation is not this subject.
#
# A fourth cloud arriving with its own deploy script is then checked the day it
# lands, whatever it is called. A hand-written list would pass it in silence,
# which is the exact defect this repository has found in other people's checks
# twice.
set -euo pipefail
cd "$(dirname "$0")/.."

# `|| true` is load-bearing, not tidiness. grep exits 1 when it matches nothing,
# and under `set -e` that killed this script BEFORE the empty check below, so the
# one case that matters most, every subject gone, exited non-zero and printed
# NOTHING. Found by planting it: an exit code with no sentence beside it is the
# silence this whole file exists to refuse.
scripts=$(grep -rlE '^[^#]*k_ "apply -k[^"]*manifests"' . --include='*.sh' --exclude-dir=.git | sort || true)

if [ -z "$scripts" ]; then
	printf 'FAIL: no deploy script found at all, so this measured NOTHING about\n'
	printf '      whether the deploy paths agree. That is not a clean run.\n'
	exit 1
fi

problems=0
checked=0

# flag | what the flag sets | the verb that applies it. One row per flag that has to
# survive the next `apply -k`; a deploy path must carry every row.
FLAGS=$(cat <<'ROWS'
--trust-domain|TRAILRYX_TRUST_DOMAIN|patch
--run-budget-ceiling|TOKENFUSE_MAX_RUN_BUDGET_USD|set env
--firewall|TOKENFUSE_FIREWALL|set env
--pii-mode|TOKENFUSE_DLP_PII|set env
--pii-mode|TOKENFUSE_MCP_DLP_PII|set env
--costcrew-ceiling|COSTCREW_CEILING|patch
--pii-config|pii_config_settle|settle
ROWS
)

for f in $scripts; do
	checked=$((checked + 1))

	# The ordering, by line number, because that is the property. `apply -k` is
	# what reverts a hand-patch, so a flag has to act after the LAST one.
	apply_line=$(grep -nE '^[^#]*k_ "apply -k[^"]*manifests"' "$f" | tail -1 | cut -d: -f1 || true)
	if [ -z "$apply_line" ]; then
		printf 'FAIL: %s runs no `apply -k`, so this check cannot say whether a flag\n' "$f"
		printf '      is applied after the kustomization.\n'
		problems=$((problems + 1))
		continue
	fi

	while IFS='|' read -r flag token verb; do
		if ! grep -q -- "${flag})" "$f"; then
			printf 'FAIL: %s does not parse %s, so this deploy path cannot set\n' "$f" "$flag"
			printf '      %s, which the manifest declares and `apply -k` puts back.\n' "$token"
			problems=$((problems + 1))
			continue
		fi
		patch_line=$(grep -n "$token" "$f" | grep -i "$verb" | tail -1 | cut -d: -f1 || true)
		if [ -z "$patch_line" ]; then
			printf 'FAIL: %s parses %s and never applies\n' "$f" "$flag"
			printf '      %s (%s), so the flag is accepted and does nothing.\n' "$token" "$verb"
			problems=$((problems + 1))
			continue
		fi
		if [ "$patch_line" -lt "$apply_line" ]; then
			printf 'FAIL: %s applies %s at line %s, BEFORE its `apply -k` at\n' "$f" "$token" "$patch_line"
			printf '      line %s, so the apply reverts it and the flag is silently useless.\n' "$apply_line"
			problems=$((problems + 1))
		fi
	done <<<"$FLAGS"
done

# A kubectl, in any of the spellings used here, at the start of a command is an invocation: at the start of the
# line, or after $( ( ! if then && | or ;. One inside a printed instruction follows something else. The
# launchers' own applies are the subjects above. Not seen: a `cd` into manifests/ first, an eval, or a command
# sent over ssh as text.
kc='(^|\$\(|\(|!|if|then|[&][&]|[|;])[[:space:]]*(k|k_|su_|sh_|kubectl|"?\$\{?KUBECTL\}?"?)[[:space:]]'
end='([[:space:]|>;&)]|$)'
others=$(git ls-files '*.sh' | grep -vE '^(scripts|evidence)/' | while IFS= read -r f; do
	! grep -qxF "./$f" <<<"$scripts" || continue
	[ -f "$f" ] || continue
	sed -E 's/(^|[[:space:]])#.*//' "$f" \
		| grep -nE "${kc}[^|]*apply [^|]*[[:space:]\"/]manifests/?[\"']*$end|${kc}kustomize [^|]*manifests[^|]*\|.*apply " \
		| sed "s|^|$f:|" || true
done)
built=$(git ls-files '*kustomization.yaml' '*kustomization.yml' | grep -v '^manifests/' | while IFS= read -r f; do
	[ ! -f "$f" ] || grep -HnE '^[^#]*\.\./manifests' "$f" || true
done)
if [ -n "$others$built" ]; then
	printf 'FAIL: manifests/ is applied by something other than a launcher, so what a launcher set after its\n'
	printf '      own apply is put back to the declared value:\n%s\n' "$others$built"
	problems=$((problems + 1))
fi

if [ "$problems" -gt 0 ]; then
	printf '\n%d problem(s) across %d deploy script(s).\n' "$problems" "$checked"
	exit 1
fi

printf 'OK: %d deploy script(s), each parsing --trust-domain, --run-budget-ceiling, --firewall and --pii-mode and\n' "$checked"
printf '    applying each after its own `apply -k`, which is the only position where it survives, and\n'
printf '    nothing else in the repository applies manifests/ over them.\n'
