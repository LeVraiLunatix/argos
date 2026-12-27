#!/bin/bash
# Prints the link that fills Host, Port and Token in the app. It contains the token:
# open it on your iPhone, don't share it.
[ "$(id -u)" -eq 0 ] || exec sudo bash "$0" "$@"
host=$(tailscale status --json | python3 -c 'import json,sys; print(json.load(sys.stdin)["Self"]["DNSName"].rstrip("."))')
token=$(cat /home/argos/.claude/channels/visionclaude/.channel-token)
echo "claudevision://setup?host=$host&port=18790&token=$token"
