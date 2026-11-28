import {
  Body,
  Controller,
  Get,
  HttpCode,
  Injectable,
  Param,
  ParseUUIDPipe,
  Post,
  Req,
} from '@nestjs/common';
import { sql } from 'kysely';
import { z } from 'zod';
import { DatabaseService } from '../../database/database.module';
import { appError, parseAppBody, type AppRequest } from '../common/app-http';
import { AppSettings } from '../common/app-settings';
import { AppRateLimiter } from '../common/rate-limit';
import { OutgoingMessages } from '../messages/outgoing-messages';
import { Phase4Gate } from '../phase4/common';

const uuid = new ParseUUIDPipe({ exceptionFactory: () => appError.notFound('Not found.') });

export const MEETING_NOTICE =
  'Safe Meetings tells your accepted guardians that you are meeting someone, and tells them if you do not check in by the time you set. ' +
  'It is a reminder and an alert, not a 24/7 monitoring service. If you are in danger, use SOS or call 112.';

const createBody = z.object({
  id: z.uuid(),
  title: z.string().trim().min(2, { error: 'Give the meeting a short name' }).max(80),
  placeLabel: z.string().trim().max(120).nullish(),
  meetAt: z.iso.datetime({ offset: true }),
  checkInBy: z.iso.datetime({ offset: true }),
  notifyGuardians: z.boolean().default(true),
});

interface MeetingRow {
  id: string;
  title: string;
  place_label: string | null;
  meet_at: Date;
  check_in_by: Date;
  status: string;
  notify_guardians: boolean;
  shared_at: Date | null;
  checked_in_at: Date | null;
  missed_alerted_at: Date | null;
}

const out = (m: MeetingRow) => ({
  id: m.id,
  title: m.title,
  placeLabel: m.place_label,
  meetAt: m.meet_at.toISOString(),
  checkInBy: m.check_in_by.toISOString(),
  status: m.status,
  notifyGuardians: m.notify_guardians,
  checkedInAt: m.checked_in_at ? m.checked_in_at.toISOString() : null,
});

const clock = (d: Date) =>
  new Intl.DateTimeFormat('en-IN', {
    timeZone: 'Asia/Kolkata',
    hour: 'numeric',
    minute: '2-digit',
    day: 'numeric',
    month: 'short',
  }).format(d);

@Injectable()
export class MeetingsService {
  constructor(
    private readonly database: DatabaseService,
    private readonly settings: AppSettings,
    private readonly gate: Phase4Gate,
    private readonly messages: OutgoingMessages,
  ) {}

  private get db() {
    return this.database.db;
  }

  private async guardians(userId: string) {
    const r = await sql<{ id: string; phone: string }>`
      SELECT id, phone FROM guardians
       WHERE user_id = ${userId} AND invite_status = 'accepted' AND phone IS NOT NULL`.execute(
      this.db,
    );
    return r.rows;
  }

  private async name(userId: string): Promise<string> {
    const r = await sql<{
      name: string | null;
    }>`SELECT name FROM users WHERE id = ${userId}`.execute(this.db);
    return r.rows[0]?.name?.trim() || 'Your contact';
  }

  async list(userId: string) {
    await this.gate.require('feature.safe_meetings');
    const r = await sql<MeetingRow>`
      SELECT * FROM safe_meetings WHERE user_id = ${userId} ORDER BY meet_at DESC LIMIT 50`.execute(
      this.db,
    );
    return {
      notice: MEETING_NOTICE,
      graceMinutes: await this.settings.get('meeting.grace_minutes'),
      items: r.rows.map(out),
    };
  }

  async create(userId: string, input: z.infer<typeof createBody>) {
    await this.gate.require('feature.safe_meetings');
    const same =
      await sql<MeetingRow>`SELECT * FROM safe_meetings WHERE id = ${input.id} AND user_id = ${userId}`.execute(
        this.db,
      );
    if (same.rows[0]) return out(same.rows[0]);
    const meetAt = new Date(input.meetAt);
    const checkInBy = new Date(input.checkInBy);
    if (checkInBy.getTime() <= meetAt.getTime())
      throw appError.invalidInput('Check-in time must be after the meeting time.');
    if (checkInBy.getTime() <= Date.now())
      throw appError.invalidInput('Check-in time must be in the future.');
    if (checkInBy.getTime() - Date.now() > 3 * 24 * 3600_000)
      throw appError.invalidInput('Choose a time within the next 3 days.');
    const open = await sql<{ n: string }>`
      SELECT count(*) AS n FROM safe_meetings WHERE user_id = ${userId} AND status = 'scheduled'`.execute(
      this.db,
    );
    if (Number(open.rows[0].n) >= 5)
      throw appError.limitReached('You can have 5 upcoming meetings at a time.');
    const row = await sql<MeetingRow>`
      INSERT INTO safe_meetings (id, user_id, title, place_label, meet_at, check_in_by, notify_guardians)
      VALUES (${input.id}, ${userId}, ${input.title}, ${input.placeLabel ?? null}, ${meetAt}, ${checkInBy}, ${input.notifyGuardians})
      RETURNING *`.execute(this.db);
    const m = row.rows[0];
    if (input.notifyGuardians) {
      const who = await this.name(userId);
      const place = m.place_label ? ` at ${m.place_label}` : '';
      for (const g of await this.guardians(userId)) {
        // "journey_started" is the nearest existing alert type for a plan shared in advance.
        await this.messages.sendSms(g.phone, {
          guardianId: g.id,
          kind: 'journey_started',
          text: `${who} has shared a meeting${place} on ${clock(m.meet_at)}. You will be told if they do not check in by ${clock(m.check_in_by)}.`,
        });
      }
      await sql`UPDATE safe_meetings SET shared_at = now() WHERE id = ${m.id}`.execute(this.db);
    }
    return out(m);
  }

  private async mine(userId: string, id: string) {
    const r =
      await sql<MeetingRow>`SELECT * FROM safe_meetings WHERE id = ${id} AND user_id = ${userId}`.execute(
        this.db,
      );
    if (!r.rows[0]) throw appError.notFound('Meeting not found.');
    return r.rows[0];
  }

  async checkIn(userId: string, id: string) {
    await this.gate.require('feature.safe_meetings');
    const m = await this.mine(userId, id);
    if (m.status === 'checked_in') return out(m);
    if (m.status === 'cancelled') throw appError.conflict('This meeting was cancelled.');
    const wasMissed = m.status === 'missed';
    const r = await sql<MeetingRow>`
      UPDATE safe_meetings SET status = 'checked_in', checked_in_at = now()
       WHERE id = ${id} AND status IN ('scheduled', 'missed') RETURNING *`.execute(this.db);
    // Guardians were already told it was missed: tell them the person is fine.
    if (wasMissed && m.notify_guardians) {
      const who = await this.name(userId);
      for (const g of await this.guardians(userId)) {
        await this.messages.sendSms(g.phone, {
          guardianId: g.id,
          kind: 'safe',
          text: `${who} has now checked in and says they are safe.`,
        });
      }
    }
    return out(r.rows[0]);
  }

  async cancel(userId: string, id: string) {
    await this.gate.require('feature.safe_meetings');
    const m = await this.mine(userId, id);
    if (m.status !== 'scheduled') return out(m);
    const r =
      await sql<MeetingRow>`UPDATE safe_meetings SET status = 'cancelled' WHERE id = ${id} RETURNING *`.execute(
        this.db,
      );
    return out(r.rows[0]);
  }

  /** Every 30 s (with the other safety timers): meetings not checked in after the grace time. Safe to run twice. */
  async sweep(): Promise<void> {
    const grace = await this.settings.get('meeting.grace_minutes');
    const due = await sql<MeetingRow & { user_id: string }>`
      UPDATE safe_meetings SET status = 'missed', missed_alerted_at = now()
       WHERE status = 'scheduled' AND check_in_by + make_interval(mins => ${grace}) <= now()
       RETURNING *`.execute(this.db);
    for (const m of due.rows) {
      const who = await this.name(m.user_id);
      const place = m.place_label ? ` at ${m.place_label}` : '';
      if (m.notify_guardians) {
        for (const g of await this.guardians(m.user_id)) {
          await this.messages.sendSms(g.phone, {
            guardianId: g.id,
            kind: 'checkin_no_reply',
            text: `${who} did not check in after their meeting${place} (expected by ${clock(m.check_in_by)}). Please try to call them. If you are worried, call 112.`,
          });
        }
      }
      await this.messages.notifyUser(
        m.user_id,
        'checkin_no_reply',
        'You missed your check-in',
        'Your guardians were told. Open the app and tap "I am safe" if you are fine.',
        { meetingId: m.id },
      );
    }
  }

  /** Counts only: admins never see names or places of meetings. */
  async adminSummary() {
    const r = await sql<{ status: string; n: string }>`
      SELECT status, count(*) AS n FROM safe_meetings GROUP BY status`.execute(this.db);
    const counts = Object.fromEntries(r.rows.map((x) => [x.status, Number(x.n)]));
    return {
      scheduled: counts.scheduled ?? 0,
      checkedIn: counts.checked_in ?? 0,
      missed: counts.missed ?? 0,
      cancelled: counts.cancelled ?? 0,
    };
  }
}

@Controller('v1')
export class MeetingsController {
  constructor(
    private readonly service: MeetingsService,
    private readonly limiter: AppRateLimiter,
  ) {}

  @Get('safe-meetings')
  list(@Req() req: AppRequest) {
    return this.service.list(req.user!.id);
  }

  @Post('safe-meetings')
  @HttpCode(200)
  async create(@Req() req: AppRequest, @Body() body: unknown) {
    await this.limiter.check(`meeting-create:${req.user!.id}`, 20, 3600);
    return this.service.create(req.user!.id, parseAppBody(createBody, body));
  }

  @Post('safe-meetings/:id/check-in')
  @HttpCode(200)
  checkIn(@Req() req: AppRequest, @Param('id', uuid) id: string) {
    return this.service.checkIn(req.user!.id, id);
  }

  @Post('safe-meetings/:id/cancel')
  @HttpCode(200)
  cancel(@Req() req: AppRequest, @Param('id', uuid) id: string) {
    return this.service.cancel(req.user!.id, id);
  }
}
