import { Module } from '@nestjs/common';
import { APP_INTERCEPTOR } from '@nestjs/core';
import { BigIntJsonInterceptor } from './common/bigint-json.interceptor';
import { AuthModule } from './auth/auth.module';
import { AuthorizationModule } from './authorization/authorization.module';
import { AuditInterceptor } from './authorization/audit.interceptor';
import { AppController } from './app.controller';
import { AppService } from './app.service';
import { AllocationModule } from './allocation/allocation.module';
import { InventoryModule } from './inventory/inventory.module';
import { SharedModule } from './shared/shared.module';
import { StaffModule } from './staff/staff.module';
import { TenantModule } from './tenant/tenant.module';
import { TenantContextInterceptor } from './tenant/tenant-context.interceptor';
import { BillingModule } from './billing/billing.module';
import { OperationsModule } from './operations/operations.module';
import { ReportsModule } from './reports/reports.module';
import { SuperAdminModule } from './super-admin/super-admin.module';
import { AuditEventsModule } from './audit-events/audit-events.module';
import { SupportTicketsModule } from './support-tickets/support-tickets.module';
import { IntakeModule } from './intake/intake.module';
import { LinksModule } from './links/links.module';
import { CommunicationsModule } from './communications/communications.module';

@Module({
  imports: [
    SharedModule,
    AuthorizationModule,
    AuthModule,
    InventoryModule,
    StaffModule,
    TenantModule,
    AllocationModule,
    BillingModule,
    OperationsModule,
    ReportsModule,
    SuperAdminModule,
    AuditEventsModule,
    SupportTicketsModule,
    IntakeModule,
    LinksModule,
    CommunicationsModule,
  ],
  controllers: [AppController],
  providers: [
    AppService,
    {
      provide: APP_INTERCEPTOR,
      useClass: TenantContextInterceptor,
    },
    {
      provide: APP_INTERCEPTOR,
      useClass: AuditInterceptor,
    },
    {
      provide: APP_INTERCEPTOR,
      useClass: BigIntJsonInterceptor,
    },
  ],
})
export class AppModule {}
