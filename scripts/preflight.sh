#!/usr/bin/env bash
# Read-only checks before deployment. Run on the VPS. Changes nothing, prints no secrets.
set -u
MEDIA="${FRIGATE_MEDIA_DIR:-/mnt/cctv-storage/frigate}"
MOUNT="${MEDIA%/frigate}"
fail=0
ok()   { echo "OK    $*"; }
bad()  { echo "FAIL  $*"; fail=1; }

grep -q 'Debian' /etc/os-release && ok "OS: $(. /etc/os-release; echo "$PRETTY_NAME")" || bad "not Debian"
docker version >/dev/null 2>&1 && ok "docker" || bad "docker unavailable"
docker compose version >/dev/null 2>&1 && ok "docker compose" || bad "docker compose unavailable"
echo "INFO  RAM free: $(free -h | awk '/Mem:/ {print $7}'), root free: $(df -h --output=avail / | tail -1 | tr -d ' ')"

if findmnt -T "$MOUNT" -n -o TARGET | grep -qx "$MOUNT"; then
  ok "media volume mounted at $MOUNT ($(df -h --output=avail "$MOUNT" | tail -1 | tr -d ' ') free)"
else
  bad "$MOUNT is not a separate mount; do NOT record to the root disk"
fi

if docker network ls -q | xargs -r docker network inspect --format '{{range .IPAM.Config}}{{.Subnet}} {{end}}' | tr ' ' '\n' | grep -q '^10\.20\.'; then
  docker network inspect cctv-network >/dev/null 2>&1 && ok "cctv-network exists" || bad "10.20.x.x already used by another Docker network"
else
  ok "10.20.0.0/24 free"
fi

getent hosts nvr.miveralta.ru | grep -q 204.168.164.33 && ok "DNS nvr.miveralta.ru" || bad "DNS nvr.miveralta.ru missing or wrong"
[ -f config/config.yml ] && [ -f compose.yaml ] && ok "config files present" || bad "config.yml or compose.yaml missing"
[ -f .env ] && ok ".env present" || bad ".env missing"
systemctl is-active --quiet strongswan 2>/dev/null || systemctl is-active --quiet strongswan-starter 2>/dev/null || systemctl list-units '*strongswan*' --no-legend | grep -q running \
  && ok "strongSwan running" || bad "strongSwan not running"
ss -lnt | grep -q ':8971 ' && echo "INFO  port 8971 already listening" || ok "port 8971 free"
exit $fail
