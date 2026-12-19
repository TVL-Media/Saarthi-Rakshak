import {
  BadRequestException,
  ConflictException,
  Injectable,
  NotFoundException,
} from '@nestjs/common';
import { sql } from 'kysely';
import { DatabaseService } from '../database/database.module';
import type { AuthedOperator } from './cc';

@Injectable()
export class CcOpsService {
  constructor(private readonly database: DatabaseService) {}

  /** Own open shift, and the last handover waiting to be acknowledged. */
  async shiftState(op: AuthedOperator) {
    const db = this.database.db;
    const current = await db
      .selectFrom('cc_shifts')
      .select(['id', 'started_at'])
      .where('operator_id', '=', op.id)
      .where('ended_at', 'is', null)
      .executeTakeFirst();
    const pending = await db
      .selectFrom('cc_shifts as s')
      .innerJoin('cc_operators as o', 'o.id', 's.operator_id')
      .select(['s.id', 's.ended_at', 's.handover_note', 'o.name as from_name'])
      .where('s.ended_at', 'is not', null)
      .where('s.acknowledged_at', 'is', null)
      .where('s.operator_id', '<>', op.id)
      .orderBy('s.ended_at', 'desc')
      .limit(10)
      .execute();
    return {
      current: current ? { id: current.id, startedAt: current.started_at } : null,
      handovers: pending.map((h) => ({
        id: h.id,
        from: h.from_name,
        endedAt: h.ended_at,
        note: h.handover_note,
      })),
    };
  }

  async startShift(op: AuthedOperator): Promise<void> {
    const open = await this.database.db
      .selectFrom('cc_shifts')
      .select('id')
      .where('operator_id', '=', op.id)
      .where('ended_at', 'is', null)
      .executeTakeFirst();
    if (open) throw new ConflictException('Your shift is already running');
    await this.database.db.insertInto('cc_shifts').values({ operator_id: op.id }).execute();
  }

  /** Ending a shift needs a handover note. It lists the cases still open, for the next shift. */
  async endShift(op: AuthedOperator, note: string): Promise<void> {
    const open = await this.database.db
      .selectFrom('cc_shifts')
      .select('id')
      .where('operator_id', '=', op.id)
      .where('ended_at', 'is', null)
      .executeTakeFirst();
    if (!open) throw new BadRequestException('You have no shift running');
    await this.database.db
      .updateTable('cc_shifts')
      .set({ ended_at: new Date(), handover_note: note })
      .where('id', '=', open.id)
      .execute();
    // Cases this operator had taken go back to the queue.
    await sql`
      INSERT INTO cc_case_events (sos_event_id, operator_id, kind)
      SELECT x.sos_event_id, ${op.id}::uuid, 'released' FROM (
        SELECT DISTINCT ON (sos_event_id) sos_event_id, kind, operator_id
          FROM cc_case_events WHERE kind IN ('claimed', 'released', 'closed')
          ORDER BY sos_event_id, created_at DESC) x
      WHERE x.kind = 'claimed' AND x.operator_id = ${op.id}::uuid
    `.execute(this.database.db);
  }

  async acknowledge(op: AuthedOperator, shiftId: string): Promise<void> {
    const done = await this.database.db
      .updateTable('cc_shifts')
      .set({ acknowledged_by: op.id, acknowledged_at: new Date() })
      .where('id', '=', shiftId)
      .where('ended_at', 'is not', null)
      .where('acknowledged_at', 'is', null)
      .where('operator_id', '<>', op.id)
      .returning('id')
      .executeTakeFirst();
    if (!done) throw new NotFoundException('No such handover waiting');
  }

  /** Numbers for supervisors and auditors (last 7 days). Counts, never names. */
  async summary() {
    const { rows } = await sql<{
      closed: number;
      resolved: number;
      false_alarm: number;
      cancelled: number;
      called_112: number;
      unreachable: number;
      avg_first_action_seconds: number | null;
      avg_close_minutes: number | null;
      reopened: number;
    }>`
      WITH first_action AS (
        SELECT s.id, s.started_at, min(e.created_at) AS at
          FROM sos_events s JOIN cc_case_events e ON e.sos_event_id = s.id AND e.kind IN ('claimed', 'note', 'closed')
         WHERE s.started_at > now() - interval '7 days' AND NOT s.is_test GROUP BY s.id, s.started_at),
      closures AS (
        SELECT e.outcome, e.created_at, s.started_at FROM cc_case_events e JOIN sos_events s ON s.id = e.sos_event_id
         WHERE e.kind = 'closed' AND e.created_at > now() - interval '7 days' AND NOT s.is_test)
      SELECT (SELECT count(*) FROM closures)::int AS closed,
             (SELECT count(*) FROM closures WHERE outcome = 'resolved')::int AS resolved,
             (SELECT count(*) FROM closures WHERE outcome = 'false_alarm')::int AS false_alarm,
             (SELECT count(*) FROM closures WHERE outcome = 'cancelled')::int AS cancelled,
             (SELECT count(*) FROM closures WHERE outcome = 'called_112')::int AS called_112,
             (SELECT count(*) FROM closures WHERE outcome = 'unreachable')::int AS unreachable,
             (SELECT avg(extract(epoch FROM (at - started_at))) FROM first_action) AS avg_first_action_seconds,
             (SELECT avg(extract(epoch FROM (created_at - started_at)) / 60) FROM closures) AS avg_close_minutes,
             (SELECT count(*) FROM cc_case_events WHERE kind = 'reopened' AND created_at > now() - interval '7 days')::int AS reopened
    `.execute(this.database.db);
    const r = rows[0];
    return {
      days: 7,
      closed: r.closed,
      byOutcome: {
        resolved: r.resolved,
        false_alarm: r.false_alarm,
        cancelled: r.cancelled,
        called_112: r.called_112,
        unreachable: r.unreachable,
      },
      avgFirstActionSeconds:
        r.avg_first_action_seconds === null ? null : Math.round(Number(r.avg_first_action_seconds)),
      avgCloseMinutes:
        r.avg_close_minutes === null ? null : Math.round(Number(r.avg_close_minutes)),
      reopened: r.reopened,
    };
  }

  async auditPage(limit: number, before?: string) {
    let q = this.database.db
      .selectFrom('cc_audit_log as a')
      .leftJoin('cc_operators as o', 'o.id', 'a.operator_id')
      .select([
        'a.id',
        'a.action',
        'a.target_type',
        'a.target_id',
        'a.reason',
        'a.login_id',
        'a.created_at',
        'o.name as operator',
      ])
      .orderBy('a.id', 'desc')
      .limit(limit + 1);
    if (before) q = q.where('a.id', '<', before);
    const rows = await q.execute();
    const page = rows.slice(0, limit);
    // A case action points at an SOS: show its running number (CC-0001) beside the entry.
    const sosIds = [
      ...new Set(page.filter((r) => r.target_type === 'sos').map((r) => r.target_id)),
    ];
    const numbers = new Map<string, number>();
    if (sosIds.length > 0) {
      const found = await this.database.db
        .selectFrom('sos_events')
        .select(['id', sql<number>`case_no::int`.as('case_no')])
        .where('id', 'in', sosIds as string[])
        .execute();
      for (const f of found) numbers.set(f.id, f.case_no);
    }
    return {
      entries: page.map((r) => ({
        ...r,
        case_no: r.target_type === 'sos' && r.target_id ? (numbers.get(r.target_id) ?? null) : null,
      })),
      more: rows.length > limit,
    };
  }
}
