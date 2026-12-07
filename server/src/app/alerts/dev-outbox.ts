import { timingSafeEqual } from 'node:crypto';
import { Controller, Get, Header, Inject, Injectable, Logger, Query, Req } from '@nestjs/common';
import { ENV } from '../../config/env.module';
import type { Env } from '../../config/env.schema';
import { RedisService } from '../../redis/redis.module';
import { maskPhone } from '../../users/phone';
import { AppPublic } from '../auth/app-auth.decorators';
import { appError, type AppRequest } from '../common/app-http';
import { AppRateLimiter } from '../common/rate-limit';

/** How many messages the outbox keeps, and for how long. */
export const OUTBOX_SIZE = 200;
export const OUTBOX_DAYS = 3;
/** Outbox page loads per IP address per minute. */
export const OUTBOX_PAGE_LIMIT_PER_MINUTE = 30;

const KEY = 'dev:sms-outbox';

export interface OutboxEntry {
  at: string;
  /** Masked number, e.g. +91 98•• ••4521. */
  to: string;
  guardianName: string | null;
  kind: string;
  text: string;
}

const KIND_LABEL: Record<string, string> = {
  sos: 'SOS',
  sos_link: 'SOS link',
  resend: 'SOS again',
  lost_contact: 'Lost contact',
  back_online: 'Back online',
  checkin_no_reply: 'No check-in reply',
  safe: 'Safe now',
  cancelled: 'SOS cancelled',
  invite: 'Invite',
  test: 'Test',
  journey_started: 'Journey started',
  journey_arrived: 'Journey arrived',
  journey_ended: 'Journey ended',
};

const sameSecret = (a: string, b: string) => {
  const x = Buffer.from(a);
  const y = Buffer.from(b);
  return x.length === y.length && timingSafeEqual(x, y);
};

/**
 * Development only, until a real SMS company is connected: a copy of every SMS the log provider
 * "sent", so testers can open the links (invite, live map) from the outbox page. Off unless
 * DEV_OUTBOX_KEY is set; never in production (the server refuses to start with it set).
 */
@Injectable()
export class DevOutbox {
  private readonly logger = new Logger('SMS outbox');

  constructor(
    private readonly redis: RedisService,
    @Inject(ENV) private readonly env: Env,
  ) {}

  get enabled(): boolean {
    return !!this.env.DEV_OUTBOX_KEY && this.env.NODE_ENV !== 'production';
  }

  /** Best effort: a Redis problem never stops the SMS flow. */
  async record(phone: string, guardianName: string | null, kind: string, text: string) {
    if (!this.enabled) return;
    const entry: OutboxEntry = {
      at: new Date().toISOString(),
      to: maskPhone(phone) ?? '',
      guardianName,
      kind,
      text,
    };
    try {
      await this.redis.client
        .multi()
        .lpush(KEY, JSON.stringify(entry))
        .ltrim(KEY, 0, OUTBOX_SIZE - 1)
        .expire(KEY, OUTBOX_DAYS * 86_400)
        .exec();
    } catch (err) {
      this.logger.error(`Not saved: ${(err as Error).message}`);
    }
  }

  async list(): Promise<OutboxEntry[]> {
    const rows = await this.redis.client.lrange(KEY, 0, OUTBOX_SIZE - 1);
    return rows.map((r) => JSON.parse(r) as OutboxEntry);
  }

  keyMatches(key: string | undefined): boolean {
    return this.enabled && !!key && sameSecret(key, this.env.DEV_OUTBOX_KEY!);
  }
}

const escapeHtml = (s: string) =>
  s.replace(
    /[&<>"']/g,
    (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c]!,
  );

/** Escapes the text, then makes web links clickable. */
const withLinks = (text: string) =>
  escapeHtml(text).replace(
    /https?:\/\/[^\s<]+/g,
    (url) => `<a href="${url}" target="_blank" rel="noopener noreferrer">${url}</a>`,
  );

export function outboxPage(entries: OutboxEntry[]): string {
  const time = (iso: string) =>
    new Date(iso).toLocaleString('en-IN', {
      timeZone: 'Asia/Kolkata',
      day: '2-digit',
      month: 'short',
      hour: '2-digit',
      minute: '2-digit',
      second: '2-digit',
    });
  const rows = entries
    .map(
      (e) => `<tr>
  <td class="t">${escapeHtml(time(e.at))}</td>
  <td>${escapeHtml(e.to)}${e.guardianName ? `<div class="n">${escapeHtml(e.guardianName)}</div>` : ''}</td>
  <td><span class="k">${escapeHtml(KIND_LABEL[e.kind] ?? e.kind)}</span></td>
  <td>${withLinks(e.text)}</td>
</tr>`,
    )
    .join('\n');
  return `<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="robots" content="noindex">
<meta http-equiv="refresh" content="10">
<title>SMS outbox (development)</title>
<style>
  body { font: 14px/1.45 system-ui, sans-serif; margin: 24px; color: #1f2329; background: #fff; }
  h1 { font-size: 20px; margin: 0 0 4px; }
  .note { background: #fff7e6; border: 1px solid #ffd591; padding: 8px 12px; border-radius: 6px; margin: 8px 0 16px; }
  table { border-collapse: collapse; width: 100%; }
  th, td { text-align: left; vertical-align: top; padding: 8px; border-bottom: 1px solid #eee; }
  th { background: #fafafa; font-weight: 600; }
  td.t { white-space: nowrap; color: #555; }
  .n { color: #777; font-size: 12px; }
  .k { background: #f0f0f0; border-radius: 4px; padding: 1px 6px; white-space: nowrap; }
  a { color: #1677ff; word-break: break-all; }
  .empty { color: #777; padding: 24px 8px; }
</style>
</head>
<body>
<h1>SMS outbox</h1>
<div class="note">Development only. These messages were <b>not sent</b>: no SMS company is connected yet.
Open a link to see what the guardian would see. Newest first, last ${OUTBOX_DAYS} days. This page refreshes every 10 seconds.</div>
${
  entries.length
    ? `<table>
<thead><tr><th>Time (IST)</th><th>To</th><th>Type</th><th>Message</th></tr></thead>
<tbody>
${rows}
</tbody>
</table>`
    : '<div class="empty">No messages yet. Add a guardian, start a journey or press SOS in the app.</div>'
}
</body>
</html>`;
}

/** GET /dev/outbox?key=… — the outbox page. Not found unless the key matches. */
@AppPublic()
@Controller('dev/outbox')
export class DevOutboxController {
  constructor(
    private readonly outbox: DevOutbox,
    private readonly rateLimiter: AppRateLimiter,
  ) {}

  @Get()
  @Header('Content-Type', 'text/html; charset=utf-8')
  @Header('Cache-Control', 'no-store')
  async page(@Req() req: AppRequest, @Query('key') key: string | undefined): Promise<string> {
    if (!this.outbox.enabled) throw appError.notFound();
    await this.rateLimiter.check(
      `outbox-page:${req.ip ?? 'unknown'}`,
      OUTBOX_PAGE_LIMIT_PER_MINUTE,
      60,
    );
    if (!this.outbox.keyMatches(typeof key === 'string' ? key : undefined)) {
      throw appError.notFound();
    }
    return outboxPage(await this.outbox.list());
  }
}
