# shellcheck shell=bash
# The operator's own policy file survives a deploy (CLAUDE.md invariant 106). Sourced by deploy.sh,
# cloud/gcp/deploy-gcp.sh and cloud/aws/deploy-aws.sh, not run.
#
# WHY
#
# The ConfigMap wardryx-policy holds the starter policy, and the README tells an operator to edit it:
# narrow slo-burn-hold, add a deny. manifests/00-base.yaml declares it, so every launcher run's
# `kubectl apply -k` put the starter back over that edit with no word, and wardryx, which the same run
# usually restarts, came up without the operator's rules.
#
# HOW
#
# Before anything is applied the launcher reads the file the cluster has. A file this repository shipped,
# in this release or an earlier one, is the launcher's to replace. Any other file is the operator's: the
# ConfigMap is left out of the tree this run applies, and `kubectl apply` leaves alone what it is not
# given. The test is the file's SHA-256 against the list below, not kubectl's last-applied annotation,
# which an operator's own `kubectl apply -f` rewrites.
#
# `kubectl apply -k manifests/` by hand has no such step and still puts the starter back.
#
#   policy_kept_guard                      # before anything is applied, and before tool_hold_guard,
#                                          # which asks its question about the file kept here
#   policy_tree_tar | <ssh> 'tar -xz ...'  # manifests/ and policy/, without the ConfigMap when it is kept
#
# Needs in scope, from the caller: die(), note(), k_ (its kubectl runner, given ONE string), and ROOT.
if ! declare -F die >/dev/null; then die() { printf '!! %s\n' "$*" >&2; exit 1; }; fi
if ! declare -F note >/dev/null; then note() { printf '   %s\n' "$*"; }; fi

# Every starter this repository has shipped, by the SHA-256 of the file with one newline at its end. A
# change to the starter adds a line here in the same pull request, and
# scripts/operator-policy-is-kept.sh refuses a tree that does not.
POLICY_STARTERS="
97142775fd9c770cd3482beab60f25863eeb4e115c72b40c8f9f97337a91fb27
69d8f07b2b97f4c44c15100ed75858bc4e45191efc467acc0be8350e2f7346b3
c21b6ea7c73d84694f07c34cd36994dc227f552f7783a1b39d0d23935ca2c981
f5fa9952cab350a676232a5334383ae917e48288478a6547245db4cc4ae24e0b
"
POLICY_KEPT=""   # the operator's file, when this run keeps it

policy_starter() { # the starter this tree ships, as the file wardryx reads
  awk '/^  name: wardryx-policy$/ { c = 1 }
       c && /^  policy\.yaml: \|$/ { on = 1; next }
       on && !/^    / && !/^$/ { exit }
       on { sub(/^    /, ""); print }' "$ROOT/manifests/00-base.yaml"
}
policy_sha256() { # stdin
  if command -v sha256sum >/dev/null 2>&1; then sha256sum; else shasum -a 256; fi | awk '{ print $1 }'
}
policy_rule_names() { sed -nE 's/^- name: *"?([^" ]+)"? *$/\1/p' | LC_ALL=C sort -u; }

policy_kept_guard() {
  local live sum missing
  live="$(k_ "-n agent-stack get configmap wardryx-policy --ignore-not-found -o jsonpath='{.data.policy\.yaml}'")" \
    || die "could not read ConfigMap wardryx-policy, so this run cannot tell your policy from the starter. Nothing was applied."
  POLICY_KEPT=""
  [ -n "$live" ] || return 0
  sum="$(printf '%s\n' "$live" | policy_sha256)"
  [ "${#sum}" = 64 ] || die "no sha256sum and no shasum here, so this run cannot tell your policy from the starter. Nothing was applied."
  case "$POLICY_STARTERS" in *"$sum"*) return 0 ;; esac
  POLICY_KEPT="$live"
  note "policy: ConfigMap wardryx-policy holds a file of your own, so this run leaves it as it is"
  missing="$(LC_ALL=C comm -23 <(policy_starter | policy_rule_names) <(printf '%s\n' "$live" | policy_rule_names) | paste -sd, - | sed 's/,/, /g')"
  if [ -n "$missing" ]; then
    note "        it has no rule named $missing, which this release's starter has (manifests/00-base.yaml)"
  fi
  note "        to go back to the starter: kubectl -n agent-stack delete configmap wardryx-policy, then run again"
}

policy_tree_tar() { # manifests/ and policy/ as a gzipped tar on stdout
  local d left rc=0
  if [ -z "$POLICY_KEPT" ]; then
    tar -cz -C "$ROOT" manifests policy
    return
  fi
  d="$(mktemp -d)" || die "could not make a temporary directory for the tree this run applies"
  cp -R "$ROOT/manifests" "$ROOT/policy" "$d/" || die "could not copy the tree this run applies"
  awk 'function out() { if (doc !~ /\n  name: wardryx-policy\n/) printf "%s", doc; doc = "" }
       /^---$/ { out() }
       { doc = doc $0 "\n" }
       END { out() }' "$ROOT/manifests/00-base.yaml" >"$d/manifests/00-base.yaml" || rc=1
  # The one document and nothing else: a tree that lost more would lose it from the cluster's next apply.
  left="$(grep -c '^kind:' "$d/manifests/00-base.yaml" || true)"
  if [ "$rc" != 0 ] || [ "$left" != "$(($(grep -c '^kind:' "$ROOT/manifests/00-base.yaml") - 1))" ] \
    || grep -q '^  name: wardryx-policy$' "$d/manifests/00-base.yaml"; then
    rm -rf "$d"
    die "could not leave ConfigMap wardryx-policy out of this run, so your policy would be replaced. Nothing was applied."
  fi
  tar -cz -C "$d" manifests policy || rc=1
  rm -rf "$d"
  return "$rc"
}
