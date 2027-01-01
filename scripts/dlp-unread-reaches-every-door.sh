#!/usr/bin/env bash
# CLAUDE.md invariant 118: what happens to a file that no scanner reads (a PDF, an office document, an archive, a sound, a
# film) is tokenfuse's default until an operator chooses, and one choice holds at every gateway door and across upgrades.
#
# WHAT IT HOLDS
#
#   A. every workload under manifests/ with a container that runs tokenfuse's gateway (its image, and the bare binary as its
#      command; the MCP broker, which reads no files, has arguments) is a door lib/dlp-unread.sh knows, and runs tokenfuse v1.43.0
#      or later: an older one passes over TOKENFUSE_DLP_UNREAD without a word. No manifest names the variable, because
#      `kubectl apply` puts back what a manifest declares and leaves alone what it does not: a literal would take the
#      operator's choice away on every run without the flag. Nothing else here names it but the library, the flag and its
#      default in the launchers, so no patch and no later step moves it.
#   B. lib/dlp-unread.sh, run with a stand-in for kubectl that keeps what each door has. A given word is on the doors there
#      are before the apply, so a pod of the new image never starts on the default where the operator chose otherwise, and on
#      a door this run made after it. Without the flag nothing is changed but a door that lacks the gateway's word. Doors
#      that disagree, and a word this deploy does not write, stop the run before the apply.
#   C. the words: pictures, refuse and note, exactly. Any other is refused, by name of the flag and with the three words.
#   D. every deploy path takes --dlp-unread, checks it and settles it once before its first apply and once after the
#      Bedrock door.
#   E. verify.sh and security-tests.sh say what each door does with such a file, and name the door that lets it go on: a
#      note, because the operator chose it, and a failure for a word tokenfuse does not start on, for a cluster that does not
#      answer and for no door at all. Each launcher puts the library beside them on the node.
#
# It refuses to report OK when it measured nothing: no door, no library, no deploy path.
#
# Scenarios: features/an-operator-chooses-what-happens-to-files-nobody-reads.feature. Teeth: scripts/gates-have-teeth.sh,
# "dlp-unread: ...". That `kubectl apply` leaves the value alone on a real API server: evidence/tunnel-keeps-values-k3s/run.sh.
set -euo pipefail
cd "$(dirname "$0")/.."
exec python3 - <<'PY'
import atexit, os, pathlib, re, shutil, subprocess, sys, tempfile

LIB = "lib/dlp-unread.sh"
VAR = "TOKENFUSE_DLP_UNREAD"
bad = []
if not os.path.exists(LIB):
    print(f"FAIL: there is no {LIB}, so this measured NOTHING. See CLAUDE.md invariant 118.")
    sys.exit(1)

# --- A
doors = []
for path in sorted(pathlib.Path("manifests").glob("*.yaml")):
    for doc in re.split(r"(?m)^---\s*$", path.read_text()):
        doc = "\n".join(l for l in doc.split("\n") if not l.lstrip().startswith("#"))
        if VAR in doc:
            bad.append(f"{path} names {VAR}, so every apply puts that value over the operator's")
        kind, name = re.search(r"(?m)^kind:\s*(\S+)", doc), re.search(r"(?m)^metadata:\s*\{?\s*(?:\n\s+)?name:\s*([\w-]+)", doc)
        what = f"{path}: {kind and kind.group(1)} {name and name.group(1)}"
        # A container, in the indented form every manifest here has: from its "- name:" to the next one at that depth.
        for box in re.split(r"(?m)^(?= {8,12}- (?:\{ *)?name:)", doc):
            image = re.search(r"(?m)^\s+image:\s*[\"']?\S*/tokenfuse:v?(\S+)", box)
            if not image or not re.search(r'(?m)^\s+command:\s*\["/usr/local/bin/tokenfuse"\]\s*(?:#.*)?$', box) or re.search(r"(?m)^\s+args:", box):
                continue
            if not kind or kind.group(1) != "Deployment" or not name:
                bad.append(what + " runs the gateway and is no Deployment, which lib/dlp-unread.sh sets")
                continue
            doors.append(name.group(1))
            if re.search(r"name:\s*([\w-]+)", box).group(1) != "gateway":
                bad.append(what + " runs the gateway in a container that is not called gateway, which lib/dlp-unread.sh sets")
            v = re.match(r"(\d+)\.(\d+)\.(\d+)@", image.group(1))
            if not v or tuple(map(int, v.groups())) < (1, 43, 0):
                bad.append(what + f" runs a tokenfuse before v1.43.0, which passes over {VAR} without a word")
known = re.search(r'(?m)^DLU_DOORS="([^"]*)"$', open(LIB).read())
for d in doors:
    if not known or d not in known.group(1).split():
        bad.append(f"{d} runs the gateway and {LIB} does not know it, so the operator's word never reaches it")
FLAG = (f'--dlp-unread) {VAR}="$2"; shift 2 ;;', f'{VAR}="${{{VAR}:-}}"')
for path in sorted(pathlib.Path(".").rglob("*")):
    if path.parts[0] in (".git", ".claude", "docs", "scripts", "evidence", "features", "lib", "manifests") or path.suffix == ".md" or not path.is_file():
        continue
    for line in path.read_text(errors="ignore").split("\n"):
        if VAR in line and not line.lstrip().startswith("#") and line.strip() not in FLAG:
            bad.append(f"{path} names {VAR} outside {LIB}, where nothing holds what it does: {line.strip()[:120]}")
if not doors:
    print("FAIL: no gateway under manifests/, so this measured NOTHING. See CLAUDE.md invariant 118.")
    sys.exit(1)

# --- B and C
work = tempfile.mkdtemp(prefix="dlp-unread-")
atexit.register(shutil.rmtree, work, True)
STUB = r'''
say() { printf 'say: %s\n' "$*"; }; die() { printf 'die: %s\n' "$*"; exit 1; }
k_() {
  printf '%s\n' "$*" >>"$W/calls"
  local n
  case "$*" in
    "-n agent-stack get deployment "*'containers[?(@.name=="gateway")].env[?(@.name=="TOKENFUSE_DLP_UNREAD")].value'*) n="$(sed 's/.*get deployment \([^ ]*\).*/\1/' <<<"$*")"
      [ -z "${DOWN:-}" ] || return 1
      [ ! -f "$W/doors/$n" ] || printf '%s|%s' "$n" "$(cat "$W/doors/$n")" ;;
    "-n agent-stack set env deploy/"*" -c gateway TOKENFUSE_DLP_UNREAD="*) n="$(sed 's#.* deploy/\([^ ]*\).*#\1#' <<<"$*")"
      [ -f "$W/doors/$n" ] && [ "${REFUSE:-}" != "$n" ] || return 1
      printf '%s' "${*##*=}" >"$W/doors/$n" ;;
    *) printf 'UNKNOWN %s\n' "$*" >>"$W/calls"; return 1 ;;
  esac
}
'''


def run(body, word="", on=None, **env):
    """on: the doors there are and the word each has, "" for none. Gives the exit code, what was said, what was asked and the doors after."""
    shutil.rmtree(os.path.join(work, "doors"), True)
    os.mkdir(os.path.join(work, "doors"))
    for d, v in (on or {}).items():
        open(os.path.join(work, "doors", d), "w").write(v)
    open(os.path.join(work, "calls"), "w").close()
    r = subprocess.run(["bash", "-c", "set -euo pipefail\n" + STUB + f". {LIB}\n" + body],
                       env={"PATH": os.environ["PATH"], "W": work, VAR: word, **env}, capture_output=True, text=True)
    after = {d: open(os.path.join(work, "doors", d)).read() for d in sorted(os.listdir(os.path.join(work, "doors")))}
    return r.returncode, r.stdout + r.stderr, open(os.path.join(work, "calls")).read(), after


def expect(when, got, want, writes=None):
    rc, out, calls, after = got
    if rc or after != want:
        bad.append(f"{when}: the doors have {after}, not {want} (exit {rc}): {out.strip()[:200]}")
    if writes is False and "set env" in calls:
        bad.append(f"{when}: the cluster was changed")
    if "UNKNOWN" in calls:
        bad.append(f"{when}: a call nobody expects: {calls.strip()[:200]}")


first, rest = "tokenfuse-gateway", [d for d in doors if d != "tokenfuse-gateway"]
if first not in doors or not rest:
    bad.append("the first gateway or a second door is not under manifests/, so nothing says that one word reaches both")


def every(v):
    return {d: v for d in doors}


before, after = "dlp_unread_check; dlp_unread_settle before", "dlp_unread_settle after"
made = "".join(f'[ -f "$W/doors/{d}" ] || : >"$W/doors/{d}"; ' for d in rest)   # what bedrock_door_settle does
for w in ("pictures", "refuse", "note"):
    expect(f"{w}, before the apply", run(before, w, every("")), every(w))
    expect(f"{w}, in place of another word", run(before, w, every("note" if w != "note" else "refuse")), every(w))
    expect(f"{w}, on a cluster with no door yet", run(before, w), {}, False)
    expect(f"{w}, a door this run made", run(f"{before}; {made}{after}", w, {first: ""}), every(w))
    expect(f"{w}, and the cluster is installed by this run", run(f"{before}; : >\"$W/doors/{first}\"; {made}{after}", w), every(w))
    expect(f"{w}, kept by a run without the flag", run(f"{before}; {after}", "", every(w)), every(w))
    expect(f"{w}, kept and given to a door made since", run(f"{before}; {made}{after}", "", {first: w}), every(w))
expect("no word given and none kept", run(f"{before}; {after}", "", every("")), every(""), False)

# what the run says: it has to be true of the doors
for w, on, want in (("", "", "are refused, pictures go on"), ("", "note", "kept"), ("note", "", "go on unread"), ("refuse", "", "pictures too"), ("pictures", "note", "are refused, pictures go on")):
    rc, out, _, _ = run(f"{before}; {after}", w, every(on))
    if want not in out or (want != "kept" and "kept" in out):
        bad.append(f"the run does not say what happens to a file (given '{w}', on the doors '{on}'): {out.strip()[:200]}")

# doors that disagree, and a word this deploy does not write: stopped before the apply, and the flag ends it
for when, on in (("a stricter word was cut short between two doors", {**every("note"), first: "refuse"}),
                 ("a second door has a word and the gateway none", {**every("note"), first: ""}),
                 ("a word this deploy does not write", {**every(""), first: "Notes"}),
                 ("a word with a command in it", {**every(""), first: "note;touch x"})):
    rc, out, calls, got = run(before, "", on)
    if rc == 0 or "set env" in calls or got != on or "--dlp-unread" not in out:
        bad.append(f"{when}, and a run without the flag goes on: {out.strip()[:200]}")
    expect(f"{when}, then the flag", run(before, "refuse", on), every("refuse"))
rc, out, _, _ = run(before, "", every("note"), DOWN="1")
if rc == 0:
    bad.append("the cluster does not answer, and the run goes on as if no word were kept")

for d in doors:
    rc, out, _, _ = run(before, "", every("note"), REFUSE=d)
    if rc == 0:
        bad.append(f"the cluster refuses the word on {d}, and the run goes on to the apply")
rc, out, _, _ = run(after, "note")
if rc == 0:
    bad.append("no door is there after the apply, and the run says what holds on it")

for w in ("Note", "notes", "off", "shadow", " note", "note ", "pictures,refuse", "1", "$(touch x)", "note;touch x"):
    rc, out, calls, _ = run("dlp_unread_check", w, every(""))
    if rc == 0 or calls:
        bad.append(f"the word '{w}' is taken, and tokenfuse does not start on it or reads it as another")
    elif not all(x in out for x in ("--dlp-unread", "pictures", "refuse", "note", "nothing has been installed")):
        bad.append(f"the word '{w}' is refused without the flag, the three words and that nothing was installed: {out.strip()[:200]}")

# --- D
paths = 0
for path in sorted(pathlib.Path(".").rglob("*.sh")):
    if ".git" in path.parts or ".claude" in path.parts or path.parts[0] in ("scripts", "evidence"):
        continue
    s = "\n".join(l for l in path.read_text().split("\n") if not l.lstrip().startswith("#"))
    apply_ = re.search(r'k_ "apply -k[^"]*manifests"', s)
    if not apply_:
        continue
    paths += 1
    if not re.search(r'(?m)^\s*--dlp-unread\) TOKENFUSE_DLP_UNREAD="\$2"; shift 2 ;;', s):
        bad.append(f"{path} does not take --dlp-unread")
    if '. "$ROOT/lib/dlp-unread.sh"' not in s:
        bad.append(f"{path} does not source {LIB}")
    chk, pre, adm, door, post = (re.search(r"(?m)^" + w, s) for w in ("dlp_unread_check$", "dlp_unread_settle before$", r"(?:sh_|su_) .*bash \S*policy/refresh\.sh", "bedrock_door_settle ", "dlp_unread_settle after$"))
    step = re.search(r"(?m)^\s*say \"step 1/", s)
    if not chk or not step or chk.start() > step.start():
        bad.append(f"{path} does not check the word before its first step")
    # Before the new release's admission policies, which need not admit the image that still runs.
    if not pre or not adm or not pre.start() < adm.start() < apply_.start():
        bad.append(f"{path} does not put the word on the doors before the new release goes in, so an upgrade refuses files for a while")
    if not post or not door or not apply_.start() < door.start() < post.start():
        bad.append(f"{path} does not settle the word after the Bedrock door, so a door made by this run has none")
if not paths:
    bad.append("no deploy path applies the manifests, so this measured NOTHING about --dlp-unread")

# --- E
TOLD = """
NS=agent-stack
ok() { printf 'ok: %s\\n' "$*"; }; note() { printf 'note: %s\\n' "$*"; }; bad() { printf 'bad: %s\\n' "$*"; }
kc() { k_ "-n agent-stack get deployment $3 $*"; }
dlp_unread_told
"""


def told(on, **env):
    rc, out, calls, _ = run(TOLD, "", on, **env)
    return rc, out, calls


lines = lambda out, d: [l for l in out.split("\n") if re.search(rf"(?<![\w-]){re.escape(d)}(?![\w-])", l)]
for d in doors:
    rc, out, calls = told({**every(""), d: "note"})
    mine = lines(out, d)
    if rc or len(mine) != 1 or not mine[0].startswith("note: ") or "TOKENFUSE_DLP_UNREAD=note" not in mine[0]:
        bad.append(f"{d} lets files no scanner reads go on, and the checks do not name it: {out.strip()[:200]}")
    if any(not l.startswith("ok: ") for o in doors if o != d for l in lines(out, o)) or len(out.strip().split("\n")) != len(doors):
        bad.append(f"only {d} lets files go on, and the checks say so of another door: {out.strip()[:200]}")
    if "set env" in calls:
        bad.append("the checks change the cluster")
    rc, out, _ = told({**every(""), d: "no-such-word"})
    if rc or [l for l in lines(out, d) if not l.startswith("bad: ")] or not lines(out, d) or "no-such-word" in out:
        bad.append(f"{d} has a word tokenfuse does not start on, and the checks pass it or print it: {out.strip()[:200]}")
for w in ("", "pictures", "refuse"):
    rc, out, _ = told(every(w))
    if rc or any(not l.startswith("ok: ") for l in out.strip().split("\n")) or len(out.strip().split("\n")) != len(doors):
        bad.append(f"every door refuses such files (word '{w}'), and the checks say something else: {out.strip()[:200]}")
rc, out, _ = told({first: "note"})
if rc or not lines(out, first) or any(lines(out, d) for d in rest):
    bad.append(f"a door that is not installed is spoken of, or the one that is not: {out.strip()[:200]}")
for when, on, env in (("the cluster does not answer", every("note"), {"DOWN": "1"}), ("there is no gateway", {}, {})):
    rc, out, _ = told(on, **env)
    if rc or "bad: " not in out or "ok: " in out:
        bad.append(f"{when}, and the checks do not fail: {out.strip()[:200]}")
for path in ("verify.sh", "security-tests.sh"):
    s = "\n".join(l for l in open(path).read().split("\n") if not l.lstrip().startswith("#"))
    if not re.search(r'(?m)^if \. "\$\(dirname "\$\{BASH_SOURCE\[0\]:-\$0\}"\)/lib/dlp-unread\.sh" 2>/dev/null; then dlp_unread_told\nelse bad ".*measured NOTHING.*"; fi$', s):
        bad.append(f"{path} does not say what the doors do with a file no scanner reads, or passes without {LIB}")
sent = 0
for path in sorted(pathlib.Path(".").rglob("deploy*.sh")):
    if ".claude" in path.parts or path.parts[0] in ("scripts", "evidence"):
        continue
    for line in path.read_text().split("\n"):
        if re.match(r'\s*tar -cz .* verify\.sh security-tests\.sh ', line):
            sent += 1
            if f" {LIB} " not in line:
                bad.append(f"{path} puts the checks on the node without {LIB}, so they measure nothing about such files")
if sent != paths:
    bad.append(f"{paths} deploy path(s), and {sent} put the checks on a node")

bad = list(dict.fromkeys(bad))
for b in bad:
    print("FAIL: " + b)
if bad:
    print(f"{len(bad)} problem(s). See CLAUDE.md invariant 118.")
    sys.exit(1)
print(f"OK: {', '.join(sorted(doors))} take one word for the files no scanner reads, tokenfuse's default until --dlp-unread gives it, kept without the flag; "
      f"{paths} deploy path(s) check it first and set it before and after the apply; verify.sh and security-tests.sh name the door that lets them go on.")
PY
