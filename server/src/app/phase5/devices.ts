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
import { createHash, randomInt } from 'node:crypto';
import { sql } from 'kysely';
import { z } from 'zod';
import { DatabaseService } from '../../database/database.module';
import { appError, parseAppBody, type AppRequest } from '../common/app-http';
import { AppSettings } from '../common/app-settings';
import { AppRateLimiter } from '../common/rate-limit';
import { OutgoingMessages } from '../messages/outgoing-messages';
import { Phase4Gate } from '../phase4/common';

const uuid = new ParseUUIDPipe({ exceptionFactory: () => appError.notFound('Not found.') });

export const PERMISSIONS = [
  'location',
  'background_location',
  'notifications',
  'usage_access',
  'vpn',
  'battery_optimization',
] as const;
const PERMISSION_LABELS: Record<(typeof PERMISSIONS)[number], string> = {
  location: 'Location',
  background_location: 'Location in the background',
  notifications: 'Notifications',
  usage_access: 'Usage access (screen time)',
  vpn: 'Website protection (VPN)',
  battery_optimization: 'Battery: allowed to run in the background',
};

type Platform = 'android' | 'ios';

/**
 * What each platform can really do. A feature that is not available on a platform is never shown
 * as active there. iOS screen time and website filtering need Apple's Family Controls and Network
 * Extension approval, which this app does not have, so they are listed as unavailable.
 */
export function capabilityMatrix(platform: Platform) {
  const android = platform === 'android';
  const apple = 'Needs Apple Family Controls approval, which is not in place.';
  return {
    sos: { available: true, note: null },
    safeMeetings: { available: true, note: null },
    childLocation: { available: true, note: null },
    aiMessageCheck: { available: true, note: null },
    screenTime: { available: android, note: android ? null : apple },
    gamingLimits: { available: android, note: android ? null : apple },
    websiteProtection: { available: android, note: android ? null : apple },
  };
}

const pairBody = z.object({
  code: z
    .string()
    .trim()
    .regex(/^\d{6}$/, { error: 'Enter the 6-digit code' }),
  id: z.uuid(),
  deviceKey: z.string().trim().min(8).max(100),
  platform: z.enum(['android', 'ios']),
  model: z.string().trim().max(80).nullish(),
  appVersion: z.string().trim().max(30).nullish(),
});
const reportBody = z.object({
  permissions: z.record(z.string(), z.enum(['granted', 'denied', 'restricted', 'unknown'])),
  appVersion: z.string().trim().max(30).nullish(),
});

const hash = (code: string) => createHash('sha256').update(`pair:${code}`).digest('hex');

interface DeviceRow {
  id: string;
  link_id: string;
  device_key: string;
  platform: Platform;
  model: string | null;
  app_version: string | null;
  status: string;
  paired_at: Date;
  last_seen_at: Date;
}

@Injectable()
export class DevicesService {
  constructor(
    private readonly database: DatabaseService,
    private readonly settings: AppSettings,
    private readonly gate: Phase4Gate,
    private readonly messages: OutgoingMessages,
  ) {}

  private get db() {
    return this.database.db;
  }

  async parentLink(parentId: string, linkId: string) {
    const r = await sql<{
      id: string;
      status: string;
      child_user_id: string | null;
      child_name: string;
    }>`
      SELECT id, status, child_user_id, child_name FROM child_links
       WHERE id = ${linkId} AND parent_user_id = ${parentId}`.execute(this.db);
    if (!r.rows[0]) throw appError.notFound('Link not found.');
    return r.rows[0];
  }

  async createCode(parentId: string, linkId: string) {
    await this.gate.require('feature.family_devices');
    const link = await this.parentLink(parentId, linkId);
    if (link.status !== 'active')
      throw appError.conflict('Your child must accept the family link first.');
    const minutes = await this.settings.get('pairing.code_minutes');
    // A new code replaces older unused ones for this link.
    await sql`DELETE FROM pairing_codes WHERE link_id = ${linkId} AND used_at IS NULL`.execute(
      this.db,
    );
    const code = String(randomInt(0, 1_000_000)).padStart(6, '0');
    const r = await sql<{ expires_at: Date }>`
      INSERT INTO pairing_codes (code_hash, link_id, created_by, expires_at)
      VALUES (${hash(code)}, ${linkId}, ${parentId}, now() + make_interval(mins => ${minutes}))
      RETURNING expires_at`.execute(this.db);
    return { code, expiresAt: r.rows[0].expires_at.toISOString(), minutes };
  }

  async pair(childId: string, input: z.infer<typeof pairBody>) {
    await this.gate.require('feature.family_devices');
    const code = await sql<{
      link_id: string;
      expires_at: Date;
      used_at: Date | null;
      created_by: string;
    }>`
      SELECT link_id, expires_at, used_at, created_by FROM pairing_codes WHERE code_hash = ${hash(input.code)}`.execute(
      this.db,
    );
    const c = code.rows[0];
    // The same message for every failure, so codes cannot be guessed one reason at a time.
    const bad = appError.invalidInput('That code did not work. Ask your parent for a new one.');
    if (!c || c.used_at || c.expires_at.getTime() < Date.now()) throw bad;
    const link = await sql<{ child_user_id: string | null; status: string }>`
      SELECT child_user_id, status FROM child_links WHERE id = ${c.link_id}`.execute(this.db);
    if (link.rows[0]?.status !== 'active' || link.rows[0].child_user_id !== childId) throw bad;
    const dev = await sql<DeviceRow>`
      INSERT INTO child_devices (id, link_id, device_key, platform, model, app_version)
      VALUES (${input.id}, ${c.link_id}, ${input.deviceKey}, ${input.platform}, ${input.model ?? null}, ${input.appVersion ?? null})
      ON CONFLICT (link_id, device_key) DO UPDATE
        SET status = 'active', revoked_at = NULL, platform = EXCLUDED.platform, model = EXCLUDED.model,
            app_version = EXCLUDED.app_version, last_seen_at = now()
      RETURNING *`.execute(this.db);
    await sql`UPDATE pairing_codes SET used_at = now() WHERE code_hash = ${hash(input.code)}`.execute(
      this.db,
    );
    await this.messages.notifyUser(
      c.created_by,
      'child_link',
      'Phone paired',
      'Your child’s phone was paired.',
      { deviceId: dev.rows[0].id },
    );
    return this.deviceOut(dev.rows[0], []);
  }

  private status(d: DeviceRow, offlineMin: number) {
    if (d.status === 'revoked') return 'revoked';
    return (Date.now() - d.last_seen_at.getTime()) / 60_000 > offlineMin ? 'offline' : 'online';
  }

  private deviceOut(
    d: DeviceRow,
    perms: { permission: string; status: string }[],
    offlineMin = 30,
  ) {
    const byName = new Map(perms.map((p) => [p.permission, p.status]));
    return {
      id: d.id,
      platform: d.platform,
      model: d.model,
      appVersion: d.app_version,
      status: this.status(d, offlineMin),
      pairedAt: d.paired_at.toISOString(),
      lastSeenAt: d.last_seen_at.toISOString(),
      capabilities: capabilityMatrix(d.platform),
      permissions: PERMISSIONS.map((p) => ({
        permission: p,
        label: PERMISSION_LABELS[p],
        status: byName.get(p) ?? 'unknown',
        // Reported as not available on this platform, so it is not shown as "off" or "on".
        applicable: !(
          d.platform === 'ios' &&
          (p === 'usage_access' || p === 'vpn' || p === 'battery_optimization')
        ),
      })),
    };
  }

  async forParent(parentId: string, linkId: string) {
    await this.gate.require('feature.family_devices');
    await this.parentLink(parentId, linkId);
    const offline = await this.settings.get('device.offline_minutes');
    const devs =
      await sql<DeviceRow>`SELECT * FROM child_devices WHERE link_id = ${linkId} ORDER BY paired_at DESC`.execute(
        this.db,
      );
    const perms = await sql<{ device_id: string; permission: string; status: string }>`
      SELECT p.device_id, p.permission, p.status FROM device_permissions p
        JOIN child_devices d ON d.id = p.device_id WHERE d.link_id = ${linkId}`.execute(this.db);
    const items = devs.rows.map((d) =>
      this.deviceOut(
        d,
        perms.rows.filter((p) => p.device_id === d.id),
        offline,
      ),
    );
    return {
      items,
      needsAttention: items
        .filter((d) => d.status !== 'revoked')
        .flatMap((d) => [
          ...(d.status === 'offline'
            ? [`${d.model ?? 'A phone'} has not been in touch for a while.`]
            : []),
          ...d.permissions
            .filter((p) => p.applicable && p.status !== 'granted' && p.status !== 'unknown')
            .map((p) => `${d.model ?? 'A phone'}: ${p.label} is ${p.status}.`),
        ]),
    };
  }

  async revoke(parentId: string, linkId: string, deviceId: string) {
    await this.gate.require('feature.family_devices');
    await this.parentLink(parentId, linkId);
    const r = await sql`UPDATE child_devices SET status = 'revoked', revoked_at = now()
                         WHERE id = ${deviceId} AND link_id = ${linkId} RETURNING id`.execute(
      this.db,
    );
    if (r.rows.length === 0) throw appError.notFound('Device not found.');
    return this.forParent(parentId, linkId);
  }

  private async childDevice(childId: string, deviceId: string) {
    const r = await sql<DeviceRow & { parent_user_id: string }>`
      SELECT d.*, l.parent_user_id FROM child_devices d JOIN child_links l ON l.id = d.link_id
       WHERE d.id = ${deviceId} AND l.child_user_id = ${childId} AND l.status = 'active'`.execute(
      this.db,
    );
    if (!r.rows[0]) throw appError.notFound('Device not found.');
    return r.rows[0];
  }

  /** Heartbeat: the phone says which permissions it has. Parents hear about a permission being lost. */
  async report(childId: string, deviceId: string, input: z.infer<typeof reportBody>) {
    await this.gate.require('feature.family_devices');
    const d = await this.childDevice(childId, deviceId);
    if (d.status === 'revoked') throw appError.notFound('Device not found.');
    const before = await sql<{ permission: string; status: string }>`
      SELECT permission, status FROM device_permissions WHERE device_id = ${deviceId}`.execute(
      this.db,
    );
    const old = new Map(before.rows.map((p) => [p.permission, p.status]));
    const lost: string[] = [];
    for (const [permission, status] of Object.entries(input.permissions)) {
      if (!(PERMISSIONS as readonly string[]).includes(permission)) continue;
      await sql`
        INSERT INTO device_permissions (device_id, permission, status) VALUES (${deviceId}, ${permission}, ${status})
        ON CONFLICT (device_id, permission) DO UPDATE SET status = EXCLUDED.status, updated_at = now()`.execute(
        this.db,
      );
      if (old.get(permission) === 'granted' && (status === 'denied' || status === 'restricted')) {
        lost.push(PERMISSION_LABELS[permission as (typeof PERMISSIONS)[number]]);
      }
    }
    await sql`UPDATE child_devices SET last_seen_at = now(), app_version = coalesce(${input.appVersion ?? null}, app_version)
               WHERE id = ${deviceId}`.execute(this.db);
    if (lost.length > 0) {
      await this.messages.notifyUser(
        d.parent_user_id,
        'child_alert',
        'A permission was turned off',
        `${lost.join(', ')} was turned off on your child’s phone.`,
        { deviceId },
      );
    }
    return { ok: true };
  }

  async forChild(childId: string) {
    await this.gate.require('feature.family_devices');
    const r = await sql<DeviceRow>`
      SELECT d.* FROM child_devices d JOIN child_links l ON l.id = d.link_id
       WHERE l.child_user_id = ${childId} AND l.status = 'active' AND d.status = 'active' ORDER BY d.paired_at DESC`.execute(
      this.db,
    );
    return { items: r.rows.map((d) => this.deviceOut(d, [])) };
  }

  /** Counts only for admins. */
  async adminSummary() {
    const offline = await this.settings.get('device.offline_minutes');
    const r = await sql<{ platform: string; status: string; last_seen_at: Date }>`
      SELECT platform, status, last_seen_at FROM child_devices`.execute(this.db);
    const live = r.rows.filter((d) => d.status === 'active');
    const lost = await sql<{ permission: string; n: string }>`
      SELECT p.permission, count(*) AS n FROM device_permissions p JOIN child_devices d ON d.id = p.device_id
       WHERE d.status = 'active' AND p.status IN ('denied', 'restricted') GROUP BY p.permission`.execute(
      this.db,
    );
    return {
      paired: live.length,
      revoked: r.rows.length - live.length,
      android: live.filter((d) => d.platform === 'android').length,
      ios: live.filter((d) => d.platform === 'ios').length,
      offline: live.filter((d) => (Date.now() - d.last_seen_at.getTime()) / 60_000 > offline)
        .length,
      permissionsOff: Object.fromEntries(lost.rows.map((x) => [x.permission, Number(x.n)])),
    };
  }
}

@Controller('v1')
export class DevicesController {
  constructor(
    private readonly service: DevicesService,
    private readonly limiter: AppRateLimiter,
  ) {}

  @Get('family-devices/:linkId')
  forParent(@Req() req: AppRequest, @Param('linkId', uuid) linkId: string) {
    return this.service.forParent(req.user!.id, linkId);
  }

  @Post('family-devices/:linkId/pairing')
  @HttpCode(200)
  async code(@Req() req: AppRequest, @Param('linkId', uuid) linkId: string) {
    await this.limiter.check(`pair-code:${req.user!.id}`, 10, 3600);
    return this.service.createCode(req.user!.id, linkId);
  }

  @Post('family-devices/:linkId/devices/:deviceId/revoke')
  @HttpCode(200)
  revoke(
    @Req() req: AppRequest,
    @Param('linkId', uuid) linkId: string,
    @Param('deviceId', uuid) deviceId: string,
  ) {
    return this.service.revoke(req.user!.id, linkId, deviceId);
  }

  @Post('child/devices/pair')
  @HttpCode(200)
  async pair(@Req() req: AppRequest, @Body() body: unknown) {
    // Six digits can be guessed, so tries are limited hard.
    await this.limiter.check(`pair-try:${req.user!.id}`, 8, 3600);
    return this.service.pair(req.user!.id, parseAppBody(pairBody, body));
  }

  @Get('child/devices')
  forChild(@Req() req: AppRequest) {
    return this.service.forChild(req.user!.id);
  }

  @Post('child/devices/:id/report')
  @HttpCode(200)
  report(@Req() req: AppRequest, @Param('id', uuid) id: string, @Body() body: unknown) {
    return this.service.report(req.user!.id, id, parseAppBody(reportBody, body));
  }
}
