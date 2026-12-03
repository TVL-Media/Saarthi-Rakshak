# Command Centre website

A separate website for staff who watch active SOS cases and record what was done.
Concept: `Sarthi_Rakshak_Command_Centre_Dashboard.pdf` (24 Nov 2026). This file says what is built and what is not.

## How it is set up

- **Website:** `apps/command-centre` (React, plain CSS), port 5174 in development. Address in `.env`: `COMMAND_CENTRE_ORIGIN`.
- **Server:** `server/src/command-centre/` (same server, same database). Routes: `/cc/...` for staff, `/admin/command-centre/...` for the Super Admin.
- **Switch:** Settings → Command Centre website (`feature.command_centre`). Off by default; while off, `/cc/*` answers 404 "Not available yet." and the website says it is not switched on.
- **Setup steps:** run the migrations (`0028_command_centre`), start `pnpm dev`, sign in to the admin panel as a Super Admin, turn the switch on, open **Command Centre Access** and add an operator.

## Accounts

- Only a Super Admin makes accounts (admin panel → Command Centre Access): login ID, name, role.
- A one-time temporary password is shown once (hashed in the database, valid 24 hours, must be changed at the first sign-in). Reset, disable and enable are there too; disabling or resetting ends every open sign-in at once.
- Operators have their own table, sessions and cookie. They cannot open the admin panel, and an admin session does not work on the website.
- Five wrong passwords lock the account for 15 minutes. Failed and unknown login IDs get the same message. 30 minutes without activity or 12 hours in total ends a session.

| Role | Can do |
| --- | --- |
| Operator | See the queue, map and cases; take, release, note, close and reopen cases; run own shift and handovers |
| Supervisor | Everything an operator can, plus take over a case held by someone else, reports and the activity log |
| Auditor | Look only: queue, map, cases, reports, activity log. No action buttons, and the server refuses actions |

## What the screens show

1. **Live queue:** five numbers (active SOS, nobody on it, critical, need closing, closed in 24 h), the map, and the list. TEST SOS are listed last and not counted. Empty states until real SOS arrive; nothing is seeded.
2. **Case panel:** name and masked phone, live location (active SOS only), guardians with SMS/push status and whether they responded, audio clip count (cannot be played), timeline, internal notes, actions.
3. **My shift:** start, end with a handover note, and acknowledge a colleague's handover.
4. **Reports:** counts for 7 days (closed, outcomes, reopened, average time to first action and to close). No names or places.
5. **Activity log:** every sign-in, view and action by an operator.
6. A yellow banner appears when live updates stop for 15 seconds.

Flags and priority (the minutes come from Settings): *Critical* = phone silent, no accepted guardian, or no guardian response after `sos.no_response_minutes`; *High* = nobody has acted after `cc.first_action_minutes` (2) or the SOS runs longer than `cc.supervisor_alert_minutes` (15); *Needs closing* = the SOS ended but no operator closed the case.

## Rules this keeps

- Phone numbers are masked. Audio is never played or downloaded. Roles are checked on the server (`CcGuard`), not only in the screens.
- Every open and action is written to `cc_audit_log` (append-only in the database). The 5-second refreshes (`?refresh=1`) are not logged. Super Admin changes go to the normal audit log.
- **SOS records are never changed (rule 5).** Closing adds a row to `cc_case_events` with an outcome and a required summary; reopening needs a reason.
- **Live location (rule 6):** only for active SOS, only for signed-in operators; an ended SOS shows none.
- In-app wording stays "not a 24/7 monitoring service" until the client's staffing is live and the wording is approved.

## Not built yet

- Volunteer / Rakshak matching, dispatch, offers and the responder app (the owner said not now). Volunteer locations on the operator map need volunteer consent and a new rule review.
- AI risk priority, masked calling from the case, MFA for operators, regions other than Noida (all staff see the Noida pilot), live push (the website polls every 5 seconds), push alerts to supervisors.
- SLA targets are the two settings above; the client still has to approve real response targets and the 24/7 staffing plan.

## Questions for the client

1. Who are the staff, and in what shifts? Who is on duty when nobody is signed in?
2. What must an operator do when guardians do not answer (the written procedure)?
3. Real response targets (first action, close)?
4. Is a phone call from the Command Centre to the user needed (needs a masked-calling provider)?
5. MFA for staff (SMS or authenticator app)?
