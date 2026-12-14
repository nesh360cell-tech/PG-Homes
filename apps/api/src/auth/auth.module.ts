import { Module } from '@nestjs/common';
import { JwtModule } from '@nestjs/jwt';
import { SharedModule } from '../shared/shared.module';
import { AuthorizationModule } from '../authorization/authorization.module';
import { AuthController } from './auth.controller';
import { AuthRateLimitGuard } from './auth-rate-limit.guard';
import { AuthService } from './auth.service';
import { EmailVerificationService } from './email-verification.service';

@Module({
  imports: [SharedModule, AuthorizationModule, JwtModule.register({})],
  controllers: [AuthController],
  providers: [
    AuthService,
    EmailVerificationService,
    AuthRateLimitGuard,
  ],
  exports: [AuthService, AuthRateLimitGuard, EmailVerificationService],
})
export class AuthModule {}
