# Privacy impact assessment (DRAFT for review by the owner and a lawyer)

This is a starting point written from how the software works. It is not legal advice and is not signed off. It covers the family-safety features (Safe Meetings, device pairing, screen time, website protection, AI risk checks).

## What is collected, why, and who sees it

| Data | Why | Who can see it | Kept for |
| --- | --- | --- | --- |
| Safe Meeting: title, optional place label, times | Tell accepted guardians if a check-in is missed | The user, accepted guardians (by SMS text). Admins: **counts only** | Until the user deletes the account |
| Paired device: model, platform, last contact, permission on/off | Show the parent what is working | The linked parent. Admins: counts | While the link is active |
| Screen time: app name, category, seconds per day | Daily time, limits, gaming time | The linked parent | 90 days, then deleted automatically |
| Website protection: only **blocked** website names (once per 10 minutes) | Tell the parent about blocked attempts | The linked parent | 90 days, then deleted automatically |
| AI checks: score, band, rule names, a short **redacted** excerpt | Show why a result was given and let a person review | The user; a parent only when a child shares it (no message text in the push); admins see no text | Until the user deletes the account |

## What is not collected

Browsing history, page content, searches, passwords, messages, what is done inside an app, in-game chat, in-game spending. The website filter sees DNS lookups only. Admins cannot see locations, audio or private content.

## Safeguards

Children are told on their own phone what is shared and can see it. A link needs the child's acceptance. Either side can end it. Pairing codes are one-time and expire. Roles are enforced on the server. Everything an admin views or does is in a tamper-evident audit log. Data stays in India.

## Open points for the owner and a lawyer

1. **Children's data (DPDP Act 2023):** verifiable parental consent, no tracking or behavioural monitoring of children as the Act defines it, and any exemptions that may apply. Needs legal reading before launch.
2. Retention periods above are defaults in code, not legal conclusions.
3. Notice and consent wording in the app, and the grievance contact.
4. Whether a Data Protection Officer or Data Fiduciary registration applies.
5. Transfers: confirm every outside provider (SMS, email, maps, threat feed, deepfake) stores nothing outside India, or drop it.
