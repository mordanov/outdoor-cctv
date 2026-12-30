#!/usr/bin/env bash
# Post-deploy checks. Run on the VPS from the repo dir. Prints no passwords or credentialed RTSP URLs.
set -u
MEDIA="${FRIGATE_MEDIA_DIR:-/mnt/cctv-storage/frigate}"
MIN_FREE_GB="${MIN_FREE_GB:-10}"
fail=0
ok()  { echo "OK    $*"; }
bad() { echo "FAIL  $*"; fail=1; }

[ "$(docker inspect -f '{{.State.Running}}' frigate 2>/dev/null)" = true ] && ok "frigate running" || bad "frigate not running"

code=$(curl -sk -o /dev/null -w '%{http_code}' https://127.0.0.1:8971/api/version 2>/dev/null)
[ "$code" = 200 ] || code=$(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:8971/api/version 2>/dev/null)
[ "$code" = 200 ] || [ "$code" = 401 ] && ok "frigate endpoint answers ($code)" || bad "frigate endpoint ($code)"

# Camera FPS from the container's own stats endpoint (no auth on the internal port).
stats=$(docker exec frigate curl -s http://127.0.0.1:5000/api/stats 2>/dev/null)
for cam in camera_1 camera_2 camera_3 camera_4; do
  grep -q "\"$cam\"" config/config.yml || continue
  fps=$(echo "$stats" | python3 -c "import sys,json; print(json.load(sys.stdin)['cameras']['$cam']['camera_fps'])" 2>/dev/null)
  [ -n "$fps" ] && [ "${fps%.*}" != 0 ] && ok "$cam stream fps=$fps" || bad "$cam no stream"
done

findmnt -T "$MEDIA" -n -o TARGET | grep -qx "${MEDIA%/frigate}" && ok "media on separate volume" || bad "media not on separate volume"
find "$MEDIA/recordings" -type f -mmin -60 2>/dev/null | head -1 | grep -q . && ok "recordings written in last hour" || echo "INFO  no recent recordings (fine if no motion)"

free_gb=$(df -BG --output=avail "$MEDIA" | tail -1 | tr -dc '0-9')
[ "$free_gb" -ge "$MIN_FREE_GB" ] && ok "free space ${free_gb}G" || bad "free space ${free_gb}G < ${MIN_FREE_GB}G"

n=$(docker logs --since 10m frigate 2>&1 | grep -ciE 'ffmpeg.*(error|timeout)|Unable to read frames')
[ "$n" -lt 5 ] && ok "ffmpeg errors in 10m: $n" || bad "ffmpeg errors in 10m: $n"

sudo swanctl --list-sas 2>/dev/null | grep -q 'istobensk.*ESTABLISHED' && ok "VPN SA established" || bad "VPN SA missing"
exit $fail
