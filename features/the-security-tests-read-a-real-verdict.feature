# @claude 2026-12-29: CLAUDE.md invariant 112. Check 11b sent no key, so it was refused before any policy was asked.
# Scenarios are bound to cases in scripts/gates-have-teeth.sh by name; scripts/features-are-bound.sh holds the binding.
Feature: the security tests read a real ALLOW and a real DENY from the policy plane

  Scenario: the probes are named callers
    Given the gateway refuses a caller with no key before it asks a policy
    When check 11b sends the drills' key
    Then it reads one ALLOW and one DENY, and the key is on no command line
    # -> gates-have-teeth.sh "policy-probe: the probes send no key"
    # -> gates-have-teeth.sh "policy-probe: the key goes on kubectl's command line"

  Scenario: a cluster without the deny rule
    Given an operator took the deny rule out
    When check 11b asks for the forbidden tool
    Then it reports the tool as allowed, and nothing reaches the provider
    # -> gates-have-teeth.sh "policy-probe: a tool the policy let through is a note"
    # -> gates-have-teeth.sh "policy-probe: the probes declare a budget a call fits in"

  Scenario: a gateway that does not enforce budgets
    Given TOKENFUSE_MODE in the gateway's pod is not enforce, or is not set
    When check 11b runs
    Then it asks nothing, and says why
    # -> gates-have-teeth.sh "policy-probe: a gateway that only warns is asked all the same"

  Scenario: a gateway that gets no verdict
    Given the policy plane does not answer
    When both probes are refused
    Then the second refusal is not called a DENY
    # -> gates-have-teeth.sh "policy-probe: a denial with no verdict behind it counts as a DENY"
