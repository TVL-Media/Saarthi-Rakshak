import { Inject, Injectable, Logger, type OnModuleInit } from '@nestjs/common';
import { sql } from 'kysely';
import { ENV } from '../../config/env.module';
import type { Env } from '../../config/env.schema';
import { DatabaseService } from '../../database/database.module';
import type { AlertsTable } from '../../database/types';
import { maskPhone } from '../../users/phone';
import { DevOutbox } from '../alerts/dev-outbox';
import { PushSender, type PushMessage, type PushType } from '../alerts/push-sender';
import { SmsProviders } from '../alerts/sms-providers';
import { JobHandlers, JobQueue } from '../jobs/job-queue';
import { MAX_SMS_ATTEMPTS } from '../../alerts/alerts.constants';

export type SmsKind = AlertsTable['type'];

export interface OutgoingSms {
  /** Which guardian it is for (the number is read from the guardian when sending). */
  guardianId: string;
  kind: SmsKind;
  text: string;
  sosId?: string | null;
  journeyId?: string | null;
}

/** Push title for a guardian who also has the app (the body is the SMS text). */
const GUARDIAN_PUSH_TITLE: Record<SmsKind, string> = {
  sos: 'SOS alert',
  sos_link: 'SOS: live location',
  resend: 'SOS alert (no one has responded yet)',
  lost_contact: 'Lost contact',
  back_online: 'Back online',
  checkin_no_reply: 'No reply to a safety check',
  safe: 'Safe now',
  cancelled: 'SOS cancelled',
  invite: 'Guardian invite',
  test: 'Test alert',
  journey_started: 'Journey started',
  journey_arrived: 'Reached safely',
  journey_ended: 'Journey ended',
};

/** When each try happens after the one before failed. */
interface Step {
  provider: 'main' | 'backup';
  delayMs: number;
}
// Cut to MAX_SMS_ATTEMPTS (the one number the admin Alert Log also reads).
const WITH_BACKUP: Step[] = [
  { provider: 'main', delayMs: 0 },
  { provider: 'backup', delayMs: 0 },
  { provider: 'main', delayMs: 30_000 },
  { provider: 'backup', delayMs: 120_000 },
].slice(0, MAX_SMS_ATTEMPTS) as Step[];
const MAIN_ONLY: Step[] = [
  { provider: 'main', delayMs: 0 },
  { provider: 'main', delayMs: 30_000 },
  { provider: 'main', delayMs: 120_000 },
].slice(0, MAX_SMS_ATTEMPTS) as Step[];

/** An alert still "queued" this long after it was made is put on the queue again. */
export const STUCK_ALERT_MINUTES = 5;

/**
 * Messages to guardians (SMS) and to the user's own phone (push). Every SMS is an `alerts` row per
 * try and a background job, MAX_SMS_ATTEMPTS tries: main → backup → main after 30 s
 * (without a backup provider: main, again after 30 s and 2 min).
 */
@Injectable()
export class OutgoingMessages implements OnModuleInit {
  private readonly logger = new Logger('Messages');
  /** Automated tests only: every SMS asked for since the server started. */
  readonly sent: OutgoingSms[] = [];
  /** Automated tests only: every push asked for. */
  readonly pushed: (PushMessage & { userId: string })[] = [];

  constructor(
    private readonly database: DatabaseService,
    private readonly jobs: JobQueue,
    private readonly handlers: JobHandlers,
    private readonly providers: SmsProviders,
    private readonly push: PushSender,
    private readonly outbox: DevOutbox,
    @Inject(ENV) private readonly env: Env,
  ) {}

  onModuleInit(): void {
    this.handlers.register('sms', (data) => this.processSms(String(data.alertId)));
    this.handlers.register('push', (data) => this.processPush(data));
  }

  /**
   * Saves the alert and queues it. Never throws for a queue problem: the sweep re-queues it.
   * A guardian whose number is also an app account gets the same message as a push too.
   */
  async sendSms(phone: string, sms: OutgoingSms): Promise<void> {
    if (this.env.NODE_ENV === 'test') this.sent.push(sms);
    const alert = await this.database.db
      .insertInto('alerts')
      .values({
        guardian_id: sms.guardianId,
        sos_event_id: sms.sosId ?? null,
        journey_id: sms.journeyId ?? null,
        channel: 'sms',
        provider: 'main',
        type: sms.kind,
        attempt: 1,
        body: sms.text,
      })
      .returning('id')
      .executeTakeFirstOrThrow();
    await this.queueSms(alert.id, 0);
    await this.pushToGuardianApp(phone, sms);
  }

  /**
   * Extra to the SMS, never instead of it: a push to the app account with the guardian's number
   * (numbers are checked by OTP, so it is the same person the SMS goes to). Tapping it opens the
   * link from the SMS. A problem here never stops the SMS.
   */
  private async pushToGuardianApp(phone: string, sms: OutgoingSms): Promise<void> {
    try {
      const account = await this.database.db
        .selectFrom('users')
        .select('id')
        .where('phone', '=', phone)
        .where('status', '=', 'active')
        .executeTakeFirst();
      if (!account) return;
      const url = /https?:\/\/\S+/.exec(sms.text)?.[0];
      await this.notifyUser(account.id, 'guardian_alert', GUARDIAN_PUSH_TITLE[sms.kind], sms.text, {
        kind: sms.kind,
        ...(url ? { url } : {}),
      });
    } catch (err) {
      this.logger.error(`Guardian push skipped: ${(err as Error).message}`);
    }
  }

  /**
   * Tells the user (and guardians who have the app) what the Command Centre did with an SOS case.
   * Push only; a problem here never stops the operator's action. Practice (TEST) SOS are skipped.
   */
  async notifyCase(sosId: string, text: { user: [string, string]; guardians: [string, string] }) {
    try {
      const sos = await this.database.db
        .selectFrom('sos_events')
        .select(['user_id', 'is_test'])
        .where('id', '=', sosId)
        .executeTakeFirst();
      if (!sos?.user_id || sos.is_test) return;
      await this.notifyUser(sos.user_id, 'case_update', text.user[0], text.user[1], { sosId });
      const guardians = await this.database.db
        .selectFrom('guardian_links as l')
        .innerJoin('guardians as g', 'g.id', 'l.guardian_id')
        .innerJoin('users as u', 'u.phone', 'g.phone')
        .select('u.id')
        .where('l.sos_event_id', '=', sosId)
        .where('u.status', '=', 'active')
        .execute();
      for (const g of guardians) {
        await this.notifyUser(g.id, 'case_update', text.guardians[0], text.guardians[1], { sosId });
      }
    } catch (err) {
      this.logger.error(`Case update push skipped: ${(err as Error).message}`);
    }
  }

  /** A push notification to the user's newest phone. */
  async notifyUser(
    userId: string,
    type: PushType,
    title: string,
    body: string,
    data: Record<string, string> = {},
  ): Promise<void> {
    if (this.env.NODE_ENV === 'test') this.pushed.push({ userId, type, title, body, data });
    try {
      await this.jobs.add('push', { userId, type, title, body, data });
    } catch (err) {
      this.logger.error(`Push not queued: ${(err as Error).message}`);
    }
  }

  /** Re-queues alerts that never got onto the queue (e.g. Redis was down). Run by the sweep. */
  async requeueStuck(): Promise<number> {
    const stuck = await this.database.db
      .selectFrom('alerts')
      .select('id')
      .where('status', '=', 'queued')
      .where('channel', '=', 'sms')
      .where('body', 'is not', null)
      .where('created_at', '<', sql<Date>`now() - make_interval(mins => ${STUCK_ALERT_MINUTES})`)
      .limit(200)
      .execute();
    for (const a of stuck) await this.queueSms(a.id, 0);
    return stuck.length;
  }

  private async queueSms(alertId: string, delayMs: number): Promise<void> {
    try {
      await this.jobs.add('sms', { alertId }, { delayMs, jobId: `sms-${alertId}` });
    } catch (err) {
      this.logger.error(`SMS ${alertId} not queued yet: ${(err as Error).message}`);
    }
  }

  /** Sends one try of one SMS. */
  async processSms(alertId: string): Promise<void> {
    const db = this.database.db;
    const alert = await db
      .selectFrom('alerts as a')
      .leftJoin('guardians as g', 'g.id', 'a.guardian_id')
      .select([
        'a.id',
        'a.status',
        'a.body',
        'a.provider',
        'a.attempt',
        'a.type',
        'a.guardian_id',
        'a.sos_event_id',
        'a.journey_id',
        'g.phone',
        'g.name as guardianName',
      ])
      .where('a.id', '=', alertId)
      .executeTakeFirst();
    if (!alert || alert.status !== 'queued' || !alert.body) return;

    if (!alert.phone) {
      await db
        .updateTable('alerts')
        .set({ status: 'failed', error: 'The guardian has no phone number any more.', body: null })
        .where('id', '=', alert.id)
        .execute();
      return;
    }

    const provider =
      alert.provider === 'backup' && this.providers.backup
        ? this.providers.backup
        : this.providers.main;
    try {
      const messageId = await provider.send(alert.phone, alert.body);
      await this.outbox.record(alert.phone, alert.guardianName, alert.type, alert.body);
      await db
        .updateTable('alerts')
        .set({
          status: 'sent',
          sent_at: sql<Date>`now()`,
          provider_message_id: messageId,
          body: null,
        })
        .where('id', '=', alert.id)
        .where('status', '=', 'queued')
        .execute();
    } catch (err) {
      const steps = this.providers.backup ? WITH_BACKUP : MAIN_ONLY;
      const next = steps[alert.attempt]; // attempt is 1-based: steps[attempt] is the next try
      const reason = ((err as Error).message || 'Provider error').slice(0, 300);
      this.logger.warn(
        `SMS try ${alert.attempt} (${alert.provider}) to ${maskPhone(alert.phone)} failed: ${reason}`,
      );

      let nextId: string | null = null;
      if (next) {
        const row = await db
          .insertInto('alerts')
          .values({
            guardian_id: alert.guardian_id,
            sos_event_id: alert.sos_event_id,
            journey_id: alert.journey_id,
            channel: 'sms',
            provider: next.provider,
            type: alert.type,
            attempt: alert.attempt + 1,
            body: alert.body,
          })
          .returning('id')
          .executeTakeFirstOrThrow();
        nextId = row.id;
      }
      await db
        .updateTable('alerts')
        .set({
          status: 'failed',
          sent_at: sql<Date>`now()`,
          error: next ? reason : `${reason} All tries failed.`,
          body: null,
        })
        .where('id', '=', alert.id)
        .execute();
      if (nextId && next) await this.queueSms(nextId, next.delayMs);
    }
  }

  private async processPush(data: Record<string, unknown>): Promise<void> {
    const userId = String(data.userId);
    const device = await this.database.db
      .selectFrom('devices')
      .select(['id', 'push_token'])
      .where('user_id', '=', userId)
      .where('push_token', 'is not', null)
      .orderBy('updated_at', 'desc')
      .limit(1)
      .executeTakeFirst();
    if (!device?.push_token) return; // notifications off or no phone yet

    const result = await this.push.send(device.push_token, {
      type: data.type as PushType,
      title: String(data.title),
      body: String(data.body),
      data: (data.data as Record<string, string> | undefined) ?? {},
    });
    if (result === 'invalid_token') {
      await this.database.db
        .updateTable('devices')
        .set({ push_token: null })
        .where('id', '=', device.id)
        .execute();
    }
  }
}
