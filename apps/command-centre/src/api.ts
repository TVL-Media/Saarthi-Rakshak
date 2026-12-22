// Calls to the server. The session lives in an HttpOnly cookie the browser sends itself;
// nothing about the session is stored in the browser by this code.

export const API_URL = (import.meta.env.VITE_API_URL ?? 'http://localhost:3000').replace(/\/$/, '');

export type EndReason = 'no_session' | 'idle' | 'expired' | 'ended' | 'password_change_required';

export class ApiError extends Error {
  constructor(
    readonly status: number,
    readonly body: { message?: string | string[]; reason?: EndReason },
  ) {
    super(`Request failed (${status})`);
  }
  get serverMessage(): string | undefined {
    const m = this.body.message;
    return Array.isArray(m) ? m[0] : m;
  }
  /** A 401 that means the sign-in is gone (not a wrong password). */
  get sessionReason(): EndReason | undefined {
    return this.status === 401 ? this.body.reason : undefined;
  }
}

export async function api<T>(
  path: string,
  init: { method?: string; body?: unknown } = {},
): Promise<T> {
  const res = await fetch(API_URL + path, {
    method: init.method ?? 'GET',
    credentials: 'include',
    headers: init.body === undefined ? undefined : { 'Content-Type': 'application/json' },
    body: init.body === undefined ? undefined : JSON.stringify(init.body),
  });
  if (res.status === 204) return undefined as T;
  const data = (await res.json().catch(() => ({}))) as ApiError['body'] | null;
  if (!res.ok) throw new ApiError(res.status, data ?? {});
  return data as T;
}

export const post = <T = void>(path: string, body?: unknown) =>
  api<T>(path, { method: 'POST', body: body ?? {} });

// ---- What the server sends ----
export type Role = 'operator' | 'supervisor' | 'auditor';
export interface Me {
  id: string;
  loginId: string;
  name: string;
  role: Role;
  region: string;
  mustChangePassword: boolean;
}
export type Priority = 'critical' | 'high' | 'normal' | 'review';
export type AlertKind =
  | 'lost_contact'
  | 'no_guardian_response'
  | 'no_guardian'
  | 'unclaimed'
  | 'long_running'
  | 'awaiting_closure';
export type Outcome = 'resolved' | 'false_alarm' | 'cancelled' | 'called_112' | 'unreachable';

export interface CaseRow {
  id: string;
  /** Running number shown as CC-0001. */
  caseNo: number;
  isTest: boolean;
  trigger: string;
  sosStatus: 'active' | 'ended' | 'cancelled';
  startedAt: string;
  elapsedSeconds: number;
  phone: string | null;
  lastLocationAt: string | null;
  locationStale: boolean;
  guardians: { accepted: number; responding: number };
  owner: { id: string; name: string } | null;
  firstActionAt: string | null;
  priority: Priority;
  alerts: AlertKind[];
  closed: { outcome: Outcome; at: string } | null;
}
export interface QueueData {
  generatedAt: string;
  counts: {
    activeSos: number;
    unclaimed: number;
    critical: number;
    awaitingClosure: number;
    closedToday: number;
  };
  rows: CaseRow[];
}
export interface MapData {
  generatedAt: string;
  pins: {
    id: string;
    caseNo: number;
    isTest: boolean;
    lat: number;
    lng: number;
    accuracyM: number | null;
    at: string;
    stale: boolean;
  }[];
}
export interface CaseDetails extends CaseRow {
  user: { name: string | null; phone: string | null };
  endReason: string | null;
  location: {
    lat: number;
    lng: number;
    accuracyM: number | null;
    at: string;
    battery: number | null;
    network: string | null;
    trail: { lat: number; lng: number; at: string }[];
  } | null;
  guardianList: {
    label: string;
    sms: 'queued' | 'sent' | 'delivered' | 'failed' | null;
    push: 'queued' | 'sent' | 'failed' | null;
    openedAt: string | null;
    respondingAt: string | null;
  }[];
  audio: { clips: number };
  notes: { id: string; at: string; operator: string | null; body: string }[];
  timeline: { at: string; source: 'system' | 'guardian' | 'operator'; text: string }[];
}
export interface ShiftState {
  current: { id: string; startedAt: string } | null;
  handovers: { id: string; from: string; endedAt: string; note: string | null }[];
}
export interface Summary {
  days: number;
  closed: number;
  byOutcome: Record<Outcome, number>;
  avgFirstActionSeconds: number | null;
  avgCloseMinutes: number | null;
  reopened: number;
}
export interface AuditPage {
  entries: {
    id: string;
    action: string;
    login_id: string | null;
    operator: string | null;
    target_id: string | null;
    /** The running number of the SOS this entry is about (CC-0001), when it is about one. */
    case_no: number | null;
    reason: string | null;
    created_at: string;
  }[];
  more: boolean;
}
