# @decided 2027-01-01 (paraphrased): a file no scanner reads is refused by default, and whoever installs the stack can choose
# otherwise. CLAUDE.md invariant 118.
# Scenarios are bound to cases in scripts/gates-have-teeth.sh by name; scripts/features-are-bound.sh holds the binding.
Feature: an operator chooses what happens to files nobody reads

  Scenario: nobody chose
    Given a cluster where nobody gave --dlp-unread
    Then every gateway door runs tokenfuse's default, and the run says that files are refused and pictures go on
    # -> gates-have-teeth.sh "dlp-unread: the run says that files go on where they are refused"

  Scenario: one word reaches every gateway door
    Given an operator deploys with --dlp-unread note
    Then the gateway and the Bedrock door let such files go on, also when this run made the door
    # -> gates-have-teeth.sh "dlp-unread: the Bedrock door is forgotten"
    # -> gates-have-teeth.sh "dlp-unread: a door this run made is not given the word"

  Scenario: a mistyped word stops the deploy
    Given an operator deploys with --dlp-unread notes
    Then the deploy names the flag and its three words, and nothing is installed
    # -> gates-have-teeth.sh "dlp-unread: a mistyped word is taken"
    # -> gates-have-teeth.sh "dlp-unread: a deploy path never checks the word"

  Scenario: an upgrade keeps the choice
    Given a cluster whose doors let files go on
    When a newer release is deployed without the flag
    Then files still go on
    # -> gates-have-teeth.sh "dlp-unread: a manifest declares the word"
    # -> gates-have-teeth.sh "dlp-unread: a door made since has no word"
    # -> evidence/tunnel-keeps-values-k3s/run.sh, "after a launcher without the flag"

  Scenario: an upgrade that brings the choice refuses nothing in between
    Given a cluster of an older release and --dlp-unread note
    Then the word is on the doors before the new image is
    # -> gates-have-teeth.sh "dlp-unread: the word comes after the new image"

  Scenario: two doors that disagree
    Given a run that was cut short after the first door
    When the deploy runs without the flag
    Then it stops before it applies anything and asks for the flag
    # -> gates-have-teeth.sh "dlp-unread: two doors that disagree go on"

  Scenario: the checks name the door that lets such files go on
    Given a cluster with TOKENFUSE_DLP_UNREAD=note on one gateway and not on the other
    When verify.sh or security-tests.sh runs
    Then it names that gateway and says that files no scanner reads go on there, as a note and not as a failure
    And a word tokenfuse does not start on, and a cluster that does not answer, are failures
    # -> gates-have-teeth.sh "dlp-unread: a door that lets files go on is not named"
    # -> gates-have-teeth.sh "dlp-unread: the checks pass a word tokenfuse does not start on"
    # -> gates-have-teeth.sh "dlp-unread: the checks pass on a cluster that does not answer"
    # -> gates-have-teeth.sh "dlp-unread: verify.sh says nothing of files no scanner reads"
    # -> gates-have-teeth.sh "dlp-unread: security-tests.sh passes without the library"
    # -> gates-have-teeth.sh "dlp-unread: a launcher leaves the library off the node"
