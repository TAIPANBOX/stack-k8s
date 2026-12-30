#!/usr/bin/env bash
#
# Enforces CLAUDE.md invariant 111: no script of this repository writes, reads or applies a file with a name
# known in advance in a directory every user of a machine can write to.
#
# WHY. /tmp is shared. A name written there as root can be a symlink somebody else put there first, and a name
# written in one ssh call and used in the next can be another file by then: the installers did both, with
# the StorageClasses, Calico's Installation, the cloud controllers, and a Python program that root ran with the
# Hetzner token in its environment. They now send each document on stdin, so a node keeps no file at all, and a
# failure leaves none behind. A file a script does need is made in a directory of `mktemp -d` (0700) or by `mktemp`.
#
#   A. text, every tracked shell script outside scripts/: a path under /tmp, /var/tmp or /dev/shm is refused,
#      `$$` in it included, and the bare directory too (`cd /tmp`, `"/tmp/"name`), unless it is the template of a mktemp call. CONTAINER lists the paths that are
#      inside a pod's own emptyDir, each by file and text.
#   B. the firewall step of install.sh, run: the token is read from stdin's first line, python3 gets the program
#      from the rest of the same stdin, the token is on no command line, and no file is left.
#   C. the first-device step of tunnel/up.sh, run: what the console says beside the config is the device's private
#      key, as a QR. It is shown on a terminal, or with SHOW_QR=1. Where stderr is no terminal (a journal, a CI log,
#      a remote command's record) neither it nor the key is printed, only the file and how to show it.
#
# No script to read, no mktemp anywhere or no firewall step: each fails, having measured nothing.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1

fail=0
bad() { printf 'FAIL node-files-are-private: %s\n' "$*"; fail=1; }

python3 - <<'PY' || fail=1
import os, re, subprocess, sys
CONTAINER = {("evidence/browser-sandbox-k3s/run.sh", "/tmp/e.ndjson")}
files = [f for f in subprocess.run(["git", "ls-files", "*.sh"], capture_output=True, text=True, check=True).stdout.split()
         if not f.startswith("scripts/") and os.path.isfile(f)]
bad, templates, used = [], 0, set()
PATH = re.compile(r"(?:\$\{TMPDIR:-/tmp\}|\$TMPDIR|\$\{TMPDIR\}|/var/tmp|/dev/shm|(?<![\w.$}{/-])/tmp)(?![\w.-])(?:/[^\s\"';&|)<>\\,]*)?")
for f in files:
    for n, line in enumerate(open(f), 1):
        if line.lstrip().startswith("#"):
            continue
        for m in PATH.finditer(line):
            path = m.group(0)
            if path == "/tmp" and line[:m.start()].endswith("mountPath: "):
                continue  # a pod's own emptyDir
            if re.search(r"mktemp( -d)? \"?$", line[:m.start()]) and path.endswith("XXXXXX"):
                templates += 1
            elif (f, path) in CONTAINER:
                used.add((f, path))
            else:
                bad.append(f"{f}:{n}: {path} is a name known in advance in a shared directory")
for f, path in sorted(CONTAINER - used):
    bad.append(f"{f}: no longer names {path}, so its line in CONTAINER is taken out")
if not files or not templates:
    bad.append(f"{len(files)} script(s) and {templates} mktemp template(s) found: measured NOTHING")
for b in bad:
    print("FAIL node-files-are-private: " + b)
sys.exit(1 if bad else 0)
PY

# ---- B. the firewall step, run ---------------------------------------------------------------------------
work="$(mktemp -d)" || exit 1
trap 'rm -rf "$work"' EXIT
sed -n '/^    fw_program() {/,/fw_program; } | sh_ /p' install.sh >"$work/step"
if ! grep -q 'fw_program; } | sh_ ' "$work/step"; then
	bad "install.sh has no fw_program piped into sh_: the firewall step was measured NOTHING"
	exit 1
fi
mkdir -p "$work/bin" "$work/tmp"
real="$(command -v python3)"
cat >"$work/bin/python3" <<STUB
#!/bin/sh
printf '%s\n' "\$*" >"$work/argv"
cat >"$work/program"
printf '%s' "\${HCLOUD_TOKEN:-}" >"$work/token"
STUB
chmod +x "$work/bin/python3"
TOKEN="$(printf 'gate-%020d' 7)"
(
	export PATH="$work/bin:$PATH" TMPDIR="$work/tmp"
	HCLOUD_TOKEN="$TOKEN" FIRST=node OPERATOR_IP=203.0.113.7
	export -n HCLOUD_TOKEN
	ALL_NODES=(198.51.100.1 198.51.100.2)
	sh_() { printf '%s\n' "$2" >"$work/remote"; ( cd "$work/tmp" && sh -c "$2" ); }
	set -euo pipefail
	. "$work/step"
) >"$work/out" 2>&1 || bad "the firewall step ended red: $(tail -n 1 "$work/out")"
[ "$(cat "$work/token" 2>/dev/null)" = "$TOKEN" ] || bad "the firewall program does not get the token in its environment"
grep -qF "$TOKEN" "$work/remote" "$work/argv" 2>/dev/null && bad "the token is on a command line of the firewall step"
grep -qF "$TOKEN" "$work/program" 2>/dev/null && bad "the token is read as part of the firewall program"
[ "$(cat "$work/argv" 2>/dev/null)" = "- 203.0.113.7 198.51.100.1 198.51.100.2" ] \
	|| bad "the firewall program is not run from stdin with the operator's address and the nodes: $(cat "$work/argv" 2>/dev/null)"
{ grep -q '^import json' "$work/program" && "$real" -c 'import ast, sys; ast.parse(open(sys.argv[1]).read())' "$work/program" && grep -q 'everything inbound dropped' "$work/program"; } 2>/dev/null \
	|| bad "the firewall program does not reach python3 whole"
[ -z "$(ls -A "$work/tmp")" ] || bad "the firewall step leaves a file behind: $(ls -A "$work/tmp")"

# C. the first device's key and a stderr that is no terminal.
awk '/^# ---- the first device /{f=1} /^cat <<EOF$/{f=0} f' tunnel/up.sh >"$work/device"
if ! grep -q 'issue-device' "$work/device"; then
	bad "tunnel/up.sh has no first-device step where this gate looks, so it measured NOTHING"
else
	cat >"$work/device.sh" <<'RUN'
set -euo pipefail
say() { :; }
die() { echo "die: $*"; exit 1; }
kubectl() {
	case "$*" in
		*configmap*) printf 'console.test' ;;
		*) echo 'qr of sekret' >&2; echo '████ QRBLOCK' >&2; echo 'PrivateKey = SEKRETKEY' >&2
		   [ -z "${ISSUE_FAILS:-}" ] || return 1
		   echo '[Interface]' ;;
	esac
}
TUN_NS=t SRC_NS=s POD=p CONF_OUT="$1/console.test.conf"
. "$1/device"
RUN
	cat >"$work/on-terminal.py" <<'PY'
import os, pty, subprocess, sys
m, s = pty.openpty()
p = subprocess.Popen(sys.argv[1:], stderr=s, stdout=s)
os.close(s)
out = b""
while True:
    try:
        d = os.read(m, 4096)
    except OSError:
        break
    if not d:
        break
    out += d
sys.stdout.write(out.decode("utf-8", "replace"))
sys.exit(p.wait())
PY
	out="$(bash "$work/device.sh" "$work" 2>&1)" || bad "the first-device step does not finish: $out"
	grep -qE 'qr of sekret|QRBLOCK|SEKRETKEY' <<<"$out" && bad "stderr is no terminal and the first device's private key is printed"
	{ grep -q "$work/console.test.conf" <<<"$out" && grep -q 'qrencode' <<<"$out"; } || bad "with no terminal, the file and how to show it are not named: $out"
	out="$("$real" "$work/on-terminal.py" bash "$work/device.sh" "$work")" || bad "the first-device step does not finish on a terminal: $out"
	grep -q 'qr of sekret' <<<"$out" || bad "what the console printed is not shown on a terminal: $out"
	out="$(SHOW_QR=1 bash "$work/device.sh" "$work" 2>&1)" || bad "the first-device step does not finish with SHOW_QR=1: $out"
	grep -q 'qr of sekret' <<<"$out" || bad "SHOW_QR=1 does not show what the console printed: $out"
	out="$(ISSUE_FAILS=1 bash "$work/device.sh" "$work" 2>&1)" && bad "a device that was not issued ends the step green"
	grep -qE 'QRBLOCK|SEKRETKEY' <<<"$out" && bad "a failed first device prints a key where stderr is no terminal"
	grep -q 'qr of sekret' <<<"$out" || bad "a failed first device does not show what the console said: $out"
fi

[ "$fail" = 0 ] || exit 1
echo "OK: node-files-are-private (invariant 111): no script names a file in advance in a shared directory, and the firewall program and its token travel on stdin alone; the first device's key reaches a terminal only"
