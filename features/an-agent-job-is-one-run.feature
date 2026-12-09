# @decided 2026-12-09 (paraphrased, the plan for agent runs through AWS and Bedrock, item Z4): agents run as Jobs
# from a template that is not applied by default, each Job one run id, model calls only through the in-cluster
# door, no temperature for Claude Haiku 5.5, the agent-token credential and the baseline. `@claude 2026-12-09`:
# the shape is in CLAUDE.md invariant 101. Scenarios are bound to cases in scripts/gates-have-teeth.sh by name;
# scripts/features-are-bound.sh holds the binding.
Feature: an agent Job is one run through a door inside the cluster

  Scenario: one Job carries one run id
    Given a Job made from the template with a run id put in at creation
    When its pod calls a model
    Then every call carries that one run id, and a retry is a new Job with a new one
    # -> gates-have-teeth.sh "agent-job: a retry runs a second pod under the same run id"
    # -> gates-have-teeth.sh "agent-job: the run id is written into the template"

  Scenario: the agent calls Claude Haiku 5.5 with no temperature, through the door
    Given the agent's model is Claude Haiku 5.5
    When it sends a request
    Then the request goes to an in-cluster door and names no temperature
    # -> gates-have-teeth.sh "agent-job: the agent sends a temperature"
    # -> gates-have-teeth.sh "agent-job: the agent calls the provider directly"

  Scenario: the agent holds no provider key and carries the baseline
    Given the template's pod
    When it starts
    Then its credential is the agent token, it reads no Secret, and it runs read only with no capabilities
    # -> gates-have-teeth.sh "agent-job: the agent is given a provider key"
    # -> gates-have-teeth.sh "agent-job: the agent loses its agent-token label"
    # -> gates-have-teeth.sh "agent-job: the agent's root is writable"
