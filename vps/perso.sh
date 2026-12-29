#!/bin/bash
# Makes your own copy of the app, already set up for this server, and prints the link to
# download it on the iPhone (Tailscale on). The link and the file hold the token.
#   sudo bash vps/perso.sh [Argos.ipa]     # without a file: the latest public release
set -euo pipefail
[ "$(id -u)" -eq 0 ] || exec sudo bash "$0" "$@"
SRC="$(cd "$(dirname "$0")" && pwd)"
host=$(tailscale status --json | python3 -c 'import json,sys; print(json.load(sys.stdin)["Self"]["DNSName"].rstrip("."))')
dir=/home/argos/.claude/channels/visionclaude
token=$(cat "$dir/.channel-token")
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
if [ -n "${1:-}" ]; then cp "$1" "$work/Argos.ipa"
else curl -fsSL -o "$work/Argos.ipa" https://github.com/LeVraiLunatix/argos/releases/latest/download/Argos.ipa; fi
python3 "$SRC/../tools/perso.py" "$work/Argos.ipa" "$work/perso.ipa" "$host" "$token"
install -d -o argos -g argos -m 700 "$dir/outbox"
install -o argos -g argos -m 600 "$work/perso.ipa" "$dir/outbox/Argos-perso.ipa"
echo "http://$host:18790/files/Argos-perso.ipa?token=$token"
