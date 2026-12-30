# shellcheck shell=bash
# The operator's own policy file survives a deploy (CLAUDE.md invariant 106). Sourced by deploy.sh,
# cloud/gcp/deploy-gcp.sh and cloud/aws/deploy-aws.sh, not run.
#
# WHY
#
# The ConfigMap wardryx-policy holds the starter policy, and the README tells an operator to edit it:
# narrow slo-burn-hold, add a deny. manifests/00-base.yaml declares it, so every launcher run's
# `kubectl apply -k` put the starter back over that edit with no word, and the next wardryx to start came
# up without the operator's rules.
#
# HOW
#
# Before anything is applied the caller reads the ConfigMap the cluster has. Its file is this repository's
# to replace when it is one this repository shipped (the SHA-256 list below) AND it is what was last
# applied (kubectl's annotation). Either one alone is wrong: a starter with slo-burn-hold deleted, which the
# README suggests, is an older starter word for word, and an operator's own `kubectl apply -f` writes the
# annotation. Any other file is the operator's: the ConfigMap is left out of the tree this run applies, and
# `kubectl apply` leaves alone what it is not given.
#
# An operator may also keep the policy in manifests/00-base.yaml. Then this tree's file is on no list, it
# is the operator's word, and it replaces what was applied before. If the cluster's file was edited too,
# nobody but the operator can say which one is meant, so the run stops.
#
# `kubectl apply -k manifests/` by hand has no such step and still puts the starter back.
#
#   policy_kept_guard                      # before anything is applied, and before tool_hold_guard,
#                                          # which asks its question about the file kept here
#   policy_tree_tar | <ssh> 'tar -xz ...'  # manifests/ and policy/, without the ConfigMap when it is kept
#   policy_tree_make DIR                   # the same two directories, in DIR
#   policy_kept_settle                     # after the apply: wardryx reads the file at start only
#
# Needs in scope, from the caller: die(), note(), k_ (its kubectl runner, given ONE string), and ROOT.
# python3 on the machine that runs it, which the launchers need already.
. "$(dirname "${BASH_SOURCE[0]:-$0}")/restart.sh"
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
219185e7c9e7c6e4bf0a7e3eed7a1f937a57cb6ebdaa96ecd04383dd226a5294
"
POLICY_KEPT=""      # 1 when this run keeps the cluster's file
POLICY_FILE=""      # that file
POLICY_RESTART=""   # 1 when the apply changes the file under a running wardryx

policy_starter() { # the policy file this tree ships, as wardryx reads it
  awk '/^  name: wardryx-policy$/ { c = 1 }
       c && /^  policy\.yaml: \|$/ { on = 1; next }
       on && !/^    / && !/^$/ { exit }
       on { sub(/^    /, ""); print }' "$ROOT/manifests/00-base.yaml"
}
policy_rule_lines() { sed -nE 's/^- name: *"?([^" ]+)"? *$/\1/p' | LC_ALL=C sort -u; }

policy_verdict() { # stdin: the ConfigMap as JSON, or nothing. Prints one word, then the cluster's file
  POLICY_STARTERS="$POLICY_STARTERS" POLICY_TREE="$(policy_starter)" python3 -c '
import hashlib, json, os, sys
raw = sys.stdin.read()
def norm(text):
    return text.rstrip("\n") + "\n"
def shipped(text):
    return hashlib.sha256(norm(text).encode()).hexdigest() in os.environ["POLICY_STARTERS"].split()
tree = norm(os.environ["POLICY_TREE"])
if not raw.strip():
    print("absent"); sys.exit()
cm = json.loads(raw)
live = (cm.get("data") or {}).get("policy.yaml", "")
note = (cm["metadata"].get("annotations") or {}).get("kubectl.kubernetes.io/last-applied-configuration")
applied = (json.loads(note).get("data") or {}) if note else {}
# A key only the operator applied would go with the next apply of ours.
theirs = bool(set(applied) - {"policy.yaml"})
untouched = "policy.yaml" in applied and norm(applied["policy.yaml"]) == norm(live)
if not theirs and norm(live) == tree:
    print("same")
elif not theirs and untouched and shipped(live):
    print("ours")
elif not theirs and untouched and not shipped(tree):
    print("manifest")
else:
    print("kept" if shipped(tree) else "conflict")
sys.stdout.write(live)
'
}

policy_kept_guard() {
  local answer verdict missing schemeless
  answer="$(k_ "-n agent-stack get configmap wardryx-policy --ignore-not-found -o json")" \
    || die "could not read ConfigMap wardryx-policy, so this run cannot tell your policy from the starter. Nothing was applied."
  [ -n "$(policy_starter)" ] || die "manifests/00-base.yaml holds no wardryx-policy this could read. Nothing was applied."
  answer="$(printf '%s' "$answer" | policy_verdict)" \
    || die "could not make sense of ConfigMap wardryx-policy, so this run cannot tell your policy from the starter. Nothing was applied."
  POLICY_KEPT="" POLICY_FILE="" POLICY_RESTART=""
  verdict="${answer%%$'\n'*}"
  case "$verdict" in
    same) return 0 ;;
    absent | ours | manifest)
      [ "$verdict" != manifest ] || note "policy: this tree's own wardryx-policy replaces the one applied before it"
      if [ -n "$(k_ "-n agent-stack get deployment wardryx --ignore-not-found -o name")" ]; then POLICY_RESTART=1; fi
      return 0 ;;
    conflict)
      die "ConfigMap wardryx-policy was edited in the cluster, and manifests/00-base.yaml holds a policy of your own that is not the same. Make the two the same, then run again:
       kubectl -n agent-stack get configmap wardryx-policy -o jsonpath='{.data.policy\\.yaml}'
   Nothing was applied." ;;
    kept) ;;
    *) die "could not tell your policy from the starter. Nothing was applied." ;;
  esac
  POLICY_KEPT=1
  case "$answer" in *$'\n'*) POLICY_FILE="${answer#*$'\n'}" ;; esac
  note "policy: ConfigMap wardryx-policy holds a file of your own, so this run leaves it as it is"
  missing="$(LC_ALL=C comm -23 <(policy_starter | policy_rule_lines) <(printf '%s\n' "$POLICY_FILE" | policy_rule_lines) | paste -sd, - | sed 's/,/, /g')"
  if [ -n "$missing" ]; then
    note "        it has no line '- name:' for $missing, which this release's starter has (manifests/00-base.yaml)"
  fi
  schemeless="$(policy_rules_schemeless <<<"$POLICY_FILE" | paste -sd, - | sed 's/,/, /g')"
  if [ -n "$schemeless" ]; then
    note "        $schemeless target agent://*, which an agent id with no agent:// scheme passes by. \"*\" is every agent"
  fi
  note "        security-tests.sh asks for the starter's agent://mockryx.local/* rules, and is red without them"
  note "        to go back to the starter: save a copy, delete the ConfigMap, and run this again at once"
}

policy_rules_schemeless() { # stdin: a policy file. The names of its rules on agent://*
  # A rule's own keys only: hold_if_signal has a name of its own, further in.
  awk 'function out() { if (hit) print (name == "" ? "a rule with no name" : name); hit = 0; name = "" }
    /^[ \t]*#/ { next }
    { line = $0; sub(/\r$/, "", line); sub(/[ \t]+#.*$/, "", line); gsub(/["\047]/, "", line) }
    match(line, /^ *- +/) { if (at == "" || match(line, /[^ ]/) <= dash) { out(); dash = match(line, /[^ ]/); match(line, /^ *- +/); at = RLENGTH } }
    { match(line, /^[ -]*/); if (RLENGTH != at) next; line = substr(line, at + 1) }
    line ~ /^name[ \t]*:/ { name = line; sub(/^name[ \t]*:[ \t]*/, "", name) }
    line ~ /^target[ \t]*:[ \t]*agent:\/\/\*[ \t]*$/ { hit = 1 }
    END { out() }'
}

policy_in_force() { # for a question asked outside a deploy: the cluster's file, whoever wrote it
  POLICY_FILE="$(k_ "-n agent-stack get configmap wardryx-policy -o jsonpath='{.data.policy\.yaml}'" 2>/dev/null)" || return 0
  [ -z "$POLICY_FILE" ] || POLICY_KEPT=1
}

policy_tree_make() { # DIR: manifests/ and policy/ in it, without the ConfigMap when it is kept
  local left
  cp -R "$ROOT/manifests" "$ROOT/policy" "$1/" || return 1
  [ -n "$POLICY_KEPT" ] || return 0
  awk 'function out() { if (doc !~ /\n  name: wardryx-policy\n/) printf "%s", doc; doc = "" }
       /^---$/ { out() }
       { doc = doc $0 "\n" }
       END { out() }' "$ROOT/manifests/00-base.yaml" >"$1/manifests/00-base.yaml" || return 1
  # The one document and nothing else: a tree that lost more would lose it from the next apply.
  left="$(grep -c '^kind:' "$1/manifests/00-base.yaml" || true)"
  [ "$left" = "$(($(grep -c '^kind:' "$ROOT/manifests/00-base.yaml") - 1))" ] || return 1
  ! grep -q '^  name: wardryx-policy$' "$1/manifests/00-base.yaml"
}

policy_tree_tar() { # manifests/ and policy/ as a gzipped tar on stdout
  local d rc=0
  d="$(mktemp -d)" || die "could not make a temporary directory for the tree this run applies"
  if policy_tree_make "$d"; then
    tar -cz -C "$d" manifests policy || rc=1
  else
    rc=1
    printf '!! could not leave ConfigMap wardryx-policy out of this run, so your policy would be replaced\n' >&2
  fi
  rm -rf "$d"
  return "$rc"
}

policy_kept_settle() {
  [ -n "$POLICY_RESTART" ] || return 0
  rollout_restart k_ "-n agent-stack rollout restart deployment/wardryx" >/dev/null \
    || die "the policy file changed and wardryx could not be restarted to read it. Run: kubectl -n agent-stack rollout restart deployment/wardryx"
  POLICY_RESTART=""
}
