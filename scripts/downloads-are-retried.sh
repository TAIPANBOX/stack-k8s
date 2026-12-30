#!/usr/bin/env bash
#
# Enforces the retry part of CLAUDE.md invariants 87 and 94: a download the deploy depends on, and a
# signature check cosign could not finish, are tried again within a limit, and what is accepted does not change.
#
# HOW. deploy.sh's `# tree-bootstrap:` block and lib/verified-fetch.sh are run with a stub curl, a stub cosign,
# a stub sleep and the pinned cosign SHA-256 replaced by the stub's. Each stub follows a plan: one outcome a
# call, the last one repeating. No network, no cluster.
set -euo pipefail
cd "$(dirname "$0")/.."

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
problems=0
bad() { printf 'FAIL downloads-are-retried: %s\n' "$*"; problems=$((problems + 1)); }

tree="$(sed -n '/^# tree-bootstrap: begin/,/^# tree-bootstrap: end$/p' deploy.sh)"
grep -q '^tree_bootstrap() {' <<<"$tree" || { bad "no tree_bootstrap() in the tree-bootstrap block: measured nothing"; exit 1; }
LIB=lib/verified-fetch.sh
[ -f "$LIB" ] || { bad "no $LIB: measured nothing"; exit 1; }

fx="$work/fx"
mkdir -p "$fx/bin" "$fx/src/stack-k8s/manifests"
printf 'v9.9.9\n' >"$fx/src/stack-k8s/RELEASE"
printf 'echo "TREE RAN"\n' >"$fx/src/stack-k8s/deploy.sh"
(cd "$fx/src" && tar -czf "$fx/tree" stack-k8s)
cp "$fx/tree" "$fx/main"
printf 'GOOD\n' >"$fx/bundle"
printf 'a file other people publish\n' >"$fx/file"
cat >"$fx/bin/sha256sum" <<'STUB'
#!/usr/bin/env bash
hash() { if command -v shasum >/dev/null 2>&1; then shasum -a 256 "$1"; else /usr/bin/sha256sum "$1"; fi | cut -d' ' -f1; }
if [ "${1:-}" = -c ]; then
  read -r want file
  [ "$(hash "$file")" = "$want" ]
else
  printf '%s  %s\n' "$(hash "$1")" "$1"
fi
STUB
cat >"$fx/bin/sleep" <<'STUB'
#!/usr/bin/env bash
exit 0
STUB
# next KEY: the next outcome of KEY's plan, counting the call
cat >"$fx/bin/next" <<'STUB'
#!/usr/bin/env bash
echo "$1" >>"$CASE/calls"
n="$(grep -cx -- "$1" "$CASE/calls")"
read -r -a plan <<<"$(cat "$CASE/plan.$1" 2>/dev/null || echo ok)"
[ "$n" -le "${#plan[@]}" ] || n=${#plan[@]}
echo "${plan[$((n - 1))]}"
STUB
cat >"$fx/bin/curl" <<'STUB'
#!/usr/bin/env bash
out="" url="" config=""
while [ $# -gt 0 ]; do
  case "$1" in
    -o) out="$2"; shift 2 ;;
    --config) [ "$2" != - ] || config="$(cat)"; shift 2 ;;
    -w|--connect-timeout|--speed-limit|--speed-time|--retry|--retry-max-time|--proto|--proto-redir) shift 2 ;;
    -*) shift ;;
    *) url="$1"; shift ;;
  esac
done
case "$url" in
  */cosign/releases/download/*) key=cosign ;;
  */releases/latest) key=latest ;;
  *.sigstore.json) key=bundle ;;
  */stack-k8s.tar.gz) key=tree ;;
  */tarball/main) key=main ;;
  */published-file) key=file ;;
  *) echo "stub curl: unexpected $url" >&2; exit 3 ;;
esac
[ -z "$config" ] || echo "$key $config" >>"$CASE/config"
case "$(next "$key")" in
  ok) ;;
  cut) printf 'half' >"$out"; echo "curl: (18) transfer closed with bytes remaining" >&2; exit 18 ;;
  reset) echo "curl: (56) connection reset by peer" >&2; exit 56 ;;
  404) echo "curl: (22) The requested URL returned error: 404" >&2; exit 22 ;;
  tampered) if [ "$key" = cosign ]; then printf 'other bytes' >"$out"; else { cat "$FX/$key"; printf 'x'; } >"$out"; fi; exit 0 ;;
esac
if [ "$key" = latest ]; then
  : >"$out"
  printf '%s' "https://stub.invalid/releases/tag/v9.9.9"
  exit 0
fi
cp "$FX/$key" "$out"
STUB
cat >"$fx/cosign" <<'STUB'
#!/usr/bin/env bash
blob=""
[ "$1" != verify-blob ] || blob="${*: -1}"
case "$(next "$1")" in
  ok) ;;
  empty) echo "Error: no valid bundles exist in registry" >&2; exit 1 ;;
  tuf) echo "Error: getting trusted root: tuf: failed to fetch metadata" >&2; exit 1 ;;
  dial) echo 'Error: Get "https://ghcr.io/v2/": dial tcp: lookup ghcr.io: no such host' >&2; exit 1 ;;
  unsigned) echo "Error: no signatures found" >&2; exit 1 ;;
  wrongid) echo "Error: no matching CertificateIdentity found; no valid bundles exist in registry" >&2; exit 1 ;;
esac
if [ -n "$blob" ] && ! cmp -s "$blob" "$FX/tree"; then echo "Error: invalid signature when validating ASN.1 encoded signature" >&2; exit 1; fi
exit 0
STUB
chmod +x "$fx"/bin/* "$fx/cosign"
pin="$("$fx/bin/sha256sum" "$fx/cosign" | cut -d' ' -f1)"
tree="$(sed -E "s/^(COSIGN_SHA256_[a-z0-9_]+)=\"[0-9a-f]+\"/\1=\"$pin\"/" <<<"$tree")"

printf '%s\n' '#!/usr/bin/env bash' 'set -euo pipefail' 'CONSOLE_TOKEN="${CONSOLE_TOKEN:-}"' 'STACK_ARGS=()' \
	'say() { printf ">> %s\n" "$*"; }' 'die() { printf "!! %s\n" "$*" >&2; exit 1; }' \
	"$tree" 'tree_bootstrap' 'bash "$ROOT/deploy.sh"' >"$work/tree.sh"
printf '%s\n' '#!/usr/bin/env bash' 'set -euo pipefail' ". \"$PWD/$LIB\"" 'vf_init' \
	'f="$(vf_file WANT "the published file" 1 https://stub.invalid/published-file)"' 'cmp -s "$f" "$FX/file"' 'echo VERIFIED' >"$work/lib.sh"
want="$("$fx/bin/sha256sum" "$fx/file" | cut -d' ' -f1)"

run() { # NAME SCRIPT [KEY=PLAN ...]; MAIN=1 for INSTALL_FROM_MAIN=1
	name="$1"
	local script="$2" p
	shift 2
	CASE="$work/case-$name"
	mkdir -p "$CASE/tmp"
	: >"$CASE/calls"
	for p in "$@"; do printf '%s\n' "${p#*=}" >"$CASE/plan.${p%%=*}"; done
	rc=0
	out="$(env -i PATH="$fx/bin:/usr/bin:/bin" HOME="$work" TMPDIR="$CASE/tmp" FX="$fx" CASE="$CASE" WANT="$want" \
		STACK_RELEASES=https://stub.invalid/releases STACK_MAIN_TARBALL=https://stub.invalid/tarball/main \
		INSTALL_FROM_MAIN="${MAIN:-0}" CONSOLE_TOKEN="${MAIN:+stub-bearer}" bash "$script" 2>&1 </dev/null)" || rc=$?
}
passes() { # WORD
	{ [ "$rc" = 0 ] && grep -q "$1" <<<"$out"; } || bad "$name: it did not pass (rc=$rc): $(tail -n 2 <<<"$out")"
}
refuses() { # WORDS
	{ [ "$rc" != 0 ] && grep -qF -- "$1" <<<"$out" && ! grep -qE 'TREE RAN|^VERIFIED' <<<"$out"; } \
		|| bad "$name: it was not refused with '$1' (rc=$rc): $(tail -n 2 <<<"$out")"
}
tries() { # KEY MIN MAX
	local n
	n="$(grep -cx -- "$1" "$work/case-$name/calls" || true)"
	{ [ "$n" -ge "$2" ] && [ "$n" -le "$3" ]; } || bad "$name: $1 was asked $n times, wanted $2 to $3"
}

# ---- downloads of a piped deploy --------------------------------------------------------------------
run clean "$work/tree.sh"; passes 'TREE RAN'
for key in latest tree bundle cosign; do
	run "cut-$key" "$work/tree.sh" "$key=cut ok"; passes 'TREE RAN'; tries "$key" 2 2
done
run reset-tree "$work/tree.sh" "tree=reset reset ok"; passes 'TREE RAN'; tries tree 3 3
MAIN=1 run cut-main "$work/tree.sh" "main=cut ok"; passes 'TREE RAN'; tries main 2 2
[ "$(grep -c '^main header = "Authorization: Bearer stub-bearer"$' "$work/case-cut-main/config" || true)" = 2 ] \
	|| bad "cut-main: the second try did not carry the header the first one did"
run dead-latest "$work/tree.sh" latest=cut; refuses 'which release is the latest; nothing was changed'; tries latest 2 6
run dead-tree "$work/tree.sh" tree=cut; refuses 'could not download the tree'; tries tree 2 6
run dead-cosign "$work/tree.sh" cosign=cut; refuses 'could not download cosign'; tries cosign 2 6
MAIN=1 run dead-main "$work/tree.sh" main=cut; refuses 'could not fetch stack-k8s main'; tries main 2 6
run gone-bundle "$work/tree.sh" bundle=404; refuses 'carries no signed bundle'; tries bundle 1 1
run gone-cosign "$work/tree.sh" cosign=404; refuses 'could not download cosign'; tries cosign 1 1
run tampered-tree "$work/tree.sh" tree=tampered; refuses 'cosign refused the tree'; tries tree 1 1; tries verify-blob 1 1
run tampered-cosign "$work/tree.sh" cosign=tampered; refuses 'does not match its pinned SHA-256'; tries cosign 1 1
for t in tuf empty dial; do
	run "tree-$t-then-good" "$work/tree.sh" "verify-blob=$t ok"; passes 'TREE RAN'; tries verify-blob 2 2
done
run tree-always-tuf "$work/tree.sh" verify-blob=tuf; refuses 'cosign refused the tree'; tries verify-blob 2 5
run tree-wrong-identity "$work/tree.sh" verify-blob=wrongid; refuses 'cosign refused the tree'; tries verify-blob 1 1

# ---- the files the launchers take through lib/verified-fetch.sh ----------------------------------------
run lib-cut "$work/lib.sh" "file=cut ok"; passes '^VERIFIED'; tries file 2 2
run lib-dead "$work/lib.sh" file=cut; refuses 'could not download the published file'; tries file 2 6
run lib-gone "$work/lib.sh" file=404; refuses 'could not download the published file'; tries file 1 1
run lib-tampered "$work/lib.sh" file=tampered; refuses 'sha256 mismatch'; tries file 1 1

# ---- one helper, and no download round it -------------------------------------------------------------
block() { sed -n '/^# fetch: begin$/,/^# fetch: end$/p' "$1"; }
{ [ -n "$(block deploy.sh)" ] && [ "$(block deploy.sh)" = "$(block "$LIB")" ]; } || bad "the fetch block of deploy.sh and of $LIB is not the same"
# A health probe (-m N, --max-time) is not a download, and its answer installs nothing.
for f in deploy.sh install.sh "$LIB"; do
	outside="$(sed '/^# fetch: begin$/,/^# fetch: end$/d' "$f" | grep -vE '^[[:space:]]*#' \
		| grep -E '(^|[;&|(!"[:space:]])curl[[:space:]]+-[A-Za-z]*[LI]' || true)"
	[ -z "$outside" ] || bad "$f: a download does not go through fetch: $outside"
done

# ---- an image pull, and a source clone on the builder (lib/try-again.sh) ----------------------------------
# Every pull and clone is in that file: one left outside it is one try.
bare="$(git grep -nE 'docker"?,? "?pull|git clone' -- '*.sh' ':!lib/try-again.sh' ':!scripts/gates-have-teeth.sh' ':!scripts/downloads-are-retried.sh' | grep -vE '^[^:]+:[0-9]+:[[:space:]]*#' || true)"
[ -z "$bare" ] || bad "an image pull or a clone is tried once: $bare"
wf="$(git grep -nE 'curl .*https://' -- '.github/workflows/*.yml' | grep -vE ':[[:space:]]*#| --retry ' || true)"
[ -z "$wf" ] || bad "a workflow downloads with one try: $wf"
cat >"$fx/bin/docker" <<'STUB'
#!/usr/bin/env bash
case "$(next docker)" in
  ok) echo sha256:stub ;;
  cut) echo 'error pulling image: read tcp: connection reset by peer' >&2; exit 1 ;;
  denied) echo 'Error response from daemon: pull access denied for x, repository does not exist' >&2; exit 1 ;;
  gone) echo 'Error response from daemon: manifest unknown' >&2; exit 1 ;;
  limited) echo 'Error response from daemon: toomanyrequests: You have reached your pull rate limit' >&2; exit 1 ;;
esac
STUB
cat >"$fx/bin/git" <<'STUB'
#!/usr/bin/env bash
echo "$*" >>"$CASE/git"
case " $* " in *" pull "*) [ ! -f "$CASE/nopull" ]; exit ;; esac
[ "$1" = clone ] || exit 0
into="${*: -1}"
mkdir "$into" || exit 1
echo half >"$into/file"
[ "$(next clone)" = ok ] || exit 128
echo whole >"$into/file"
mkdir "$into/.git"
STUB
chmod +x "$fx/bin/docker" "$fx/bin/git"
printf '%s\n' 'set -euo pipefail' '. lib/try-again.sh' 'docker_pull registry.invalid/x' 'echo PULLED' >"$work/pull.sh"
printf '%s\n' 'set -euo pipefail' '. lib/try-again.sh' 'die() { printf "!! %s\n" "$*" >&2; exit 1; }' 'mkdir -p "$CASE/src"' \
	'far() { bash -c "${2//\/root\/src/$CASE/src}"; }' 'builder_source far node tokenfuse' 'cat "$CASE/src/tokenfuse/file"' >"$work/clone.sh"
if [ ! -f lib/try-again.sh ]; then
	bad "no lib/try-again.sh: pulls and clones were measured NOTHING"
else
	run pull-cut "$work/pull.sh" "docker=cut cut ok"; passes PULLED; tries docker 3 3
	run pull-dead "$work/pull.sh" docker=cut; refuses 'connection reset'; tries docker 3 5
	run pull-denied "$work/pull.sh" docker=denied; refuses 'pull access denied'; tries docker 1 1
	run pull-gone "$work/pull.sh" docker=gone; refuses 'manifest unknown'; tries docker 1 1
	run pull-limited "$work/pull.sh" docker=limited; refuses 'toomanyrequests'; tries docker 1 1
	run clone-cut "$work/clone.sh" "clone=cut ok"; passes '^whole$'; tries clone 2 2
	[ "$(ls "$work/case-clone-cut/src")" = tokenfuse ] || bad "clone-cut: a half clone is left beside the source"
	run clone-dead "$work/clone.sh" clone=cut; refuses 'could not clone tokenfuse'; tries clone 3 5
	[ ! -e "$work/case-clone-dead/src/tokenfuse" ] || bad "clone-dead: a half clone stands where the build reads its source"
	mkdir -p "$work/case-clone-there/src/tokenfuse/.git"; echo whole >"$work/case-clone-there/src/tokenfuse/file"
	run clone-there "$work/clone.sh"; passes '^whole$'; tries clone 0 0
	grep -q ' pull -q --ff-only$' "$work/case-clone-there/git" 2>/dev/null || bad "clone-there: a source that is there is not brought up to date"
	mkdir -p "$work/case-clone-half/src/tokenfuse"; echo half >"$work/case-clone-half/src/tokenfuse/file"
	run clone-half "$work/clone.sh" clone=ok; passes '^whole$'
	[ "$(ls "$work/case-clone-half/src")" = tokenfuse ] || bad "clone-half: something is left beside the source"
	mkdir -p "$work/case-clone-stale/src/tokenfuse/.git"; echo whole >"$work/case-clone-stale/src/tokenfuse/file"; : >"$work/case-clone-stale/nopull"
	run clone-stale "$work/clone.sh"; passes 'could not be brought up to date, building what is there'
fi

[ "$problems" = 0 ] || exit 1
echo "OK: downloads-are-retried (invariants 87 and 94): a cut download, image pull or clone and an unfinished signature check are tried again within a limit; a 404, another identity and changed bytes are refused at once"
