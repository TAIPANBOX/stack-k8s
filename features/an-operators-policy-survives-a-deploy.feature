Feature: An operator's policy survives a deploy
  The policy file in the cluster is the operator's to edit. A deploy may replace the starter it shipped,
  and nothing else (CLAUDE.md invariant 106).

  Scenario: An edited policy file is still there after a deploy
    Given a cluster whose operator changed the policy file, or emptied it, or deleted a rule from it
    When a launcher or the tunnel's script runs
    Then the file is left out of what is applied, and the run says so
    # -> gates-have-teeth.sh "operator-policy-is-kept: a launcher ships the starter over the edit"
    # -> gates-have-teeth.sh "operator-policy-is-kept: a cloud launcher never asks"
    # -> gates-have-teeth.sh "operator-policy-is-kept: a second tar puts the starter back"
    # -> gates-have-teeth.sh "operator-policy-is-kept: a launcher forgets what it found"
    # -> gates-have-teeth.sh "operator-policy-is-kept: the tunnel applies its own tree"
    # -> gates-have-teeth.sh "operator-policy-is-kept: a rule deleted as the README says comes back"
    # -> gates-have-teeth.sh "operator-policy-is-kept: every file is taken for a starter"
    # -> gates-have-teeth.sh "operator-policy-is-kept: a key of the operator's own is lost"
    # -> gates-have-teeth.sh "operator-policy-is-kept: the starter stays in the tree"
    # -> gates-have-teeth.sh "operator-policy-is-kept: the policy takes its neighbours with it"

  Scenario: A cluster that kept the starter gets the new one
    Given a cluster whose policy file is one this repository shipped and last applied
    Then the deploy replaces it with this release's, and wardryx is restarted to read it
    # -> gates-have-teeth.sh "operator-policy-is-kept: a changed starter is not on the list"
    # -> gates-have-teeth.sh "operator-policy-is-kept: an older starter is off the list"
    # -> gates-have-teeth.sh "operator-policy-is-kept: wardryx is not restarted for a new file"
    # -> gates-have-teeth.sh "operator-policy-is-kept: a comment above the starter is not a fault"

  Scenario: A policy kept in the manifest is the operator's word
    Given a policy of the operator's own in manifests/00-base.yaml
    Then it replaces the one applied before it
    And when the cluster's file was edited too, the run stops and names both
    # -> gates-have-teeth.sh "operator-policy-is-kept: the manifest's own policy is ignored"
    # -> gates-have-teeth.sh "operator-policy-is-kept: two policies of the operator's and no question"

  Scenario: The tool hold's question is about the file that will be in force
    Given an edited policy file
    Then what the hold would stop is asked with that file, in a deploy and in agent-list
    # -> gates-have-teeth.sh "operator-policy-is-kept: the hold asks about the starter"
    # -> gates-have-teeth.sh "operator-policy-is-kept: the question comes after the tool hold's"
    # -> gates-have-teeth.sh "operator-policy-is-kept: agent-list asks about the starter"

  Scenario: A cluster that cannot be read is not a new one
    Given the ConfigMap cannot be read
    Then the run stops before anything is applied
    # -> gates-have-teeth.sh "operator-policy-is-kept: a cluster that cannot be read is taken for a new one"
    # -> gates-have-teeth.sh "operator-policy-is-kept: the question goes to another namespace"

  Scenario: The gate refuses to report on nothing
    Given the library is gone
    Then the gate says it measured nothing
    # -> gates-have-teeth.sh "operator-policy-is-kept: no library measured nothing"
