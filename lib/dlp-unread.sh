# shellcheck shell=bash
# What happens to a file that no scanner reads, a PDF or an archive say (CLAUDE.md invariant 118): one copy for the three
# launchers, which source this file, call dlp_unread_check before anything is installed, and dlp_unread_settle twice.
#
#   TOKENFUSE_DLP_UNREAD   (--dlp-unread) tokenfuse's own variable and words, from v1.43.0 on:
#     pictures   tokenfuse's default: a picture goes on with a note, every other file is refused (403 dlp_blocked)
#     refuse     a picture is refused too
#     note       they all go on, and each answer says that the file was not scanned
#   unset        the word the cluster has is kept; one that has none runs the default
#
# No manifest names the variable. `kubectl apply` puts back what a manifest declares and leaves the rest alone, so the word
# lives on the Deployments and a run without the flag, or one cut short, does not lose it.
#
# dlp_unread_settle before   right before the release goes in: the doors there are get the word while they still run the
#                            image of before, so an upgrade never refuses files the operator lets go on. A word that cannot
#                            be kept stops the run here, with nothing applied.
# dlp_unread_settle after    after the Bedrock door: a door this run made gets the word too, and the run says what holds.
#
# dlp_unread_told            for verify.sh and security-tests.sh, which define kc, ok, note and bad: what each door does, and
#                            by name the one that lets such files go on. Changes nothing.
#
# The launchers define die, say and k_ (kubectl, local or on the node). (gate: scripts/dlp-unread-reaches-every-door.sh)

DLU_NS=agent-stack
# The first gateway leads: a door with no word is given its word.
DLU_DOORS="tokenfuse-gateway tokenfuse-gateway-bedrock"

dlp_unread_word() { case "$1" in pictures|refuse|note) return 0 ;; *) return 1 ;; esac; }

dlp_unread_check() {
  [ -z "${TOKENFUSE_DLP_UNREAD:-}" ] || dlp_unread_word "$TOKENFUSE_DLP_UNREAD" \
    || die "--dlp-unread (TOKENFUSE_DLP_UNREAD) takes exactly one of pictures, refuse or note, and nothing has been installed yet. tokenfuse does not start on a word it does not know."
}

dlp_unread_settle() { # before|after
  local door said has word="${TOKENFUSE_DLP_UNREAD:-}" doors="" lead="" kept=""
  for door in $DLU_DOORS; do
    said="$(k_ "-n $DLU_NS get deployment $door --ignore-not-found -o jsonpath='{.metadata.name}|{.spec.template.spec.containers[?(@.name==\"gateway\")].env[?(@.name==\"TOKENFUSE_DLP_UNREAD\")].value}'")" \
      || die "could not ask the cluster for $door"
    case "$said" in "$door|"*) has="${said#*|}" ;; *) continue ;; esac
    doors="$doors $door"
    [ -z "${TOKENFUSE_DLP_UNREAD:-}" ] || continue
    [ -z "$has" ] || dlp_unread_word "$has" \
      || die "$door has a TOKENFUSE_DLP_UNREAD that is not pictures, refuse or note. Give --dlp-unread with one of them."
    if [ -z "$lead" ]; then
      lead="$door"; word="$has"; kept="$has"
    elif [ -n "$has" ] && [ "$has" != "$word" ]; then
      die "$door and $lead do not agree on files no scanner reads (TOKENFUSE_DLP_UNREAD). Give --dlp-unread with the word for both."
    fi
  done
  if [ -n "$word" ]; then
    for door in $doors; do
      k_ "-n $DLU_NS set env deploy/$door -c gateway TOKENFUSE_DLP_UNREAD=$word" >/dev/null \
        || die "could not set TOKENFUSE_DLP_UNREAD on $door"
    done
  fi
  [ "$1" = after ] || return 0
  [ -n "$doors" ] || die "there is no gateway in $DLU_NS after the apply"
  case "$word" in
    note)   said="go on unread, and each answer says so" ;;
    refuse) said="are refused, pictures too" ;;
    *)      said="are refused, pictures go on (--dlp-unread note lets files go on)" ;;
  esac
  say "files no scanner reads, such as PDFs: $said${kept:+; kept from an earlier run}"
}

dlp_unread_told() {
  local door said seen=0
  for door in $DLU_DOORS; do
    said="$(kc get deployment "$door" --ignore-not-found -o jsonpath='{.metadata.name}|{.spec.template.spec.containers[?(@.name=="gateway")].env[?(@.name=="TOKENFUSE_DLP_UNREAD")].value}' 2>/dev/null)" \
      || { bad "$door: the cluster did not say what it does with files no scanner reads"; seen=1; continue; }
    case "$said" in "$door|"*) seen=1 ;; *) continue ;; esac
    case "${said#*|}" in
      note) note "$door lets files no scanner reads go on, such as PDFs and archives (TOKENFUSE_DLP_UNREAD=note): each answer says so, and --dlp-unread pictures refuses them" ;;
      refuse) ok "$door refuses files no scanner reads, pictures too" ;;
      ''|pictures) ok "$door refuses files no scanner reads, such as PDFs; pictures go on with a note" ;;
      *) bad "$door has a TOKENFUSE_DLP_UNREAD that is not pictures, refuse or note, and tokenfuse does not start on it. Deploy with --dlp-unread and one of them" ;;
    esac
  done
  [ "$seen" = 1 ] || bad "there is no gateway in $NS, so nothing says what happens to files no scanner reads"
}
