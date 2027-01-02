#!/bin/bash
# Gives the Argos server an Anthropic API key (https://platform.claude.com, with credit
# bought there; a Claude subscription does not include it). It stays on this machine.
# An empty line removes it: questions then go to the Claude Code session again.
set -euo pipefail
[ "$(id -u)" -eq 0 ] || exec sudo bash "$0" "$@"
read -rsp "Clé API (sk-ant-…, vide pour la retirer) : " key; echo
[[ -z "$key" || "$key" =~ ^sk-ant-[A-Za-z0-9_-]{10,300}$ ]] || { echo "Ça ne ressemble pas à une clé Anthropic."; exit 1; }
dir=/home/argos/.claude/channels/visionclaude
tmp=$(mktemp); trap 'rm -f "$tmp"' EXIT
grep -v '^ARGOS_ANTHROPIC_API_KEY=' "$dir/.env" 2>/dev/null > "$tmp" || true
printf 'ARGOS_ANTHROPIC_API_KEY=%s\n' "$key" >> "$tmp"
install -o argos -g argos -m 600 "$tmp" "$dir/.env"
systemctl try-restart argos.service
echo "C'est enregistré."
