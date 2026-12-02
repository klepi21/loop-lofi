#!/bin/bash
# LOOP only: copies the game and the server to /opt/loop on the Frankfurt box and restarts the loop service (port 8090).
# It never touches /opt/chick or the chick service (that is COOP).
set -e
cd "$(dirname "$0")/.."
K=${LOOP_KEY:-$HOME/Desktop/Nodes/dinosclaw.pem}; H=${LOOP_HOST:-ubuntu@43.165.5.114}
# sui.config.json is owned by the server: the devnet watchdog (tools/chain) rewrites it after a wipe. Pull it, never push it.
scp -q -i $K $H:/opt/loop/sui.config.json sui.config.json && cp sui.config.json server/sui.config.json
scp -q -i $K index.html server/server.js server/room_ctx.js server/sui.mjs server/package.json $H:/opt/loop/
ssh -i $K -o BatchMode=yes $H 'cd /opt/loop && npm i --omit=dev --silent 2>&1 | tail -1; sudo systemctl restart loop && sleep 2 && systemctl is-active loop && curl -s localhost:8090/status'
