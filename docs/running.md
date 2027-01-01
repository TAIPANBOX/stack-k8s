# Running it

One command. It asks what it needs BEFORE the long part, so a missing DNS
record costs ten seconds rather than a quarter of an hour of building.

**A node builds nothing.** Every image these manifests name is published at
`ghcr.io/taipanbox/<name>`, pinned to an immutable version tag, pulled by the
kubelet, and carrying both `linux/amd64` and `linux/arm64`. That became true of
all of them on 2026-09-01; until then `tokenfuse` and the console were still
assembled on a node, and building the console was most of a deploy.

That means **every node needs to reach `ghcr.io`**. These nodes already reach
the internet for k3s, Longhorn and Calico, so it is one more host rather than a
new requirement. A cluster that genuinely cannot: `BUILD_PLANES=1 ./build.sh`
builds locally at `:dev`, and the manifests then need their image lines
pointed at what you built.

```bash
git clone https://github.com/TAIPANBOX/stack-k8s && cd stack-k8s
./deploy.sh --servers ip1,ip2,ip3 --agents ip4,ip5 --hcloud-token <token> \
  --trust-domain acme.example
```

`--trust-domain` is the domain your agents carry in their ids
(`agent://acme.example/...`). The manifests ship a placeholder there on purpose
and `verify.sh` fails on it, so leave the flag out and the deploy ends red: it still
installs everything and prints your way in, then names the failed check in place of
"Done." and exits non-zero (invariant 88).

What it asks, in order:

| | |
|---|---|
| the operator tunnel? | `Y/n`. No means you will reach the console with `ssh -L`, which is a real way to run this |
| your console domain | must have an A record at `10.9.0.1`. Checked against DNS while you are still watching |
| your gateway host | must have an A record at a public address of one of your nodes. Also checked |
| the console account | username, and a password typed blind and twice. Blank generates one |

Then it installs, and ends by issuing your first WireGuard device: a `.conf`
saved beside the script at mode 0600, a QR for a phone, and the address to open.

Everything the installers download from other projects (the k3s install script
at the release's tag, Calico's operator, Longhorn, Hetzner's cloud controller) is
fetched once on your machine and checked against a sha256 pinned in
`lib/verified-fetch.sh` before a node sees a byte of it. If you pin another
version with `K3S_VERSION`, `CALICO_VERSION`, `LONGHORN_VERSION` or `CCM_VERSION`,
give the hash of that version's file too (`K3S_INSTALL_SHA256`, `CALICO_SHA256`,
`LONGHORN_SHA256`, `HCLOUD_CCM_SHA256`): a version with no hash stops the run and
names the variable, and a mismatch names the file, the hash expected and the one
received (invariant 87).

The whole conversation can be skipped for automation:

```bash
./deploy.sh --servers ip1,ip2,ip3 --hcloud-token <token> \
  --console-domain box.you.com --endpoint-host gw.you.com
```

or `--no-tunnel` to leave the way in for later. There is deliberately no
`--console-password`: an argument is visible in `ps` to every user on the
machine for as long as the deploy runs.

Piped from curl it still works, and with no terminal to ask on it says so and
names the flags rather than hanging or guessing:

```bash
curl -fsSL https://github.com/TAIPANBOX/stack-k8s/releases/latest/download/deploy.sh | bash -s -- \
  --servers ip1,ip2,ip3 --hcloud-token <token> --no-tunnel
```

A download that is cut, or a signature check that could not finish, is tried
again a few times before the run stops; a file that is not there, or a signature
that does not check, is refused.

Piped, `deploy.sh` is only a bootstrap, and what it runs is a signed release:

- It reads the latest release tag (or `STACK_TAG=v1.17.0` for another), fetches
  that release's `stack-k8s.tar.gz` and `stack-k8s.tar.gz.sigstore.json`, and
  fetches cosign v3.1.3, checked against its pinned SHA-256.
- cosign verifies the bundle for exactly this repository's release workflow at
  exactly that tag (`https://github.com/TAIPANBOX/stack-k8s/.github/workflows/release.yml@refs/tags/<tag>`,
  issuer `https://token.actions.githubusercontent.com`). A tarball signed by
  anything else, a release with no bundle, a member outside the tree, a link, or
  a tree whose `RELEASE` names another tag, stops the run with nothing changed.
- Only then does the verified tree's own `deploy.sh` run, with your arguments.
- `INSTALL_FROM_MAIN=1` takes `main` instead, unsigned, says so, and runs
  `main`'s own `deploy.sh`. It is refused together with `STACK_TAG`, and nothing
  falls back from one to the other. The old `REF=` is refused rather than ignored.
- A piped run is a piped run wherever you stand: a `manifests/` folder in your
  current directory does not make it a checkout.
- Only a release whose tag is on `main` is signed, and the release must be the
  draft the workflow attached the assets to: publish that draft, never a new one.

From a clone nothing of this applies: your checkout is the tree.

## The parts, if you want them separately

```bash
./install.sh --servers ip1,ip2,ip3 --agents ip4,ip5 --token <hcloud-token>
./build.sh root@ip1 root@ip2 root@ip3 root@ip4 root@ip5
kubectl apply -k manifests/
KUBECONFIG=./kubeconfig.yaml ./tunnel/up.sh
```

`tunnel/up.sh` brings up the tunnel and nothing else: it needs the stack to be there, does not upgrade it, and leaves
every value a deploy flag set (`--run-budget-ceiling`, `--firewall`, `--pii-mode`, `--pii-config`, `--dlp-unread`, `--trust-domain`) as it is.
`tunnel/down.sh` takes it away the same way. `kubectl apply -k manifests/` by hand puts the declared values back,
but for the file of countries, which only `--pii-config off` ends, and the word of `--dlp-unread`.

Every one of them is idempotent, and that is now true rather than merely
claimed: the first time anyone ran this twice on the same machine it broke six
times, each a step correct once and impossible the second time. GOTCHAS 56-62.

Nothing here needs a credential. Every repository this pulls is public and
Apache-2.0, the Genaryx console included since 2026-07-27, so the console comes
up by default rather than on production of a token. Since 1.19.0 it is pulled,
`ghcr.io/taipanbox/genaryx:v0.4.0`, pinned by digest; `deploy.sh --console-token` survives
only as the bearer for a private fork's tree when `INSTALL_FROM_MAIN=1` fetches main.

Then reach the console over your own tunnel (`20-console.yaml` explains why
there is no public entry point by default), and check the deployment with
`./verify.sh --freeze` and `./security-tests.sh`.

## The run-budget ceiling

A run's budget used to come from the header the agent sends, and the next call of
an open run could widen it, so with no client keys, no identity map and no unit
caps the per-run ceiling was whatever the agent said. Since tokenfuse v1.5.0 the
gateway has a ceiling the operator sets, and `10-planes.yaml` sets it:
`TOKENFUSE_MAX_RUN_BUDGET_USD` is `5.00` on the gateway container.

- **What 5.00 means.** It is the gateway's own built-in run budget, so an ordinary
  run is unchanged and only a budget a caller declares above 5.00 is lowered to
  it (the answer to a lowered call carries `x-fuse-budget-clamped`). A caller can
  always ask for less.
- **What it does not do.** It does not lower a budget the Cloud sets, and it
  bounds each run, not an agent's total spend: an agent that opens a new run id
  gets a new ceiling's worth.
- **Changing it.** `--run-budget-ceiling USD` on `deploy.sh`, `deploy-gcp.sh` and
  `deploy-aws.sh` (or `RUN_BUDGET_CEILING` in the environment): a positive figure
  with up to six decimals, no sign, no exponent, checked before anything is
  installed. It is applied after the manifests, because `apply -k` puts the
  declared 5.00 back over anything set before it or by hand, and it rolls the
  gateway to the new figure by itself. Give the flag on every run: a re-run
  without it returns the gateway to 5.00.

```bash
./deploy.sh --servers ... --hcloud-token ... --trust-domain acme.example \
  --run-budget-ceiling 2.50
```

## The agent firewall

TokenFuse's agent firewall refuses a run that read untrusted input and then asks for a
capability it should not have, keeps the anti-exfiltration floor on, and labels a run whose
declared tools carry an injection finding. Every gateway this launcher starts runs it in
`enforce`, which is what `10-planes.yaml` sets. Without the variable TokenFuse falls back to
`shadow`, which refuses nothing and only records what it would have refused.

- **What enforce refuses.** A later exec, write or egress call by a run that read untrusted
  input. The starter policy names web, email, file and secret sources. A request is never
  refused for the text of a tool it declares: a declared tool with a high or critical finding
  labels the run `suspected_injection`, and the starter rule then applies to that run's later
  calls. A page that hides text in Unicode tag characters or bidi isolates raises the same label
  (since tokenfuse v1.23.0), so a run that reads one can lose tools it had before.
- **Changing it.** `--firewall enforce|shadow|off` on `deploy.sh`, `deploy-gcp.sh` and
  `deploy-aws.sh` (or `FIREWALL_MODE` in the environment). Any other word is refused before
  anything is installed. TokenFuse also refuses to start on a misspelt value (since v1.11.1), so
  the check here finds the mistake before the install rather than at pod start. The value is applied after the manifests, because `apply -k` puts the declared
  `enforce` back over anything set before it or by hand, and the gateway rolls to the new mode
  by itself. Give the flag on every run: a re-run without it returns the gateway to `enforce`.
- **What it does not cover.** The MCP broker and the `focus-export` sidecar carry no switch.
  The broker asks the gateway before it forwards a tool call, so the gateway's mode decides
  for the broker too. The broker also asks wardryx about every tool call (CLAUDE.md
  invariant 51).

```bash
./deploy.sh --servers ... --hcloud-token ... --trust-domain acme.example \
  --firewall shadow
```

## Which models an agent may use

wardryx v1.5.0 can name the models a policy's agents may use. A policy that sets
`allow_models` denies a model call whose `model` matches none of its entries, so an agent
that switches to a model its policy does not name is refused on that call. Entries are
model ids or globs (`*` any run of characters, `?` exactly one), matched exactly. This
launcher writes no such policy, so nothing is restricted until you write one, through the
same policy API as the typed risk rule above:

```bash
ADMIN_KEY="$(kubectl -n agent-stack get secret stack-keys -o jsonpath='{.data.wardryx_admin}' | base64 -d)"
kubectl -n agent-stack port-forward svc/wardryx 8090:8090 &
curl -X PUT localhost:8090/v1/policies/support-models \
  -H "Authorization: Bearer $ADMIN_KEY" -H "Content-Type: application/json" \
  -d '{"target": "agent://acme.example/support/*",
       "allow_models": ["claude-sonnet-*", "claude-haiku-5"]}'
```

- An empty or absent list restricts nothing. Tool calls are not judged by this rule. TokenFuse
  sends `unknown` when a model call names no model, and a list refuses that unless it names
  `unknown`.
- The rule runs before the cost gate, so no approval token lifts it, and a decision under a
  policy that sets it is never cacheable.
- Rollback: a wardryx older than v1.5.0 refuses a policy file that uses `allow_models` at
  start, which is loud. A policy stored through the API is read without that check, so an
  older build would drop the list without a word. Remove `allow_models` from stored policies
  before rolling back.

## Personal data in prompts

The gateway and the MCP broker look for email addresses, card numbers and international phone
numbers in prompts and tool arguments. In `shadow`, which is the default, a call goes through
unchanged. The gateway adds an `x-fuse-dlp` header to its answer with how many findings there were and of which kinds, never the text, and logs nothing. The broker logs a warning with the same count and marks `_tokenfuse.dlp_pii` on tool responses. Neither writes an event or a trace row, and the personal data still reaches the provider.

- **Changing it.** `--pii-mode off|shadow|mask|block` on `deploy.sh`, `deploy-gcp.sh` and
  `deploy-aws.sh` (or `PII_MODE` in the environment). `mask` replaces each finding before the call
  is forwarded, and `block` refuses a call that carries one. Any other word is refused before
  anything is installed. TokenFuse also refuses to start on an unknown word (since v1.12.0), so
  the check here finds the mistake before the install rather than at pod start. The value
  is applied after the manifests, and the broker takes it only when the typed-answer plane is
  applied. Give the flag on every run: a re-run without it returns both to `shadow`.
- **Personal numbers of thirteen countries** are off until `--pii-config <file>` (or `PII_CONFIG`) names a file of them, once for every gateway door and the MCP broker. The file is TokenFuse's ([what it may hold](https://github.com/TAIPANBOX/tokenfuse/blob/v1.42.0/docs/13-security-hardening.md)). Unlike the mode it is kept by a run without the flag; a changed one rolls the pods, and `--pii-config off` ends it.

```bash
./deploy.sh --servers ... --hcloud-token ... --trust-domain acme.example \
  --pii-mode mask
```

## Files no scanner reads

Secrets in a prompt stop the call here (`TOKENFUSE_DLP` is `block`). No scanner reads the inside of a PDF, an office
document, an archive, a sound or a film, so since TokenFuse 1.43.0 both gateway doors refuse such a file with
`403 dlp_blocked`, sent whole or as an address or a file id. A picture goes on, and the `x-fuse-dlp` header of the answer
says that it was not scanned.

`--dlp-unread <word>` on the three deploy scripts (or `TOKENFUSE_DLP_UNREAD` in the environment) changes it for every door:

| Word | Pictures | PDFs, office documents, archives, sound, film |
|---|---|---|
| `pictures`, the default | go on, with a note | refused |
| `note` | go on, with a note | go on, with a note |
| `refuse` | refused | refused |

Any other word is refused before anything is installed. Unlike `--pii-mode`, a run without the flag keeps the word. On an
upgrade it is on the doors before the new image is, so files you let go on are not refused in between. To go back to the
default, give `--dlp-unread pictures`. The word lives on the Deployment: a cluster made anew, or a gateway Deployment you
deleted, starts on the default until you give the flag again. A file that was refused stays in the conversation and stops its later turns too: take
it out of the history, send its text, or choose `note`.

## Being told, rather than watching

`deploy.sh` asks for an address for alerts alongside the tunnel and the console
account. Answer it and the box mails you when one of your own agents crosses a
line: a budget gone, a policy denial, a run killed, an agent behaving unlike
itself. The mail comes from the box, and it carries a link into your console,
never a button that acts.

Leave it blank and nothing is installed for it. This is the workload that opens a
connection to a mail server outside the cluster, so it is opt-in the same way the
load balancer is, and for the same kind of reason:

```bash
kubectl apply -f manifests/45-heraldyx.yaml
```

Read that file's header before you do. It carries the egress rule for mail, it
says exactly how narrow that rule is, and it says what it leaves open.

The notifier's daily pulse and quiet hours are set in `manifests/45-heraldyx.yaml`, next to
`HERALDYX_MIN_SEVERITY`:

- `HERALDYX_PULSE_HOURS` (default `24`): one mail a day saying the notifier is alive, once a recipient is set; `0` turns it off.
- `HERALDYX_QUIET` (default empty): quiet hours as `HH:MM-HH:MM`; alerts below critical are held and reported when they end, and a critical is always sent.
- `HERALDYX_TZ` (default empty): the IANA zone the quiet hours are read in, for example `Europe/London`.
- `HERALDYX_SMTP_TLS` (default unset, which is `starttls`): how heraldyx 0.8.0 secures the mail connection. Unset, the server must offer STARTTLS, and a server that does not is refused, so mail is never sent in the clear to a remote host. Use `implicit` for a server on port 465, and `plain` only for a loopback relay. Set it in your environment before `./deploy.sh`, `cloud/aws/deploy-aws.sh` or `cloud/gcp/deploy-gcp.sh`: the script checks the word and writes it into the `heraldyx-mail` Secret, and the notifier reads it from there.

**The heraldyx drill.** The same file carries `drills-heraldyx`, a suspended CronJob that fires the whole
reaction chain behind one denied tool call: the gateway refuses it, wardryx writes its own record of the
refusal, and heraldyx, reading only that record, journals the mail it sent about it. The gateway drills
(`drills`) stop at wardryx's record, because heraldyx's journal (`sent.ndjson`) is on heraldyx's own
ReadWriteOnce volume, which only a pod on heraldyx's node can mount. This drill runs there, reads that
volume read only, and reaches the gateway's port and nothing else. **Each run sends one real mail**, which is
the reaction it proves, so run it when you mean it:

```bash
kubectl -n agent-stack create job --from=cronjob/drills-heraldyx drills-heraldyx-now
kubectl -n agent-stack logs -f job/drills-heraldyx-now
```

A pass means heraldyx journalled a dispatch for the drill's run. The journal line also says whether your mail
server accepted the message; read it there (`outcome` in the line's data), because mockryx v0.5.0 matches a
reaction on its source, type and run id only. Run it outside `HERALDYX_QUIET` hours: inside them heraldyx
holds a high alert until they end, and the drill reports a Finding. With no heraldyx pod running, the job
ends after 15 minutes rather than waiting for one. `scripts/drills-can-start.sh` holds the shape (CLAUDE.md invariant 90).

## One risk level per agent

idryx gives every agent one level, with the findings behind it. The console shows it beside the agent, `verify.sh` prints how many agents have each, and with a trust domain set every change goes to the bus as `agent_risk`, where heraldyx mails a rise to `high` or `critical`.

| Level | What it means here |
| --- | --- |
| `critical` | a critical finding, or two high ones of different kinds, one of them something the agent did |
| `high`, `elevated` | the worst finding is high, or medium |
| `unknown` | nothing found, and the evidence has a gap: TokenFuse has not seen the agent for 30 days, or its journal was not read |
| `baseline` | TokenFuse saw the agent and no rule fired. It does not say that the agent is safe |

**What a level stands on.** This stack gives idryx one plane of evidence of six, `spend_firewall`: what the gateway, the MCP broker and the control plane wrote about the agent. The other five are declared out in `manifests/10-planes.yaml`, and every answer lists them, so read a `baseline` with that list beside it:

| Declared out | It would say |
| --- | --- |
| `registry` | who owns the agent and whether its identity is attested |
| `permissions` | what its cloud roles let it do |
| `egress` | where it connects without the gateway |
| `mcp` | which MCP servers it has that nobody declared |
| `skills` | which of its skills no review stands behind, or changed after one |

To count one of them, mount its export into the idryx pod, add a `--load source:path` for it and its name to `IDRYX_RISK_PLANES`. For `skills`, that is the report of `tokenfuse skill-scan`. A plane that counts and is not fed makes every agent `unknown`.

**The trust domain.** `--trust-domain` on any launcher puts the levels on the bus. It is kept in ConfigMap `stack-site`, so a later run does not have to repeat it for this. With no domain, or one that is not a lower-case DNS name, the levels are in the console and the API only, and the deploy says so.

**Where a person approves a held call.** A launcher that knows the console's `https` address (`--console-domain`, or `--console-url` on AWS and GCP) gives it to the MCP broker. An MCP client of revision 2026-07-28 that can show its user a page is then sent to `<address>/approvals/<id>`, and any other client gets the refusal as before. The page decides nothing by itself: the person approves with a passkey, as always. To take the address away, empty `console_url` in ConfigMap `stack-site` and restart `deployment/tokenfuse-mcp-broker`.

## How an agent reads the web

An agent does not call scopyx. It calls tokenfuse's MCP broker (`52-tokenfuse-mcp-broker.yaml`), which holds
scopyx's key, and that is what lets the broker label the run `web` from the fetch it saw (tokenfuse v1.21.0,
invariant 143) instead of from a tool name the agent reported. `scopyx-ingress` admits the broker and nothing
else, and an agent-token pod (`58-agent-tokens-network.yaml`) reaches the broker on 4200. scopyx is applied by
hand, as its header says; so is its key. For an agent whose token names `<id>` (for example
`agent://acme.example/agents/operator`) and a name `<agent>` (its last segment, `operator`), one key in three
places that must agree:

| Where | Entry |
|---|---|
| `scopyx-keys`, `SCOPYX_KEYS` (comma-separated) | `<key>=<id>` |
| `tokenfuse-mcp-broker-keys`, `TOKENFUSE_MCP_SECRETS` | `scopyx_key_<agent>=<key>` |
| `tokenfuse-mcp-broker-keys`, `TOKENFUSE_MCP_SECRET_SCOPES` | `scopyx_key_<agent>=agents:<id>;tools:browse|fetch_url` |

Append each to what the Secret already holds (the typryx entries stay), then roll scopyx and the broker. A call,
from the agent's pod (the broker is `http://tokenfuse-mcp-broker:4200/mcp`):

```
POST /mcp
Authorization: DPoP <the agent's token>        (and the DPoP proof, as for any call to the broker)
X-Fuse-Mcp-Upstream: scopyx
X-Fuse-Agent-Id: <id>
x-fuse-run-id: <the run this fetch belongs to>

{"jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": {
  "name": "fetch_url",
  "arguments": {"url": "https://example.com"},
  "_meta": {"scopyx/key": "{{secret:scopyx_key_operator}}"}
}}
```

`x-fuse-run-id` is required for scopyx: taint belongs to a run, and the broker refuses a call to a classified
upstream that names none. Use the id of the run whose model calls go through the gateway, so the label lands on
the run that is judged. The broker replaces the handle with the key on the last hop and scopyx removes it at its
door. An answer whose label the gateway did not take is withheld. The broker hands scopyx the same run id
(tokenfuse v1.22.0) and scopyx records the fetch under it (scopyx v1.3.0), so the fetch and the label name one run.

**The scope rules are in the Secret now.** `TOKENFUSE_MCP_SECRET_SCOPES` moved from the broker's Deployment into
`tokenfuse-mcp-broker-keys`, next to the keys it scopes, and the broker stops at start on a vault entry with no
rule. A Secret minted by `--with-typed` carries the typryx rule. One made before this change has none: add it
(the command is in the header of `52-tokenfuse-mcp-broker.yaml`) or the broker waits.

## The typed-answer plane

`typryx` is off by default for a smaller reason than heraldyx or scopyx: with
`--with-typed` alone it reaches nowhere outbound (its backend is `stub`, free and
deterministic) and enforces nothing, it is simply a whole plane somebody may not
want. `./deploy.sh --with-typed` applies it after the kustomization on the stub;
the next section is how to give it a real backend.

Its door is a Secret, `typryx-keys`, and the broker's below is another,
`tokenfuse-mcp-broker-keys`. `@decided 2026-10-14`: the deploy scripts mint both
when they are absent and never overwrite one. With `--with-typed` or a
`--typed-mode`, `typed/mode.sh door-secrets` mints two fresh 40-character
values, the broker's vault carrying typryx's, the identity
`agent://<--trust-domain>/typed-broker`, and prints how to read them back, never
the values; a Secret you made first is kept, on that run and every later one. If
only `typryx-keys` exists, the broker's is minted from its bearer; if only the
broker's exists, the deploy stops and says why. Read them with

```bash
kubectl -n agent-stack get secret tokenfuse-mcp-broker-keys -o jsonpath='{.data.TOKENFUSE_MCP_KEYS}' | base64 -d
kubectl -n agent-stack get secret typryx-keys -o jsonpath='{.data.TYPRYX_KEYS}' | base64 -d
```

By hand, without the launchers, the stub is

```bash
kubectl apply -f manifests/51-typryx.yaml
kubectl -n agent-stack create secret generic typryx-keys \
  --from-literal=TYPRYX_KEYS='pick-a-long-secret=agent://acme.example/support-bot'
```

Without that Secret the pod does not start (CreateContainerConfigError), the
same stance scopyx takes on its own key. Its journal is on the shared event bus (`stack-events`), the same
place every other plane's history lives; the record plane's own mapper does
not seal typryx's event types today regardless (`manifests/51-typryx.yaml`
says why), so that is a place to read them, not a claim that they are sealed.

tokenfuse's MCP broker fronts typryx by configuration since 2026-09-26. Its
static callers, `broker-caller` and `drills-broker`, are the gateway's own keys of
the same ids (CLAUDE.md invariant 85), so by hand its Secret copies them from
`gateway-client-keys`:

```bash
kubectl apply -f manifests/52-tokenfuse-mcp-broker.yaml
kubectl -n agent-stack create secret generic tokenfuse-mcp-broker-keys \
  --from-literal=TOKENFUSE_MCP_KEYS="$(kubectl -n agent-stack get secret gateway-client-keys -o jsonpath='{.data.client_keys}' | base64 -d | tr ',' '\n' | grep -E ':(broker-caller|drills-broker)$' | paste -sd, -)" \
  --from-literal=TOKENFUSE_MCP_SECRETS="typryx_key=$(kubectl -n agent-stack get secret typryx-keys -o jsonpath='{.data.TYPRYX_KEYS}' | base64 -d | cut -d, -f1 | cut -d= -f1)" \
  --from-literal=TOKENFUSE_MCP_SECRET_SCOPES='typryx_key=tools:ask|ask_freeform|list_questions'
```

Each entry is `secret:key_id`, so the value has this shape:

```bash
TOKENFUSE_MCP_KEYS='pick-a-different-long-secret:broker-caller,and-another-long-secret:drills-broker'
```

The key id after the colon is a bare name, not an `agent://` id: tokenfuse
splits each `secret:key_id` entry on its LAST colon, so a URI there turns
`agent` into the end of the secret and the caller's real secret is refused
401 (`scripts/client-key-ids-are-bare.sh`).

The broker does not run tokenfuse's defaults here. A raw secret in tool
arguments is refused (`-32002`) rather than forwarded, and a tool listing the
broker's scanner flags is refused rather than passed with a log line. It asks
wardryx about every `tools/call`, so the policy judges tool calls as it judges
model calls: a call with no `x-fuse-agent-id` is refused (it cannot be judged), a
tool the policy denies is refused (`-32004`), and with wardryx unreachable the
call is refused (fail closed, like the gateway). A call the policy holds for a person
says why, with the policy's own reason beside the approval id, and every refusal text is
cleaned of control and hidden characters before a model reads it (since tokenfuse v1.23.0).
An agent's `tools/list` through the broker leaves out the tools wardryx refuses that agent
outright, a `deny_tool` or a tool outside an `allow_tool` list (tokenfuse v1.24.0), so a
model is not offered a tool it can never call.
A `{{secret:NAME}}` handle is not
a raw secret and resolves as before. Pinning tool definitions
(`TOKENFUSE_MCP_LOCK`) needs a lock file you approved and is not set. The same
settings were measured on stack-single's compose environment on 2026-10-17, not
on a cluster.

**The broker drills.** mockryx's three drills for the broker (`/scenarios/mcp` in its image: a
raw secret in tool arguments, personal data in tool arguments, and the tool hold) run as the
suspended CronJob `drills-broker`, applied with the broker:

```bash
kubectl -n agent-stack create job --from=cronjob/drills-broker drills-broker-now
kubectl -n agent-stack logs -f job/drills-broker-now
```

It sends the drills' own key from `drills-broker-key` to the broker and to nothing else, and its
pod reaches the broker on 4200 and no other address. With this stack's settings the secret drill
passes, the PII drill reads `skipped_not_configured` (PII runs in shadow), and the tool-hold
drill passes with both its calls stopped inside the broker. That drill is the cluster's own copy,
`mcp-ungranted-tool-held-on-this-cluster` (the ConfigMap `drills-broker-scenarios`, mounted over
the image's file of that name): mockryx's own asks its second call for a result from an MCP server
that answers `search_notes`, and no server in this stack does. The copy's first call, as an id no
grant names, is held for a person (one pending approval on wardryx, which later runs reuse); its
second, as a drill identity, gets past the hold and is refused by the broker's vault (`-32008`),
because the `{{secret:typryx_key}}` handle it carries is scoped to typryx's own tools. Nothing is
forwarded. `scripts/broker-drills-pass.sh` runs the job as shipped in CI against the pinned
broker, gateway and wardryx on this repository's settings with no MCP server, and mockryx's
original set against a stand-in server, and requires every drill to pass.

`manifests/52-tokenfuse-mcp-broker.yaml` has the full story: why two Secrets
rather than one, what its NetworkPolicies admit, and what was measured
through it on kind (it needs typryx v0.2.0 or later; `51-typryx.yaml` pins
v0.7.2; GOTCHAS 106). Reaching typryx directly,
without the broker, is unchanged, over your own tunnel or

```bash
kubectl -n agent-stack port-forward svc/typryx 4320:4320
```

## Typed answers: choose where your data goes

`@decided 2026-09-30`: a customer picks where the data of a typed answer goes,
from three modes, and the launchers ask. Nothing is chosen for you: the default
sends nothing anywhere, because Jev is a paid service and either real mode is a
data-egress decision. The flags are the same on `deploy.sh`,
`cloud/gcp/deploy-gcp.sh` and `cloud/aws/deploy-aws.sh`, and `typed/mode.sh`
holds the one copy of their checks.

| Mode | Flags | What leaves the cluster | Measured, 2026-09-30 |
|---|---|---|---|
| off (default) | none, or `--typed-mode off` | Nothing. typryx is not deployed. | no typryx, a constant default answer: 25.1% accuracy |
| stub | `--with-typed` alone | Nothing. Free and deterministic, it answers nobody's real question. | none, it is a stand-in |
| jev | `--typed-mode jev --typed-jev-key-file PATH` | The named fields of each question go to TypeSafe's hosted API, a paid service billed to your key. Only the fields a template names are sent. | 87.1% accuracy, ECE 0.042, p50 229 ms |
| own-model | `--typed-mode own-model --typed-model-url URL --typed-model-name NAME` (optional: `--typed-model-key-file PATH`, `--typed-model-cidr CIDR`) | Nothing, if the URL is a model server you run (Ollama, vLLM, any OpenAI-compatible one) inside your cluster or network. If the URL is a hosted service, what you send it. | qwen2.5:7b on an 8-vCPU CPU VM: 70.0% accuracy, ECE 0.273, p50 2130 ms |

`@measured` on the 434-question frozen test in typryx-evalset, run 2026-09-30,
one run per row. Read the numbers as one model on one test set: the own-model row
is a 7B model on CPU before any fine-tuning or calibration on your own data, so
it is a floor for that mode and not its ceiling, and nothing here measures what a
tuned model would score.

```bash
# Jev: the key is a file on the machine running the launcher
./deploy.sh --servers 1.2.3.4,1.2.3.5,1.2.3.6 --typed-mode jev \
  --typed-jev-key-file ~/keys/jev.key

# Your own model, on your own hardware
./deploy.sh --servers 1.2.3.4,1.2.3.5,1.2.3.6 --typed-mode own-model \
  --typed-model-url http://10.0.0.20:11434/v1 --typed-model-name qwen2.5:7b
```

How each mode behaves, because the defaults are deliberate:

- **The key is a file, never a value.** `--typed-jev-key-file` (and the optional
  `--typed-model-key-file`) name a file. The launcher checks it exists and is not
  empty before it installs anything, and refuses by name if not. It becomes a
  Kubernetes Secret (`typryx-jev-key`, `typryx-model-key`) built on stdin,
  mounted into the pod as a file, and `TYPRYX_JEV_KEY_FILE` (or
  `TYPRYX_OPENAI_KEY_FILE`) points at it. It is never an environment value, never
  in a ConfigMap, never on a command line, never printed, and never in a rendered
  manifest. There is deliberately no flag that takes the key itself.
- **The URL ends in `/v1`.** `--typed-model-url` must, and must not carry
  credentials. `--typed-model-name` is required with it.
- **typryx gets one way out, and only in these two modes.** The stack is
  default-deny, so each real mode adds a NetworkPolicy, `typryx-egress-model`:
  Jev gets port 443 to the public internet with the private ranges excluded; an
  own model gets exactly the address and port in its URL (an IP literal becomes a
  `/32`, `name.namespace.svc` becomes that namespace). A model reached by a host
  name on your own LAN needs `--typed-model-cidr` to say which network, because a
  NetworkPolicy cannot match a name.
- **Flags of another mode are refused, not ignored**, so a Jev key file next to
  `own-model` is an error rather than a key quietly not used. `--with-typed`
  together with `--typed-mode off` is refused as a contradiction.
- **Switching modes is an ordinary re-run**, because each mode is rendered whole
  and applied, not patched. `off` does not remove a typryx an earlier run
  installed, and switching back to the stub leaves `typryx-egress-model` and the
  key Secrets behind (an `apply` does not prune; this repository does not delete
  keys on its own initiative). Remove them yourself if you want them gone:
  `kubectl -n agent-stack delete networkpolicy typryx-egress-model`.
- **The door is the same in every mode.** `typryx-keys` and
  `tokenfuse-mcp-broker-keys` are minted by the deploy when absent and kept when
  present, whatever the mode, as above.

A current OpenAI model behind `--typed-model-url` takes three more variables,
because it refuses the request a local server takes. The launchers have no flag
for them, so set them on both Deployments, and again after a later `apply`, which
puts the manifests' environment back:

```bash
kubectl -n agent-stack set env deploy/typryx deploy/typryx-wardryx-proxy \
  TYPRYX_OPENAI_TOP_LOGPROBS=5 TYPRYX_OPENAI_MAX_COMPLETION_TOKENS=16 \
  TYPRYX_OPENAI_REASONING_EFFORT=none
```

**Training on your own data.** `@decided 2026-09-30`: we do not fine-tune or
ship models for customers. A customer can fine-tune and calibrate their own model
on their own data, and typryx gives them what they need to do it. Add
`--typed-training` to any launcher, next to `--with-typed` or a `--typed-mode`,
and typryx (v0.3.0 or later; `51-typryx.yaml` pins v0.7.2) keeps a local training
log: one line per answered question holding the state the template let through
and the identity of the answer, never the backend's answer or its probabilities.
You post what actually happened to `/v1/outcome`, and `typryx export --training`
pairs each logged question with that human truth. The truths you post are your
own data. Answers a hosted backend returns are not suitable as training labels
for another model (TypeSafe's agreement forbids it for Jev), which is why the log
holds none.

```bash
./deploy.sh --servers 1.2.3.4,1.2.3.5,1.2.3.6 --typed-mode own-model \
  --typed-model-url http://10.0.0.20:11434/v1 --typed-model-name qwen2.5:7b \
  --typed-training

# later, on your own machine; stdout is the training file, stderr the counts
kubectl -n agent-stack exec deploy/typryx -- /usr/local/bin/typryx export --training \
  --training-dir /var/lib/typryx/training --ledger /var/lib/typryx/ledger > train.jsonl
```

- **Off by default, and byte for byte.** Without the flag no mode renders the
  variable, and every render is exactly what it was before the flag existed. With
  it, each mode gains one environment variable, `TYPRYX_TRAINING_DIR`, and a
  comment; no volume, claim or policy comes with it. `--typed-training` with no
  typryx to write it (no `--with-typed`, or `--typed-mode off`) is refused.
- **No new disk.** A PersistentVolumeClaim provisions a real disk that is billed
  from creation on a cloud cluster, so a flag does not add one. The log is a
  directory (`/var/lib/typryx/training`) on `typryx-state`, the claim typryx
  already has for its ledger. That is also where it is useful: the export pairs
  the log with truths on the ledger, so a log that died with the pod beside a
  ledger that survives it would have nothing to pair with. It is not on
  `stack-events`, the shared bus other planes read, because it holds question
  text.
- **How long it lives, and how big it gets.** As long as the `typryx-state`
  claim: deleting the claim or the namespace ends it, and a pod restart does not.
  It shares that claim's 1Gi with the ledger, and typryx never rotates or deletes
  the file, so watch its size yourself. The file is plain text at rest on the
  claim's disk (typryx creates it `0600`); treat it as you treat the ledger. A
  bigger or separate volume is a claim of your own, which is a spending decision
  that is yours to make and apply, not something a launcher flag does for you.
- **What typryx does not do.** It does not train, host or ship a model. The
  fine-tune happens with your own tooling on your own hardware, and you then
  serve the tuned model behind `--typed-mode own-model`.

**How it was checked.** Without a cluster: every mode, with and without
`--typed-training`, renders to a schema-valid manifest (`kubeconform --strict`),
and the gate in `scripts/typed-mode-is-honest.sh` holds the rules above. The
pod mounts the `typryx-state` claim, ledger and training file alike, with
`fsGroup: 10001` (`manifests/51-typryx.yaml`).

## A typed risk signal

Use this when you want a person to approve a tool call because a classifier says
it is probably destructive, an external send, or a money movement. It needs
typryx deployed (`--with-typed`, or a `--typed-mode`), a wardryx of v1.4.0 or
later (v1.2.0 for the rule alone; `when_absent` needs v1.4.0). The flag seeds the hold
rule itself (below); any other class or threshold is a rule you write. It is off by
default, except under `--typed-mode jev`: Jev turns the signal and its hold on by itself,
and `--no-typed-risk-signal` in the same run is the one way to keep it off there.

```bash
./deploy.sh ... --with-typed --typed-risk-signal           # the free stub backend
./deploy.sh ... --typed-mode jev --typed-jev-key-file ~/jev.key            # on by itself
./deploy.sh ... --typed-mode jev --typed-jev-key-file ~/jev.key --no-typed-risk-signal
```

- **What it adds.** `56-typryx-wardryx-proxy.yaml`, typryx's `wardryx-proxy`, as
  its own Deployment. It forwards every request to wardryx unchanged. For a
  `POST /v1/decide` that carries a pending tool call (a name and whole
  arguments), it asks typryx which of `read_only`, `reversible_change`,
  `destructive`, `external_send` and `financial` the call belongs to, and adds the
  answer to the request as a `signals` entry. No answer in time, truncated
  arguments, or anything unusual: the request is forwarded untouched, never
  refused. It answers from the same backend you chose for typryx (same key, same
  egress rule, no wider) and keeps no state: no claim, no journal, no ledger and
  no training log, so the tool-call arguments it asks about are not written down.
- **How often it gave no signal.** The proxy serves its own counters at `/metrics` on port 4331 (typryx v0.7.0):
  decisions it could have signed, those that went to wardryx without a signal by reason (`unanswered:timeout`
  among them), the asks, and the ask timeout (3000 ms here; the broker waits 7000 ms, which must stay longer than
  the longest ask). Nothing is allowed to connect to 4331: the one door of this pod is the broker's, on 4330, and
  a scraper's door is yours to open in the namespace it lives in. `verify.sh` reads the counters through the API
  server and fails a proxy that exports none.
- **Where it sits.** Only tokenfuse's MCP broker asks wardryx through it. The LLM
  gateway keeps asking wardryx directly, so a slow typed answer never sits on the
  model path. The broker asked wardryx nothing before; with the flag it asks about
  every tool call, fails closed, and uses the same pep key as the gateway.
- **What it costs.** Each tool call that carries a name and whole arguments is one
  typryx ask. In the `jev` mode that is a paid call, and the tool name, arguments
  and target leave the cluster; the proxy has its own hourly cap
  (`TYPRYX_MAX_CALLS_PER_HOUR`, default 1000). The `stub` backend's probabilities
  mean nothing: do not write a rule against them.
- **What holds, and what does not.** With this flag the policy plane also holds a brokered
  tool call that arrives with no risk signal, for a person to approve (CLAUDE.md invariant
  65). A signal that answers holds only `destructive`, `external_send` and `financial` at 0.8
  or more; a signal never denies, and wardryx refuses a rule that would. Without the flag no
  hold exists, and the signal, where there is one, is added and ignored. The stub's
  probabilities are noise, so the hold acts on that noise too.

An example policy, written once, through the policy API (read the key from the
cluster, reach wardryx with a port-forward, since the namespace is default-deny):

```bash
ADMIN_KEY="$(kubectl -n agent-stack get secret stack-keys -o jsonpath='{.data.wardryx_admin}' | base64 -d)"
kubectl -n agent-stack port-forward svc/wardryx 8090:8090 &
curl -X PUT localhost:8090/v1/policies/support-risk \
  -H "Authorization: Bearer $ADMIN_KEY" -H "Content-Type: application/json" \
  -d '{"target": "agent://acme.example/support/*",
       "hold_if_signal": {"name": "action.risk_class",
                          "values": ["destructive", "external_send", "financial"],
                          "min_probability": 0.8,
                          "when_absent": "hold"}}'
```

A call the rule holds waits for a person to approve it in the console; the
approval is bound to the exact call they read (wardryx v1.2.0), so the same
arguments re-spaced are another call.

**A missing signal.** Without `when_absent`, a tool call that reaches wardryx with no
`action.risk_class` signal is allowed as if it were harmless. That is what a call padded
past the 12 KiB argument cap gets (sent with `arguments_truncated` and no arguments), and
what a typryx that is out of budget, timed out or down leaves behind. With
`"when_absent": "hold"` such a call waits for a person instead. A model call, which has
no tool call yet, is never held for a missing signal. The cost is that every tool call
typryx does not answer waits for a person, a typryx outage included. wardryx v1.4.0 measured
13,312 and 65,536 byte calls with no signal allowed before this option existed. Keep
single-use on, which is the default: leave `WARDRYX_APPROVAL_SINGLE_USE` unset. A padded
call carries no arguments, so one approval fits every padded call to the same tool and
target, and single-use lets exactly one of them through.

**How it was checked.** Without a cluster: every mode renders with the flag to
schema-valid manifests (`kubeconform --strict`), the gate in
`scripts/typed-mode-is-honest.sh` holds the rules above, and the proxy was run as
a container against a stand-in wardryx. The proxy's ask deadline (3000 ms) and the
broker's wait (7000 ms, longer than the most the proxy will accept, 5000 ms) are
chosen from the Jev median (about 230 ms) and an own model's measured median on CPU
(2,130 ms for qwen2.5:7b on 8 vCPU). The proxy binds the pod address with
`TYPRYX_ALLOW_OPEN_BIND=1`, because the broker cannot send an `X-Typryx-Key`; its
door is the one NetworkPolicy that admits the broker alone.

## An agent whose error budget is spent waits for a person

On by default. Every six hours a sidecar of the gateway's pod (`verdryx-slo`) measures each agent's error budget over the last 28 days of traffic. When a budget is spent, wardryx puts that agent's calls to a person, and the console shows them like any other hold. A granted approval lets that one call through.

**What spends a budget.** A run that something had to stop, and a run that cost more than three times the fleet's median. So an agent you attack on purpose spends its budget, and so does one that does far heavier work than the rest of the fleet. A rehearsal identity is an agent too. To narrow it, change the target of `slo-burn-hold` in the `wardryx-policy` ConfigMap, and to measure and hold nobody, delete the rule. The next deploy keeps your file (see "Your own policy file"). A hold itself spends nothing: an agent on hold can earn its budget back while it keeps working.

**How it ends.** The sidecar writes a line while a budget is spent, and wardryx lets the agent go once the newest line is older than 48 hours (`WARDRYX_SIGNAL_EVENTS_MAX_AGE`). A bad spell stops counting once the window has passed it. The traces are the pod's `emptyDir`, so a gateway restart starts the measurement again.

**What you can see.** wardryx's `/readyz` carries `"signal_events": "ok"`, `"unreadable"` or `"broken"`. Every decision records the signal, whether or not it held anything, and heraldyx alerts on each `slo_burn` line. A sidecar that cannot measure stops, and the pod shows it, because a routine that cannot measure must not look like a fleet with nothing to report.

**What guards the file.** It is `verdryx.ndjson` on `stack-events`, the bus owner's file in group 20020, which only the sidecar carries (uid and group 20020), so no other plane can write or truncate it, and nobody but the owner can rename or replace it. A file wardryx cannot believe holds nobody, on purpose: this signal can only add a hold, and every other control stands without it.

## Your own policy file

The ConfigMap `wardryx-policy` starts with a small starter policy, and it is yours to edit:

```bash
kubectl -n agent-stack edit configmap wardryx-policy
kubectl -n agent-stack rollout restart deployment/wardryx     # wardryx reads the file once, at start
```

`deploy.sh` and the two cloud launchers leave an edited file as it is, say so, and name any rule of this release's starter they do not find in it. They replace only a file this repository shipped and nobody changed since. A few things follow:

- **`security-tests.sh` asks for the starter's drill rules** (`agent://mockryx.local/*`). Without them, or with them narrowed, that check is red and the run ends with it.
- **A file the pinned wardryx refuses** stops the rollout on the new pod, and the old one answers until it is restarted. Check yours against a new release as its notes say.
- **You can keep the policy in `manifests/00-base.yaml` instead.** Then it replaces the one applied before it. If the cluster's file was edited as well, the run stops and asks you to make the two the same.
- **`kubectl apply -k manifests/` by hand** still puts the starter back.
- **To return to the starter,** save a copy, delete the ConfigMap and deploy again at once: a wardryx that restarts in between does not start without it.

## An agent's tool call waits for a person until something grants the tool

On by default on a new cluster. When an agent calls a tool through the MCP broker and nothing grants it that tool, wardryx holds the call for a person: the agent gets a refusal (`-32004`, `requires approval`) and the console shows the hold. Model calls pass as they did, and so do scopyx's questions about where a fetch may go. A rule that only restricts an agent, a `deny_tool` or a `max_steps`, does not end the hold: a restriction is not a permission.

**Give an agent a tool, in one command:**

```bash
./tool-hold/agents.sh agent-allow agent://acme.example/agents/billing lookup_invoice,send_reminder --why 'the monthly reminders'
./tool-hold/agents.sh agent-allow agent://acme.example/agents/billing all --why 'a rehearsal'     # every tool, with a warning
./tool-hold/agents.sh agent-deny  agent://acme.example/agents/billing send_reminder --why 'reminders stopped'
./tool-hold/agents.sh agent-list
```

These are stack-single's `./install.sh agent-allow`, `agent-deny` and `agent-list`, for a cluster. The request runs in the console's pod through `kubectl exec`, so the admin key stays where the Secret `stack-keys` put it and is on no command line. `agent-allow` writes through `PUT /v1/policies`, so it is in force at once with no restart, it is on the record as `policy_updated`, and it survives a restart. The agent must name a trust domain, `agent://<domain>/...`, and a `*` may follow the domain. `--why` is required and goes in the policy's name beside the date. `agent-deny` takes the tool back, and the next call waits for a person again. `agent-list` shows whether the hold is on, what wardryx loaded (its own start line, read with `kubectl logs deploy/wardryx`: from 2.6.1 wardryx says it there and not on the bus), every grant and where it lives, and, with the hold off, what the hold would stop. On a node, `KUBECTL="k3s kubectl"` names the kubectl to use.

A grant asks for an agent token, so a holder of a static key cannot borrow a granted name: the broker reports the static key, and the call is refused. An agent that really calls with a static key takes `--static-key`, and then its id is the caller's word. A grant also lists `none`, the source scopyx sends when it asks about the same agent's fetch.

**What a new cluster comes with.** One block in the ConfigMap `wardryx-tool-hold`, which wardryx's policy directory projects beside `wardryx-policy`. It is a ConfigMap of its own, so a launcher can update it whether or not `wardryx-policy` is yours. The block is stack-single's, rule for rule:

| Rule | What it is for |
| --- | --- |
| `tool-hold` | The floor: `target: "*"`, `when_no_grant: hold`, and on a new cluster `require_preview: true`. It lives in the file, and `PUT` refuses it, so a key cannot take it away |
| `grant-drills` | Every tool for `agent://mockryx.local/*`, the fire drills, under a static key: the same name with no key, or in an agent token, is denied. Their own deny rules still apply |
| `grant-install-check` | `ask` for `agent://local.invalid/install-check`, under the broker's static key. Nothing here calls as that identity today, and the two stacks keep one block |
| `grant-operator-web` | `fetch_url` and `browse` for `agent://<trust domain>/agents/operator`. Written when a scopyx runs and the trust domain is set; a cluster that adds scopyx after the install gets it on its next launcher run, or with `agent-allow` |

Felyx and CostCrew get nothing: both make model calls only. `verify.sh` and `security-tests.sh` call nothing through the broker, and their probes of wardryx carry no tool call, so the floor does not judge them.

**A grant needs the arguments opened, on a new cluster.** With `require_preview: true` on the floor, wardryx takes a person's yes for a held call only when that person opened the call's arguments in the console, or when the call has none. A new cluster gets the line when its previews are on (invariant 91); with previews off it is left out, because then no held call with arguments could be granted, and the launcher says so. An existing block is not changed: the launcher prints what to add. By hand: `kubectl -n agent-stack edit configmap wardryx-tool-hold`, `  require_preview: true` after `  target: "*"` under `- name: tool-hold`, then `kubectl -n agent-stack rollout restart deployment/wardryx`. The next run writes the block anew: the field is read wherever it stands and kept on the floor, `false`, `no` and `off` leave it out, and a line that is neither for sure is taken as asked for, written as `require_preview: true` and named. Turning the hold off and on again keeps the answer as well.

A launcher writes this block, after it has asked the question below. `kubectl apply -k manifests/` by hand leaves the hold off: the projection is optional, and a floor nobody was asked about is what this design refuses.

**An existing cluster stops the upgrade and applies nothing.** Before the first apply, a launcher runs `wardryx replay -policy <what this run would serve> -format json` over the cluster's own recorded decisions, as a Job of the wardryx image these manifests pin, with the events claim mounted read only. The candidate is this tree's starter policy, the block, and what is in the store. If a call of an agent outside the seeds would be held, the run stops: it prints the agent, the tool, how many calls and when last, and the commands to run. The Job and its ConfigMap are gone before it stops. The same goes for a history that could not be asked. A cluster that already carries the block is not asked again.

A wardryx older than 2.6.0 cannot store a grant, so the cluster moves first, with the hold off:

```bash
TOOL_HOLD=0 ./deploy.sh <your flags>     # this release, no hold
./tool-hold/agents.sh agent-allow <agent> <tools> --why 'what it is for'
./tool-hold/agents.sh agent-list         # asks again: what would still wait
TOOL_HOLD=1 ./deploy.sh <your flags>     # turns it on, and shows anything still on the list
```

| Switch | Default | What it does |
| --- | --- | --- |
| `TOOL_HOLD` or `--tool-hold`, on `deploy.sh`, `deploy-gcp.sh` and `deploy-aws.sh` | on | `0` takes the block and its grants out and leaves the ConfigMap empty, which is how the next run knows: a run that says nothing keeps it off. `1` turns the hold on over whatever the question found |

**Going back.** `TOOL_HOLD=0` first, and only then an older tree or image. A wardryx older than 2.6.0 refuses `when_no_grant` and `grant_tool` at load, and one older than 2.7.0 `require_preview`, and with the doors failing closed that refuses every call. By hand: `kubectl -n agent-stack delete configmap wardryx-tool-hold`, then `kubectl -n agent-stack rollout restart deployment/wardryx`. Grants written through `agent-allow` can stay in the store: 2.5.1 reads past the key.

**One held call, from the hold to its answer.**

1. **The call is held.** The agent gets an error (`-32004`) that names the approval and says what to do: once a person
   approves, send the same call, with the same arguments, again. A client that reads the error's `data` finds
   `kind: approval_required`, the `approval_id`, `retry: same_call` and how many seconds to wait. A call whose arguments are
   over 12 KiB gets no `data`: repeating it does not help.
2. **A person decides in the console.** Each hold is listed with its tool and target. The person opens the arguments,
   which only the console can read, and approves or denies with a passkey. On a cluster installed at 1.29.0 or later a
   call with arguments can be approved only after they were opened, and one whose arguments are over 12 KiB cannot be shown
   and so cannot be approved: deny it, or give the agent the tool. An admin key alone approves nothing.
3. **The repeat passes once.** Nothing has to be copied to the agent. The approval lives 10 minutes at most and is for the
   same agent, run, call and `on_behalf_of` chain.
4. **Anything else is held again.** A second repeat, other arguments, or a call worse than the one the person saw (another
   holding rule, a signal that is new, gone or changed, a new domain, another model or tool list, a higher cost, another
   principal chain or a weaker identity) is a hold of its own.

For a call that will come again, give the agent the tool with `./tool-hold/agents.sh agent-allow` instead.

While nobody has answered, a repeat of the same held call returns the approval already waiting, at most 8 approvals wait
for one call, and at most 20 per agent (`WARDRYX_PENDING_PER_AGENT`), so an agent repeating a call does not flood the
queue. A model call, and a tool call whose arguments were cut short, still need the grant's token presented
(`x-fuse-approval-token`), which the console shows. To require the token for every call, set `WARDRYX_GRANT_DELIVERY=token`
in the `env` of the wardryx Deployment in `manifests/10-planes.yaml`; `POST /v1/approvals/{id}/cancel-grant` (admin) takes
back a grant nobody has used. CI walks this path on a cluster (`evidence/held-call-k3s/`, CLAUDE.md invariant 114).

**What it does not see.** A tool an agent reaches around the broker. On a cluster with no typed plane and no scopyx there is no broker, so no tool call reaches wardryx at all. An id with no `agent://` scheme is held and cannot be granted, so a person answers its calls one at a time.

## The on-box chain verifier

Every stream on the shared bus is a hash chain, and nothing on a box checked one
until agent-stack-go v1.1.0's `agent-conform watch-dir`. A CronJob in the default
apply (`agent-conform`, in `40-routines-and-secrets.yaml`) runs it every 15
minutes over the bus. A break becomes a `chain_broken` event (high) in
`agent-conform.ndjson` on the bus, where heraldyx and the console already read; a
chain with no `prev_hash` at all is reported once as `chain_unchained` (low),
since the field is optional. heraldyx v0.11.0, the version pinned here, has its own
sentence for `chain_broken`: it names the break and says that nothing was repaired,
quarantined or stopped.

- **A new break fails the Job**, once, on purpose: a second signal beside the
  event, and `verify.sh` counts the failed pod as not Running until it ages out
  (three are kept). The next run exits 0, because the finding is remembered.
- **Where it remembers.** In `conform/agent-conform.state.json`, a directory of its
  own beside the bus on `stack-events` (it replaces that file by rename, which
  `streams/` allows nobody but the owner). An `emptyDir` would forget between runs
  (each run is a new pod) and announce a persistent break every 15 minutes, and a
  claim of its own is a billed disk, which is your decision, so it adds none. It
  runs as uid and group 10002 in the bus group, and can append to its own stream
  and to no other plane's.
- **What it cannot see.** `prev_hash` is unkeyed: a writer compromised in its own
  uid can forge its own stream with a valid chain, and truncation from the end is
  invisible. Only signing closes those.
- **File names.** heraldyx v0.7.0 and idryx v1.2.1 refuse an event whose `source`
  is not allowed for the file it was read from (`<source>.ndjson` carries
  `<source>`; `tokenfuse-cloud.ndjson` and `tokenfuse-mcp.ndjson` carry
  `tokenfuse`). Every stream this launcher names already matches, and
  `scripts/bus-names-match-the-source-rule.sh` keeps it so.
