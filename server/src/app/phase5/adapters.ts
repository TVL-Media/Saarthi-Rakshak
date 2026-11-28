import { Inject, Injectable, Logger } from '@nestjs/common';
import { createConnection } from 'node:net';
import { sql } from 'kysely';
import { ENV } from '../../config/env.module';
import type { Env } from '../../config/env.schema';
import { DatabaseService } from '../../database/database.module';
import { appError } from '../common/app-http';
import { normaliseDomain } from './risk-engine';

// Adapters for outside services. Each one is real, but does nothing until its settings are in
// .env, and then says so plainly ("not set up"). None of them ever pretends to have worked.

@Injectable()
export class EmailSender {
  private readonly logger = new Logger('Email');
  constructor(@Inject(ENV) private readonly env: Env) {}

  get configured(): boolean {
    return Boolean(this.env.EMAIL_PROVIDER && this.env.EMAIL_API_KEY && this.env.EMAIL_FROM);
  }

  async send(
    to: string,
    subject: string,
    text: string,
  ): Promise<{ sent: boolean; reason?: string }> {
    if (!this.configured) return { sent: false, reason: 'not_configured' };
    try {
      const res = await fetch('https://api.resend.com/emails', {
        method: 'POST',
        headers: {
          Authorization: `Bearer ${this.env.EMAIL_API_KEY}`,
          'Content-Type': 'application/json',
        },
        body: JSON.stringify({ from: this.env.EMAIL_FROM, to: [to], subject, text }),
        signal: AbortSignal.timeout(10_000),
      });
      if (!res.ok) return { sent: false, reason: `provider_${res.status}` };
      return { sent: true };
    } catch (err) {
      this.logger.error(`Email not sent: ${(err as Error).message}`);
      return { sent: false, reason: 'provider_unreachable' };
    }
  }
}

@Injectable()
export class ThreatFeedService {
  private readonly logger = new Logger('ThreatFeed');
  constructor(
    @Inject(ENV) private readonly env: Env,
    private readonly database: DatabaseService,
  ) {}

  get configured(): boolean {
    return Boolean(this.env.THREAT_FEED_URL);
  }
  get name(): string {
    return this.env.THREAT_FEED_NAME ?? 'feed';
  }

  /** Reads domains from the feed. Plain text (one per line) or JSON {indicators:[...]}. */
  static parse(body: string): { indicator: string; category: string; confidence: number }[] {
    const out: { indicator: string; category: string; confidence: number }[] = [];
    const push = (raw: unknown, category = 'listed', confidence = 80) => {
      const d = typeof raw === 'string' ? normaliseDomain(raw) : null;
      if (d)
        out.push({
          indicator: d,
          category: category.slice(0, 40),
          confidence: Math.min(100, Math.max(1, Math.round(confidence))),
        });
    };
    const text = body.trim();
    if (text.startsWith('{') || text.startsWith('[')) {
      try {
        const json = JSON.parse(text) as { indicators?: unknown[] } | unknown[];
        const list = Array.isArray(json) ? json : (json.indicators ?? []);
        for (const item of list) {
          if (typeof item === 'string') push(item);
          else if (item && typeof item === 'object') {
            const i = item as { indicator?: unknown; category?: unknown; confidence?: unknown };
            push(
              i.indicator,
              typeof i.category === 'string' ? i.category : 'listed',
              typeof i.confidence === 'number' ? i.confidence : 80,
            );
          }
        }
      } catch {
        return [];
      }
    } else {
      for (const line of text.split(/\r?\n/)) {
        const l = line.trim();
        if (l && !l.startsWith('#')) push(l.split(/\s+/).pop());
      }
    }
    return out;
  }

  async sync(): Promise<{ ok: boolean; added: number; reason?: string }> {
    if (!this.configured) return { ok: false, added: 0, reason: 'not_configured' };
    let body: string;
    try {
      const res = await fetch(this.env.THREAT_FEED_URL!, {
        headers: this.env.THREAT_FEED_KEY
          ? { Authorization: `Bearer ${this.env.THREAT_FEED_KEY}` }
          : {},
        signal: AbortSignal.timeout(20_000),
      });
      if (!res.ok) return { ok: false, added: 0, reason: `feed_${res.status}` };
      body = (await res.text()).slice(0, 5_000_000);
    } catch (err) {
      this.logger.error(`Feed not read: ${(err as Error).message}`);
      return { ok: false, added: 0, reason: 'feed_unreachable' };
    }
    const items = ThreatFeedService.parse(body).slice(0, 20_000);
    let added = 0;
    for (const it of items) {
      const r = await sql`
        INSERT INTO threat_indicators (indicator, kind, category, confidence, source, expires_at)
        VALUES (${it.indicator}, 'domain', ${it.category}, ${it.confidence}, ${this.name}, now() + interval '30 days')
        ON CONFLICT (indicator, source) DO UPDATE SET confidence = EXCLUDED.confidence, expires_at = EXCLUDED.expires_at
        RETURNING id`.execute(this.database.db);
      added += r.rows.length;
    }
    return { ok: true, added };
  }
}

@Injectable()
export class DeepfakeChecker {
  constructor(@Inject(ENV) private readonly env: Env) {}

  get configured(): boolean {
    return Boolean(this.env.DEEPFAKE_API_URL);
  }

  /** The result is probabilistic: a score for a person to weigh, never a finding. */
  async check(
    sha256: string,
    mime: string,
  ): Promise<{ available: boolean; score?: number; label?: string; note: string }> {
    if (!this.configured) return { available: false, note: 'Media checking is not set up.' };
    try {
      const res = await fetch(this.env.DEEPFAKE_API_URL!, {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          ...(this.env.DEEPFAKE_API_KEY
            ? { Authorization: `Bearer ${this.env.DEEPFAKE_API_KEY}` }
            : {}),
        },
        body: JSON.stringify({ sha256, mime }),
        signal: AbortSignal.timeout(20_000),
      });
      if (!res.ok) return { available: false, note: 'The media-check service did not answer.' };
      const j = (await res.json()) as { score?: number; label?: string };
      return {
        available: true,
        score:
          typeof j.score === 'number' ? Math.min(100, Math.max(0, Math.round(j.score))) : undefined,
        label: typeof j.label === 'string' ? j.label.slice(0, 40) : undefined,
        note: 'This is an estimate. It can be wrong in both directions and is not proof.',
      };
    } catch {
      return { available: false, note: 'The media-check service could not be reached.' };
    }
  }
}

export type ScanResult =
  { status: 'clean' } | { status: 'infected'; name: string } | { status: 'unavailable' };

@Injectable()
export class UploadScanner {
  constructor(@Inject(ENV) private readonly env: Env) {}

  get configured(): boolean {
    return Boolean(this.env.CLAMAV_HOST);
  }
  get required(): boolean {
    return this.env.UPLOAD_SCAN === 'on';
  }

  /** Scans bytes with ClamAV (clamd INSTREAM). Anything that goes wrong is "unavailable", never "clean". */
  scan(data: Buffer): Promise<ScanResult> {
    if (!this.configured) return Promise.resolve({ status: 'unavailable' });
    return new Promise((resolve) => {
      const socket = createConnection({
        host: this.env.CLAMAV_HOST!,
        port: this.env.CLAMAV_PORT ?? 3310,
      });
      let reply = '';
      const done = (r: ScanResult) => {
        socket.destroy();
        resolve(r);
      };
      socket.setTimeout(15_000, () => done({ status: 'unavailable' }));
      socket.on('error', () => done({ status: 'unavailable' }));
      socket.on('data', (c) => (reply += c.toString()));
      socket.on('end', () => {
        const text = reply.replace(/\0/g, '').trim();
        if (/OK$/.test(text)) done({ status: 'clean' });
        else if (/FOUND$/.test(text))
          done({
            status: 'infected',
            name: text
              .replace(/^stream:\s*/, '')
              .replace(/\s*FOUND$/, '')
              .slice(0, 80),
          });
        else done({ status: 'unavailable' });
      });
      socket.on('connect', () => {
        socket.write('zINSTREAM\0');
        for (let i = 0; i < data.length; i += 65536) {
          const chunk = data.subarray(i, i + 65536);
          const len = Buffer.alloc(4);
          len.writeUInt32BE(chunk.length);
          socket.write(len);
          socket.write(chunk);
        }
        socket.write(Buffer.alloc(4));
      });
    });
  }

  /** For a code path that must not accept a bad file: refuses infected files, and unscanned ones when UPLOAD_SCAN=on. */
  async assertClean(data: Buffer): Promise<void> {
    if (!this.configured && !this.required) return;
    const r = await this.scan(data);
    if (r.status === 'infected')
      throw appError.invalidInput('This file was blocked because it may contain a virus.');
    if (r.status === 'unavailable' && this.required)
      throw appError.serviceUnavailable(
        'Files cannot be checked right now. Please try again later.',
      );
  }
}

/** What is and is not set up. Never contains a key. */
@Injectable()
export class IntegrationStatus {
  constructor(
    private readonly email: EmailSender,
    private readonly feed: ThreatFeedService,
    private readonly deepfake: DeepfakeChecker,
    private readonly scanner: UploadScanner,
  ) {}

  get() {
    return [
      {
        key: 'email',
        label: 'Email alerts',
        configured: this.email.configured,
        needs: 'EMAIL_PROVIDER, EMAIL_API_KEY, EMAIL_FROM',
      },
      {
        key: 'threat_feed',
        label: 'Threat feed (harmful websites)',
        configured: this.feed.configured,
        needs: 'THREAT_FEED_URL',
      },
      {
        key: 'deepfake',
        label: 'Media / deepfake check',
        configured: this.deepfake.configured,
        needs: 'DEEPFAKE_API_URL',
      },
      {
        key: 'upload_scan',
        label: 'Upload virus scan',
        configured: this.scanner.configured,
        needs: 'CLAMAV_HOST (and UPLOAD_SCAN=on to require it)',
      },
    ];
  }
}
