# @decided 2026-12-25 (paraphrased): two copies of wardryx must not handle approvals at once while the cluster is updated.
# Scenarios are bound to cases in scripts/gates-have-teeth.sh by name. CLAUDE.md invariant 108.
Feature: an update of the policy plane never runs two copies of it

  Both copies would write one policy database, where approvals are granted and
  used. So the old pod goes before the new one starts, and in between the
  enforcement points, which fail closed, refuse the calls they have to ask about.

  Scenario: the update strategy is dropped
    Given the wardryx Deployment is recreated rather than rolled
    When its strategy line is removed
    Then wardryx-is-never-doubled.sh fails and says the strategy is not Recreate
    # -> gates-have-teeth.sh "wardryx-never-doubled: the strategy is gone, so it rolls again"

  Scenario: a second replica
    Given wardryx runs one replica
    When the manifest asks for two
    Then wardryx-is-never-doubled.sh fails
    # -> gates-have-teeth.sh "wardryx-never-doubled: two replicas"

  Scenario: a patch moves the strategy back
    Given only manifests/10-planes.yaml declares how wardryx is updated
    When a patch of the Deployment sets a rolling update
    Then wardryx-is-never-doubled.sh fails and names the patch
    # -> gates-have-teeth.sh "wardryx-never-doubled: a patch puts the rolling update back"

  Scenario: no policy plane left to judge
    Given no Deployment named wardryx is left in manifests/10-planes.yaml
    When wardryx-is-never-doubled.sh runs
    Then it fails saying it measured nothing, never OK
    # -> gates-have-teeth.sh "wardryx-never-doubled: the Deployment is gone"
