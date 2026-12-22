Feature: An operator's policy survives a deploy
  The policy file in the cluster is the operator's to edit. A deploy may replace the starter it shipped,
  and nothing else (CLAUDE.md invariant 106).

  Scenario: An edited policy file is still there after a deploy
    Given a cluster whose operator narrowed a rule of the starter policy
    When any of the three launchers runs
    Then the file is left out of what is applied, and the run says so
    # -> gates-have-teeth.sh "operator-policy-is-kept: a launcher ships the starter over the edit"
    # -> gates-have-teeth.sh "operator-policy-is-kept: a cloud launcher never asks"
    # -> gates-have-teeth.sh "operator-policy-is-kept: every file is taken for a starter"
    # -> gates-have-teeth.sh "operator-policy-is-kept: the starter stays in the tree"
    # -> gates-have-teeth.sh "operator-policy-is-kept: the policy takes its neighbours with it"

  Scenario: A cluster that kept the starter gets the new one
    Given a cluster whose policy file is one this repository shipped
    Then the deploy replaces it with this release's
    # -> gates-have-teeth.sh "operator-policy-is-kept: a starter is taken for the operator's"
    # -> gates-have-teeth.sh "operator-policy-is-kept: a changed starter is not on the list"
    # -> gates-have-teeth.sh "operator-policy-is-kept: a comment in the starter's manifest is not a fault"

  Scenario: The tool hold's question is about the file that will be in force
    Given an edited policy file
    Then what the hold would stop is asked with that file
    # -> gates-have-teeth.sh "operator-policy-is-kept: the hold asks about the starter"
    # -> gates-have-teeth.sh "operator-policy-is-kept: the question comes after the tool hold's"

  Scenario: A cluster that cannot be read is not a new one
    Given the ConfigMap cannot be read
    Then the run stops before anything is applied
    # -> gates-have-teeth.sh "operator-policy-is-kept: a cluster that cannot be read is taken for a new one"

  Scenario: The gate refuses to report on nothing
    Given the library is gone
    Then the gate says it measured nothing
    # -> gates-have-teeth.sh "operator-policy-is-kept: no library measured nothing"
