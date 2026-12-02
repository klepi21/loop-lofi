#!/bin/bash
# One-time (and safe to re-run) install of the devnet watchdog on the Frankfurt box.
# Copies the Move package, publish scripts and devnet keys to /opt/loop-chain and enables loop-chain.timer.
# Touches only /opt/loop-chain and the loop-chain units. Never touches /opt/chick (COOP).
set -e
cd "$(dirname "$0")/../.."
K=${LOOP_KEY:-$HOME/Desktop/Nodes/dinosclaw.pem}; H=${LOOP_HOST:-ubuntu@43.165.5.114}
SSH="ssh -i $K -o BatchMode=yes $H"
$SSH 'sudo mkdir -p /opt/loop-chain && sudo chown ubuntu:ubuntu /opt/loop-chain && mkdir -p /opt/loop-chain/bin /opt/loop-chain/move/scripts /opt/loop-chain/.secrets/sui && chmod 700 /opt/loop-chain/.secrets'
COPYFILE_DISABLE=1 tar --no-xattrs -C move -czf - Move.toml Move.lock sources | $SSH 'tar -C /opt/loop-chain/move -xzf -'
scp -q -i $K move/scripts/{publish.sh,post-publish.mjs,lib.mjs,package.json,package-lock.json} $H:/opt/loop-chain/move/scripts/
scp -q -i $K tools/chain/watchdog.sh $H:/opt/loop-chain/
scp -q -i $K .secrets/devnet.env $H:/opt/loop-chain/.secrets/
scp -q -i $K .secrets/sui/sui.keystore .secrets/sui/sui.aliases $H:/opt/loop-chain/.secrets/sui/
sed 's#File: .*sui.keystore#File: /opt/loop-chain/.secrets/sui/sui.keystore#' .secrets/sui/client.yaml | $SSH 'cat > /opt/loop-chain/.secrets/sui/client.yaml'
$SSH 'cd /opt/loop-chain && chmod 600 .secrets/devnet.env .secrets/sui/* && chmod +x watchdog.sh move/scripts/publish.sh \
 && cp /opt/loop/sui.config.json sui.config.json && (cd move/scripts && npm ci --silent 2>&1 | tail -1) \
 && sudo tee /etc/systemd/system/loop-chain.service >/dev/null <<EOF
[Unit]
Description=LOOP devnet watchdog (republish after a devnet wipe)
After=network-online.target
[Service]
Type=oneshot
User=ubuntu
WorkingDirectory=/opt/loop-chain
ExecStart=/opt/loop-chain/watchdog.sh
TimeoutStartSec=1800
EOF
sudo tee /etc/systemd/system/loop-chain.timer >/dev/null <<EOF
[Unit]
Description=Check Sui devnet for LOOP every 15 minutes
[Timer]
OnBootSec=3min
OnUnitActiveSec=15min
Persistent=true
[Install]
WantedBy=timers.target
EOF
sudo systemctl daemon-reload && sudo systemctl enable --now loop-chain.timer && systemctl list-timers loop-chain.timer --no-pager | head -3'
