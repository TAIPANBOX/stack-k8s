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

  Scenario: a peer or a peer agent that would collide is refused
    Given a peer issuer equal to the site's own issuer, or a peer agent already enrolled here
    When the launcher checks the peer settings
    Then it refuses, names the variable, and writes nothing
    # -> gates-have-teeth.sh "vouchryx-issuer: a peer issuer equal to the own issuer is accepted"
    # -> gates-have-teeth.sh "vouchryx-issuer: a peer agent already enrolled here is accepted"

  Scenario: a peer agent is the peer's own agent, in a unit of its own
    Given a peer site of another trust domain and one of its agents named here
    When the launcher enrols it
    Then the registry binds it to the sub of the peer's token, in unit peer, apart from this site's agents
    # -> gates-have-teeth.sh "vouchryx-issuer: a peer agent is bound to its local id, not the peer token's sub"
    # -> gates-have-teeth.sh "vouchryx-issuer: peer agents share the local agents' unit"
    # -> gates-have-teeth.sh "bedrock-door: the door's map admits a peer site's agents"

  Scenario: an agent builds its proof from the site's issuer
    Given a site whose issuer is not the address agents call inside the cluster
    When an agent from a template asks vouchryx for a token
    Then it is given the issuer from vouchryx-federation beside the address
    # -> gates-have-teeth.sh "vouchryx-issuer: the agent Job builds its proof from the address, not the issuer"
    # -> gates-have-teeth.sh "vouchryx-issuer: the Bedrock door's issuer is no longer required"

  Scenario: a peer key set that trusts nothing or leaks a private key is refused
    Given a peer key set with no key, or with a private member
    When the launcher checks it
    Then it refuses before anything is written, and does not echo the key
    # -> gates-have-teeth.sh "vouchryx-issuer: an empty peer key set is accepted"
    # -> gates-have-teeth.sh "vouchryx-issuer: a peer key set with a private key is accepted"

  Scenario: the settings stay until they are changed, and every door ends up on them
    Given a site with a peer
    When a later deploy names nothing, or a deploy is cut short in its restarts
    Then the issuer and the peer are kept, and the next deploy restarts every door until the change is applied
    # -> gates-have-teeth.sh "vouchryx-issuer: a deploy that names nothing puts the issuer back to the default"
    # -> gates-have-teeth.sh "vouchryx-issuer: a deploy that names nothing drops the kept peer"
    # -> gates-have-teeth.sh "vouchryx-issuer: the settings are recorded as applied before the restarts"
    # -> gates-have-teeth.sh "vouchryx-issuer: a new peer key set does not restart vouchryx"

  Scenario: the check measures something
    Given the library that holds the rules is gone
    When the gate runs
    Then it says it measured nothing, and a reworded comment changes nothing
    # -> gates-have-teeth.sh "vouchryx-issuer: the library is taken away (measured nothing)"
    # -> gates-have-teeth.sh "vouchryx-issuer: a comment in the library is reworded (must pass)"
