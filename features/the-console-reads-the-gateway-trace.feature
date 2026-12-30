# @claude 2026-12-30: CLAUDE.md invariant 113. The console's Cost panel and budget proof run over the gateway's own calls.
# Scenarios are bound to cases in scripts/gates-have-teeth.sh by name; scripts/features-are-bound.sh holds the binding.
Feature: the console reads the gateway's call trace

  Scenario: a cluster where nobody asked for a claim
    Given the gateway's trace is a directory of its own pod
    When a person opens what a run cost
    Then the console says that no trace is configured, and never that the run is not in it
    # -> gates-have-teeth.sh "console-trace: the console names a directory nothing fills"

  Scenario: the operator keeps the trace on a claim
    Given a cluster with the class the events bus uses
    When the operator runs traces/up.sh
    Then the console mounts the same claim read only and names the gateway's own directory
    # -> gates-have-teeth.sh "console-trace: the console can write in the gateway's trace"
    # -> gates-have-teeth.sh "console-trace: a new claim is one node's although stack-rwx is there"

  Scenario: a claim that is one node's
    Given a claim made before this release, or on a class the operator named
    When the operator runs traces/up.sh
    Then the gateway alone gets it, and the script says what the console needs
    # -> gates-have-teeth.sh "console-trace: the console joins a claim that is one node's"

  Scenario: the operator takes the claim away
    Given both pods hold the claim
    When traces/down.sh deletes it
    Then the console lets go first
    # -> gates-have-teeth.sh "console-trace: down.sh deletes a claim the console holds"

  Scenario: a gateway with a price book of its own
    Given the gateway's manifest names a price book file
    Then the console's names the same one
    # -> gates-have-teeth.sh "console-trace: the gateway gets a price book and the console does not"
