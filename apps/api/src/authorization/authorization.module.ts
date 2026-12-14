import { Global, Module } from '@nestjs/common';
import { JwtModule } from '@nestjs/jwt';
import { SessionAuthGuard } from '../auth/session-auth.guard';
import { SharedModule } from '../shared/shared.module';
import { PermissionGuard } from './permission.guard';
import { PolicyService } from './policy.service';

@Global()
@Module({
  imports: [SharedModule, JwtModule.register({})],
  providers: [PermissionGuard, PolicyService, SessionAuthGuard],
  exports: [JwtModule, PermissionGuard, PolicyService, SessionAuthGuard],
})
export class AuthorizationModule {}
