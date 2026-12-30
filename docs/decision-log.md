# Decision log

Record each decision that changes a rule, a tool or the architecture. Do not reverse a recorded decision without asking the owner. A recorded exception to a mandatory platform rule also goes here with its rule ID, scope and review date.

| Date | Decision | Reason |
|---|---|---|
| 2026 | Project my-app is created from the platform template with Python 3.12. | Start from the platform defaults: uv, ruff, mypy strict, pytest, Docker, GitHub Actions. |
| 2026-12-29 | Replace the FastAPI/PostgreSQL scaffold with a Frigate-only repo (compose.yaml, config/, deploy/, scripts/). | Owner decision; docs/02 forbids a custom backend. Older guides in docs/ describe the removed scaffold and are stale. |
