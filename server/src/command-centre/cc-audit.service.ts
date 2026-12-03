import { Injectable } from '@nestjs/common';
import type { RequestMeta } from '../common/http';
import { DatabaseService } from '../database/database.module';

export interface CcAuditEntry {
  operatorId?: string | null;
  loginId?: string | null;
  action: string;
  targetType?: string;
  targetId?: string;
  reason?: string;
  details?: Record<string, unknown>;
}

/** Every view and action by an operator. Append-only in the database. */
@Injectable()
export class CcAuditService {
  constructor(private readonly database: DatabaseService) {}

  async record(entry: CcAuditEntry, meta?: RequestMeta): Promise<void> {
    await this.database.db
      .insertInto('cc_audit_log')
      .values({
        operator_id: entry.operatorId ?? null,
        login_id: entry.loginId ?? null,
        action: entry.action,
        target_type: entry.targetType ?? null,
        target_id: entry.targetId ?? null,
        reason: entry.reason ?? null,
        ip: meta?.ip ?? null,
        user_agent: meta?.userAgent ?? null,
        details: entry.details ? JSON.stringify(entry.details) : null,
      })
      .execute();
  }
}
