#!/bin/bash
# Lets Argos start background tasks: a Claude Code cloud routine with an API
# trigger. Create it at https://claude.ai/code/routines, add the "API" trigger,
# then run this and paste what it shows. The token stays on this machine.
set -euo pipefail
[ "$(id -u)" -eq 0 ] || exec sudo bash "$0" "$@"
read -rp "Identifiant de la routine (trig_...) : " id
read -rsp "Jeton (affiché une seule fois) : " token; echo
[[ "$id" =~ ^trig_[A-Za-z0-9]+$ ]] || { echo "Identifiant inattendu : il commence par trig_"; exit 1; }
[[ "$token" =~ ^[A-Za-z0-9_-]{20,}$ ]] || { echo "Jeton inattendu."; exit 1; }
f=/home/argos/.claude/channels/visionclaude/routine.json
install -o argos -g argos -m 600 /dev/null "$f"
printf '{"id":"%s","token":"%s"}\n' "$id" "$token" > "$f"
echo "C'est prêt : dis « Argos, en tâche de fond, ... »."
