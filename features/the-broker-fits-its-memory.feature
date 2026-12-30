# @claude 2026-12-30: CLAUDE.md invariant 115. Scenarios are bound to cases in scripts/gates-have-teeth.sh by name;
# scripts/features-are-bound.sh holds the binding.
Feature: the MCP broker fits its memory

  Scenario: every place is taken by the largest call
    Given eight calls at once, each with the largest request and the largest answer
    Then the broker stays within its memory limit
    # -> gates-have-teeth.sh "broker-memory: twice the calls in the same memory"
    # -> gates-have-teeth.sh "broker-memory: the memory limit goes back to 256Mi"

  Scenario: a scanner reads an answer
    Given a call holds the most while its answer is scanned
    When the gate adds up what the broker can hold
    Then what the scanner takes is in the sum
    # -> gates-have-teeth.sh "broker-memory: the scanners are outside the sum"

  Scenario: the sizes are this stack's own
    Given the image has defaults for a larger machine
    Then the manifest names each number itself
    # -> gates-have-teeth.sh "broker-memory: the largest answer is left to the image"
    # -> gates-have-teeth.sh "broker-memory: the largest request is left to the image"

  Scenario: a request a tool server takes
    Given typryx and scopyx take a request of 1 MiB
    Then the broker lets it through
    # -> gates-have-teeth.sh "broker-memory: a request typryx takes is refused by the broker"

  Scenario: a long web page
    Given a page longer than the broker takes as an answer
    Then scopyx cuts and marks it, and the agent reads the part it got
    # -> gates-have-teeth.sh "broker-memory: a browser page is longer than an answer"

  Scenario: a request waits for its place before it is read
    Given the broker pinned at a release below tokenfuse v1.41.0, which reads a request before it knows the caller
    When the gate adds up what the broker can hold
    Then it refuses, because requests waiting at the door are in no sum
    # -> gates-have-teeth.sh "broker-memory: the broker reads a request before its caller is known"
