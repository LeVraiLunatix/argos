#!/bin/bash
# Keeps the glasses Claude Code session alive in a private tmux server (Claude Code
# needs a terminal). Watch it: sudo -u argos tmux -L argos attach
export PATH="$HOME/.local/bin:$HOME/.bun/bin:/usr/local/bin:/usr/bin:/bin" LANG=C.UTF-8
# Only the tools listed, loaded up front, and none of the claude.ai connectors.
export ENABLE_TOOL_SEARCH=false ENABLE_CLAUDEAI_MCP_SERVERS=false
# The server listens on the Tailscale address only, so wait for it.
until ARGOS_HOST=$(tailscale ip -4 2>/dev/null | head -1); [ -n "$ARGOS_HOST" ]; do sleep 5; done
export ARGOS_HOST
T="tmux -L argos"
cd "$HOME/session" || exit 1
$T kill-server 2>/dev/null
$T new-session -d -s argos -x 200 -y 50 \
  "claude --model sonnet --dangerously-load-development-channels server:visionclaude"
# Claude Code asks to confirm development channels on every launch.
for _ in $(seq 1 30); do
  sleep 1
  if $T capture-pane -p -t argos 2>/dev/null | grep -q "I am using this for local development"; then
    $T send-keys -t argos Enter
    break
  fi
done
# Exit (systemd restarts us) when the session dies or the server stops answering for 90 s.
misses=0
while $T has-session -t argos 2>/dev/null && [ "$misses" -lt 9 ]; do
  sleep 10
  if curl -sf -m 5 "http://$ARGOS_HOST:18790/health" >/dev/null; then misses=0; else misses=$((misses + 1)); fi
done
exit 1
