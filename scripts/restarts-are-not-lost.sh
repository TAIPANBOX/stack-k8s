#!/usr/bin/env bash
# CLAUDE.md invariant 116: a restart asked for in the same second as another one is asked for again, and neither is lost nor ends a run.
#
# `kubectl rollout restart` writes the time, to the second, into the pod template. A second restart of the same deployment in
# that second changes nothing, and kubectl refuses it. Two steps of one deploy that each restart wardryx met that on
# 2026-12-30: the deploy ended there, with the newer file written and no pod that had read it.
#
#   A. Every restart in a tracked shell script outside scripts/ and evidence/ goes through rollout_restart of lib/restart.sh, and
#      the script that calls it sources it.
#   B. rollout_restart, on a kubectl that refuses the first two times for that reason, ends 0 with one restart made; on any
#      other refusal it asks once, says kubectl's words and fails; and it does not ask for ever.
#   C. Two restarts through lib/tool-hold.sh's own path in one second: the settle goes on.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 2
fail=0
bad() { printf 'FAIL: %s\n' "$*"; fail=1; }

python3 - <<'PY' || fail=1
import re, subprocess, sys
files = [f for f in subprocess.run(["git", "ls-files", "*.sh"], capture_output=True, text=True).stdout.split()
         if not f.startswith(("scripts/", "evidence/")) and "/evidence/" not in f]
call = re.compile(r'(?:^|[;&|({!]|(?<!, )\bthen\b|\bdo\b|\belse\b|\bif\b)\s*(?:k_|k|kubectl)\s[^|;]*\brollout restart\b')
through, bad = 0, 0
for f in files:
    text = open(f).read()
    lines = [l for l in text.split("\n") if not l.lstrip().startswith("#")]
    for l in lines:
        if call.search(l):
            print(f"FAIL: A. {f} restarts without rollout_restart: {l.strip()[:110]}"); bad = 1
    mine = [l for l in lines if re.search(r"\brollout_restart (k_|k|kubectl) ", l)]
    through += len(mine)
    if mine and not re.search(r'^\s*\. ".*restart\.sh"', text, re.M):
        print(f"FAIL: A. {f} calls rollout_restart and does not source lib/restart.sh"); bad = 1
if not through:
    print("FAIL: A. no script restarts anything through rollout_restart: measured NOTHING"); bad = 1
sys.exit(bad)
PY

W="$(mktemp -d)" || exit 2
trap 'rm -rf "$W"' EXIT
if [ ! -f lib/restart.sh ]; then bad "B. there is no lib/restart.sh: measured NOTHING"; exit 1; fi
# `sleep` is a function that waits nothing, so this takes no time; the refusal is kubectl's own text.
cat >"$W/stand-in.sh" <<'SH'
set -uo pipefail
sleep() { echo "$1" >>"$W/slept"; }
SAME='error: failed to create patch for wardryx: if restart has already been triggered within the past second, please wait before attempting to trigger another'
k_() {
  case "$*" in *"rollout restart"*) ;; *) cat >/dev/null; return 0 ;; esac
  echo x >>"$W/asked"
  n="$(grep -c . "$W/asked")"
  if [ "$n" -le "$REFUSE" ]; then echo "$WORDS" >&2; return 1; fi
  echo x >>"$W/restarted"
}
WORDS="${WORDS:-$SAME}"
. lib/restart.sh
SH
export W
count() { if [ -f "$W/$1" ]; then grep -c . "$W/$1"; else echo 0; fi; }
try() { rm -f "$W/asked" "$W/restarted" "$W/slept"; out="$(bash -c '. "$W/stand-in.sh"; rollout_restart k_ "-n x rollout restart deployment/wardryx"' 2>&1)"; rc=$?; }
REFUSE=2 try
[ "$rc" = 0 ] && [ "$(count restarted)" = 1 ] && [ "$(count slept)" = 2 ] || bad "B. a restart refused twice for the second it came in ends $rc with $(count restarted) restart(s) and $(count slept) wait(s)"
REFUSE=99 WORDS='Error from server (Forbidden): no' try
[ "$rc" != 0 ] && [ "$(count asked)" = 1 ] && grep -q Forbidden <<<"$out" || bad "B. another refusal is asked $(count asked) time(s), ends $rc and says: $out"
REFUSE=99 try
[ "$rc" != 0 ] && [ "$(count asked)" -le 6 ] && grep -q 'past second' <<<"$out" || bad "B. a refusal that never ends is asked $(count asked) time(s) and ends $rc"

rm -f "$W/asked" "$W/restarted" "$W/slept"
out="$(REFUSE=1 bash -c '. "$W/stand-in.sh"
  die() { echo "!! $*" >&2; exit 1; }; note() { :; }
  . lib/tool-hold.sh
  tool_hold_current() { :; }; tool_hold_preview_say() { :; }; tool_hold_block() { echo "- name: x"; }; tool_hold_document() { cat; }; tool_hold_fresh_clear() { :; }
  TOOL_HOLD_ON=1 TOOL_HOLD_STATE=absent
  tool_hold_settle && echo SETTLED' 2>&1)"
grep -q '^SETTLED$' <<<"$out" && [ "$(count restarted)" = 1 ] || bad "C. the tool hold's settle, right after another restart of wardryx, stops: $out"

[ "$fail" = 0 ] || exit 1
echo "OK: restarts-are-not-lost (invariant 116): every restart goes through rollout_restart, which asks again when kubectl refuses the second one of a second, and only then"
