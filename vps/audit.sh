#!/bin/bash
# Read-only inventory of the server Argos runs on, to size what can be added to it.
# It changes nothing and installs nothing. It prints no token, no log line, no key,
# no instance identifier, and it masks public IP addresses: the output can be shared.
#   sudo bash audit.sh | tee argos-audit.txt
set -u
LC_ALL=C

title() { printf '\n## %s\n' "$1"; }
have() { command -v "$1" >/dev/null 2>&1; }
# Anything that looks like an IPv4 address, unless it is loopback, private or Tailscale's range.
mask() {
  sed -E -e 's/\b(127|10)(\.[0-9]{1,3}){3}\b/\1.x.x.x/g' \
    -e 's/\b192\.168(\.[0-9]{1,3}){2}\b/192.168.x.x/g' \
    -e 's/\b172\.(1[6-9]|2[0-9]|3[01])(\.[0-9]{1,3}){2}\b/172.x.x.x/g' \
    -e 's/\b100\.(6[4-9]|[7-9][0-9]|1[01][0-9]|12[0-7])(\.[0-9]{1,3}){2}\b/tailscale-ip/g' \
    -e 's/\b0\.0\.0\.0\b/all-addresses/g' \
    -e 's/\b([0-9]{1,3}\.){3}[0-9]{1,3}\b/public-ip/g'
}

title "System"
. /etc/os-release 2>/dev/null && echo "OS: ${PRETTY_NAME:-unknown}"
echo "Kernel: $(uname -r)"
echo "Architecture: $(uname -m)"
echo "CPUs: $(nproc) $(lscpu 2>/dev/null | sed -n 's/^Model name: *//p' | head -1)"
echo "Uptime: $(uptime -p 2>/dev/null)"
echo "Reboot pending: $([ -f /var/run/reboot-required ] && echo yes || echo no)"

title "Oracle Cloud shape"
# Instance metadata also holds SSH keys and identifiers: only these fields are printed.
curl -sf -m 5 -H 'Authorization: Bearer Oracle' http://169.254.169.254/opc/v2/instance/ 2>/dev/null | python3 -c '
import json, sys
d = json.load(sys.stdin)
c = d.get("shapeConfig") or {}
print("Shape:", d.get("shape"))
print("OCPUs:", c.get("ocpus"), "| Memory (GB):", c.get("memoryInGBs"), "| Network (Gbps):", c.get("networkingBandwidthInGbps"))
print("Region:", d.get("canonicalRegionName"))
' 2>/dev/null || echo "No OCI metadata answered."

title "Memory and disk"
free -h
df -h / /home 2>/dev/null | awk '!seen[$0]++'
echo "Block devices:"; lsblk -d -o NAME,SIZE,TYPE 2>/dev/null

title "Top memory users (command names only)"
ps -eo rss,user,comm --sort=-rss 2>/dev/null | head -12

title "Running services"
systemctl list-units --type=service --state=running --no-legend --plain 2>/dev/null | awk '{print $1}'

title "Listening ports"
ss -tlnpH 2>/dev/null | awk '{ p=$6; sub(/.*\(\("/,"",p); sub(/".*/,"",p); print $4, p }' | mask | sort -u

title "Containers"
if have docker; then docker ps --format '{{.Names}}  {{.Image}}  {{.Status}}' 2>/dev/null; else echo "no docker"; fi

title "Web servers and certificates"
for s in nginx caddy apache2 traefik; do have "$s" && echo "$s installed"; done
if have tailscale; then
  echo "Tailscale: $(tailscale version 2>/dev/null | head -1)"
  tailscale status --json 2>/dev/null | python3 -c '
import json, sys
d = json.load(sys.stdin)
print("Tailnet:", d.get("BackendState"), "| MagicDNS name present:", bool((d.get("Self") or {}).get("DNSName")), "| HTTPS certificates:", bool(d.get("CertDomains")))
' 2>/dev/null
  tailscale serve status 2>/dev/null | mask | sed 's/[a-z0-9-]*\.ts\.net/host.ts.net/g' | head -10
else echo "no tailscale"; fi

title "Firewall"
have ufw && ufw status 2>/dev/null | mask
echo "iptables INPUT rules: $(iptables -S INPUT 2>/dev/null | wc -l)"

title "Argos"
echo "Service: $(systemctl is-enabled argos.service 2>/dev/null) / $(systemctl is-active argos.service 2>/dev/null)"
echo "Restarts since boot: $(systemctl show argos.service -p NRestarts --value 2>/dev/null)"
if id argos >/dev/null 2>&1; then
  h=$(getent passwd argos | cut -d: -f6)
  echo "Groups: $(id -nG argos)"
  sudo -u argos -H sh -c 'echo "Claude Code: $(~/.local/bin/claude --version 2>/dev/null)"; echo "Bun: $(~/.bun/bin/bun --version 2>/dev/null)"'
  echo "Claude signed in: $(sudo -u argos -H sh -c '~/.local/bin/claude auth status >/dev/null 2>&1' && echo yes || echo no)"
  echo "Repository: $(sudo -u argos -H git -C "$h/argos" log -1 --format='%h %cs' 2>/dev/null)"
  d="$h/.claude/channels/visionclaude"
  for f in app.json glasses.usdz routine.json .env; do [ -e "$d/$f" ] && echo "has $f"; done
  echo "Kept captures: $(find "$d/captures" -name '*.json' 2>/dev/null | wc -l)"
  echo "State size: $(du -sh "$d" 2>/dev/null | cut -f1)"
else
  echo "No argos user."
fi

title "Updates"
systemctl is-enabled unattended-upgrades 2>/dev/null | sed 's/^/unattended-upgrades: /'
