# @decided 2026-12-10 (paraphrased): after the cluster runs of that day found one leaked key able to speak
# as any agent and spend without a bound, each key the launcher mints speaks for one agent, a key that
# speaks for many is marked shared only where the gateway allows it and narrowed to the agents it serves,
# every key has a rate limit on by default and every minted unit a monthly budget, each a setting with a
# default, and a map the pinned gateway would refuse is never deployed. Scenarios are bound to cases in
# scripts/gates-have-teeth.sh by name; scripts/features-are-bound.sh holds the binding.
Feature: a key speaks for one agent, and spends within a rate and a budget

  The gateway admits a call on a client key and takes the agent id the call names only when the
  identity map binds the key to it. A key bound to a pattern lets whoever holds it speak as every
  agent the pattern matches, and spend under each one's identity. So a deploy mints one key per
  agent, gives the four processes that speak for many agents a shared key narrowed to those agents,
  holds every key to a rate and every unit to a monthly budget, and asks the gateway it pins to read
  a map before that map is put in force.

  Scenario: an agent's key speaks for one agent
    Given AGENT_KEYS names the agents that call with a key
    When the deploy mints their keys
    Then each key is bound to exactly agent://<trust domain>/agents/<name>, and no key speaks for every agent
    # -> gates-have-teeth.sh "keys-speak-for-one-agent: an agent's own key speaks for every agent under agents/"
    # -> gates-have-teeth.sh "keys-speak-for-one-agent: a dropped agent stays on the gateway's list"

  Scenario: only the four process keys are shared, each narrowed
    Given the drills, the drills' broker key, the MCP broker and the CostCrew crew each speak for many agents
    When the map marks a key shared
    Then it is one of those four, it names no wider pattern than its own agents, and the broker's names the operator's agents alone
    # -> gates-have-teeth.sh "keys-speak-for-one-agent: the rule lets a key outside the four be marked shared"
    # -> gates-have-teeth.sh "keys-speak-for-one-agent: the broker's key speaks for every agent of the domain again"
    # -> gates-have-teeth.sh "keys-speak-for-one-agent: the CostCrew key loses its shared mark"
    # -> gates-have-teeth.sh "keys-speak-for-one-agent: the Bedrock door's key speaks for every agent again"

  Scenario: every unit has a monthly budget
    Given UNIT_BUDGETS sets a budget per unit, and each unit has a default
    When the map is minted
    Then every unit carries a monthly budget, and an agent token keeps its own unit
    # -> gates-have-teeth.sh "keys-speak-for-one-agent: a unit loses its monthly budget"
    # -> gates-have-teeth.sh "keys-speak-for-one-agent: the rule stops asking for budgets"
    # -> gates-have-teeth.sh "keys-speak-for-one-agent: the map loses the prefix that keeps an agent token's unit"

  Scenario: every key is held to a rate
    Given KEY_RPS, KEY_BURST and KEY_CONCURRENCY have defaults
    When the gateway or the Bedrock door starts
    Then each reads all three from the settings the deploy keeps, and none is optional
    # -> gates-have-teeth.sh "keys-speak-for-one-agent: the gateway's rate becomes optional"
    # -> gates-have-teeth.sh "keys-speak-for-one-agent: the Bedrock door loses its burst"
    # -> gates-have-teeth.sh "keys-speak-for-one-agent: the default rate is dropped"

  Scenario: a bad setting stops the deploy before anything is installed
    Given an operator sets AGENT_KEYS, KEY_RPS, KEY_BURST, KEY_CONCURRENCY or UNIT_BUDGETS
    When the value is outside what the gateway accepts
    Then the deploy stops naming the setting, before it installs or writes anything
    # -> gates-have-teeth.sh "keys-speak-for-one-agent: a rate of zero is taken"
    # -> gates-have-teeth.sh "keys-speak-for-one-agent: a budget for a unit nobody mints is taken"
    # -> gates-have-teeth.sh "keys-speak-for-one-agent: a deploy checks the settings after it installs"

  Scenario: the shared agents key is retired only on the operator's word
    Given a cluster minted before this release holds one key for every agent
    When it is deployed again with no AGENT_KEYS
    Then the deploy stops before anything is applied and says how to name the agents, or none
    # -> gates-have-teeth.sh "keys-speak-for-one-agent: the shared agents key is retired with no AGENT_KEYS"

  Scenario: the pinned gateway reads a map before it is put in force
    Given a map the launcher mints, or one the operator brought
    When the deploy is about to put it in force
    Then the gateway image the manifests pin loads it in a throwaway pod with throwaway keys, and a refusal stops the deploy with nothing written
    # -> gates-have-teeth.sh "keys-speak-for-one-agent: the map is put in force without the pinned gateway reading it"
    # -> gates-have-teeth.sh "keys-speak-for-one-agent: a refusal by the pinned gateway does not stop the mint"
    # -> gates-have-teeth.sh "keys-speak-for-one-agent: the preflight runs another image than the gateway's"
    # -> gates-have-teeth.sh "keys-speak-for-one-agent: the preflight is given the real keys"
    # -> gates-have-teeth.sh "keys-speak-for-one-agent: the operator's own map is not asked about before the first apply"

  Scenario: the MCP broker reads the gateway's map
    Given the broker holds static keys of its own
    When it starts
    Then it is handed the gateway's identity map, at strict
    # -> gates-have-teeth.sh "keys-speak-for-one-agent: the MCP broker is not handed the map"

  Scenario: a running cluster is asked
    Given a deployed cluster
    When verify.sh and security-tests.sh run
    Then verify.sh checks the limits, the one-agent keys and the budgets the gateway runs, and security-tests.sh sees a key speaking as another agent refused 403 and a burst refused 429
    # -> gates-have-teeth.sh "keys-speak-for-one-agent: verify.sh stops asking for the per-key limits"
    # -> gates-have-teeth.sh "keys-speak-for-one-agent: security-tests.sh stops probing a key speaking as another agent"
    # -> evidence/per-agent-keys-k3s/output.txt

  Scenario: a run that stops writes nothing
    Given a minted cluster whose per-key Secret holds another secret than the one this run would write
    When a deploy that also adds an agent finds it
    Then it stops with "Nothing was changed", and neither gateway-client-keys nor the settings was touched
    # -> gates-have-teeth.sh "keys-speak-for-one-agent: a foreign per-key Secret is found only after the first write"

  Scenario: an agent is added or dropped in the order that never names a key the Secret lacks
    Given a gateway pod that may restart between two writes
    When an agent is added, or dropped
    Then an add writes the Secret first and the settings second, and a drop writes the settings first and the Secret second
    # -> gates-have-teeth.sh "keys-speak-for-one-agent: a drop writes the Secret before the settings"
    # -> gates-have-teeth.sh "keys-speak-for-one-agent: an add writes the settings before the Secret"

  Scenario: the preflight is not run again for a map and an image it already loaded
    Given the pinned gateway loaded a map once, and the record names the map's sha256 and the image
    When a deploy moves neither
    Then no preflight pod is started, and a changed map, a changed image, or a map the gateway refused is asked about again
    # -> gates-have-teeth.sh "keys-speak-for-one-agent: the preflight record forgets the image"
    # -> gates-have-teeth.sh "keys-speak-for-one-agent: a changed map is taken for the recorded one"
    # -> gates-have-teeth.sh "keys-speak-for-one-agent: the preflight is never skipped"
    # -> gates-have-teeth.sh "keys-speak-for-one-agent: a map the pinned gateway refused is recorded as loaded"

  Scenario: the MCP broker runs the map the gateway runs
    Given the typed door runs the MCP broker
    When verify.sh compares the map ConfigMap with the broker's pod template, and identity/up.sh changes the map
    Then a broker on another map fails the check, and identity/up.sh rolls the broker with the gateway
    # -> gates-have-teeth.sh "keys-speak-for-one-agent: verify.sh stops failing a broker on another map"
    # -> gates-have-teeth.sh "keys-speak-for-one-agent: identity/up.sh leaves the broker on the old map"

  Scenario: a dropped agent leaves no key on disk
    Given a deploy that stops minting a key for an agent
    When it finishes
    Then that agent's key file under agent-keys/ is removed and said so, and no other file there is touched
    # -> gates-have-teeth.sh "keys-speak-for-one-agent: a dropped agent's key file stays on disk"
    # -> gates-have-teeth.sh "keys-speak-for-one-agent: dropping an agent clears the whole key directory"

  Scenario: the teardown says what it leaves on the operator's machine
    Given a deploy left agent-keys/ on the operator's machine
    When the AWS or the GCP teardown ends
    Then it names that directory among the things it does not delete
    # -> gates-have-teeth.sh "keys-speak-for-one-agent: the AWS teardown stops mentioning agent-keys"
    # -> gates-have-teeth.sh "keys-speak-for-one-agent: the GCP teardown stops mentioning agent-keys"

  Scenario: a record that can no longer run says so
    Given a script that calls a flag identity/mint.sh no longer has
    When the gate reads the tracked scripts
    Then the script is marked retired in its first lines, or the gate fails
    # -> gates-have-teeth.sh "keys-speak-for-one-agent: a script calls the removed mint flag and is not retired"

  Scenario: the gate does not report OK on nothing
    Given the gate reads the client keys' library
    When the library is gone, or only a comment in it changes
    Then the gate says it measured nothing, or passes
    # -> gates-have-teeth.sh "keys-speak-for-one-agent: the library is gone"
    # -> gates-have-teeth.sh "keys-speak-for-one-agent: a comment in the library is reworded"
