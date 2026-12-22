import { Module } from '@nestjs/common';
import { APP_GUARD } from '@nestjs/core';
import { UserAppModule } from '../app/user-app.module';
import { AuditService } from '../audit/audit.service';
import { CcAdminController } from './cc-admin.controller';
import { CcAuditService } from './cc-audit.service';
import { CcAuthService } from './cc-auth.service';
import { CcCasesService } from './cc-cases.service';
import { CcOpsService } from './cc-ops.service';
import { CcController } from './cc.controller';
import { CcGuard } from './cc.guard';

/** The Command Centre website's server side (staff sign-in, live queue, cases, shifts, audit). */
@Module({
  imports: [UserAppModule],
  controllers: [CcController, CcAdminController],
  providers: [
    AuditService,
    CcAuditService,
    CcAuthService,
    CcCasesService,
    CcOpsService,
    { provide: APP_GUARD, useClass: CcGuard },
  ],
})
export class CommandCentreModule {}
