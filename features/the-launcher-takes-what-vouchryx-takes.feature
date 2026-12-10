# @decided 2026-12-10 (paraphrased): the launcher accepts exactly what vouchryx accepts for a peer setting and nothing
# more, and a deploy or a status check that finds vouchryx not running on the registry it was given fails.
# `@claude 2026-12-10`: the shape is in CLAUDE.md invariant 99 and GOTCHAS 171. Scenarios are bound to cases in
# scripts/gates-have-teeth.sh by name; scripts/features-are-bound.sh holds the binding.
Feature: the launcher takes what vouchryx takes, and checks vouchryx took it

  Scenario: a peer agent named with an upper-case letter is refused before anything is installed
    Given VOUCHRYX_PEER_AGENTS names agent://peer.<trust domain>/Forge-Bot
    When the launcher checks the peer settings
    Then it refuses, because vouchryx takes lower-case agent ids only and would refuse its whole registry
    # -> gates-have-teeth.sh "vouchryx-issuer: an upper-case local id is accepted again"
    # -> gates-have-teeth.sh "vouchryx-reads: the launcher takes an upper-case local id again"

  Scenario: a peer key set vouchryx cannot read is refused
    Given a peer key set with a key with no kid, or text that only looks like a key set
    When the launcher checks the peer settings
    Then it refuses, as vouchryx would refuse the whole key set
    # -> gates-have-teeth.sh "vouchryx-issuer: a key with no kid is accepted"
    # -> gates-have-teeth.sh "vouchryx-issuer: a key set is no longer read as JSON"
    # -> gates-have-teeth.sh "vouchryx-reads: the launcher takes a key with no kid again"
    # -> gates-have-teeth.sh "vouchryx-issuer: a key member of another JSON type is accepted again"
    # -> gates-have-teeth.sh "vouchryx-issuer: NaN in a key set is read as JSON again"
    # -> gates-have-teeth.sh "vouchryx-reads: the launcher takes a key member of another JSON type again"

  Scenario: a peer agents list that would not read back is refused
    Given VOUCHRYX_PEER_AGENTS with a line break between its pairs
    When the launcher checks the peer settings
    Then it refuses, because the saved list would read back as one entry every later deploy refuses
    # -> gates-have-teeth.sh "vouchryx-issuer: a line break in VOUCHRYX_PEER_AGENTS is accepted again"

  Scenario: what the launcher accepts, vouchryx starts on
    Given a corpus of well-formed and hostile peer settings
    When the launcher accepts one and the pinned vouchryx image is started on what the launcher wrote
    Then vouchryx starts and counts the agents and workload issuers written, and a well-formed setting is never refused
    # -> gates-have-teeth.sh "vouchryx-reads: the launcher refuses a well-formed peer agent"
    # -> gates-have-teeth.sh "vouchryx-reads: no vouchryx image is pinned (measured nothing)"
    # -> gates-have-teeth.sh "vouchryx-reads: Docker is not there (measured nothing)"

  Scenario: the deploy waits for vouchryx and fails when it did not load the registry
    Given the issuer, the peer, its agents or its key set changed
    When the launcher restarts vouchryx
    Then it waits for vouchryx before any door, and fails, saying what vouchryx said, when vouchryx refuses to start or counts another registry
    # -> gates-have-teeth.sh "vouchryx-issuer: the settle stops waiting for vouchryx after a restart"
    # -> gates-have-teeth.sh "vouchryx-issuer: a vouchryx on the old registry passes for the new one"
    # -> gates-have-teeth.sh "vouchryx-issuer: a vouchryx that is down is waved through when nothing changed"
    # -> gates-have-teeth.sh "vouchryx-issuer: a refusing vouchryx is not restarted when nothing changed"
    # -> gates-have-teeth.sh "vouchryx-issuer: a vouchryx still starting stops a deploy that changed nothing"

  Scenario: a deploy back to earlier settings after a run cut short restarts vouchryx
    Given a run that restarted vouchryx onto new settings and was cut short before every door restarted
    When the next deploy names the settings in force before it
    Then vouchryx and every door are restarted again, because the change was written unapplied before the first restart
    # -> gates-have-teeth.sh "vouchryx-issuer: a change is written as applied before its restarts"

  Scenario: the status check asks the same question
    Given vouchryx refuses to start on what the ConfigMaps hold
    When verify.sh runs
    Then it reports vouchryx not up, with vouchryx's own words
    # -> gates-have-teeth.sh "vouchryx-issuer: verify.sh reports a refusing vouchryx as up"
    # -> gates-have-teeth.sh "vouchryx-issuer: verify.sh passes quietly when the library is not beside it"
    # -> gates-have-teeth.sh "vouchryx-issuer: deploy-aws.sh copies verify.sh without the library it reads"

  Scenario: on a live cluster, a bad peer setting is refused before anything is written and vouchryx keeps running
    Given vouchryx up on a k3s cluster with a peer site and two peer agents, deployed by the launchers' own libraries
    When a deploy names a peer key set with no kid, a number for x or a private member, or an upper-case peer agent
    Then the deploy fails naming the setting, no ConfigMap changes, and the same vouchryx pod runs on the registry it had
    # -> evidence/vouchryx-federation-k3s/output.txt, section 2
    # -> evidence/vouchryx-federation-k3s/output-old-lib-adcb4f9.txt, section 2 (RED on the library before the fix)

  Scenario: on a live cluster, a run cut short and a deploy back, and a broken key set recovered with none
    Given a run cut short after vouchryx took new settings, or a kept key set broken by hand so vouchryx refuses to start
    When the next deploy names the settings before the cut, or names VOUCHRYX_PEER_ISSUER=none
    Then vouchryx and every door restart onto the settings in force, and vouchryx comes back on the enrolled agent alone
    # -> evidence/vouchryx-federation-k3s/output.txt, sections 3 and 4
    # -> evidence/vouchryx-federation-k3s/output-old-lib-adcb4f9.txt, sections 3 and 4 (RED on the library before the fix)
