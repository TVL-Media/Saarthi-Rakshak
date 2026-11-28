# Security checks

What is in place in code, what the CI runs, and what still needs a person outside the build.

## In code (tested)

| Area (OWASP Top 10) | What is done |
| --- | --- |
| Broken access control | Roles are checked on the server for every admin route. Parents can only reach their own linked child; a stranger gets 404. Admins see counts and metadata only (no message text, locations, meeting places or app names). |
| Cryptographic failures | Passwords hashed (Argon2id), sessions are stored hashed, pairing codes are stored hashed and work once. Mere Saboot is end-to-end encrypted. HSTS is sent in production. |
| Injection | All database access uses parameterised queries (Kysely / `sql` templates). All request bodies are checked with Zod. |
| Insecure design | Features are off by default (`feature.*` switches). Rules read from a snapshot, not live settings, inside timers. Results are signals, never proof. |
| Security misconfiguration | Strict CORS (admin origin only). Security headers on every answer (`nosniff`, frame deny, no referrer, permissions policy). `x-powered-by` removed. The log SMS provider is refused in production. |
| Vulnerable components | `pnpm audit --audit-level high --prod` and Dependabot in CI. |
| Identification and authentication | Admin login with 2-step, lockout, backup codes. Phone login by Firebase OTP, then our own session token. |
| Software and data integrity | **Tamper-evident audit log**: every row carries the hash of the row before it (made inside the database). `GET /admin/audit/verify` (Super Admin) walks the chain and names the first row that does not match. The log is also append-only (UPDATE/DELETE are refused). Migrations are never edited after merge. |
| Logging and monitoring | Every admin view and action is in the audit log. Health check at `/health`. |
| Server-side request forgery | The only outgoing calls are to configured providers (SMS, maps, threat feed, email, deepfake, ClamAV). The threat feed URL is an operator setting, not user input. |
| Rate limits | Pairing codes, AI checks, sign-in and other write paths are rate limited per person (`AppRateLimiter`). |

## Uploads and malware scanning

`UploadScanner` (ClamAV, `INSTREAM` over TCP) is built and tested, and shows "Not set up" in the admin panel until `CLAMAV_HOST` is set.

**Honest limit:** it is **not** wired into the upload paths. Phones upload photos and audio straight to storage with presigned links, so the server never holds the bytes, and Mere Saboot files are end-to-end encrypted so nobody, including a scanner, can read them. To scan photos, the upload would have to go through the server (or storage would need an event hook). That is a design change to decide with the owner, so it was not done silently.

## Needs a person (cannot be done by the build)

- **Penetration test:** must be done by an independent third party against staging. Give them this file, `docs/app-api.md` and the admin roles list. Fix findings, then re-test.
- **Dependency review at release:** read the `pnpm audit` and Dependabot results; do not auto-merge major updates.
- **Real-device tests** for screen time and website protection (see `docs/phone-test-sheet.md`).
- **Privacy review:** see `docs/privacy-impact-assessment-draft.md`; it is a draft for the owner and a lawyer.
