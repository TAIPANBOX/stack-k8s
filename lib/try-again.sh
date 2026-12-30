# shellcheck shell=bash
# What is not a plain file is tried again too (CLAUDE.md invariant 87): an image pull, and the clone of a source
# on the builder. lib/verified-fetch.sh has the files. Sourced by the three launchers, identity/up.sh and the
# gates that run an image; not run. (gate: scripts/downloads-are-retried.sh)
#
# At most four tries, 2, 4 and 6 seconds apart. An answer that trying again cannot change ends at once.
TRY_AGAIN=4

docker_pull() { # IMAGE: silent when it worked; what docker said last on stderr when it did not
  local said try=1
  while ! said="$(docker pull -q "$1" 2>&1)"; do
    case "$said" in
      *denied* | *toomanyrequests* | *"rate limit"* | *unauthorized* | *"manifest unknown"* | *": not found"* | *"invalid reference format"* | *"docker API"* | *"docker daemon"*) try=$TRY_AGAIN ;;
    esac
    if [ "$try" -ge "$TRY_AGAIN" ]; then printf '%s\n' "$said" | tail -n 1 >&2; return 1; fi
    sleep $((try * 2))
    try=$((try + 1))
  done
}

# RUNNER is the caller's sh_ or su_. The clone is made under another name and moved, and only a directory
# with a .git is taken for the source: a clone that was cut is made again. An update is asked for once, and a
# build from what is there says so.
builder_source() { # RUNNER HOST REPO: /root/src/REPO, cloned or brought up to date
  local try=1 r="$3"
  while ! "$1" "$2" "sh -c \"cd /root/src && if [ -d $r/.git ]; then git -C $r pull -q --ff-only || echo '   $r: could not be brought up to date, building what is there' >&2; else rm -rf $r.new && git clone -q --depth 1 https://github.com/TAIPANBOX/$r.git $r.new && rm -rf $r && mv $r.new $r; fi\""; do
    [ "$try" -lt "$TRY_AGAIN" ] || die "could not clone $r on the builder in $TRY_AGAIN tries"
    sleep $((try * 2))
    try=$((try + 1))
  done
  echo "   $r ok"
}
