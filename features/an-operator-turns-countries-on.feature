# @decided 2026-12-30 (paraphrased): the personal numbers of thirteen countries are off until an operator turns them on,
# by one setting, and every gateway door and the MCP broker read the same file. CLAUDE.md invariant 38.
# Scenarios are bound to cases in scripts/gates-have-teeth.sh by name; scripts/features-are-bound.sh holds the binding.
Feature: an operator turns on the personal numbers of a country

  Scenario: a cluster that was given no file scans as it did
    Given nobody gave --pii-config
    Then the manifests name no file, and the deploy changes nothing for it
    # -> gates-have-teeth.sh "pii-config: a manifest names a file nobody gave"

  Scenario: one file reaches every door
    Given an operator deploys with --pii-config and a file of countries
    Then the gateway, the Bedrock door and the MCP broker read that one file, and none of them can change it
    # -> gates-have-teeth.sh "pii-config: the Bedrock door is forgotten"
    # -> gates-have-teeth.sh "pii-config: the broker is given the gateway's variable"
    # -> gates-have-teeth.sh "pii-config: a door can write to the file"
    # -> gates-have-teeth.sh "pii-config: the file is settled before the Bedrock door is made"

  Scenario: the file stays until the operator takes it away
    Given a cluster whose doors read a file of countries
    When the deploy runs again without the flag
    Then the file is kept and the run says so, and --pii-config off takes it away
    # -> gates-have-teeth.sh "pii-config: a run without the flag loses the file"
    # -> gates-have-teeth.sh "pii-config: off leaves the doors on the file"

  Scenario: a changed file is read
    Given a door reads its file once, at start
    When the deploy is given a file that says something else
    Then the sha256 on each pod template changes, so the pods roll
    # -> gates-have-teeth.sh "pii-config: a changed file rolls nothing"

  Scenario: a pod restarts while a newer file is in the cluster
    Given a door started on one file and the deploy brought another
    When the old pod restarts before the new one serves
    Then it reads the file it started with
    # -> gates-have-teeth.sh "pii-config: every file has one ConfigMap"
    # -> gates-have-teeth.sh "pii-config: the ConfigMap can be changed in place"
    # -> gates-have-teeth.sh "pii-config: a file goes while an old pod mounts it"
    # -> gates-have-teeth.sh "pii-config: another ConfigMap of the namespace goes too"

  Scenario: a deploy is cut short after the file reached the cluster
    Given the cluster holds the new file and the doors run on the old one
    When the deploy runs again with the flag
    Then every door is given the new file
    # -> gates-have-teeth.sh "pii-config: the doors are given the file only when it changed in this run"

  Scenario: a deploy is cut short between two doors
    Given the gateway door was changed and another door was not
    When the deploy runs again without the flag
    Then it stops and asks for the flag once more, and changes no door
    # -> gates-have-teeth.sh "pii-config: doors that disagree are settled by a guess"

  Scenario: off is cut short after the last door
    Given no door names a file and the cluster still holds one
    When the deploy runs again without the flag
    Then the file is taken away and no door gets it back
    # -> gates-have-teeth.sh "pii-config: off that was cut short is undone"

  Scenario: a door names something this deploy did not write
    Given a door whose file of countries has a name or a sha256 of another form
    When the deploy runs without the flag
    Then it stops, and none of it reaches a patch
    # -> gates-have-teeth.sh "pii-config: what a door names goes into a patch unread"

  Scenario: the run says what it did
    Given a cluster with no MCP broker, or with the PII mode off
    When the deploy gives the doors a file
    Then it names the doors it changed, and says that nothing is looked for while the mode is off
    # -> gates-have-teeth.sh "pii-config: the run names doors it did not touch"
    # -> gates-have-teeth.sh "pii-config: the run says on where the PII mode is off"

  Scenario: the operator's file changes while the deploy runs
    Given the deploy has read the file and judged it
    When the file changes before it reaches the cluster
    Then what reaches the cluster is what was judged
    # -> gates-have-teeth.sh "pii-config: the file is read again after it was judged"

  Scenario: a file no door could use is refused
    Given a file that is missing, too large or no JSON
    When the deploy runs
    Then it stops before anything is installed, says why, and prints nothing the file holds
    # -> gates-have-teeth.sh "pii-config: a JSON list is taken"
    # -> gates-have-teeth.sh "pii-config: a deploy path checks the file after its first apply"

  Scenario: a door refuses the file
    Given a file that names a country tokenfuse has no pack for
    When the new pod ends with that reason
    Then the deploy ends with it too, and every door is put back on what it had
    # -> gates-have-teeth.sh "pii-config: a door that refuses the file is passed over"
    # -> gates-have-teeth.sh "pii-config: a refusal that came with an error of kubectl is lost"
    # -> gates-have-teeth.sh "pii-config: a refused file stays on the doors"
