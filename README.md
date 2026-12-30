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
