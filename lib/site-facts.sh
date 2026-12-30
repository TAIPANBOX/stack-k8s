# shellcheck shell=bash
# What only this cluster's operator can say and two planes need (CLAUDE.md invariant 117), kept in ConfigMap stack-site:
#   trust_domain, risk_events   idryx writes each agent's risk level to the bus under this domain. Both are absent until
#                               the domain is known: `idryx serve` does not start with a journal and no domain.
#   console_url                 where a person approves a held tool call. The MCP broker sends an agent's user to
#                               <console_url>/approvals/<id>. Empty until the address is known.
# No manifest holds this ConfigMap, so `kubectl apply -k` never puts a value back, and a run that is not told a value keeps
# the one it has. `applied` is what the two planes were last restarted onto: a run cut short restarts them next time.
#
# Sourced by the three launchers. Needs k_ (one string of kubectl arguments), die and note.
# (gate: scripts/the-risk-level-reaches-the-bus.sh)
. "$(dirname "${BASH_SOURCE[0]:-$0}")/restart.sh"

SITE_RISK_EVENTS=/var/lib/stack/events/idryx-risk.ndjson

site_kept() { # KEY: its value in stack-site, empty when there is none
  k_ "-n agent-stack get configmap stack-site --ignore-not-found -o jsonpath='{.data.$1}'" || die "could not read ConfigMap stack-site"
}

# The ConfigMap, for stdin: k_ hands its one string to a shell on the node, so no value ever goes into that string.
site_facts_document() { # DOMAIN JOURNAL ADDRESS APPLIED
  printf 'apiVersion: v1\nkind: ConfigMap\nmetadata:\n  name: stack-site\n  namespace: agent-stack\ndata:\n'
  [ -z "$1" ] || printf '  trust_domain: "%s"\n  risk_events: "%s"\n' "$1" "$2"
  printf '  console_url: "%s"\n  applied: "%s"\n' "$3" "$4"
}

site_facts_settle() { # CONSOLE_ADDRESS, or nothing when this run does not know it
  local given="${1:-}" td url applied want d events=""
  td="${TRUST_DOMAIN:-}"
  if [ -z "$td" ]; then
    td="$(k_ "-n agent-stack get configmap stack-wiring --ignore-not-found -o jsonpath='{.data.TRAILRYX_TRUST_DOMAIN}'")" \
      || die "could not read the trust domain from stack-wiring"
    # The placeholder comes back with every apply, so it says nothing about what this cluster was told before.
    [ -n "$td" ] && [ "$td" != set-me.invalid ] || td="$(site_kept trust_domain)" || exit 1
  fi
  if [ -z "$td" ]; then
    note "risk levels: in the console and in idryx's API, not on the bus, so no mail says that one rose. Give --trust-domain."
  elif [[ ! "$td" =~ ^[a-z0-9]([a-z0-9.-]*[a-z0-9])?$ ]]; then
    note "risk levels: not on the bus. The trust domain '$td' is not a lower-case DNS name, and idryx names no agent under it."
    td=""
  else
    events="$SITE_RISK_EVENTS"
  fi

  url="${given%/}"
  [ -n "$given" ] || url="$(site_kept console_url)" || exit 1
  # Judged whoever said it: what the ConfigMap holds is anybody's word who may write one.
  if [ -n "$url" ] && [[ ! "$url" =~ ^https://[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?(:[0-9]{1,5})?$ ]]; then
    # An http address can be changed on the way, one of this machine opens nowhere else, and the page is at the root.
    note "held tool calls: the agent's client is not sent to the console, whose address is not https://<host> with nothing after it."
    url=""
  fi
  [ -z "$url" ] || note "held tool calls: a client that can show a page is sent to $url/approvals/<id>"
  note "risk levels stand on what TokenFuse saw of an agent. Five planes are declared out: registry, permissions, egress, mcp, skills. A 'baseline' says nothing about them (docs/running.md)."

  applied="$(site_kept applied)" || exit 1
  want="$td $url"
  [ "$applied" != "$want" ] || return 0
  site_facts_document "$td" "$events" "$url" "" | k_ "-n agent-stack apply -f -" >/dev/null || die "could not write ConfigMap stack-site"
  for d in idryx tokenfuse-mcp-broker; do
    [ -n "$(k_ "-n agent-stack get deployment $d --ignore-not-found -o name")" ] || continue
    rollout_restart k_ "-n agent-stack rollout restart deployment/$d" >/dev/null || die "could not restart $d onto what stack-site says"
  done
  site_facts_document "$td" "$events" "$url" "$want" | k_ "-n agent-stack apply -f -" >/dev/null \
    || die "could not record in stack-site what the planes run on; the next deploy restarts them again"
}
