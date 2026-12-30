# @claude 2026-12-30: CLAUDE.md invariant 116. Scenarios are bound to cases in scripts/gates-have-teeth.sh by name;
# scripts/features-are-bound.sh holds the binding.
Feature: a restart is not lost

  Scenario: two steps of one deploy restart wardryx in the same second
    Given kubectl refuses the second restart for the second it came in
    When the deploy asks again a second later
    Then wardryx restarts once more, reads the newer file, and the deploy goes on
    # -> gates-have-teeth.sh "restart: the refusal of the second ends the run again"
    # -> gates-have-teeth.sh "restart: a launcher restarts wardryx by itself"
    # -> gates-have-teeth.sh "restart: a script calls the function and does not have it"

  Scenario: the cluster says no for another reason
    Given the caller may not restart the deployment
    Then the script asks once and shows what kubectl said
    # -> gates-have-teeth.sh "restart: every refusal is asked again"
    # -> gates-have-teeth.sh "restart: the refusal is asked for ever"
