# App API: family platform (phase 5)

All routes need the user's session. Every feature has a switch (`feature.safe_meetings`, `feature.family_devices`, `feature.screen_time`, `feature.web_protection`, `feature.ai_safety`, default off). While a switch is off the route answers **404 "Not available yet."**; the app shows "not available yet" and the switch reaches the phone in `me.rules`.

## Safe Meetings
- `GET /v1/safe-meetings` → `{notice, graceMinutes, items[]}`
- `POST /v1/safe-meetings` `{id, title, placeLabel?, meetAt, checkInBy, notifyGuardians}` (id made on the phone; a repeat returns the same meeting; max 5 upcoming; check-in within 3 days)
- `POST /v1/safe-meetings/:id/check-in`, `POST /v1/safe-meetings/:id/cancel`
- Missed check-in (after `meeting.grace_minutes`): accepted guardians get an SMS, the user a push. Checking in later tells guardians the person is safe.

## Devices
- Parent: `GET /v1/family-devices/:linkId` → `{items[{id, platform, model, status, lastSeenAt, capabilities, permissions[]}], needsAttention[]}`; `POST /v1/family-devices/:linkId/pairing` → `{code, expiresAt, minutes}`; `POST .../devices/:deviceId/revoke`
- Child: `POST /v1/child/devices/pair` `{code, id, deviceKey, platform, model?, appVersion?}`; `POST /v1/child/devices/:id/report` `{permissions:{usage_access|vpn|location|...: granted|denied|restricted|unknown}}`; `GET /v1/child/devices`
- iOS reports `capabilities.screenTime / gamingLimits / websiteProtection` as `available:false` with a note. The app must never show them as active.

## Screen time (Android only)
- Child: `POST /v1/child/screen-time` `{deviceId, day, items[{app, label?, category, seconds}]}` (running total for the day; the server keeps the larger value, so resending is safe); `GET /v1/child/restrictions` → `{rules[]}`
- Parent: `GET /v1/screen-time/:linkId`; `POST .../rules` `{id, ruleType: daily_limit|category_limit|app_limit|bedtime, category?, app?, limitMinutes?, startTime?, endTime?}`; `PUT .../rules/:ruleId {enabled}`; `DELETE .../rules/:ruleId`

## Website protection (Android only)
- Parent: `GET /v1/web-protection/:linkId` → `{notice, rules[], alerts[]}`; `POST .../rules {domain, action: block|allow}`; `DELETE .../rules/:id`; `POST /v1/web-protection/check {domain}` → `{action: block|warn|allow, reason, source}`
- Child: `GET /v1/child/web-filter` → `{version, block[], allow[]}`; `POST /v1/child/web-events {deviceId, items[{domain, reason}]}` (blocked attempts only, once per 10 minutes per site)
- Decision order: admin global block → threat indicator (confidence ≥ 70) → parent rule → look-alike heuristics → allow. A parent "allow" never overrides a threat-list block.

## AI risk checks (rules-based, `rules-v1`)
- `POST /v1/ai/analyze {text, linkId?}` → `{band, riskScore, confidence, kinds[], signals[{rule, explanation}], guidance, disclaimer, modelVersion, alertId|null}`
- `POST /v1/ai/feedback {id, alertId, verdict: correct|false_positive|missed}`; `GET /v1/ai/alerts`
- Thresholds are settings (`ai.moderate_at`, `ai.high_at`, `ai.critical_at`). A High/Critical result a child shared pushes the parent **without the message text**.

## Admin (Admin panel → Family Safety, `/admin/phase5/*`)
Counts only. `GET summary`, `GET ai/stats`, `GET/POST ai/queue/:id/review`, `GET/POST/DELETE ai/tests` (+ `POST ai/tests/run`), `GET/POST/DELETE web/rules`, `GET/POST web/indicators`, `POST web/feed/sync` (writes are Super Admin only). `GET /admin/audit/verify` checks the audit hash chain.
