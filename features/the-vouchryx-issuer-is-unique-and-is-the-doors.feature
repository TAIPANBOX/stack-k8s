# @decided 2026-12-09 (paraphrased, the plan for agent runs across the home lab and the cloud, item Z7): sites
# federate through the cloud's vouchryx, each site's vouchryx issuer is unique, and it is the issuer every door
# of that site accepts. `@claude 2026-12-09`: the shape is in CLAUDE.md invariant 99. Scenarios are bound to
# cases in scripts/gates-have-teeth.sh by name; scripts/features-are-bound.sh holds the binding.
Feature: one vouchryx issuer per site, read by every door

  Scenario: every door reads the site's one issuer
    Given VOUCHRYX_ISSUER is the site's issuer, or the in-cluster default when no peer is set
    When the gateway, the MCP broker, wardryx and vouchryx itself start
    Then each reads the issuer from ConfigMap vouchryx-federation and none names an issuer of its own
    # -> gates-have-teeth.sh "vouchryx-issuer: the gateway is given a literal issuer again"
    # -> gates-have-teeth.sh "vouchryx-issuer: wardryx's derived issuer is replaced by another ConfigMap's key"
    # -> gates-have-teeth.sh "vouchryx-issuer: the door check is taken out of the startup check"

  Scenario: a peer setting on the shared default issuer is refused
    Given VOUCHRYX_PEER_ISSUER or another peer setting is given
    When VOUCHRYX_ISSUER is unset or still http://vouchryx:4310
    Then the launcher refuses before it installs anything
    # -> gates-have-teeth.sh "vouchryx-issuer: the uniqueness refusal is removed"
    # -> gates-have-teeth.sh "vouchryx-issuer: deploy-gcp.sh stops checking the issuer before it installs"

  Scenario: a peer site is trusted as a peer
    Given a unique VOUCHRYX_ISSUER, a VOUCHRYX_PEER_ISSUER and its key set
    When the launcher settles the issuer
    Then vouchryx reads the line <peer>|<own issuer>|/etc/vouchryx/peer/jwks.json|peer
    # -> gates-have-teeth.sh "vouchryx-issuer: the peer line loses its peer marker"
    # -> gates-have-teeth.sh "vouchryx-issuer: the peer line's audience is not the site's own issuer"

  Scenario: a peer audience or agent that would collide is refused
    Given a peer audience equal to the site's own issuer, or a peer agent already enrolled here
    When the launcher checks the peer settings
    Then it refuses, names the variable, and writes nothing
    # -> gates-have-teeth.sh "vouchryx-issuer: a peer audience equal to the own issuer is accepted"
    # -> gates-have-teeth.sh "vouchryx-issuer: a peer agent already enrolled here is accepted"

  Scenario: the check measures something
    Given the library that holds the rules is gone
    When the gate runs
    Then it says it measured nothing, and a reworded comment changes nothing
    # -> gates-have-teeth.sh "vouchryx-issuer: the library is taken away (measured nothing)"
    # -> gates-have-teeth.sh "vouchryx-issuer: a comment in the library is reworded (must pass)"
