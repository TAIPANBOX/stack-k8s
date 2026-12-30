# @claude 2026-12-30: CLAUDE.md invariant 117. Scenarios are bound to cases in scripts/gates-have-teeth.sh by name;
# scripts/features-are-bound.sh holds the binding.
Feature: one risk level per agent

  Scenario: an agent that was refused a tool rises on the bus
    Given the gateway refused an agent a tool after it read the web
    When idryx reads the journals again
    Then one agent_risk record names the agent, its new level and the one before, and heraldyx can read it
    # -> gates-have-teeth.sh "risk-level: no launcher tells idryx the domain"
    # -> gates-have-teeth.sh "risk-level: heraldyx is too old to read the level"
    # -> gates-have-teeth.sh "risk-level: the live run looks at no level"

  Scenario: baseline is said only of what was looked at
    Given this stack feeds idryx one plane of evidence of six
    Then that plane counts, the other five are declared out, and the deploy and the guide name them
    # -> gates-have-teeth.sh "risk-level: a plane nobody feeds counts"
    # -> gates-have-teeth.sh "risk-level: no plane is named"
    # -> gates-have-teeth.sh "risk-level: the deploy is silent about the skills"
    # -> gates-have-teeth.sh "risk-level: the gateway's journal is declared quiet"

  Scenario: a deploy without a trust domain
    Given nobody told this cluster its trust domain
    Then idryx starts without a journal, writes no made-up name, and the deploy says that no mail will tell of a rise
    # -> gates-have-teeth.sh "risk-level: the placeholder is taken for a domain"
    # -> gates-have-teeth.sh "risk-level: the journal is named without the domain"
    # -> gates-have-teeth.sh "risk-level: a run that is not told forgets the domain"

  Scenario: a person is sent to the console they can reach
    Given the deploy knows the console's https address
    Then the broker sends the user of a held call there, and an address nobody else can open is not used
    # -> gates-have-teeth.sh "risk-level: a tunnel's address is given to the broker"
    # -> gates-have-teeth.sh "risk-level: a run cut short is taken for done"

  Scenario: the record holds each level
    Given idryx wrote a level to idryx-risk.ndjson
    Then the record seal imports that file in a run of its own, with a release that knows what a level is
    # -> gates-have-teeth.sh "risk-level: the record is sealed by a release that passes over a level"
    # -> gates-have-teeth.sh "risk-level: the seal is given one file by name"
    # -> gates-have-teeth.sh "risk-level: the seal is given every file in one run"

  Scenario: somebody planted a value in the ConfigMap
    Given ConfigMap stack-site holds an address with a quote and a command in it
    Then the deploy runs nothing of it and does not keep it
    # -> gates-have-teeth.sh "risk-level: a planted value is run as a command"
    # -> gates-have-teeth.sh "risk-level: a planted address is kept"
