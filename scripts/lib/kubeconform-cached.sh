#!/usr/bin/env bash
# Usage: scripts/lib/kubeconform-cached.sh <kubeconform> [flags] <files>
#
# Runs kubeconform with `-cache`. The directory is $KUBECONFORM_CACHE, else
# ${XDG_CACHE_HOME:-$HOME/.cache}/kubeconform. A missing schema is still an error.
#
# kubeconform v0.8.0 writes a cache file in place (os.WriteFile, its mutex covers
# one process), so another process can read half a file, and a run killed half way
# leaves it there for good. So each run works on its own copy of the directory, and
# what it downloaded is moved in by rename, only if it parses as JSON.
set -euo pipefail
kc="$1"
shift
cache="${KUBECONFORM_CACHE:-${XDG_CACHE_HOME:-$HOME/.cache}/kubeconform}"
mkdir -p "$cache"
mine="$(mktemp -d "$cache/.run.XXXXXX")"
trap 'rm -rf "$mine"' EXIT
for f in "$cache"/*; do
	[ -f "$f" ] && cp "$f" "$mine/"
done
rc=0
"$kc" -cache "$mine" "$@" || rc=$?
for f in "$mine"/*; do
	[ -f "$f" ] && [ ! -f "$cache/${f##*/}" ] || continue
	if python3 -c 'import json,sys; json.load(open(sys.argv[1]))' "$f" 2>/dev/null; then
		mv -f "$f" "$cache/"
	fi
done
exit "$rc"
