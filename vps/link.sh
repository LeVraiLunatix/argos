#!/bin/bash
# Shows the QR code and the link that fill Host, Port and Token in the app. They contain
# the token: scan it with your iPhone's camera, don't share it.
[ "$(id -u)" -eq 0 ] || exec sudo bash "$0" "$@"
host=$(tailscale status --json | python3 -c 'import json,sys; print(json.load(sys.stdin)["Self"]["DNSName"].rstrip("."))')
token=$(cat /home/argos/.claude/channels/visionclaude/.channel-token)
link="claudevision://setup?host=$host&port=18790&token=$token"
cd /home/argos/argos/ClaudeVision/channel || exit 1
sudo -u argos -H env LINK="$link" /home/argos/.bun/bin/bun -e \
  'import Q from "qrcode"; console.log(await Q.toString(process.env.LINK, { type: "terminal", small: true }))'
echo "$link"
