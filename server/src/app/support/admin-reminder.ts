import {
  Controller,
  HttpCode,
  Injectable,
  NotFoundException,
  Param,
  ParseUUIDPipe,
  Post,
  BadRequestException,
} from '@nestjs/common';
import { sql } from 'kysely';
import { DatabaseService } from '../../database/database.module';
import { PushSender } from '../alerts/push-sender';

// "Send setup reminder" on a user's profile (both admin roles). The global audit interceptor writes
// the action to the audit log. The message never contains a name or any detail about the person.

@Injectable()
export class SetupReminderService {
  constructor(
    private readonly database: DatabaseService,
    private readonly push: PushSender,
  ) {}

  async send(userId: string): Promise<{ sent: boolean }> {
    const user = await this.database.db
      .selectFrom('users')
      .select(['id', 'status'])
      .where('id', '=', userId)
      .executeTakeFirst();
    if (!user) throw new NotFoundException('User not found');
    const { rows } = await sql<{ id: string; push_token: string | null }>`
      SELECT id, push_token FROM devices
      WHERE user_id = ${userId} AND push_token IS NOT NULL
      ORDER BY last_seen_at DESC LIMIT 1
    `.execute(this.database.db);
    const device = rows[0];
    if (!device?.push_token) {
      throw new BadRequestException('This phone cannot receive notifications right now');
    }
    const result = await this.push.send(device.push_token, {
      type: 'setup_reminder',
      title: 'Finish your safety setup',
      body: 'A few steps are left so your guardians can be alerted in an emergency. Open Sarthi Rakshak to finish.',
      data: {},
    });
    if (result === 'invalid_token') {
      await this.database.db
        .updateTable('devices')
        .set({ push_token: null })
        .where('id', '=', device.id)
        .execute();
      throw new BadRequestException('This phone cannot receive notifications right now');
    }
    return { sent: true };
  }
}

@Controller('admin/users')
export class SetupReminderController {
  constructor(private readonly service: SetupReminderService) {}

  @Post(':id/setup-reminder')
  @HttpCode(200)
  send(
    @Param(
      'id',
      new ParseUUIDPipe({
        exceptionFactory: () => new NotFoundException('Not found'),
      }),
    )
    id: string,
  ) {
    return this.service.send(id);
  }
}
