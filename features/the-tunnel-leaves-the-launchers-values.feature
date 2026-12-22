Feature: The tunnel leaves the launcher's values
  A launcher sets the operator's choices after it applies manifests/. The tunnel comes last, so it applies
  only what is its own (CLAUDE.md invariant 107).

  Scenario: The operator's choices are still there after the tunnel
    Given a cluster a launcher set up with a run ceiling, a firewall mode, a PII mode and a trust domain
    When tunnel/up.sh runs, at the end of the deploy or by itself
    Then every one of them is as the launcher left it
    And nothing in agent-stack moved but the console's way to the daemon
    # -> evidence/tunnel-keeps-values-k3s/run.sh
    # -> gates-have-teeth.sh "tunnel-own: the tunnel applies the stack again"
    # -> gates-have-teeth.sh "tunnel-own: the tunnel declares one object of the stack's"
    # -> gates-have-teeth.sh "tunnel-own: up.sh applies something more"
    # -> gates-have-teeth.sh "deploy-flags-agree: the tunnel is built on manifests/ again"
    # -> gates-have-teeth.sh "deploy-flags-agree: another script applies manifests/ after the launcher"
    # -> gates-have-teeth.sh "deploy-flags-agree: the same apply inside a substitution"
    # -> gates-have-teeth.sh "deploy-flags-agree: the same apply through a render"

  Scenario: Taking the tunnel down gives the console back
    Given a cluster with a tunnel
    When tunnel/down.sh runs
    Then the console is what it was before, and the launcher's values stay, with no apply of manifests/ after it
    # -> evidence/tunnel-keeps-values-k3s/run.sh
    # -> gates-have-teeth.sh "tunnel-own: down.sh leaves the console pointing at the tunnel"
    # -> gates-have-teeth.sh "tunnel-own: down.sh takes an origin a launcher wrote"
    # -> gates-have-teeth.sh "tunnel-own: down.sh leaves the tunnel's origin"
    # -> gates-have-teeth.sh "tunnel-own: a failed deletion reads as done"
    # -> gates-have-teeth.sh "tunnel-own: up.sh hides which file it patched with"
    # -> gates-have-teeth.sh "tunnel-own: the unpatch names the mount by name"
    # -> gates-have-teeth.sh "tunnel-own: the patch adds a variable the unpatch does not know"

  Scenario: The tunnel works on a cluster whose launcher wrote the console's origin
    Given the GCP launcher wrote the console's origin as a plain value
    Then the tunnel's own names take its place
    # -> evidence/tunnel-keeps-values-k3s/run.sh
    # -> gates-have-teeth.sh "tunnel-own: a launcher's origin meets the tunnel's"

  Scenario: A refusal ends the run red
    Given the API server refuses the tunnel's objects or the console's patch, or there is no console
    Then tunnel/up.sh says so and does not end green
    # -> gates-have-teeth.sh "tunnel-own: a refused apply reads as done"
    # -> gates-have-teeth.sh "tunnel-own: a refused console patch reads as done"
    # -> gates-have-teeth.sh "tunnel-own: a tunnel to a cluster with no console"

  Scenario: The gates neither fire on a mention nor report on nothing
    Given a comment or a printed instruction that names manifests/
    Then neither gate fires, and with no console to patch the gate says it measured nothing
    # -> gates-have-teeth.sh "tunnel-own: a comment in the kustomization names manifests/ (must pass)"
    # -> gates-have-teeth.sh "deploy-flags-agree: a script that only prints the command (must pass)"
    # -> gates-have-teeth.sh "tunnel-own: no console to patch measured nothing"
