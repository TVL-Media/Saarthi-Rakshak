# DevOps files (written, not switched on)

Nothing here creates a cloud account, server or domain. These are the files a DevOps step needs, ready for when hosting is approved (CLAUDE.md: "no hosting, CI or DigitalOcean until Track F is approved").

| File | What it does |
| --- | --- |
| `server/Dockerfile` | Builds the API + worker image (Node 24, non-root, health check). Runs database changes, then the server. |
| `.dockerignore` | Keeps secrets, APKs and build folders out of the image. |
| `.github/workflows/ci.yml` | On every push/PR: lint, type check, build, server tests (PostgreSQL + Redis services), admin and guardian builds, `pnpm audit`, secret scan (gitleaks), Docker build, Flutter analyze + test. Deploys nothing. |
| `.github/dependabot.yml` | Weekly dependency update pull requests (npm, pub, gradle), monthly for Actions and Docker. |
| `docker-compose.staging.yml` + `.env.staging.example` | Staging on one server: app, PostgreSQL + PostGIS, Redis, optional ClamAV (`--profile scan`). |
| `scripts/backup.sh`, `scripts/restore.sh` | Daily compressed database dump with a check that it can be read, 14-day clean-up, and restore into an empty database. |

## Before the first real deploy (needs the owner)

1. Pick the host (DigitalOcean Bangalore per the tech stack) and create the accounts. Data must stay in India: backups go only to Spaces in the same region.
2. Put the secrets from `.env.staging.example` / `.env.example` into the host's secret store. Never in git.
3. Put TLS in front (load balancer or reverse proxy). The server already sends HSTS when `NODE_ENV=production` and trusts one proxy hop.
4. Schedule `scripts/backup.sh` daily and **practise `scripts/restore.sh` on staging** once. A backup that was never restored is a guess.
5. Monitoring: point an uptime check at `GET /health` (answers 200 only when PostgreSQL and Redis are up). Alert on two failures in a row.
6. Error tracking: the mobile app already uses Firebase Crashlytics (crash reports are on the agreed list). For the server, add Sentry (self-hosted or an India-region plan) with a `SENTRY_DSN` secret **after** checking that error payloads contain no phone numbers or message text. This is not wired in yet because it needs the owner's choice and account.

## Disk and logs

The server logs request lines without bodies. Do not turn on body logging in production: bodies can contain locations and message text.
