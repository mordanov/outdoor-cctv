# Miveralta CCTV

Frigate NVR on a shared Hetzner VPS. Source of truth: `docs/02-frigate-deployment-claude-code.md`. Do not build a custom NVR platform (no FastAPI, React, PostgreSQL, worker, bot, MQTT).

## Commands

| Task | Command |
|---|---|
| Read-only checks before deploy | `./scripts/preflight.sh` (on the VPS) |
| Post-deploy checks | `./scripts/verify.sh` (on the VPS) |
| Validate compose | `docker compose config -q` |

## Hard rules

1. Never commit a secret (`.env`, PSK, camera or Frigate passwords, certificates, `config/frigate.db*`, recordings).
2. The VPS runs other apps. Never stop, rename or edit them, their networks, the global firewall or the existing reverse proxy without asking.
3. Never run `docker compose down -v`, `docker volume prune`, `docker system prune --volumes`, `iptables -F`, `ufw disable`.
4. Never write recordings to the root disk. Check `findmnt -T /mnt/cctv-storage` first. Never format or repartition a disk.
5. Pin the Frigate image tag. Update only by hand after reading the release notes.
6. Do not publish ports 5000, 8554, 1984, 8555.
7. Do not reverse a decision in `docs/decision-log.md` without asking the owner.
