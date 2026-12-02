#!/bin/bash
# LOOP devnet watchdog. Runs on the server every 15 minutes (systemd timer loop-chain.timer).
# Sui devnet is wiped about every two weeks. When the chain id changes this republishes the Move package,
# copies the new sui.config.json to /opt/loop and restarts the loop service. The server then creates a fresh
# tournament by itself (see ensureChain in server/sui.mjs). It also keeps the sponsor wallet topped up.
#
# Layout on the box: /opt/loop-chain/{bin/sui, move/, .secrets/, sui.config.json}. Installed by tools/chain/install.sh.
set -uo pipefail
ROOT=/opt/loop-chain
LIVE=/opt/loop/sui.config.json
export SUI_BIN=$ROOT/bin/sui
CLIENT_CFG=$ROOT/.secrets/sui/client.yaml
cd "$ROOT"
exec 9>/tmp/loop-chain.lock; flock -n 9 || exit 0
log() { echo "$(date -u +%FT%TZ) $*"; }
S() { "$SUI_BIN" client --client.config "$CLIENT_CFG" "$@"; }

update_cli() { # $1 = exact tag, or empty for the newest devnet release
  local tag="${1:-}"
  if [ -z "$tag" ]; then
    tag=$(curl -s -m 30 'https://api.github.com/repos/MystenLabs/sui/releases?per_page=40' | python3 -c '
import sys, json
for r in json.load(sys.stdin):
    if r["tag_name"].startswith("devnet-v"): print(r["tag_name"]); break')
  fi
  [ -n "$tag" ] || { log "could not find a devnet CLI release"; return 1; }
  log "installing Sui CLI $tag"
  local tmp; tmp=$(mktemp -d "$ROOT/tmp.XXXX")   # not /tmp: it has a small quota here
  # the archive holds every Sui binary (several GB unpacked); extract only the CLI
  curl -sL -m 600 -o "$tmp/sui.tgz" "https://github.com/MystenLabs/sui/releases/download/$tag/sui-$tag-ubuntu-x86_64.tgz" \
    && tar -xzf "$tmp/sui.tgz" -C "$tmp" --wildcards 'sui' './sui' 2>/dev/null; \
  [ -f "$tmp/sui" ] && install -m 755 "$tmp/sui" "$SUI_BIN"
  local ok=$?; rm -rf "$tmp"; return $ok
}

balance_of() {
  S balance "$1" --json 2>/dev/null | python3 -c '
import sys, json
d = json.load(sys.stdin)
rows = d[0] if d and isinstance(d[0], list) else []
print(sum(int(r["balance"]["balance"]) for r in rows if r.get("balance", {}).get("coinType", "").endswith("::sui::SUI")))
' 2>/dev/null || echo 0
}

topup() { # keep the sponsor (loop-game) wallet above 3 SUI
  local bal; bal=$(balance_of loop-game)
  if [ "${bal:-0}" -lt 3000000000 ]; then log "sponsor at $bal MIST, asking the faucet"; S faucet --address loop-game >/dev/null 2>&1 || log "faucet refused"; fi
}

[ -x "$SUI_BIN" ] || update_cli devnet-v1.84.0 || exit 1

NOW=$(curl -s -m 20 https://graphql.devnet.sui.io/graphql -H 'content-type: application/json' -d '{"query":"{ chainIdentifier }"}' \
  | python3 -c 'import sys,json;print(json.load(sys.stdin)["data"]["chainIdentifier"])' 2>/dev/null)
[ -n "$NOW" ] || { log "devnet not reachable, trying later"; exit 0; }
HAVE=$(python3 -c "import json;print(json.load(open('$LIVE')).get('chainId',''))" 2>/dev/null)

if [ "$NOW" = "$HAVE" ]; then topup; exit 0; fi

log "devnet changed: '$HAVE' -> '$NOW', republishing"
if ! ./move/scripts/publish.sh; then
  log "publish failed, updating the Sui CLI and trying again"
  update_cli && ./move/scripts/publish.sh || { log "publish failed again, will retry next run"; exit 1; }
fi
NEW=$(python3 -c "import json;print(json.load(open('$ROOT/sui.config.json'))['chainId'])")
[ "$NEW" = "$NOW" ] || { log "config chain $NEW does not match $NOW, not deploying"; exit 1; }
cp "$ROOT/sui.config.json" "$LIVE"
sudo systemctl restart loop
log "republished $(python3 -c "import json;print(json.load(open('$LIVE'))['packageId'])"), loop restarted"
topup
