#!/usr/bin/env bash
set -euo pipefail
TREE="$1"
die() { printf '!! %s\n' "$*" >&2; exit 1; }
note() { printf '   %s\n' "$*"; }
say() { printf '>> %s\n' "$*"; }
k_() { eval "kubectl $1"; }
. "$TREE/lib/gen.sh"
[ ! -f "$TREE/lib/secret-doc.sh" ] || . "$TREE/lib/secret-doc.sh"
. "$TREE/lib/vouchryx-mint.sh"
. "$TREE/lib/vouchryx-federation.sh"
. "$TREE/lib/static-keys.sh"
. "$TREE/lib/identity-mint.sh"
vouchryx_federation_check "$TREE"
if declare -F identity_settings_check >/dev/null; then identity_settings_check; fi
identity_mint_guard
vouchryx_mint_settle
vouchryx_federation_settle
static_keys_settle
if declare -F identity_settings_check >/dev/null; then
  identity_mint_settle "$ROOT/agent-keys"
  identity_mint_note "$ROOT/agent-keys"
else
  identity_mint_settle "$ROOT/agent-key"
  identity_mint_note "$ROOT/agent-key"
fi
