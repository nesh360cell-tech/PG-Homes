import {
  Body,
  Controller,
  Get,
  Post,
  Req,
  UseGuards,
} from '@nestjs/common';
import { AuthService } from './auth.service';
import { AuthRateLimitGuard } from './auth-rate-limit.guard';
import { SessionAuthGuard } from './session-auth.guard';
import { OwnerSignupDto } from './dto/owner-signup.dto';
import { VerifyEmailDto } from './dto/verify-email.dto';
import { ResendVerificationDto } from './dto/resend-verification.dto';
import { LoginDto } from './dto/login.dto';
import { RefreshTokenDto } from './dto/refresh-token.dto';
import { AuthenticatedRequest } from './authenticated-request';

@Controller('auth')
@UseGuards(AuthRateLimitGuard)
export class AuthController {
  constructor(private readonly authService: AuthService) {}

  @Post('owner-signup')
  ownerSignup(@Body() input: OwnerSignupDto): Promise<{ message: string }> {
    return this.authService.ownerSignup(input);
  }

  @Post('verify-email')
  verifyEmail(@Body() input: VerifyEmailDto): Promise<{ message: string }> {
    return this.authService.verifyEmail(input.email, input.code);
  }

  @Post('resend-email-verification')
  resendVerification(
    @Body() input: ResendVerificationDto,
  ): Promise<{ message: string }> {
    return this.authService.resendVerification(input.email);
  }

  @Post('login')
  login(@Body() input: LoginDto): Promise<Record<string, unknown>> {
    return this.authService.login(input);
  }

  @Post('refresh')
  refresh(@Body() input: RefreshTokenDto): Promise<Record<string, unknown>> {
    return this.authService.refresh(input.refreshToken);
  }

  @Post('logout')
  logout(@Body() input: RefreshTokenDto): Promise<{ message: string }> {
    return this.authService.logout(input.refreshToken);
  }

  @Get('session')
  @UseGuards(SessionAuthGuard)
  session(@Req() request: AuthenticatedRequest): Record<string, unknown> {
    return {
      userId: request.authUserId,
      organizationId: request.tenantContext?.organizationId ?? null,
      roleKey: request.tenantContext?.roleKey ?? null,
      propertyIds: request.tenantContext?.propertyIds ?? [],
    };
  }

  @Get('me')
  @UseGuards(SessionAuthGuard)
  me(@Req() request: AuthenticatedRequest) {
    return this.authService.me(
      request.authUserId!,
      request.tenantContext,
    );
  }
}
