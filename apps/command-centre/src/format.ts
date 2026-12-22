import type { AlertKind, Outcome, Priority } from './api';

/** The running case number as people say it: 7 becomes "CC-0007". */
export const caseId = (n: number) => `CC-${String(n).padStart(4, '0')}`;

/** "CC-0007", "cc7", "0007" and "7" all mean case 7. */
export function caseNumberFrom(text: string): number | null {
  const m = /^(?:cc)?[-\s]?0*(\d+)$/i.exec(text.trim());
  return m ? Number(m[1]) : null;
}

export function initials(name: string): string {
  const parts = name.trim().split(/\s+/).filter(Boolean);
  return (
    (parts[0]?.[0] ?? '?') + (parts.length > 1 ? (parts[parts.length - 1]?.[0] ?? '') : '')
  ).toUpperCase();
}

export function elapsed(seconds: number): string {
  const s = Math.max(0, Math.round(seconds));
  const h = Math.floor(s / 3600);
  const m = Math.floor((s % 3600) / 60);
  if (h > 0) return `${h}h ${String(m).padStart(2, '0')}m`;
  return `${m}m ${String(s % 60).padStart(2, '0')}s`;
}

const TIME = new Intl.DateTimeFormat('en-IN', {
  timeZone: 'Asia/Kolkata',
  hour: '2-digit',
  minute: '2-digit',
  second: '2-digit',
  hour12: false,
});
const DATE_TIME = new Intl.DateTimeFormat('en-IN', {
  timeZone: 'Asia/Kolkata',
  day: '2-digit',
  month: 'short',
  hour: '2-digit',
  minute: '2-digit',
  hour12: false,
});

export const clock = (iso: string | Date) => TIME.format(new Date(iso));
export const dateTime = (iso: string | null) => (iso ? DATE_TIME.format(new Date(iso)) : '—');

const DAY = new Intl.DateTimeFormat('en-CA', { timeZone: 'Asia/Kolkata' });
const CLOCK_12 = new Intl.DateTimeFormat('en-IN', {
  timeZone: 'Asia/Kolkata',
  hour: 'numeric',
  minute: '2-digit',
  second: '2-digit',
  hour12: true,
});
const DAY_LABEL = new Intl.DateTimeFormat('en-IN', {
  timeZone: 'Asia/Kolkata',
  day: '2-digit',
  month: 'short',
});

/** When a case started, in two lines: the time (with seconds) and the day ("Today", "Yesterday", "21 Dec"). */
export function startedParts(iso: string): { time: string; day: string } {
  const d = new Date(iso);
  const dayKey = DAY.format(d);
  const today = DAY.format(new Date());
  const yesterday = DAY.format(new Date(Date.now() - 24 * 3600_000));
  return {
    time: CLOCK_12.format(d).toUpperCase(),
    day: dayKey === today ? 'Today' : dayKey === yesterday ? 'Yesterday' : DAY_LABEL.format(d),
  };
}

/** "20 seconds ago", "3 minutes ago". */
export function ago(iso: string | null, now = Date.now()): string {
  if (!iso) return 'never';
  const s = Math.max(0, Math.round((now - new Date(iso).getTime()) / 1000));
  if (s < 60) return `${s} seconds ago`;
  const m = Math.round(s / 60);
  return m === 1 ? '1 minute ago' : `${m} minutes ago`;
}

export const PRIORITY_LABEL: Record<Priority, string> = {
  critical: 'Critical',
  high: 'High',
  normal: 'Normal',
  review: 'Needs closing',
};

export const ALERT_LABEL: Record<AlertKind, string> = {
  lost_contact: 'Phone silent',
  no_guardian_response: 'No guardian has responded',
  no_guardian: 'No accepted guardians',
  unclaimed: 'Nobody has acted yet',
  long_running: 'Running long: supervisor',
  awaiting_closure: 'SOS over: needs closing',
};

export const OUTCOME_LABEL: Record<Outcome, string> = {
  resolved: 'Resolved',
  false_alarm: 'False alarm',
  cancelled: 'Cancelled',
  called_112: '112 informed',
  unreachable: 'User unreachable (procedure followed)',
};

export const TRIGGER_LABEL: Record<string, string> = {
  button: 'SOS button',
  shake: 'Shake',
  voice: 'Voice',
  crash: 'Crash',
  fall: 'Fall',
  checkin: 'Missed check-in',
};

export const mapsLink = (lat: number, lng: number) =>
  `https://www.google.com/maps/search/?api=1&query=${lat},${lng}`;

export const ACTION_LABEL: Record<string, string> = {
  'cc_auth.login_succeeded': 'Signed in',
  'cc_auth.login_failed': 'Failed sign-in',
  'cc_auth.locked': 'Account locked',
  'cc_auth.login_refused': 'Sign-in refused',
  'cc_auth.logout': 'Signed out',
  'cc_auth.password_changed': 'Changed password',
  'cc_auth.access_denied': 'Refused (role)',
  'cc.queue_viewed': 'Opened the queue',
  'cc.map_viewed': 'Opened the map',
  'cc.case_viewed': 'Opened a case',
  'cc.case_claimed': 'Took a case',
  'cc.case_released': 'Released a case',
  'cc.case_note_added': 'Added a note',
  'cc.case_closed': 'Closed a case',
  'cc.case_reopened': 'Reopened a case',
  'cc.shift_started': 'Started a shift',
  'cc.shift_ended': 'Ended a shift',
  'cc.handover_acknowledged': 'Acknowledged a handover',
  'cc.report_viewed': 'Opened reports',
  'cc.audit_viewed': 'Opened the activity log',
};
