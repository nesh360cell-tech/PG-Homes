import { Module } from '@nestjs/common';
import { AuthorizationModule } from '../authorization/authorization.module';
import { SuperAdminGuard } from '../super-admin/super-admin.guard';
import {
  SuperAdminSupportTicketsController,
  SupportTicketsController,
} from './support-tickets.controller';
import { SupportTicketsService } from './support-tickets.service';

@Module({
  imports: [AuthorizationModule],
  controllers: [
    SupportTicketsController,
    SuperAdminSupportTicketsController,
  ],
  providers: [SuperAdminGuard, SupportTicketsService],
})
export class SupportTicketsModule {}
