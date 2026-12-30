# @claude 2026-12-29: CLAUDE.md invariant 111. The installers wrote fixed names into /tmp on nodes as root.
# Scenarios are bound to cases in scripts/gates-have-teeth.sh by name; scripts/features-are-bound.sh holds the binding.
Feature: no script names a file in advance in a directory every user can write to

  Scenario: a document goes back into /tmp on a node
    Given the installers send every document to kubectl on stdin
    When an installer writes one under a fixed name in /tmp
    Then node-files-are-private.sh fails and names the file and the line
    # -> gates-have-teeth.sh "node-files: an installer writes a document into /tmp on a node again"
    # -> gates-have-teeth.sh "node-files: a process id is taken for a private name"

  Scenario: the cloud token travels on stdin
    Given the firewall program and its token reach the node on one stdin
    When the token is put on the command line, or does not reach the program
    Then the gate fails and says which
    # -> gates-have-teeth.sh "node-files: the Hetzner token goes on the firewall step's command line"
    # -> gates-have-teeth.sh "node-files: the firewall program loses the token"

  Scenario: a file made by mktemp is not a fault
    Given a script needs a file
    When it makes one with mktemp
    Then the gate passes
    # -> gates-have-teeth.sh "node-files: a file made by mktemp is not a fault"

  Scenario: the first device's key stays out of a log
    Given tunnel/up.sh runs where stderr is no terminal
    When it issues the first device
    Then neither the key nor its QR code is printed, only the file and how to show it
    # -> gates-have-teeth.sh "node-files: the first device's key is printed where no terminal is"
    # -> gates-have-teeth.sh "node-files: a failed first device prints the key into a log"
    # -> gates-have-teeth.sh "node-files: SHOW_QR=1 shows nothing"
