#!/usr/bin/env bash
# Every kubeconform run keeps the schemas it downloads (invariant 109).
#
# Without `-cache`, each run downloads every schema again, and the teeth run makes
# hundreds of runs. One failed download turned a gate red on a clean tree and
# every teeth case of that gate UNJUDGEABLE.
#
# (A) every line in a tracked script or workflow that runs kubeconform goes through
# scripts/lib/kubeconform-cached.sh, and none passes -ignore-missing-schemas.
# (B) the wrapper, run here with a stand-in kubeconform, passes -cache, creates the
# directory, keeps the exit code, publishes a whole schema by rename and never
# publishes a broken one. No kubeconform and no network are needed.
set -euo pipefail
cd "$(dirname "$0")/.."
exec python3 - <<'PY'
import os, pathlib, re, subprocess, sys, tempfile

WRAP = pathlib.Path("scripts/lib/kubeconform-cached.sh")
# This gate and the teeth script spell the calls they look for, so they are not judged.
SELF = {"scripts/kubeconform-is-cached.sh", "scripts/gates-have-teeth.sh", str(WRAP)}
# `[kc, ...`, `"$kc" ...`, `kubeconform -flag`, and any -strict run in a file that names kubeconform.
CALL = re.compile(r"""\[\s*kc\b|"\$\{?kc\}?"\s+-|(?:^|[;&|(\s/])kubeconform["']?\s+-[a-z]""")
STRICT = re.compile(r"""(?:^|[\s"'])-strict\b""")

files = subprocess.run(["git", "ls-files", "-co", "--exclude-standard", "*.sh", "*.py", "*.yml",
                        "*.yaml", ".githooks/*", "Makefile"],
                       capture_output=True, text=True, check=True).stdout.split()
errors, calls = [], 0
for name in sorted(set(files)):
    path = pathlib.Path(name)
    if name in SELF or not path.is_file():
        continue
    text = path.read_text(errors="replace")
    if "kubeconform" not in text:
        continue
    joined = re.sub(r"\\\n\s*", " ", text)
    for line in joined.splitlines():
        s = line.strip()
        if s.startswith("#") or s.startswith("echo "):
            continue
        if "-ignore-missing-schemas" in s:
            errors.append(f"{name}: passes -ignore-missing-schemas, so a missing schema is no longer an error: {s[:120]}")
        if not (CALL.search(s) or STRICT.search(s)):
            continue
        calls += 1
        if "kubeconform-cached.sh" not in s and not re.search(r"\bKCC\b", s):
            errors.append(f"{name}: runs kubeconform without -cache (go through {WRAP}): {s[:120]}")
    if re.search(r"(?m)^KCC\s*=", text) and not re.search(r'(?m)^KCC\s*=\s*"scripts/lib/kubeconform-cached\.sh"\s*$', text):
        errors.append(f"{name}: KCC is not {WRAP}")

if not calls:
    print("FAIL: no kubeconform run was found in any tracked script, so this measured nothing.")
    sys.exit(1)

if not WRAP.is_file():
    errors.append(f"{WRAP} does not exist")
else:
    if "-ignore-missing-schemas" in "".join(l for l in WRAP.read_text().splitlines() if not l.lstrip().startswith("#")):
        errors.append(f"{WRAP} passes -ignore-missing-schemas, so a missing schema is no longer an error")
    tmp = pathlib.Path(tempfile.mkdtemp())
    stub = tmp / "kc"
    # The stand-in writes one whole schema and one cut in half into the directory
    # -cache names, reports what it was given, and exits as it is told.
    stub.write_text('#!/bin/sh\n[ "$1" = -cache ] || exit 90\nd="$2"; shift 2\n[ -d "$d" ] || exit 91\n'
                    'ls "$d" >"$SEEN"; echo "$d" >"$DIR"; printf "%s\\n" "$*" >"$ARGS"\n'
                    'printf \'{"type":"object"}\' >"$d/whole"; printf \'{"type":"obj\' >"$d/cut"\nexit "${RC:-0}"\n')
    stub.chmod(0o755)
    for label, env_cache, want in (("KUBECONFORM_CACHE", "set/deep", tmp / "set/deep"),
                                   ("the XDG default", "", tmp / "xdg/kubeconform")):
        env = dict(os.environ, XDG_CACHE_HOME=str(tmp / "xdg"), SEEN=str(tmp / "seen"),
                   DIR=str(tmp / "dir"), ARGS=str(tmp / "args"), RC="7")
        env.pop("KUBECONFORM_CACHE", None)
        if env_cache:
            env["KUBECONFORM_CACHE"] = str(tmp / env_cache)
        def go():
            return subprocess.run(["bash", str(WRAP), str(stub), "-strict", "a b.yaml"], env=env,
                                  capture_output=True, text=True)
        r = go()
        if r.returncode != 7:
            errors.append(f"{label}: the wrapper exited {r.returncode} where kubeconform exited 7 (a stand-in exits 90 without -cache): {r.stderr.strip()[:200]}")
            continue
        if (tmp / "args").read_text().strip() != "-strict a b.yaml":
            errors.append(f"{label}: the wrapper changed the arguments")
        if pathlib.Path((tmp / "dir").read_text().strip()) == want:
            errors.append(f"{label}: kubeconform writes straight into the shared directory, and its write is not atomic")
        got = sorted(p.name for p in want.iterdir()) if want.is_dir() else None
        if got != ["whole"]:
            errors.append(f"{label}: {want} holds {got} after a run, not just the whole schema")
        env["RC"] = "0"
        r = go()
        if r.returncode != 0 or (tmp / "seen").read_text().split() != ["whole"]:
            errors.append(f"{label}: the second run was not handed the cached schema (exit {r.returncode})")

if errors:
    for e in errors:
        print(f"FAIL: {e}")
    sys.exit(1)
print(f"OK: {calls} kubeconform run(s), every one through the schema cache; the cache takes whole schemas only.")
PY
