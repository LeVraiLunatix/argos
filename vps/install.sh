#!/bin/bash
# Argos server setup (Ubuntu). Safe to run again. Everything runs as its own
# Linux user `argos`, without sudo: other services on the machine are not touched.
set -euo pipefail
[ "$(id -u)" -eq 0 ] || exec sudo bash "$0" "$@"
SRC="$(cd "$(dirname "$0")" && pwd)"
REPO="${ARGOS_REPO:-https://github.com/LeVraiLunatix/argos.git}"
as_argos() { sudo -u argos -H bash -o pipefail -c "cd ~ && $1"; }

for p in tmux git curl unzip openssl; do command -v "$p" >/dev/null || apt-get install -y "$p"; done

command -v tailscale >/dev/null || curl -fsSL https://tailscale.com/install.sh | sh
# --accept-dns=false: leave the server's DNS resolver as it is.
tailscale ip -4 >/dev/null 2>&1 || tailscale up --accept-dns=false

id argos >/dev/null 2>&1 || useradd --create-home --shell /bin/bash argos
chmod 750 /home/argos

if [ -d /home/argos/argos/.git ]; then as_argos 'git -C ~/argos pull --ff-only'
else as_argos "git clone '$REPO' ~/argos"; fi
as_argos '[ -x ~/.bun/bin/bun ] || curl -fsSL https://bun.sh/install | bash'
as_argos '[ -x ~/.local/bin/claude ] || curl -fsSL https://claude.ai/install.sh | bash'
as_argos 'cd argos/ClaudeVision/channel && ~/.bun/bin/bun install --frozen-lockfile'

as_argos 'mkdir -p session/.claude
  cp argos/vps/session/mcp.json session/.mcp.json
  cp argos/vps/session/settings.local.json session/.claude/settings.local.json
  [ -f session/CLAUDE.md ] || cp argos/vps/session/CLAUDE.md session/CLAUDE.md'
as_argos 'd=~/.claude/channels/visionclaude; mkdir -p $d; chmod 700 $d
  [ -s $d/.channel-token ] || (umask 077; openssl rand -hex 16 > $d/.channel-token)'

install -m 644 "$SRC"/systemd/argos* /etc/systemd/system/
systemctl daemon-reload
systemctl enable argos.service argos-restart.timer
systemctl start argos-restart.timer

if as_argos '~/.local/bin/claude auth status' >/dev/null 2>&1; then
  systemctl restart argos.service
  echo "Argos démarré. Lien pour l'iPhone : sudo bash $SRC/link.sh"
else
  cat <<'MSG'

Il reste à connecter Claude Code (une seule fois) :
  sudo -iu argos
  cd ~/session && claude      # connexion au compte, « faire confiance au dossier », puis /exit
  exit
Puis relance ce script.
MSG
fi
