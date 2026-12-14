import { Module } from '@nestjs/common';
import { AuthorizationModule } from '../authorization/authorization.module';
import { SuperAdminController } from './super-admin.controller';
import { SuperAdminGuard } from './super-admin.guard';
import { SuperAdminService } from './super-admin.service';

@Module({
  imports: [AuthorizationModule],
  controllers: [SuperAdminController],
  providers: [SuperAdminGuard, SuperAdminService],
})
export class SuperAdminModule {}
