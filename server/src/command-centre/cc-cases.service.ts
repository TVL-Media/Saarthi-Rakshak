import {
  BadRequestException,
  ConflictException,
  Injectable,
  NotFoundException,
} from '@nestjs/common';
import { sql, type Transaction } from 'kysely';
import { OutgoingMessages } from '../app/messages/outgoing-messages';
import { GUARDIAN_NUMBER, guardianLabel } from '../alerts/guardian-label';
import { DatabaseService } from '../database/database.module';
import type { CcOutcome, Database } from '../database/types';
import { DEFAULT_SETTINGS } from '../settings/default-settings';
import { maskPhone } from '../users/phone';
import type { AuthedOperator } from './cc';

export type CcPriority = 'critical' | 'high' | 'normal' | 'review';
export type CcAlertKind =
  | 'lost_contact'
  | 'no_guardian_response'
  | 'no_guardian'
  | 'unclaimed'
  | 'long_running'
  | 'awaiting_closure';

export interface CcQueueRow {
  id: string;
  /** The running number shown as CC-0001. */
  caseNo: number;
  isTest: boolean;
  trigger: string;
  /** "active" while the SOS runs; "ended" after (the case stays until an operator closes it). */
  sosStatus: 'active' | 'ended' | 'cancelled';
  startedAt: Date;
  elapsedSeconds: number;
  /** Masked phone only. The full name is shown only inside the case. */
  phone: string | null;
  lastLocationAt: Date | null;
  locationStale: boolean;
  guardians: { accepted: number; responding: number };
  owner: { id: string; name: string } | null;
  firstActionAt: Date | null;
  priority: CcPriority;
  alerts: CcAlertKind[];
  closed: { outcome: CcOutcome; at: Date } | null;
}

interface RawRow {
  id: string;
  case_no: number;
  status: 'active' | 'ended' | 'cancelled';
  is_test: boolean;
  trigger: string;
  started_at: Date;
  phone: string | null;
  rules: Record<string, number> | null;
  last_location_at: Date | null;
  accepted: number;
  responding: number;
  owner_id: string | null;
  owner_name: string | null;
  first_action_at: Date | null;
  closed_outcome: CcOutcome | null;
  closed_at: Date | null;
}

export interface CcTimelineEntry {
  at: Date;
  source: 'system' | 'guardian' | 'operator';
  text: string;
}

const PRIORITY_ORDER: Record<CcPriority, number> = { critical: 0, high: 1, normal: 2, review: 3 };

interface Sla {
  firstAction: number;
  supervisor: number;
  lostContact: number;
  noResponse: number;
}

@Injectable()
export class CcCasesService {
  constructor(
    private readonly database: DatabaseService,
    private readonly messages: OutgoingMessages,
  ) {}

  /** The four SLA settings: one query, remembered for 30 seconds (they almost never change). */
  private slaCache: { at: number; value: Sla } | null = null;

  private async slaMinutes(): Promise<Sla> {
    if (this.slaCache && Date.now() - this.slaCache.at < 30_000) return this.slaCache.value;
    const keys = [
      'cc.first_action_minutes',
      'cc.supervisor_alert_minutes',
      'journey.lost_contact_minutes',
      'sos.no_response_minutes',
    ] as const;
    const rows = await this.database.db
      .selectFrom('settings')
      .select(['key', 'value'])
      .where('key', 'in', [...keys])
      .execute();
    const n = (key: (typeof keys)[number]): number => {
      const v = rows.find((r) => r.key === key)?.value;
      return typeof v === 'number' ? v : DEFAULT_SETTINGS[key].value;
    };
    const value: Sla = {
      firstAction: n('cc.first_action_minutes'),
      supervisor: n('cc.supervisor_alert_minutes'),
      lostContact: n('journey.lost_contact_minutes'),
      noResponse: n('sos.no_response_minutes'),
    };
    this.slaCache = { at: Date.now(), value };
    return value;
  }

  /** Raw cases: every active SOS, and ended ones from the last 7 days (closed or not). */
  private async raw(onlyId?: string): Promise<RawRow[]> {
    const { rows } = await sql<RawRow>`
      SELECT s.id, s.case_no::int AS case_no, s.status, s.is_test, s.trigger, s.started_at, u.phone, s.rules,
             p.last_location_at,
             (SELECT count(*) FROM guardians g WHERE g.user_id = s.user_id AND g.invite_status = 'accepted')::int AS accepted,
             (SELECT count(DISTINCT l.guardian_id) FROM guardian_links l
               WHERE l.sos_event_id = s.id AND l.responding_at IS NOT NULL)::int AS responding,
             own.operator_id AS owner_id, own_op.name AS owner_name,
             fa.first_action_at,
             cl.outcome AS closed_outcome, cl.created_at AS closed_at
      FROM sos_events s
      LEFT JOIN users u ON u.id = s.user_id
      LEFT JOIN LATERAL (SELECT max(recorded_at) AS last_location_at FROM location_points WHERE sos_event_id = s.id) p ON true
      LEFT JOIN LATERAL (
        SELECT e.operator_id, e.kind FROM cc_case_events e
         WHERE e.sos_event_id = s.id AND e.kind IN ('claimed', 'released', 'closed')
         ORDER BY e.created_at DESC LIMIT 1) own ON own.kind = 'claimed'
      LEFT JOIN cc_operators own_op ON own_op.id = own.operator_id
      LEFT JOIN LATERAL (
        SELECT min(e.created_at) AS first_action_at FROM cc_case_events e
         WHERE e.sos_event_id = s.id AND e.kind IN ('claimed', 'note', 'closed')) fa ON true
      LEFT JOIN LATERAL (
        SELECT e.kind, e.outcome, e.created_at FROM cc_case_events e
         WHERE e.sos_event_id = s.id AND e.kind IN ('closed', 'reopened')
         ORDER BY e.created_at DESC LIMIT 1) cl ON cl.kind = 'closed'
      WHERE (s.status = 'active' OR s.started_at > now() - interval '7 days')
        ${onlyId ? sql`AND s.id = ${onlyId}` : sql``}
    `.execute(this.database.db);
    return rows;
  }

  private shape(r: RawRow, sla: Sla): CcQueueRow {
    const now = Date.now();
    const started = new Date(r.started_at).getTime();
    const elapsed = Math.max(0, Math.round((now - started) / 1000));
    const active = r.status === 'active';
    const lostMin = r.rules?.['journey.lost_contact_minutes'] ?? sla.lostContact;
    const noRespMin = r.rules?.['sos.no_response_minutes'] ?? sla.noResponse;
    const lastLoc = r.last_location_at ? new Date(r.last_location_at).getTime() : null;
    const stale = (lastLoc ?? started) < now - lostMin * 60_000;
    const closed = r.closed_outcome && r.closed_at;

    const alerts: CcAlertKind[] = [];
    if (active && stale) alerts.push('lost_contact');
    if (active && r.accepted === 0) alerts.push('no_guardian');
    else if (active && r.responding === 0 && elapsed > noRespMin * 60) {
      alerts.push('no_guardian_response');
    }
    if (active && !r.first_action_at && elapsed > sla.firstAction * 60) alerts.push('unclaimed');
    if (active && elapsed > sla.supervisor * 60) alerts.push('long_running');
    if (!active && !closed) alerts.push('awaiting_closure');

    let priority: CcPriority = 'normal';
    if (!active) priority = 'review';
    else if (
      alerts.includes('lost_contact') ||
      alerts.includes('no_guardian') ||
      alerts.includes('no_guardian_response')
    ) {
      priority = 'critical';
    } else if (alerts.includes('unclaimed') || alerts.includes('long_running')) priority = 'high';

    return {
      id: r.id,
      caseNo: r.case_no,
      isTest: r.is_test,
      trigger: r.trigger,
      sosStatus: r.status,
      startedAt: new Date(r.started_at),
      elapsedSeconds: elapsed,
      phone: maskPhone(r.phone),
      lastLocationAt: r.last_location_at,
      locationStale: active && stale,
      guardians: { accepted: r.accepted, responding: r.responding },
      owner: r.owner_id && r.owner_name ? { id: r.owner_id, name: r.owner_name } : null,
      firstActionAt: r.first_action_at,
      priority,
      alerts,
      closed: closed
        ? { outcome: r.closed_outcome as CcOutcome, at: new Date(r.closed_at as Date) }
        : null,
    };
  }

  /** The queue: open cases first (critical, then high), TEST SOS last. */
  async queue(view: 'open' | 'closed') {
    const sla = await this.slaMinutes();
    const all = (await this.raw()).map((r) => this.shape(r, sla));
    const open = all.filter((c) => !c.closed);
    const closedCases = all.filter((c) => c.closed);
    const rows =
      view === 'open'
        ? open.sort(
            (a, b) =>
              Number(a.isTest) - Number(b.isTest) ||
              PRIORITY_ORDER[a.priority] - PRIORITY_ORDER[b.priority] ||
              // A live SOS: the one waiting longest first. A finished one: the newest first,
              // so a case that just ended is on top, not at the bottom of a long list.
              (a.sosStatus === 'active'
                ? a.startedAt.getTime() - b.startedAt.getTime()
                : b.startedAt.getTime() - a.startedAt.getTime()),
          )
        : closedCases
            .sort((a, b) => (b.closed?.at.getTime() ?? 0) - (a.closed?.at.getTime() ?? 0))
            .slice(0, 100);
    const real = open.filter((c) => !c.isTest);
    return {
      generatedAt: new Date(),
      counts: {
        activeSos: real.filter((c) => c.sosStatus === 'active').length,
        unclaimed: real.filter((c) => c.sosStatus === 'active' && !c.owner).length,
        critical: real.filter((c) => c.priority === 'critical').length,
        awaitingClosure: real.filter((c) => c.sosStatus !== 'active').length,
        closedToday: closedCases.filter(
          (c) => c.closed && c.closed.at.getTime() > Date.now() - 24 * 3600_000 && !c.isTest,
        ).length,
      },
      rows,
    };
  }

  /** Live pins: only SOS that are active right now, with their latest point. */
  async map() {
    const sla = await this.slaMinutes();
    const { rows } = await sql<{
      id: string;
      case_no: number;
      lat: number;
      lng: number;
      accuracy_m: number | null;
      recorded_at: Date;
      is_test: boolean;
    }>`
      SELECT s.id, s.case_no::int AS case_no, s.is_test, ST_Y(p.location::geometry) AS lat, ST_X(p.location::geometry) AS lng,
             p.accuracy_m, p.recorded_at
      FROM sos_events s
      JOIN LATERAL (SELECT location, accuracy_m, recorded_at FROM location_points
                     WHERE sos_event_id = s.id ORDER BY recorded_at DESC LIMIT 1) p ON true
      WHERE s.status = 'active'
        AND NOT EXISTS (
          SELECT 1 FROM (SELECT kind FROM cc_case_events WHERE sos_event_id = s.id AND kind IN ('closed', 'reopened')
                          ORDER BY created_at DESC LIMIT 1) x WHERE x.kind = 'closed')
    `.execute(this.database.db);
    return {
      generatedAt: new Date(),
      pins: rows.map((r) => ({
        id: r.id,
        caseNo: r.case_no,
        isTest: r.is_test,
        lat: r.lat,
        lng: r.lng,
        accuracyM: r.accuracy_m,
        at: r.recorded_at,
        stale: new Date(r.recorded_at).getTime() < Date.now() - sla.lostContact * 60_000,
      })),
    };
  }

  async details(id: string) {
    const db = this.database.db;
    const sla = await this.slaMinutes();
    const row = (await this.raw(id))[0];
    if (!row) {
      const exists = await db
        .selectFrom('sos_events')
        .select('id')
        .where('id', '=', id)
        .executeTakeFirst();
      if (!exists) throw new NotFoundException('SOS not found');
      throw new NotFoundException(
        'This SOS is older than 7 days and is no longer in the Command Centre',
      );
    }
    const summary = this.shape(row, sla);
    // All the reads below do not depend on each other: they run together (one wait, not eight).
    const sosP = db
      .selectFrom('sos_events as s')
      .leftJoin('users as u', 'u.id', 's.user_id')
      .select([
        's.user_id',
        's.ended_at',
        's.end_reason',
        's.no_response_alerted_at',
        's.lost_contact_at',
        'u.name',
      ])
      .where('s.id', '=', id)
      .executeTakeFirstOrThrow();
    const active = row.status === 'active';

    // Live location only while the SOS is active (rule 6): none for an ended SOS.
    const ptsP = active
      ? sql<{
          lat: number;
          lng: number;
          accuracy_m: number | null;
          battery_pct: number | null;
          network: string | null;
          recorded_at: Date;
        }>`
        SELECT ST_Y(location::geometry) AS lat, ST_X(location::geometry) AS lng, accuracy_m, battery_pct, network, recorded_at
        FROM location_points WHERE sos_event_id = ${id} ORDER BY recorded_at DESC LIMIT 30
      `.execute(db)
      : null;

    const guardiansP = sql<{
      number: number;
      relation: string | null;
      phone: string | null;
      sms: 'queued' | 'sent' | 'delivered' | 'failed' | null;
      push: 'queued' | 'sent' | 'delivered' | 'failed' | null;
      opened_at: Date | null;
      responding_at: Date | null;
    }>`
      SELECT ${GUARDIAN_NUMBER} AS number, g.relation, g.phone,
        (SELECT a.status FROM alerts a WHERE a.sos_event_id = ${id} AND a.guardian_id = g.id
           AND a.channel IN ('sms', 'sim_sms') ORDER BY a.created_at DESC LIMIT 1) AS sms,
        (SELECT a.status FROM alerts a WHERE a.sos_event_id = ${id} AND a.guardian_id = g.id
           AND a.channel = 'push' ORDER BY a.created_at DESC LIMIT 1) AS push,
        (SELECT min(l.opened_at) FROM guardian_links l WHERE l.sos_event_id = ${id} AND l.guardian_id = g.id) AS opened_at,
        (SELECT min(l.responding_at) FROM guardian_links l WHERE l.sos_event_id = ${id} AND l.guardian_id = g.id) AS responding_at
      FROM guardians g
      WHERE g.user_id = (SELECT user_id FROM sos_events WHERE id = ${id})
        AND (g.invite_status = 'accepted'
             OR EXISTS (SELECT 1 FROM alerts a WHERE a.sos_event_id = ${id} AND a.guardian_id = g.id))
      ORDER BY number
    `.execute(db);

    const clipsP = db
      .selectFrom('media_clips')
      .select((eb) => eb.fn.countAll<string>().as('n'))
      .where('sos_event_id', '=', id)
      .where('deleted_at', 'is', null)
      .executeTakeFirstOrThrow();

    // Timeline: what the system and guardians did, then what operators did.
    const timeline: CcTimelineEntry[] = [
      { at: new Date(row.started_at), source: 'system', text: `SOS started (${row.trigger})` },
    ];
    const alertsP = sql<{
      number: number | null;
      channel: string;
      type: string;
      status: string;
      created_at: Date;
      relation: string | null;
      phone: string | null;
    }>`
      SELECT ${GUARDIAN_NUMBER} AS number, g.relation, g.phone, a.channel, a.type, a.status, a.created_at
      FROM alerts a LEFT JOIN guardians g ON g.id = a.guardian_id
      WHERE a.sos_event_id = ${id} ORDER BY a.created_at
    `.execute(db);
    const eventsP = db
      .selectFrom('cc_case_events as e')
      .leftJoin('cc_operators as o', 'o.id', 'e.operator_id')
      .select(['e.id', 'e.kind', 'e.outcome', 'e.body', 'e.created_at', 'o.name as operator'])
      .where('e.sos_event_id', '=', id)
      .orderBy('e.created_at')
      .execute();
    const [sos, ptsRes, guardiansRes, clips, alertsRes, events] = await Promise.all([
      sosP,
      ptsP,
      guardiansP,
      clipsP,
      alertsP,
      eventsP,
    ]);
    const guardians = guardiansRes.rows;
    const alertRows = alertsRes.rows;
    const pts = ptsRes?.rows ?? [];
    const location = pts[0]
      ? {
          lat: pts[0].lat,
          lng: pts[0].lng,
          accuracyM: pts[0].accuracy_m,
          at: pts[0].recorded_at,
          battery: pts[0].battery_pct,
          network: pts[0].network,
          trail: pts.map((p) => ({ lat: p.lat, lng: p.lng, at: p.recorded_at })).reverse(),
        }
      : null;

    for (const a of alertRows) {
      const who = a.number
        ? guardianLabel({ number: a.number, relation: a.relation, phone: a.phone })
        : 'a guardian';
      timeline.push({
        at: new Date(a.created_at),
        source: 'system',
        text: `${a.type.replace(/_/g, ' ')} alert by ${a.channel === 'push' ? 'push' : 'SMS'} to ${who}: ${a.status}`,
      });
    }
    for (const g of guardians) {
      const who = guardianLabel(g);
      if (g.opened_at)
        timeline.push({
          at: new Date(g.opened_at),
          source: 'guardian',
          text: `${who} opened the live link`,
        });
      if (g.responding_at)
        timeline.push({
          at: new Date(g.responding_at),
          source: 'guardian',
          text: `${who} is responding`,
        });
    }
    if (sos.lost_contact_at)
      timeline.push({
        at: new Date(sos.lost_contact_at),
        source: 'system',
        text: 'Phone went silent (lost contact)',
      });
    if (sos.no_response_alerted_at) {
      timeline.push({
        at: new Date(sos.no_response_alerted_at),
        source: 'system',
        text: 'No guardian responded: alerts re-sent and the user was helped to call 112',
      });
    }
    if (sos.ended_at) {
      timeline.push({
        at: new Date(sos.ended_at),
        source: 'system',
        text:
          row.status === 'cancelled' ? 'SOS cancelled by the user' : 'SOS ended (user marked safe)',
      });
    }
    const notes: { id: string; at: Date; operator: string | null; body: string }[] = [];
    for (const e of events) {
      const by = e.operator ?? 'an operator';
      const at = new Date(e.created_at);
      if (e.kind === 'claimed')
        timeline.push({ at, source: 'operator', text: `${by} took this case` });
      else if (e.kind === 'released')
        timeline.push({ at, source: 'operator', text: `${by} released this case` });
      else if (e.kind === 'note') {
        timeline.push({ at, source: 'operator', text: `${by} added a note` });
        notes.push({ id: e.id, at, operator: e.operator, body: e.body ?? '' });
      } else if (e.kind === 'closed') {
        timeline.push({
          at,
          source: 'operator',
          text: `${by} closed the case: ${e.outcome?.replace(/_/g, ' ')}. ${e.body ?? ''}`,
        });
      } else
        timeline.push({ at, source: 'operator', text: `${by} reopened the case: ${e.body ?? ''}` });
    }
    timeline.sort((a, b) => a.at.getTime() - b.at.getTime());

    return {
      ...summary,
      user: { name: sos.name, phone: maskPhone(row.phone) },
      endReason: sos.end_reason,
      location,
      guardianList: guardians.map((g) => ({
        label: guardianLabel(g),
        sms: g.sms,
        push: g.push === 'delivered' ? 'sent' : g.push,
        openedAt: g.opened_at,
        respondingAt: g.responding_at,
      })),
      audio: { clips: Number(clips.n) },
      notes,
      timeline,
    };
  }

  private async lockedOpenCase(trx: Transaction<Database>, id: string) {
    const sos = await trx
      .selectFrom('sos_events')
      .select(['id'])
      .where('id', '=', id)
      .forUpdate()
      .executeTakeFirst();
    if (!sos) throw new NotFoundException('SOS not found');
  }

  private async state(trx: Transaction<Database>, id: string) {
    const last = await trx
      .selectFrom('cc_case_events')
      .select(['kind', 'operator_id'])
      .where('sos_event_id', '=', id)
      .where('kind', 'in', ['claimed', 'released', 'closed', 'reopened'])
      .orderBy('created_at', 'desc')
      .execute();
    const closed =
      last.find((e) => e.kind === 'closed' || e.kind === 'reopened')?.kind === 'closed';
    const owner = last.find(
      (e) => e.kind === 'claimed' || e.kind === 'released' || e.kind === 'closed',
    );
    return { closed, ownerId: owner?.kind === 'claimed' ? owner.operator_id : null };
  }

  async claim(op: AuthedOperator, id: string): Promise<void> {
    let firstClaim = false;
    await this.database.db.transaction().execute(async (trx) => {
      await this.lockedOpenCase(trx, id);
      const s = await this.state(trx, id);
      if (s.closed) throw new ConflictException('This case is closed. Reopen it first.');
      if (s.ownerId === op.id) return;
      if (s.ownerId && op.role !== 'supervisor') {
        throw new ConflictException('Another operator already has this case');
      }
      const before = await trx
        .selectFrom('cc_case_events')
        .select('id')
        .where('sos_event_id', '=', id)
        .where('kind', '=', 'claimed')
        .limit(1)
        .executeTakeFirst();
      firstClaim = !before;
      await trx
        .insertInto('cc_case_events')
        .values({
          sos_event_id: id,
          operator_id: op.id,
          kind: 'claimed',
          outcome: null,
          body: null,
        })
        .execute();
    });
    // Only the first time someone takes the case: no repeat messages on a hand-over.
    if (firstClaim) {
      await this.messages.notifyCase(id, {
        user: [
          'The help desk has seen your SOS',
          'A Sarthi Rakshak operator is following your alert. If you are in danger, call 112.',
        ],
        guardians: [
          'The help desk has seen the SOS',
          'A Sarthi Rakshak operator is following the alert. If you cannot reach them, call 112.',
        ],
      });
    }
  }

  async release(op: AuthedOperator, id: string): Promise<void> {
    await this.database.db.transaction().execute(async (trx) => {
      await this.lockedOpenCase(trx, id);
      const s = await this.state(trx, id);
      if (!s.ownerId) return;
      if (s.ownerId !== op.id && op.role !== 'supervisor') {
        throw new ConflictException(
          'Only the operator who has this case (or a supervisor) can release it',
        );
      }
      await trx
        .insertInto('cc_case_events')
        .values({
          sos_event_id: id,
          operator_id: op.id,
          kind: 'released',
          outcome: null,
          body: null,
        })
        .execute();
    });
  }

  async addNote(op: AuthedOperator, id: string, body: string): Promise<void> {
    await this.database.db.transaction().execute(async (trx) => {
      await this.lockedOpenCase(trx, id);
      await trx
        .insertInto('cc_case_events')
        .values({ sos_event_id: id, operator_id: op.id, kind: 'note', outcome: null, body })
        .execute();
    });
  }

  /** A closure is a new row. The SOS record itself is never changed (rule 5). */
  async close(op: AuthedOperator, id: string, outcome: CcOutcome, summary: string): Promise<void> {
    await this.database.db.transaction().execute(async (trx) => {
      await this.lockedOpenCase(trx, id);
      const s = await this.state(trx, id);
      if (s.closed) throw new ConflictException('This case is already closed');
      if (s.ownerId && s.ownerId !== op.id && op.role !== 'supervisor') {
        throw new ConflictException('Another operator has this case. A supervisor can close it.');
      }
      // Closing a case does not stop an SOS, so it cannot be closed while the user's SOS runs.
      const sos = await trx
        .selectFrom('sos_events')
        .select('status')
        .where('id', '=', id)
        .executeTakeFirstOrThrow();
      if (sos.status === 'active') {
        throw new ConflictException(
          'This SOS is still running. A case can be closed only after the SOS has ended.',
        );
      }
      await trx
        .insertInto('cc_case_events')
        .values({ sos_event_id: id, operator_id: op.id, kind: 'closed', outcome, body: summary })
        .execute();
    });
    await this.messages.notifyCase(id, {
      user: [
        'Your SOS case was closed',
        'The help desk closed your case. If you still need help, call 112.',
      ],
      guardians: [
        'The SOS case was closed',
        'The help desk closed the case. If you are still worried, call 112.',
      ],
    });
  }

  async reopen(op: AuthedOperator, id: string, reason: string): Promise<void> {
    await this.database.db.transaction().execute(async (trx) => {
      await this.lockedOpenCase(trx, id);
      const s = await this.state(trx, id);
      if (!s.closed) throw new BadRequestException('This case is not closed');
      await trx
        .insertInto('cc_case_events')
        .values({
          sos_event_id: id,
          operator_id: op.id,
          kind: 'reopened',
          outcome: null,
          body: reason,
        })
        .execute();
    });
  }
}
