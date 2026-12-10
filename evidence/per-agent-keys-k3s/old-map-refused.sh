#!/usr/bin/env bash
# CLAUDE.md invariant 102, its other half on a real cluster: the map main minted before invariant 102 (one key for
# every agent under agents/, not marked shared) is refused by a gateway that holds tokenfuse invariant 159, at this
# tree's preflight, before anything is put in force; the gateway the manifests pin loads the same map, which is why
# main's deploys went green over it. Run by .github/workflows/per-agent-keys.yml after run.sh, on its cluster.
#
#   old-map-refused.sh IMAGE     IMAGE: the gateway that holds invariant 159 (the workflow passes the one manifests/10 pins, tokenfuse v1.30.0)
set -uo pipefail
cd "$(dirname "$0")/../.." || exit 2
IMG="${1:?the gateway image that holds tokenfuse invariant 159}"
OLD_REF="${OLD_REF:-be990b6}"
fail=0
ok() { printf 'ok   %s\n' "$*"; }
bad() { printf 'FAIL %s\n' "$*"; fail=1; }
kubectl get namespace agent-stack >/dev/null 2>&1 || { echo "no namespace agent-stack: run run.sh first. measured NOTHING"; echo "RUN_EXIT=2"; exit 2; }
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
mkdir -p "$W/lib"
for f in lib/identity-mint.sh lib/gen.sh; do
  git show "$OLD_REF:$f" >"$W/$f" || { echo "no $f at $OLD_REF: measured NOTHING"; echo "RUN_EXIT=2"; exit 2; }
done
old_map="$(bash -c 'k_() { :; }; die() { exit 1; }; . "$1/lib/identity-mint.sh"; identity_mint_map site-a.example' _ "$W")"
printf '   main %s minted: %s\n' "$OLD_REF" "$old_map"
grep -qF '"key_id":"agents","unit":"agents","agents":["agent://site-a.example/agents/*"]' <<<"$old_map" \
  && ok "main's map binds one key, agents, to every agent under agents/, with no shared mark" \
  || bad "main's map is not the shape this run is about"
preflight() { # IMAGE MAP: this tree's preflight, against IMAGE; prints what it said and rc=
  IDM_GATEWAY_IMAGE="$1" bash -c '
    set -uo pipefail
    die() { printf "die: %s\n" "$*" >&2; exit 1; }
    note() { printf "   %s\n" "$*"; }
    k_() { eval "kubectl $1"; }
    . ./lib/identity-mint.sh
    identity_map_preflight "$1"' _ "$2" 2>&1
  printf 'rc=%s\n' "$?"
}
out="$(preflight "$IMG" "$old_map")"; printf '%s\n' "$out" | sed 's/^/   v1.30.0 | /'
if grep -q '^rc=1$' <<<"$out" && grep -qF "refuses this identity map" <<<"$out" && grep -qF 'tokenfuse:' <<<"$out"; then
  ok "the pinned gateway (tokenfuse v1.30.0) refuses main's map at the preflight, in its own words, so a deploy over it stops before anything is applied"
else
  bad "the pinned gateway (tokenfuse v1.30.0) did not refuse main's map at the preflight"
fi
pinned="$(sed -n 's/^ *image: \(ghcr\.io\/taipanbox\/tokenfuse:[^ ]*\)$/\1/p' manifests/10-planes.yaml | head -n 1)"
out="$(preflight "$pinned" "$old_map")"; printf '%s\n' "$out" | sed 's/^/   pinned | /'
grep -q '^rc=0$' <<<"$out" && ok "the pinned gateway ($pinned) loads main's map, which is why main's deploys went green over it" \
  || bad "the pinned gateway did not load main's map: this run cannot tell the two gateways apart"
new_map="$(bash -c 'k_() { :; }; die() { exit 1; }; . ./lib/identity-mint.sh; identity_mint_map site-a.example "alpha beta" "$IDM_DEFAULT_BUDGETS"')"
out="$(preflight "$IMG" "$new_map")"; printf '%s\n' "$out" | sed 's/^/   v1.30.0 new | /'
grep -q '^rc=0$' <<<"$out" && ok "the pinned gateway (tokenfuse v1.30.0) loads the map this tree mints" || bad "the pinned gateway (tokenfuse v1.30.0) refused the map this tree mints"
echo
[ "$fail" = 0 ] && echo "RUN_EXIT=0" || echo "RUN_EXIT=1"
exit "$fail"
