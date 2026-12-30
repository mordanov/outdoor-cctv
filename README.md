# Miveralta CCTV

Frigate NVR on the Hetzner VPS. Four Dahua IPC-HFW2441S-S cameras connect over IPsec IKEv2 (strongSwan). Frigate records motion segments only. Full plan and rules: `docs/02-frigate-deployment-claude-code.md`.

## Layout

- `compose.yaml` - Frigate, network `cctv-network` (`10.20.0.0/24`, Frigate `10.20.0.10`)
- `config/config.yml` - Frigate config (RTSP password comes from `FRIGATE_RTSP_PASSWORD`)
- `deploy/strongswan/` - IPsec template, no secrets
- `deploy/nginx/` - reverse proxy example, not applied automatically
- `scripts/preflight.sh`, `scripts/verify.sh` - read-only checks

## Demo

Screenshots and results of a local test with four emulated cameras: [docs/demo/](docs/demo/README.md).

## Before deployment

Do these in order. Background and rules: `docs/02-frigate-deployment-claude-code.md`. Commands run on the VPS (`ssh miveralta`) unless marked otherwise. Never paste the PSK or camera passwords into Git, chat or logs.

### 1. Storage

The 20 GB volume is mounted at `/mnt/HC_Volume_108045184`. Make it available at `/mnt/cctv-storage`:

```bash
lsblk -o NAME,SIZE,FSTYPE,MOUNTPOINTS            # the volume must show a mountpoint
sudo mkdir -p /mnt/cctv-storage
echo '/mnt/HC_Volume_108045184 /mnt/cctv-storage none bind,nofail,x-systemd.requires-mounts-for=/mnt/HC_Volume_108045184 0 0' | sudo tee -a /etc/fstab
sudo mount /mnt/cctv-storage
sudo mkdir -p /mnt/cctv-storage/frigate
findmnt -T /mnt/cctv-storage                     # must show /mnt/cctv-storage, not /
```

Shortcut without a bind mount: set `FRIGATE_MEDIA_DIR=/mnt/HC_Volume_108045184/frigate` in `.env`.

### 2. Cameras (camera web UI, each of the four)

Menu names vary by firmware.

1. Set a fixed IP: `192.168.50.101` to `.104` (Setting > Network > TCP/IP), gateway `192.168.50.1`.
2. Create the user `frigate` with the same strong password on all four (Setting > System > Account). Give it live view rights only.
3. Check that RTSP (port 554) and ONVIF are on, and that P2P/cloud is off.
4. Set the stream settings from section 7 of `docs/02-frigate-deployment-claude-code.md`.

Keenetic web UI: add DHCP reservations for the four camera MACs (Home network), and keep UPnP and port forwarding off.

### 3. Keenetic VPN (Keenetic CLI, from the site)

Back up the config in the web UI first. Generate the PSK once and keep it for step 4:

```bash
openssl rand -base64 36        # on your Mac; do not save it in a file in a repo
```

Then in the Keenetic CLI (NDMS 2.06). The full guide, with explanations and diagnostics, is `docs/01-router-setup-istobensk.md` in the dahua-camera-emulator repo:

```text
crypto ike nat-keepalive 20
crypto ike proposal TEST
 encryption aes-cbc-256
 dh-group 14
 integrity sha256
exit
crypto ike policy TEST
 proposal TEST
 mode ikev2
exit
crypto ipsec transform-set TEST
 cypher esp-aes-256
 hmac esp-sha256-hmac
 dh-group 14
exit
crypto ipsec profile TEST
 authentication-local pre-share
 authentication-remote pre-share
 identity-local fqdn istobensk-gateway
 match-identity-remote fqdn nvr.miveralta.ru
 mode tunnel
 policy TEST
 preshared-key <PSK>
exit
access-list CAMERAS_VPN
 permit ip 192.168.50.0 255.255.255.0 10.20.0.0 255.255.255.0
exit
crypto map TEST
 set-peer 204.168.164.33
 set-profile TEST
 set-transform TEST
 match-address CAMERAS_VPN
 connect
 nail-up
 enable
exit
```

Check: `show crypto map TEST`.

### 4. VPN on the VPS

```bash
sudo ufw status | grep -E '500|4500'            # UDP 500 and 4500 must be allowed
sudo cp deploy/strongswan/istobensk.conf.example /etc/swanctl/conf.d/istobensk.conf
sudo install -m 600 -o root -g root /dev/null /etc/swanctl/conf.d/istobensk-secrets.conf
sudoedit /etc/swanctl/conf.d/istobensk-secrets.conf   # paste the secrets block from the header of istobensk.conf.example
sudo swanctl --load-conns && sudo swanctl --load-creds
sudo swanctl --list-sas                         # IKE SA ESTABLISHED, CHILD SA 10.20.0.0/24 === 192.168.50.0/24
```

### 5. Firewall and NAT (review first)

IPsec only works if traffic between the two subnets is forwarded and is not masqueraded by Docker. Look at the current rules before adding anything:

```bash
sudo iptables -S DOCKER-USER
sudo iptables -t nat -S POSTROUTING
sudo ufw status verbose
```

Proposed additions (check them against the output above; never flush tables or change the `FORWARD` policy):

```bash
sudo ufw route allow from 10.20.0.0/24 to 192.168.50.0/24
sudo ufw route allow from 192.168.50.0/24 to 10.20.0.0/24
# skip Docker's masquerade for tunnel traffic (it must come before Docker's MASQUERADE rule)
sudo iptables -t nat -I POSTROUTING 1 -s 10.20.0.0/24 -d 192.168.50.0/24 -j ACCEPT
```

The last rule is lost on reboot. Persist it in `/etc/ufw/before.rules` (nat table) or a small systemd unit, and reboot-test it.

### 6. Start Frigate

```bash
git clone git@github.com-mordanov:mordanov/outdoor-cctv.git && cd outdoor-cctv
cp .env.example .env && chmod 600 .env && nano .env       # set CAMERA_PASSWORD (the camera user password)
./scripts/preflight.sh                                    # fix every FAIL line
docker compose up -d                                      # creates cctv-network
docker logs frigate 2>&1 | grep -i password               # first admin password; change it at once
docker exec frigate sh -c 'ffprobe -v error -rtsp_transport tcp -show_entries stream=codec_name,width,height "rtsp://frigate:$FRIGATE_RTSP_PASSWORD@192.168.50.101:554/cam/realmonitor?channel=1&subtype=0"'
```

`config/config.yml` has `camera_1` only. When its main stream and substream work (check Live view and `./scripts/verify.sh`), add the other three and restart:

```bash
sed -e 1d -e 's/10\.20\.0\.10/192.168.50.10/' -e 's/{FRIGATE_RTSP_USER}/frigate/' test/config/config.yml > config/config.yml
git diff config/config.yml                                # review: 4 cameras, 192.168.50.x, user frigate
docker compose restart frigate && ./scripts/verify.sh
```

Memory is tight (about 2.4 GiB available; the local test used about 1.2 GiB for 4 cameras). Watch it for the first days: `free -h`, `docker stats --no-stream`.

### 7. HTTPS through web-folders

Only after step 6, because `cctv-network` must exist. Otherwise the shared nginx stack fails to start.

1. Merge https://github.com/mordanov/web-folders/pull/21 and let its deploy workflow run.
2. On the VPS: `cd /home/deploy/web-folders && ./issue-certificates.sh`
3. Open https://nvr.miveralta.ru, log in, and check that Live view works.
4. From your Mac, check that nothing else is exposed (every line must fail): `for p in 5000 8554 1984 8555 8971; do nc -zv -w3 204.168.164.33 $p; done`

## Install (on the VPS)

```bash
cp .env.example .env && chmod 600 .env   # set CAMERA_PASSWORD
./scripts/preflight.sh                   # all lines must be OK
docker compose config -q
docker compose up -d
docker logs frigate 2>&1 | grep -i password   # first admin password; change it at once
./scripts/verify.sh
```

## Update Frigate (manual only)

1. Read the release notes and the Updating page.
2. Change the tag in `.env` (`FRIGATE_IMAGE`). Never use `stable`.
3. `docker compose pull && docker compose up -d && ./scripts/verify.sh`

## Rules

- Never commit `.env`, PSK, camera passwords, `config/frigate.db*` or recordings.
- Never run `docker compose down -v`, `docker volume prune` or `docker system prune --volumes` on the VPS.
- Do not publish ports 5000, 8554, 1984, 8555.
