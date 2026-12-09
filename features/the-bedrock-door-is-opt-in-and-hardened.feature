# @decided 2026-12-09 (paraphrased, the plan for agent runs through AWS and Bedrock, item Z3): an opt-in Bedrock
# door, a gateway like the first in every hardened setting, with client keys, traces and a FOCUS folder of its
# own that the FinOps console reads. `@claude 2026-12-09`: the shape is in CLAUDE.md invariant 100. Scenarios
# are bound to cases in scripts/gates-have-teeth.sh by name; scripts/features-are-bound.sh holds the binding.
Feature: an opt-in Bedrock door, hardened like the first gateway

  Scenario: a default deploy runs no Bedrock door
    Given a deploy with no --with-bedrock
    When the kustomization is applied
    Then no part of the Bedrock door is rendered, and a door an earlier run left is removed
    # -> gates-have-teeth.sh "bedrock-door: the kustomization lists the door"
    # -> gates-have-teeth.sh "bedrock-door: a run without the flag leaves the door behind"

  Scenario: the door carries every hardened setting of the first gateway
    Given the Bedrock door runs
    When its gateway starts
    Then it runs the first gateway's image with the same firewall, PII, budget, wardryx, cache and identity settings
    # -> gates-have-teeth.sh "bedrock-door: the door's firewall drops to shadow"
    # -> gates-have-teeth.sh "bedrock-door: the door's wardryx fails open"
    # -> gates-have-teeth.sh "bedrock-door: the door loses its memory limit"

  Scenario: the Bedrock key is only ever a file
    Given --bedrock-key-file names the Bedrock API key
    When the deploy settles the door
    Then the key reaches the door as a file from its own Secret, made on stdin, and is never printed
    And a key replaced in the Secret restarts the door, which reads it once
    # -> gates-have-teeth.sh "bedrock-door: the key is printed by the settle"
    # -> gates-have-teeth.sh "bedrock-door: the door reads the first gateway's provider Secret"
    # -> gates-have-teeth.sh "bedrock-door: a replaced key does not restart the door"

  Scenario: the door's spend reaches the FinOps console
    Given the door writes its FOCUS export into its own folder
    When the costcrew console starts
    Then it is pointed at the folder by its environment twin, never by a flag the pinned release stops on
    # -> gates-have-teeth.sh "bedrock-door: costcrew is given the -focus-dir-bedrock flag"
    # -> gates-have-teeth.sh "bedrock-door: the bus owner stops making the door's folder"
