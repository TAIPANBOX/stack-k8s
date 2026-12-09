# @decided 2026-10-19, from the security review's wave 3: where a document described a protection the
# product did not give by default, the product gives it. A risk signal that never arrives must not read
# as a harmless call. `@claude 2026-10-19`: the choices the decision did not make are in CLAUDE.md
# invariant 65. Scenarios are bound to cases in scripts/gates-have-teeth.sh by name; scripts/features-are-bound.sh holds the binding.
Feature: a brokered tool call with no risk signal waits for a person, only when the flag asked for it

  With --typed-risk-signal the policy plane holds a call that carries no action.risk_class signal, and
  holds nothing a signal answers outside the three hold classes. Without the flag there is no hold.

  Scenario: the flag is on and the proxy cannot answer a call
    Given --typed-risk-signal is passed with a typed mode that answers
    When a brokered tool call reaches wardryx with no action.risk_class signal
    Then the policy plane holds the call for a person to approve
    # -> gates-have-teeth.sh "risk-hold: the hold source is required, so the plane cannot start without a hold"

  Scenario: the flag is off
    Given --typed-risk-signal is not passed
    When the launchers render the typed plane
    Then no hold rule exists, and a run that removes an earlier hold restarts the policy plane
    # -> gates-have-teeth.sh "risk-hold: the hold is printed without the flag"

  Scenario: the hold never denies
    Given the flag is on
    When the hold rule is rendered
    Then it carries no key that could deny, and it names only destructive, external_send and financial
    # -> gates-have-teeth.sh "risk-hold: the hold carries a key that could deny"

  Scenario: a read-only call is not held by the hold
    Given the flag is on
    When the stub or a model answers a call as read_only
    Then the hold does not fire, because read_only is not one of its classes
    # -> gates-have-teeth.sh "risk-hold: the hold also holds read-only calls"

  Scenario: the policy plane reads the hold at start
    Given the flag is on
    When the three launchers finish their apply
    Then wardryx is restarted, so the running pod loads the rule
    # -> gates-have-teeth.sh "risk-hold: the AWS launcher applies the hold and restarts a different plane"

  Scenario: a launcher forgets to clear the hold
    Given an earlier run applied the hold
    When the GCP launcher runs without the flag
    Then the ConfigMap is deleted and the policy plane restarted
    # -> gates-have-teeth.sh "risk-hold: the GCP launcher does not clear the hold without the flag"

  Scenario: the prose beside the flag says what the flag does
    Given the flag seeds the hold rule typed-risk-hold
    When a launcher header, manifests/56 or the README says the flag seeds no policy
    Then risk-hold-follows-the-flag.sh fails and names the file and the line
    # -> gates-have-teeth.sh "risk-hold: a launcher header says again that the flag seeds no policy"

  # @decided 2026-12-09 (paraphrased, the plan for agent runs through AWS and Jev): choosing Jev turns the
  # risk signal and its hold on, unless the same run turns it off.
  Scenario: Jev turns the hold on by itself
    Given --typed-mode jev is chosen with a key file and no risk flag
    When the launchers render the typed plane
    Then the risk signal is on and the hold with when_absent hold is applied
    # -> gates-have-teeth.sh "risk-hold: jev no longer turns the risk signal on by itself"
    # -> gates-have-teeth.sh "risk-hold: deploy-aws.sh stops taking the risk signal back from the mode"

  Scenario: an operator keeps the hold off under Jev
    Given --typed-mode jev is chosen with --no-typed-risk-signal
    When the launchers render the typed plane
    Then no hold rule exists, and an earlier hold is cleared
    # -> gates-have-teeth.sh "risk-hold: --no-typed-risk-signal is parsed and ignored"
    # -> gates-have-teeth.sh "risk-hold: deploy.sh stops forwarding --no-typed-risk-signal"
